import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import '../data_model/kalinka_ws_api.dart';
import '../providers/app_state_provider.dart';
import '../providers/connection_settings_provider.dart';
import '../providers/connection_state_provider.dart';
import '../providers/display_settings_provider.dart';
import '../providers/kalinka_ws_api_provider.dart';
import '../providers/kiosk_provider.dart';
import '../providers/level_feed_provider.dart';
import '../providers/now_playing_provider.dart';
import '../providers/playback_failure_provider.dart';
import '../providers/renderer_provider.dart';
import '../providers/source_modules_provider.dart';
import '../providers/url_resolver.dart';
import '../theme/app_theme.dart';
import '../utils/playback_utils.dart';
import '../widgets/away.dart';
import '../widgets/kiosk/kiosk_backdrop.dart';
import '../widgets/kiosk/kiosk_clock.dart';
import '../widgets/kiosk/kiosk_cover_flow.dart';
import '../widgets/kiosk/kiosk_header.dart';
import '../widgets/kiosk/kiosk_output_panel.dart';
import '../widgets/kiosk/kiosk_progress_bar.dart';
import '../widgets/kiosk/kiosk_splash.dart';
import '../widgets/kiosk/kiosk_track_text.dart';
import '../widgets/kiosk/kiosk_transport.dart';
import '../widgets/kiosk/kiosk_volume_control.dart';
import '../widgets/meters/level_meters.dart';
import '../widgets/transport_button.dart';

/// Full-screen player. Only the middle of the playback layout changes when
/// the viewer cycles between artwork and meters.
class KioskScreen extends ConsumerStatefulWidget {
  const KioskScreen({super.key});

  @override
  ConsumerState<KioskScreen> createState() => _KioskScreenState();
}

typedef _TrackView = ({
  String id,
  String title,
  String? artist,
  String? album,
  int? year,
  String? largeImage,
  String? smallImage,
});

class _KioskScreenState extends ConsumerState<KioskScreen> {
  // Left alone, the output panel gives the screen back to the music.
  static const _outputsFor = Duration(seconds: 15);

  // Nudges everything a few pixels once a minute so no edge sits on the
  // same pixels for hours.
  static const _shiftEvery = Duration(minutes: 1);
  static const _shifts = [
    Offset.zero,
    Offset(3, -2),
    Offset(-2, 3),
    Offset(2, 2),
    Offset(-3, -1),
    Offset(1, -3),
  ];

  bool _dimmed = false;

  /// Keys whose press brought the display back, until they are released.
  final _wakeKeys = <PhysicalKeyboardKey>{};

  bool _outputsOpen = false;
  Timer? _outputsTimer;
  Timer? _dimTimer;
  final _pointers = <int>{};
  final _pillLink = LayerLink();
  final _outputFocus = FocusNode(debugLabel: 'Kiosk output');
  Timer? _shiftTimer;
  int _shift = 0;

  String? _shownTrackId;
  int _shownIndex = 0;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    ref.listenManual(connectionStateProvider.select((s) => s.isInterrupted), (
      _,
      away,
    ) {
      if (away) _closeOutputs();
    });
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    ref.listenManual(playerStateProvider.select((s) => s.state), (_, next) {
      switch (next) {
        case PlayerStateType.playing:
        case PlayerStateType.buffering:
          // Playback wakes the picture even while the stream is buffering.
          _dimTimer?.cancel();
          if (_dimmed) setState(() => _dimmed = false);
        default:
          _wake();
      }
    });
    if (ref.read(kioskProvider).lock != KioskLock.server) {
      ref.listenManual(
        nowPlayingIdleProvider.select((idle) => idle.seconds),
        (_, _) => _wake(),
      );
    }
    _wake();
    ref.listenManual(kioskPixelShiftProvider, (_, enabled) {
      _shiftTimer?.cancel();
      if (enabled) {
        _shiftTimer = Timer.periodic(_shiftEvery, (_) {
          setState(() => _shift = (_shift + 1) % _shifts.length);
        });
      } else if (_shift != 0) {
        setState(() => _shift = 0);
      }
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _dimTimer?.cancel();
    _outputsTimer?.cancel();
    _shiftTimer?.cancel();
    _outputFocus.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _armDim() {
    _dimTimer?.cancel();
    // The local display's configurable blanking timer owns its idle state.
    // Avoid a second dim layer that would consume another tap after wake.
    if (_pointers.isNotEmpty ||
        ref.read(kioskProvider).lock == KioskLock.server) {
      return;
    }
    final state = ref.read(playerStateProvider).state;
    if (state != PlayerStateType.paused && state != PlayerStateType.stopped) {
      return;
    }
    final seconds = ref.read(nowPlayingIdleProvider).seconds;
    if (seconds == 0) return;
    _dimTimer = Timer(Duration(seconds: seconds), () {
      if (!mounted) return;
      _closeOutputs();
      setState(() => _dimmed = true);
    });
  }

  // Start counting idle time after the last finger or trackpad gesture lifts.
  void _pointerDown(PointerEvent event) {
    _pointers.add(event.pointer);
    _recordActivity();
  }

  void _pointerUp(PointerEvent event) {
    if (_pointers.remove(event.pointer) && _pointers.isEmpty) _armDim();
  }

  void _pointerActivity(PointerEvent event) {
    // Leave playback and the local display's hardware timer alone.
    if (_dimmed || _dimTimer?.isActive == true) _recordActivity();
  }

  void _wake() {
    if (_dimmed) setState(() => _dimmed = false);
    _armDim();
  }

  void _openOutputs() {
    ref.read(rendererListProvider.notifier).refresh();
    setState(() => _outputsOpen = true);
    _recordActivity();
  }

  /// Keep the visible controls and any open picker awake during interaction.
  void _recordActivity() {
    _wake();
    if (!_outputsOpen) return;
    _outputsTimer?.cancel();
    _outputsTimer = Timer(_outputsFor, _closeOutputs);
  }

  void _closeOutputs() {
    _outputsTimer?.cancel();
    if (!mounted || !_outputsOpen) return;
    setState(() => _outputsOpen = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !_outputsOpen &&
          _outputFocus.context?.mounted == true &&
          _outputFocus.canRequestFocus) {
        _outputFocus.requestFocus();
      }
    });
  }

  KeyEventResult _onKeyEvent(KeyEvent event, {required bool canExit}) {
    if (event.synthesized) return KeyEventResult.ignored;
    final key = event.physicalKey;
    if (_dimmed) {
      if (event is KeyDownEvent) {
        _wakeKeys.add(key);
        _wake();
      }
      return KeyEventResult.handled;
    }
    // Holding the button that woke the display only woke it: its repeats
    // must not then move focus away from the restored controls.
    if (event is KeyDownEvent) {
      _wakeKeys.remove(key);
    } else if (_wakeKeys.contains(key)) {
      if (event is KeyUpEvent) _wakeKeys.remove(key);
      return KeyEventResult.handled;
    }
    _recordActivity();
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      if (_outputsOpen) {
        _closeOutputs();
        return KeyEventResult.handled;
      }
      if (canExit) {
        _exit();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  // The way the viewer last skipped, kept for the track change it causes.
  static const _skipHeldFor = Duration(seconds: 10);
  int? _skipDirection;
  DateTime? _skippedAt;

  /// Skips a track (+1 next, -1 previous) from the display's own buttons,
  /// remembering which way for the cover to turn.
  void _skip(int direction) {
    _skipDirection = direction;
    _skippedAt = DateTime.now();
    ref
        .read(kalinkaWsApiProvider)
        .sendQueueCommand(
          direction > 0 ? const QueueCommand.next() : const QueueCommand.prev(),
        );
  }

  /// Which way the cover flow turns: the way the viewer skipped, when they
  /// did — a plugin's playback, shuffle and a wrap to the queue's start all
  /// hide it from the queue position — otherwise forward unless the queue
  /// went back.
  void _trackDirection(String? trackId, int index) {
    if (trackId == _shownTrackId) return;
    final skipped = _skippedAt;
    if (_skipDirection != null &&
        skipped != null &&
        DateTime.now().difference(skipped) <= _skipHeldFor) {
      _direction = _skipDirection!;
    } else {
      _direction = index >= _shownIndex ? 1 : -1;
    }
    _skipDirection = null;
    _shownTrackId = trackId;
    _shownIndex = index;
  }

  void _exit() => ref.read(kioskProvider.notifier).exit();

  /// From the cover to each meter style the server can feed in turn, and
  /// back to the cover.
  void _nextView() => ref
      .read(kioskMetersProvider.notifier)
      .next(ref.read(meterStylesProvider));

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(
      nowPlayingTrackProvider.select<_TrackView?>(
        (t) => t == null
            ? null
            : (
                id: t.id,
                title: t.title,
                artist: t.performer?.name,
                album: t.album?.title,
                year: t.album?.year,
                largeImage: t.artwork?.largest,
                smallImage: t.artwork?.smallest,
              ),
      ),
    );
    _trackDirection(
      track?.id,
      ref.watch(
        playQueueStateStoreProvider.select((s) => s.playbackState.index ?? 0),
      ),
    );
    // A live failure stays with the track until the popup closes. A replay
    // of an earlier failure goes straight to the explanation on standby.
    final notice = ref.watch(playbackErrorNoticeProvider);
    final playback = ref.watch(playerStateProvider.select((s) => s.state));
    final standby =
        (playback == null && track == null) ||
        (!notice &&
            (playback == PlayerStateType.stopped ||
                playback == PlayerStateType.error));
    final styles = ref.watch(meterStylesProvider);
    final chosen = ref.watch(kioskMetersProvider);
    final meters = styles.contains(chosen) ? chosen : null;
    final urls = ref.watch(urlResolverProvider);
    final cover = track?.largeImage;
    final thumbnail = track?.smallImage;
    final lock = ref.watch(kioskProvider.select((s) => s.lock));
    final canExit = lock == KioskLock.none;
    final blank =
        lock != KioskLock.server &&
        ref.watch(nowPlayingIdleProvider.select((idle) => idle.appearance)) ==
            IdleAppearance.blank;
    final volume = ref.watch(kioskVolumeProvider);
    final durationMs = ref.watch(nowPlayingDurationMsProvider);
    final outputs = ref.watch(
      rendererListProvider.select(
        (s) => s.switcherVisible && s.renderers.any((r) => !r.active),
      ),
    );
    final splash = ref.watch(kioskSplashPendingProvider);
    final away = ref.watch(
      connectionStateProvider.select((s) => s.isInterrupted),
    );
    final showVolume = !standby && ref.watch(playbackHoldsVolumeProvider);
    final _HeaderLinks links = (
      layer: _pillLink,
      focus: _outputFocus,
      open: !away && (outputs || (standby && volume != null))
          ? _openOutputs
          : null,
    );
    Widget layout(BuildContext context, BoxConstraints box) {
      final size = box.biggest;
      final wide = size.aspectRatio >= 1.28;
      final scale =
          (wide
                  ? math.min(size.width / 1024, size.height / 600)
                  : math.min(size.width / 430, size.height / 740))
              .clamp(0.48, 4.0);
      final margin = math.min(36 * scale, size.width * 0.045);
      final header = math.max(48.0, 64 * scale);
      final exit = lock == KioskLock.launch
          ? null
          : _ExitButton(
              scale: scale,
              onTap: _exit,
              home: lock == KioskLock.server,
            );
      final fullPanel = size.width < 360 || size.height < 420;
      final panelScale = scale.clamp(0.8, 2.4);
      final panel = _outputsOpen
          ? KioskOutputPanel(
              scale: panelScale,
              fullScreen: fullPanel,
              showVolume: standby,
              onClose: _closeOutputs,
              onActivity: _recordActivity,
            )
          : null;
      return Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            ignoring: _dimmed || _outputsOpen,
            child: ExcludeFocus(
              excluding: _dimmed || _outputsOpen,
              child: Transform.translate(
                offset: _shifts[_shift] * scale,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: margin),
                  child: Column(
                    children: [
                      SizedBox(
                        height: header,
                        child: _Header(
                          scale: scale,
                          links: links,
                          end: standby
                              ? exit
                              : RepaintBoundary(
                                  child: _TimeAndDate(scale: scale * 0.84),
                                ),
                        ),
                      ),
                      if (standby)
                        Expanded(child: _StandbyView(scale: scale))
                      else ...[
                        Expanded(
                          child: DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              color: away ? const Color(0x88000000) : null,
                            ),
                            child: _Centre(
                              track: track,
                              coverUrl: cover == null ? null : urls.abs(cover),
                              direction: _direction,
                              wide: wide,
                              scale: scale,
                              meters: meters,
                              live:
                                  !away && playback == PlayerStateType.playing,
                              onTap: styles.isEmpty ? null : _nextView,
                            ),
                          ),
                        ),
                        KioskProgressBar(durationMs: durationMs, scale: scale),
                        _Footer(
                          scale: scale,
                          away: away,
                          volume: showVolume ? volume : null,
                          exit: exit,
                          selector: styles.isEmpty
                              ? null
                              : _MetersButton(
                                  scale: scale,
                                  showing: meters,
                                  next: nextMeterStyle(meters, styles),
                                  onTap: _nextView,
                                ),
                          onSkip: _skip,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (panel != null)
            if (fullPanel)
              Positioned.fill(child: panel)
            else ...[
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _closeOutputs,
                child: const ColoredBox(color: Color(0x80000000)),
              ),
              Positioned(
                left: 0,
                top: 0,
                child: CompositedTransformFollower(
                  link: _pillLink,
                  showWhenUnlinked: false,
                  targetAnchor: Alignment.bottomCenter,
                  followerAnchor: Alignment.topCenter,
                  offset: Offset(0, 8 * scale),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: size.width - 2 * margin,
                      maxHeight: size.height - header - 24 * scale,
                    ),
                    child: panel,
                  ),
                ),
              ),
            ],
        ],
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // Back closes the output panel before it leaves the display.
        if (_outputsOpen) {
          _closeOutputs();
        } else if (canExit) {
          _exit();
        }
      },
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
            TraversalDirection.up,
          ),
          SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(
            TraversalDirection.down,
          ),
          SingleActivator(LogicalKeyboardKey.arrowLeft): DirectionalFocusIntent(
            TraversalDirection.left,
          ),
          SingleActivator(LogicalKeyboardKey.arrowRight):
              DirectionalFocusIntent(TraversalDirection.right),
        },
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _pointerDown,
          onPointerUp: _pointerUp,
          onPointerCancel: _pointerUp,
          onPointerHover: _pointerActivity,
          onPointerSignal: _pointerActivity,
          onPointerPanZoomStart: _pointerDown,
          onPointerPanZoomEnd: _pointerUp,
          child: Material(
            color: KalinkaColors.background,
            child: FocusScope(
              autofocus: true,
              onKeyEvent: (_, event) => _onKeyEvent(event, canExit: canExit),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: KioskBackdrop(
                      imageUrl: thumbnail == null ? null : urls.abs(thumbnail),
                      retain: standby || track == null,
                    ),
                  ),
                  SafeArea(child: LayoutBuilder(builder: layout)),
                  IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _dimmed ? 1 : 0,
                      duration: const Duration(milliseconds: 1500),
                      child: ColoredBox(
                        color: blank ? Colors.black : const Color(0xB3000000),
                      ),
                    ),
                  ),
                  if (splash)
                    KioskSplash(
                      onDone: () =>
                          ref.read(kioskSplashPendingProvider.notifier).shown(),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

typedef _HeaderLinks = ({LayerLink layer, FocusNode focus, VoidCallback? open});

class _Header extends StatelessWidget {
  const _Header({required this.scale, required this.links, required this.end});
  final double scale;
  final _HeaderLinks links;
  final Widget? end;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final pillWidth = box.maxWidth * 0.48;
      final pillScale = math.min(scale.clamp(0.72, 4.0), pillWidth / 190);
      return Row(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: KioskLogo(scale: scale * 0.8),
            ),
          ),
          SizedBox(
            width: pillWidth,
            child: Center(
              child: CompositedTransformTarget(
                link: links.layer,
                child: KioskOutputPill(
                  scale: pillScale,
                  onTap: links.open,
                  focusNode: links.focus,
                ),
              ),
            ),
          ),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: end,
            ),
          ),
        ],
      );
    },
  );
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.scale,
    required this.away,
    required this.volume,
    required this.selector,
    required this.exit,
    required this.onSkip,
  });
  final double scale;
  final bool away;
  final KioskVolume? volume;
  final Widget? selector;
  final Widget? exit;
  final ValueChanged<int> onSkip;

  @override
  Widget build(BuildContext context) {
    final left = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ?exit,
        if (selector != null && exit != null) SizedBox(width: 8 * scale),
        ?selector,
      ],
    );
    final right = volume != null && !away
        ? RepaintBoundary(
            child: SizedBox(
              width: 226 * scale,
              child: KioskVolumeSlider(key: ObjectKey(volume), scale: scale),
            ),
          )
        : const SizedBox.shrink();
    final controls = AwayLock(
      away: away,
      child: AwayDim(
        away: away,
        child: KioskTransport(scale: scale, onSkip: onSkip),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final stacked = box.maxWidth < math.max(846 * scale, 590);
        if (stacked) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(fit: BoxFit.scaleDown, child: controls),
              SizedBox(
                height: math.max(48.0, 54 * scale),
                child: Row(
                  children: [
                    left,
                    const SizedBox(width: 6),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: right,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        }
        return SizedBox(
          height: 108 * scale,
          child: Padding(
            padding: EdgeInsets.only(bottom: 10 * scale),
            child: Row(
              children: [
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: left),
                ),
                controls,
                Expanded(
                  child: Align(alignment: Alignment.centerRight, child: right),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Centre extends ConsumerWidget {
  const _Centre({
    required this.track,
    required this.coverUrl,
    required this.direction,
    required this.scale,
    required this.wide,
    required this.meters,
    required this.live,
    required this.onTap,
  });

  final _TrackView? track;
  final String? coverUrl;
  final int direction;
  final double scale;
  final bool wide;
  final MeterStyle? meters;
  final bool live;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = track;
    final lines = current == null ? null : _trackLines(ref, current);
    final physical =
        MediaQuery.sizeOf(context) * MediaQuery.devicePixelRatioOf(context);
    final local = ref.watch(localDisplayKioskProvider);
    final large =
        local && physical.width.round() * physical.height.round() > 1920 * 1080;
    final slow = View.of(context).display.refreshRate;
    final style = meters;
    return LayoutBuilder(
      builder: (context, box) {
        final beside = wide && style == null;
        final text = lines == null
            ? const SizedBox.shrink()
            : KioskTrackText(
                lines: lines,
                scale: scale,
                centred: !beside,
                compact: style != null,
              );
        if (style != null) {
          return Column(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: Center(
                    child: FractionallySizedBox(
                      widthFactor: !wide
                          ? 1
                          : style.wantsSpectrum
                          ? 0.76
                          : 0.85,
                      heightFactor: 1,
                      child: LevelMeters(
                        style: style,
                        active: live,
                        maxFrameRate: large || (slow > 0 && slow <= 31)
                            ? 15
                            : 60,
                      ),
                    ),
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: box.maxHeight * (wide ? 0.56 : 0.46),
                ),
                child: text,
              ),
            ],
          );
        }
        if (current == null) {
          return const Center(child: CircularProgressIndicator());
        }
        Widget cover(double side) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: KioskCoverFlow(
            trackId: current.id,
            imageUrl: coverUrl,
            size: math.max(1, side),
            direction: direction,
            confined: large,
          ),
        );
        if (beside) {
          final side = math.min(
            box.maxHeight - 10 * scale,
            box.maxWidth * 0.43,
          );
          return Row(
            children: [
              cover(side),
              SizedBox(width: 36 * scale),
              Expanded(child: text),
            ],
          );
        }
        return Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, space) =>
                    Center(child: cover(space.biggest.shortestSide)),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.48),
              child: text,
            ),
          ],
        );
      },
    );
  }
}

/// What the track text shows for [track].
KioskTrackLines _trackLines(WidgetRef ref, _TrackView track) {
  final sourceId = sourceOfId(track.id);
  final album = track.album?.trim();
  final artist = track.artist?.trim();
  return KioskTrackLines(
    title: track.title,
    artist: artist == null || artist.isEmpty ? null : artist,
    album: album == null || album.isEmpty
        ? null
        : (track.year != null ? '$album · ${track.year}' : album),
    stream: _stream(ref, sourceId),
    source:
        sourceId != null &&
            ref.watch(
              sourceDisplayInfoProvider.select((sources) {
                final info = sources[sourceId];
                return info?.icon != null || info?.icons != null;
              }),
            )
        ? sourceId
        : null,
  );
}

/// `Qobuz · FLAC 24-bit • 96 kHz`, or null before anything is known.
String? _stream(WidgetRef ref, String? sourceId) {
  final stream = ref.watch(
    playerStateProvider.select(
      (s) => (
        mime: audioFormatLabel(s.mimeType, audioCodec: s.audioCodec),
        quality: audioQualityLabel(s.audioInfo),
      ),
    ),
  );
  final sourceTitle = sourceId == null
      ? null
      : ref.watch(sourceDisplayInfoProvider.select((m) => m[sourceId]?.title));
  final line = streamAttribution(sourceTitle, stream.mime, stream.quality);
  return line.isEmpty ? null : line;
}

/// The time over the date, at the header's far end.
class _TimeAndDate extends ConsumerWidget {
  final double scale;

  const _TimeAndDate({required this.scale});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    double s(double v) => v * scale;
    final date = ref.watch(displayDateFormatProvider);
    return KioskClock(
      builder: (context, now) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            KioskClock.time(context, now),
            style: KalinkaFonts.sans(
              fontSize: s(30),
              fontWeight: FontWeight.w500,
              color: KalinkaColors.textPrimary,
              height: 1.1,
            ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          SizedBox(height: s(3)),
          Text(
            date.format(now, compact: true),
            style: KalinkaFonts.sans(
              fontSize: s(14),
              color: KalinkaColors.textPrimary.withValues(alpha: 0.76),
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

class _StandbyView extends ConsumerWidget {
  const _StandbyView({required this.scale});
  final double scale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    double s(double v) => v * scale;
    final connected =
        ref.watch(connectionStateProvider) == ConnectionStatus.connected;
    final error = connected ? ref.watch(playbackErrorMessageProvider) : null;
    final date = ref.watch(displayDateFormatProvider);
    final queue = ref.watch(
      playQueueStateStoreProvider.select(
        (s) => (
          length: s.trackList.length,
          index: s.playbackState.index ?? 0,
          exclusive: s.playbackControl.isExclusive,
        ),
      ),
    );
    final resume = connected && !queue.exclusive && queue.length > 0;
    final finished = error == null && queue.index >= queue.length - 1;
    final hint = !connected
        ? 'Waiting for ${ref.watch(connectionSettingsProvider.select((s) => s.name))}. This screen picks up by itself.'
        : error ??
              (resume
                  ? 'Or choose music in the Kalinka app'
                  : 'Choose music in the Kalinka app');
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        return Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: width,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RepaintBoundary(
                    child: KioskClock(
                      builder: (context, now) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              KioskClock.time(context, now),
                              style: KalinkaFonts.display(
                                fontSize: s(178),
                                height: 1.08,
                                color: KalinkaColors.frost,
                              ),
                            ),
                          ),
                          SizedBox(height: s(20)),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              date.format(now, compact: false),
                              style: KalinkaFonts.sans(
                                fontSize: s(28),
                                color: KalinkaColors.textPrimary.withValues(
                                  alpha: 0.82,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: s(error == null ? 54 : 24)),
                  if (!connected || error != null) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (error != null) ...[
                          Icon(
                            Icons.warning_rounded,
                            size: s(24),
                            color: KalinkaColors.statusError,
                          ),
                          SizedBox(width: s(8)),
                        ],
                        Flexible(
                          child: Text(
                            connected ? 'Playback error' : 'Preparing…',
                            style: KalinkaFonts.sans(
                              fontSize: s(22),
                              fontWeight: FontWeight.w600,
                              color: error == null
                                  ? KalinkaColors.textPrimary
                                  : KalinkaColors.statusError,
                            ),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: s(10)),
                  ],
                  if (resume)
                    Padding(
                      padding: EdgeInsets.only(bottom: s(16)),
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: Size(s(236), math.max(48.0, s(68))),
                          foregroundColor: KalinkaColors.textPrimary,
                          side: BorderSide(
                            color: KalinkaColors.accentTint,
                            width: math.max(1.0, scale),
                          ),
                          textStyle: KalinkaFonts.sans(
                            fontSize: s(24),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        onPressed: () => ref
                            .read(kalinkaWsApiProvider)
                            .sendQueueCommand(
                              finished
                                  ? const QueueCommand.play(index: 0)
                                  : const QueueCommand.play(),
                            ),
                        icon: Icon(Icons.play_arrow_rounded, size: s(32)),
                        label: const Text('Resume'),
                      ),
                    ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: s(620)),
                    child: Text(
                      hint,
                      textAlign: TextAlign.center,
                      style: KalinkaFonts.sans(
                        fontSize: math.max(14.0, s(19)),
                        color: KalinkaColors.textPrimary.withValues(alpha: 0.8),
                      ),
                    ),
                  ),
                  SizedBox(height: s(38)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MetersButton extends StatelessWidget {
  const _MetersButton({
    required this.scale,
    required this.showing,
    required this.next,
    required this.onTap,
  });

  final double scale;
  final MeterStyle? showing;
  final MeterStyle? next;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    excludeSemantics: true,
    onTap: onTap,
    label: showing == null ? 'Meters' : 'Meters: ${showing!.label}',
    hint: next == null ? 'Shows the cover' : 'Shows ${next!.label}',
    child: TransportButton(
      key: const ValueKey('kiosk-meters'),
      hitDiameter: math.max(48, 48 * scale),
      onTap: onTap,
      child: Icon(
        Icons.graphic_eq_rounded,
        size: math.max(22, 30 * scale),
        color: KalinkaColors.textPrimary,
      ),
    ),
  );
}

class _ExitButton extends StatelessWidget {
  const _ExitButton({
    required this.scale,
    required this.onTap,
    required this.home,
  });
  final double scale;
  final VoidCallback onTap;
  final bool home;

  @override
  Widget build(BuildContext context) {
    final diameter =
        math.max(48.0, 48 * scale) *
        (MediaQuery.textScalerOf(context).scale(16) / 16).clamp(1.0, 1.5);
    return Semantics(
      container: true,
      label: home ? 'Home' : 'Leave the now-playing display',
      button: true,
      onTap: onTap,
      excludeSemantics: true,
      child: TransportButton(
        hitDiameter: diameter,
        onTap: onTap,
        child: Icon(
          home ? Icons.home_outlined : Icons.fullscreen_exit_rounded,
          size: diameter * 0.62,
          color: KalinkaColors.textPrimary,
        ),
      ),
    );
  }
}
