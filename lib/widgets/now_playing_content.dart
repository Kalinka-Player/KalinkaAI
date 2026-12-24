import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import '../providers/app_state_provider.dart';
import '../providers/connection_state_provider.dart';
import '../providers/kalinka_player_api_provider.dart';
import '../providers/now_playing_provider.dart';
import '../providers/playback_failure_provider.dart';
import '../providers/queue_features_provider.dart';
import '../providers/search_session_provider.dart';
import '../providers/server_refusal.dart';
import '../providers/shell_nav_provider.dart';
import '../providers/toast_provider.dart';
import '../providers/url_resolver.dart';
import '../theme/app_theme.dart';
import '../utils/click_cursor.dart';
import '../utils/playback_utils.dart';
import '../providers/source_modules_provider.dart';
import 'away.dart';
import 'playback_format_badge.dart';
import 'browse_metadata_link.dart';
import 'favorite_toggle.dart';
import 'fitted_art.dart' show coverDecodeWidth;
import 'kalinka_dialog.dart';
import 'kiosk/kiosk_enter_button.dart';
import 'kalinka_toast_overlay.dart' show kalinkaMiniPlayerHeight;
import 'play_pause_glyph.dart';
import 'playback_error.dart';
import 'playback_progress_slider.dart';
import 'player_queue_view.dart';
import 'player_sheet.dart';
import 'player_header.dart';
import 'renderer_switcher.dart';
import 'transport_button.dart';
import 'transport_controls.dart';
import 'procedural_album_art.dart';
import 'source_badge.dart';
import 'stream_info_dialog.dart';
import 'up_next_preview.dart';
import '../utils/compact_pane_layout.dart';
import 'keyboard/app_keyboard_navigation.dart';

const _coverGap = 24.0;
const _controlsMaxWidth = 560.0;

/// The bar's five buttons, and the least the controls take beside a cover.
const _barTransportWidth = 280.0;

/// How the cover-beside-controls arrangement is set in a pane: the details'
/// sizes before system text scaling, and what a short pane gives up.
class _LandscapeFit {
  final double title;
  final double artist;
  final double album;

  /// Lines the title and the artist may each take.
  final int lines;

  /// Closer spacing between the details, progress and transport.
  final bool tight;
  final bool showAlbum;
  final bool showStream;
  final bool cover;

  const _LandscapeFit({
    this.title = 24,
    this.artist = 16,
    this.album = 15,
    this.lines = 1,
    this.tight = true,
    this.showAlbum = true,
    this.showStream = true,
    this.cover = true,
  });

  /// The wide pane's, at full size.
  static const wide = _LandscapeFit(
    title: 32,
    artist: 18,
    album: 16,
    lines: 2,
    tight: false,
  );

  /// A shorter pane's, in the order tried: smaller text, then fewer lines.
  static const steps = [
    _LandscapeFit(title: 28, artist: 17, lines: 2, tight: false),
    _LandscapeFit(lines: 2, tight: false),
    _LandscapeFit(),
    _LandscapeFit(showAlbum: false),
    _LandscapeFit(showAlbum: false, showStream: false),
  ];

  /// What is left when none of those fit: no cover, the track's name beside
  /// the transport and the progress under both.
  static const bar = _LandscapeFit(
    showAlbum: false,
    showStream: false,
    cover: false,
  );

  bool get full => identical(this, wide);
  double get titleGap => tight ? 4 : 6;
  double get progressGap => tight ? 8 : 12;
  double get transportGap => tight ? 4 : 8;

  TextStyle get titleStyle =>
      KalinkaTextStyles.expandedTitle.copyWith(fontSize: title);
  TextStyle get artistStyle =>
      KalinkaTextStyles.expandedArtist.copyWith(fontSize: artist);
  TextStyle get albumStyle =>
      KalinkaTextStyles.expandedAlbum.copyWith(fontSize: album);
}

/// Core now-playing UI: album art, track info, transport controls, volume.
/// Used embedded in tablet layout and wrapped with animation in phone overlay.
class NowPlayingContent extends ConsumerStatefulWidget {
  /// When true, renders tablet-specific embedded header layout.
  final bool isTablet;

  /// When true, shows drag handle and close button (phone overlay mode).
  final bool showOverlayHeader;

  /// Close callback, used when [showOverlayHeader] is true.
  final VoidCallback? onClose;

  /// Marks the output switcher for the first-run tour. Used by the tablet
  /// layout, where this is the only output selector while the track shows;
  /// the queue's [QueueMiniPlayer] takes the key while the queue does.
  final Key? outputSwitcherKey;

  /// Offered by the queue view while the queue is empty.
  final VoidCallback? onFindMusic;

  /// Opens metadata in the shell's browsing pane, leaving any covered panel.
  final ValueChanged<BrowseItem>? onOpenItem;

  const NowPlayingContent({
    super.key,
    this.isTablet = false,
    this.showOverlayHeader = false,
    this.onClose,
    this.outputSwitcherKey,
    this.onFindMusic,
    this.onOpenItem,
  });

  @override
  ConsumerState<NowPlayingContent> createState() => _NowPlayingContentState();
}

class _NowPlayingContentState extends ConsumerState<NowPlayingContent> {
  final _headerKey = GlobalKey();
  // Cap viewport-driven growth of supporting text, before system text scaling.
  static const _maxArtistFontSize = 20.0;
  static const _maxAlbumFontSize = 18.0;

  @override
  Widget build(BuildContext context) => AppKeyboardRegion(
    area: AppKeyboardArea.player,
    bottomInset:
        (widget.showOverlayHeader || widget.isTablet) &&
            ref.watch(playerViewProvider) == PlayerView.queue
        ? kalinkaMiniPlayerHeight(context) +
              1 +
              MediaQuery.paddingOf(context).bottom
        : 0,
    child: _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    // Use only primitive-typed selectors so Riverpod's == comparison works by
    // value. Object-typed selectors (Track, AudioInfo) fail because play/pause
    // events may produce new instances with identical content but different
    // references, causing false-positive rebuilds of the whole screen.
    // Play/pause/buffering is handled exclusively by _TransportControls.
    ref.watch(
      playerStateProvider.select(
        (s) => (
          trackId: s.currentTrack?.id,
          mimeType: s.mimeType,
          audioCodec: s.audioCodec,
          bitsPerSample: s.audioInfo?.bitsPerSample,
          sampleRate: s.audioInfo?.sampleRate,
        ),
      ),
    );
    ref.watch(currentPlaybackFailedProvider);
    // Rebuild on any queue change: index/length covers Clear All (currentTrack
    // is sticky), seq covers same-index in-place changes.
    ref.watch(
      playQueueStateStoreProvider.select(
        (s) => (
          length: s.trackList.length,
          index: s.playbackState.index ?? 0,
          seq: s.seq,
        ),
      ),
    );
    ref.watch(playbackControlProvider.select((c) => c.isExclusive));
    ref.watch(nowPlayingMetadataLinksProvider);
    ref.watch(dislikeAvailableProvider);
    ref.watch(nowPlayingFavoriteProvider);
    final away = ref.watch(
      connectionStateProvider.select((s) => s.isInterrupted),
    );
    // Read full state without watching — content is current because the
    // selectors above already gated the rebuild on a meaningful change.
    final playbackState = ref.read(playerStateProvider);
    final currentTrack = ref.read(nowPlayingTrackProvider);
    final durationMs = ref.read(nowPlayingDurationMsProvider);
    final urlResolver = ref.read(urlResolverProvider);

    final imageUrl = currentTrack?.artwork?.largest;
    final resolvedImageUrl = imageUrl != null
        ? urlResolver.abs(imageUrl)
        : null;

    final mimeLabel = audioFormatLabel(
      playbackState.mimeType,
      audioCodec: playbackState.audioCodec,
    );
    final qualityLabel = audioQualityLabel(playbackState.audioInfo);

    // Source display info for the attribution line.
    final sourceMap = ref.watch(sourceDisplayInfoProvider);
    final String? currentSource = (() {
      if (currentTrack == null) return null;
      try {
        return EntityId.fromString(currentTrack.id).source;
      } catch (_) {
        return null;
      }
    })();
    final sourceInfo = currentSource != null ? sourceMap[currentSource] : null;

    // The embedded player has no header to switch from, so no queue view.
    final showingQueue =
        (widget.showOverlayHeader || widget.isTablet) &&
        ref.watch(playerViewProvider) == PlayerView.queue;
    if (showingQueue) {
      return Container(
        color: KalinkaColors.background,
        // The list runs on under the host's QueueMiniPlayer.
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              // Only the top drags the phone sheet, so the list scrolls.
              SheetDragArea(
                child: _buildHeader(showingQueue: true, away: away),
              ),
              Expanded(
                child: PlayerQueueView(
                  onFindMusic: widget.onFindMusic,
                  isTablet: widget.isTablet,
                  bottomPadding:
                      kalinkaMiniPlayerHeight(context) +
                      MediaQuery.paddingOf(context).bottom,
                ),
              ),
            ],
          ),
        ),
      );
    }

    // The fitted player can drag the phone sheet from anywhere in its body.
    return SheetDragArea(
      child: Container(
        color: KalinkaColors.background,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final tabletHeader = widget.isTablet && !widget.showOverlayHeader;
              final outputInHeader =
                  (widget.showOverlayHeader || widget.isTablet) &&
                  PlayerHeader.outputFits(
                    context,
                    constraints.maxWidth,
                    tablet: tabletHeader,
                  ) &&
                  _landscapeFit(
                        currentTrack,
                        width: constraints.maxWidth - 32,
                        height:
                            constraints.maxHeight -
                            PlayerHeader.heightWithOutput(
                              context,
                              tablet: tabletHeader,
                            ),
                        outputInHeader: true,
                      ) !=
                      null;
              return Column(
                children: [
                  _buildHeader(
                    showingQueue: false,
                    away: away,
                    output: outputInHeader
                        ? AwayDim(away: away, child: _output(away))
                        : null,
                  ),
                  _buildBodyContent(
                    currentTrack: currentTrack,
                    resolvedImageUrl: resolvedImageUrl,
                    sourceInfo: sourceInfo,
                    mimeLabel: mimeLabel,
                    qualityLabel: qualityLabel,
                    durationMs: durationMs,
                    away: away,
                    outputInHeader: outputInHeader,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// While the server is [away], dimmed and without its controls, as the
  /// mini-player is.
  Widget _buildBodyContent({
    required Track? currentTrack,
    required String? resolvedImageUrl,
    required SourceDisplayInfo? sourceInfo,
    required String mimeLabel,
    required String qualityLabel,
    required int durationMs,
    required bool away,
    required bool outputInHeader,
  }) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScaler = MediaQuery.textScalerOf(context);
            final sideBySide = _coverBeside(
              constraints.maxWidth,
              constraints.maxHeight,
            );
            // Start with a comfortable cover size, then give space back to
            // the controls and metadata when the viewport is short.
            final compact =
                constraints.maxHeight < 440 ||
                textScaler.scale(KalinkaTypography.baseSize) >
                    KalinkaTypography.baseSize * 1.3;
            final sideArtSize = _sideArtSize(constraints.maxWidth);
            final artSize = sideBySide
                ? sideArtSize
                : compact
                ? (constraints.maxWidth * 0.72).clamp(0.0, 240.0)
                : (constraints.maxWidth * 0.88).clamp(
                    0.0,
                    constraints.maxHeight * 0.52,
                  );
            Widget metadataOf({double grow = 1}) => _buildTrackMetadataSection(
              currentTrack: currentTrack,
              sourceInfo: sourceInfo,
              mimeLabel: mimeLabel,
              qualityLabel: qualityLabel,
              leftAligned: sideBySide,
              grow: grow,
            );
            final short = constraints.maxHeight < 400;
            final fit = _landscapeFit(
              currentTrack,
              width: constraints.maxWidth,
              height: constraints.maxHeight,
              outputInHeader: outputInHeader,
            );
            if (fit != null) {
              return _buildLandscape(
                fit,
                pane: constraints.biggest,
                cover: (size) => _AlbumArtSection(
                  size: size,
                  trackId: currentTrack?.id,
                  resolvedImageUrl: resolvedImageUrl,
                  aspectRatio: currentTrack?.artwork?.aspectRatio,
                ),
                details: _buildTrackMetadataSection(
                  currentTrack: currentTrack,
                  sourceInfo: sourceInfo,
                  mimeLabel: mimeLabel,
                  qualityLabel: qualityLabel,
                  leftAligned: true,
                  fit: fit,
                ),
                progress: PlaybackProgressSlider(
                  durationMs: durationMs,
                  enabled: currentTrack != null,
                ),
                away: away,
                outputInHeader: outputInHeader,
              );
            }
            final content = AwayDim(
              away: away,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Beside the details, the cover is held by the height, so
                  // what is spared above it goes to the cover.
                  SizedBox(height: sideBySide ? 8 : 32),
                  Flexible(
                    child: LayoutBuilder(
                      builder: (context, available) {
                        // Controls are laid out first by the Column. Only
                        // the cover/details group adapts to what remains.
                        final coverHeight = sideBySide
                            ? available.maxHeight
                            : available.maxHeight -
                                  _metadataHeight(
                                    currentTrack,
                                    available.maxWidth,
                                    leftAligned: false,
                                  ) -
                                  20;
                        final fittedArtSize = coverHeight.clamp(0.0, artSize);
                        final metadataWidth =
                            available.maxWidth - fittedArtSize - _coverGap;
                        // Beside the cover the details grow into the room
                        // there, as far as the cover's height holds them.
                        final metadata = sideBySide
                            ? metadataOf(
                                grow: _metadataGrowth(
                                  currentTrack,
                                  width: metadataWidth,
                                  height: math.max(
                                    fittedArtSize - 16 - _outputHeight(),
                                    _metadataHeight(
                                      currentTrack,
                                      metadataWidth,
                                      leftAligned: true,
                                    ),
                                  ),
                                ),
                              )
                            : metadataOf();
                        final artwork = _AlbumArtSection(
                          size: fittedArtSize,
                          trackId: currentTrack?.id,
                          resolvedImageUrl: resolvedImageUrl,
                          aspectRatio: currentTrack?.artwork?.aspectRatio,
                        );
                        // The cover yields first. Exceptionally short windows
                        // can scale the presentation without shrinking the
                        // progress slider or transport controls.
                        return FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            key: const ValueKey('now-playing-presentation'),
                            width: available.maxWidth,
                            child: sideBySide
                                ? IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Align(
                                          alignment: Alignment.centerLeft,
                                          child: artwork,
                                        ),
                                        const SizedBox(width: _coverGap),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Expanded(
                                                child: Align(
                                                  key: const ValueKey(
                                                    'now-playing-metadata-area',
                                                  ),
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  child: metadata,
                                                ),
                                              ),
                                              const SizedBox(height: 16),
                                              _output(away),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      artwork,
                                      if (fittedArtSize > 0)
                                        const SizedBox(height: 20),
                                      metadata,
                                    ],
                                  ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 32),
                  PlaybackProgressSlider(
                    durationMs: durationMs,
                    enabled: currentTrack != null,
                  ),
                  SizedBox(height: short ? 8 : 20),
                  AwayLock(away: away, child: const _TransportControls()),
                  if (!sideBySide) ...[
                    SizedBox(height: short ? 12 : 24),
                    Center(child: _output(away)),
                  ],
                  SizedBox(height: short ? 12 : 24),
                ],
              ),
            );
            // Slivers measure any space left for Up Next, but the player
            // itself never scrolls. Vertical drags belong to the phone sheet.
            return CustomScrollView(
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight,
                    ),
                    child: content,
                  ),
                ),
                // Optional: omit the preview when even one row cannot fit.
                SliverUpNextPreview(
                  canOpenQueue: widget.showOverlayHeader || widget.isTablet,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The cover beside one column of details, progress and transport. A short
  /// pane steps [fit] down, and last swaps the cover for a bar.
  Widget _buildLandscape(
    _LandscapeFit fit, {
    required Size pane,
    required Widget Function(double size) cover,
    required Widget details,
    required Widget progress,
    required bool away,
    required bool outputInHeader,
  }) {
    const presentationKey = ValueKey('now-playing-presentation');
    final transport = AwayLock(
      away: away,
      child: _TransportControls(
        compact: !fit.full || !outputInHeader,
        spread: fit.cover && outputInHeader,
      ),
    );
    final double width;
    final Widget group;
    if (fit.cover) {
      final artSize = fit.full
          ? _sideArtSize(pane.width)
          : _landscapeArtSize(pane.width, pane.height);
      width =
          artSize +
          _coverGap +
          math.min(_controlsMaxWidth, pane.width - artSize - _coverGap);
      group = Row(
        key: presentationKey,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          cover(artSize),
          const SizedBox(width: _coverGap),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                key: const ValueKey('now-playing-landscape-controls'),
                constraints: const BoxConstraints(maxWidth: _controlsMaxWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    details,
                    SizedBox(height: fit.progressGap),
                    progress,
                    SizedBox(height: fit.transportGap),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: outputInHeader ? double.infinity : 360,
                      ),
                      child: transport,
                    ),
                    if (!outputInHeader) ...[
                      const SizedBox(height: 12),
                      _output(away),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    } else {
      width = math.min(pane.width, 904);
      group = Column(
        key: presentationKey,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: details),
              const SizedBox(width: 16),
              SizedBox(width: _barTransportWidth, child: transport),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: progress),
              if (!outputInHeader) ...[
                const SizedBox(width: 12),
                _output(away),
              ],
            ],
          ),
        ],
      );
    }
    Widget presentation = AwayDim(
      away: away,
      child: Padding(
        padding: EdgeInsets.only(top: 8, bottom: fit.full ? 16 : 8),
        child: group,
      ),
    );
    if (!fit.full) {
      // The steps are measured to fit; only a pane too short for the bar
      // scales.
      presentation = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: pane.height),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topCenter,
          child: SizedBox(width: width, child: presentation),
        ),
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: width,
        child: CustomScrollView(
          primary: false,
          physics: const NeverScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: presentation),
            SliverUpNextPreview(
              canOpenQueue: widget.showOverlayHeader || widget.isTablet,
            ),
          ],
        ),
      ),
    );
  }

  /// The last pane fitted, which the header and body share and rebuilds that
  /// change none of its inputs reuse.
  (Object, _LandscapeFit?)? _fitted;

  /// How the pane holds the cover beside the controls, or null where the
  /// controls span it under the cover and details. Header and body choose
  /// in the same frame.
  _LandscapeFit? _landscapeFit(
    Track? track, {
    required double width,
    required double height,
    required bool outputInHeader,
  }) {
    final control = ref.read(playbackControlProvider);
    final links = ref.read(nowPlayingMetadataLinksProvider);
    final key = (
      track,
      width,
      height,
      outputInHeader,
      MediaQuery.textScalerOf(context),
      DefaultTextStyle.of(context).style,
      ref.read(currentPlaybackFailedProvider),
      control.isExclusive ? control.title : null,
      links.artist != null,
      links.album != null,
      ref.read(dislikeAvailableProvider),
      ref.read(nowPlayingFavoriteProvider) != null,
    );
    if (_fitted case (final fitted, final fit) when fitted == key) return fit;
    final fit = _fitLandscape(
      track,
      width: width,
      height: height,
      outputInHeader: outputInHeader,
    );
    _fitted = (key, fit);
    return fit;
  }

  _LandscapeFit? _fitLandscape(
    Track? track, {
    required double width,
    required double height,
    required bool outputInHeader,
  }) {
    if (_widePlayerFits(
      track,
      width: width,
      height: height,
      outputInHeader: outputInHeader,
    )) {
      return _LandscapeFit.wide;
    }
    // A wide pane keeps the controls beside the cover. Another moves them
    // there when too short to hold them under it unscaled. Judged on the pane
    // alone, so a new track never moves the controls across.
    if (!compactPaneLayout(width, MediaQuery.textScalerOf(context)) &&
        (!_coverBeside(width, height) ||
            width < 144 + _coverGap + _controlsMinWidth() ||
            height >= _besideHeight())) {
      return null;
    }
    final controlsWidth = math.min(
      _controlsMaxWidth,
      width - _landscapeArtSize(width, height) - _coverGap,
    );
    final controls =
        _progressHeight() + 60 + (outputInHeader ? 0 : 12 + _outputHeight());
    for (final fit in _LandscapeFit.steps) {
      final needed =
          16 +
          _metadataHeight(track, controlsWidth, leftAligned: true, fit: fit) +
          fit.progressGap +
          fit.transportGap +
          controls;
      if (needed <= height) return fit;
    }
    return _LandscapeFit.bar;
  }

  /// Near-square and wider panes keep the cover beside the details, once
  /// readable text has its room there at the system's text size.
  bool _coverBeside(double width, double height) =>
      width >= height * 0.8 &&
      width >= 144 + _coverGap + MediaQuery.textScalerOf(context).scale(200);

  /// Room for the transport, and for readable text at the system's size.
  double _controlsMinWidth() =>
      math.max(_barTransportWidth, MediaQuery.textScalerOf(context).scale(200));

  /// A short pane's cover is held by its height.
  double _landscapeArtSize(double width, double height) => math.min(
    math.min(_sideArtSize(width), width - _coverGap - _controlsMinWidth()),
    math.max(0, height - 16),
  );

  double _progressHeight() =>
      28 +
      math.max(
        20.0,
        MediaQuery.textScalerOf(context)
                .scale(KalinkaTextStyles.timeLabel.fontSize!) *
            1.5,
      );

  /// What the cover beside the details takes over full-width controls with
  /// every line and note of the details used, whatever the track.
  double _besideHeight() {
    final details =
        _textHeight('X\nX', KalinkaTextStyles.expandedTitle, 2) +
        6 +
        _textHeight('X\nX', KalinkaTextStyles.expandedArtist, 2, linked: true) +
        4 +
        _textHeight('X', KalinkaTextStyles.expandedAlbum, 1, linked: true) +
        12 +
        _textHeight('X', KalinkaTextStyles.expandedAttribution, 1) +
        8 +
        _textHeight('X', KalinkaTextStyles.expandedAttribution, 1) +
        8 +
        _textHeight('X\nX', KalinkaTextStyles.expandedAttribution, 2);
    return 8 +
        details +
        16 +
        _outputHeight() +
        32 +
        _progressHeight() +
        20 +
        68 +
        24;
  }

  Widget _output(bool away) => AwayLock(
    away: away,
    child: RendererSwitcherDropdown(
      key: widget.outputSwitcherKey,
      framed: true,
      maxNameWidth: 220,
    ),
  );

  double _sideArtSize(double width) => (width * .42).clamp(
    0.0,
    (width - 24 - MediaQuery.textScalerOf(context).scale(200)).clamp(
      0.0,
      320.0,
    ),
  );

  /// Header and body choose the same arrangement in the same frame. Account
  /// for the larger transport and for the output moving out of the column.
  bool _widePlayerFits(
    Track? track, {
    required double width,
    required double height,
    required bool outputInHeader,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    if (!compactPaneLayout(width, scaler)) return false;
    final art = _sideArtSize(width);
    final detailsWidth = math.min(560.0, width - art - 24);
    final detailsHeight =
        _metadataHeight(
          track,
          detailsWidth,
          grow: 32 / KalinkaTextStyles.expandedTitle.fontSize!,
          leftAligned: true,
        ) +
        (outputInHeader ? 156 : 200) * scaler.scale(16) / 16;
    return math.max(art, detailsHeight) <= height - 24;
  }

  /// A label's height as its [Text] lays it out, the ambient line height
  /// included.
  double _textHeight(
    String text,
    TextStyle style,
    int maxLines, {
    double width = double.infinity,
    bool linked = false,
  }) {
    final painter =
        TextPainter(
          text: TextSpan(
            text: text,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: maxLines,
        )..layout(
          maxWidth: math.max(
            0,
            width - (linked ? BrowseMetadataLink.chevronWidth : 0),
          ),
        );
    final height = painter.height;
    painter.dispose();
    // A link's row is as tall as its chevron at least.
    return linked
        ? math.max(height, BrowseMetadataLink.chevronWidth) +
              2 * BrowseMetadataLink.verticalPadding
        : height;
  }

  /// Space reserved for stacked metadata before sizing the cover. Measuring
  /// these few labels keeps long names and system text from pushing controls
  /// below the viewport; it runs only when the presentation is laid out.
  double _metadataHeight(
    Track? track,
    double width, {
    double grow = 1,
    required bool leftAligned,
    _LandscapeFit? fit,
  }) {
    final lines = fit?.lines ?? 2;
    double line(
      String text,
      TextStyle style,
      int maxLines, {
      bool linked = false,
      double trailing = 0,
    }) => _textHeight(
      text,
      style,
      maxLines,
      width: width - trailing,
      linked: linked,
    );

    final (:dislike, :favorite) = _titleActions();
    final actions = [dislike, favorite].nonNulls.length;
    var height =
        math.max(
          line(
            track?.title ?? 'No track',
            fit?.titleStyle ?? _grown(KalinkaTextStyles.expandedTitle, grow),
            lines,
            trailing: actions == 0
                ? 0
                : leftAligned
                ? _TitleAction.gap + actions * _TitleAction.size
                : 2 * (_TitleAction.gap + _TitleAction.size),
          ),
          actions == 0 ? 0.0 : _TitleAction.size,
        ) +
        (fit?.titleGap ?? 6 * grow) +
        line(
          track?.performer?.name ?? '\u2014',
          fit?.artistStyle ??
              _grown(
                KalinkaTextStyles.expandedArtist,
                grow,
                maxFontSize: _maxArtistFontSize,
              ),
          lines,
          linked: ref.read(nowPlayingMetadataLinksProvider).artist != null,
        );
    if (track?.album case final album? when fit?.showAlbum ?? true) {
      height +=
          4 * grow +
          line(
            _albumLine(album),
            fit?.albumStyle ??
                _grown(
                  KalinkaTextStyles.expandedAlbum,
                  grow,
                  maxFontSize: _maxAlbumFontSize,
                ),
            1,
            linked: ref.read(nowPlayingMetadataLinksProvider).album != null,
          );
    }
    if (track != null && (fit?.showStream ?? true)) {
      // The stream's line keeps its size.
      height +=
          12 + line('Signal path', KalinkaTextStyles.expandedAttribution, 1);
    }
    // The notes beside the icon under the details.
    if (ref.read(currentPlaybackFailedProvider)) {
      height += 8 + line('X', KalinkaTextStyles.expandedAttribution, 1);
    }
    final control = ref.read(playbackControlProvider);
    if (control.isExclusive) {
      height +=
          8 +
          _textHeight(
            'Playing via ${control.title}',
            KalinkaTextStyles.expandedAttribution,
            2,
            width: width - 20,
          );
    }
    return height;
  }

  /// Grow the title beside the cover with [width], up to 1.6×, while keeping
  /// artist and album sizes capped and the whole group within [height].
  double _metadataGrowth(
    Track? track, {
    required double width,
    required double height,
  }) {
    final room = width / MediaQuery.textScalerOf(context).scale(260);
    for (var grow = room.clamp(1.0, 1.6); grow > 1; grow -= 0.05) {
      if (_metadataHeight(track, width, grow: grow, leftAligned: true) <=
          height) {
        return grow;
      }
    }
    return 1;
  }

  /// The output switcher under the details beside the cover.
  double _outputHeight() =>
      // Its padding, and the glyphs beside the name.
      20 +
      math.max(
        20.0,
        _textHeight('Output', KalinkaTextStyles.trayRowSublabel, 1),
      );

  static TextStyle _grown(
    TextStyle style,
    double grow, {
    double? maxFontSize,
  }) => grow == 1
      ? style
      : style.copyWith(
          fontSize: math.min(
            style.fontSize! * grow,
            maxFontSize ?? double.infinity,
          ),
        );

  /// What the title is flanked by, where the track takes it; the same for
  /// laying it out as for measuring it.
  ({Widget? dislike, Widget? favorite}) _titleActions() => (
    dislike: ref.read(dislikeAvailableProvider) ? const _DislikeButton() : null,
    favorite: switch (ref.read(nowPlayingFavoriteProvider)) {
      final trackId? => _FavoriteButton(trackId),
      null => null,
    },
  );

  /// The title with [_titleActions] at the details' edges, however long the
  /// title is: both at the right edge, thumb-down first, where the details
  /// are flush left; else the thumb-down at the left edge and the heart at the
  /// right, in slots of one width, so the title keeps the centre with only
  /// one of them. Their tops meet the title's top.
  Widget _titleWithActions(Widget title, {required bool leftAligned}) {
    final (:dislike, :favorite) = _titleActions();
    if (dislike == null && favorite == null) return title;
    const gap = SizedBox(width: _TitleAction.gap);
    const empty = SizedBox(width: _TitleAction.size);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: leftAligned
          ? [Expanded(child: title), gap, ?dislike, ?favorite]
          : [
              dislike ?? empty,
              gap,
              Expanded(child: title),
              gap,
              favorite ?? empty,
            ],
    );
  }

  static String _albumLine(Album album) =>
      album.year != null ? '${album.title} · ${album.year}' : album.title;

  void _openItem(BrowseItem item) => _opener()(item);

  /// Opens a page later too: a dialog can outlive this pane, and then
  /// only what was read before it opened is safe to use.
  ValueChanged<BrowseItem> _opener() {
    if (widget.onOpenItem case final open?) return open;
    final session = ref.read(searchSessionProvider.notifier);
    final close = widget.showOverlayHeader ? widget.onClose : null;
    return (item) {
      if (mounted) close?.call();
      session.openBrowseItem(item);
    };
  }

  Widget _buildTrackMetadataSection({
    required Track? currentTrack,
    required SourceDisplayInfo? sourceInfo,
    required String mimeLabel,
    required String qualityLabel,
    bool leftAligned = false,
    double grow = 1,
    _LandscapeFit? fit,
  }) {
    final textAlign = leftAligned ? TextAlign.left : TextAlign.center;
    final lines = fit?.lines ?? 2;
    final title = Text(
      currentTrack?.title ?? 'No track',
      style: fit?.titleStyle ?? _grown(KalinkaTextStyles.expandedTitle, grow),
      textAlign: textAlign,
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
    );
    return Column(
      key: const ValueKey('now-playing-metadata'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: leftAligned
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        _titleWithActions(title, leftAligned: leftAligned),
        SizedBox(height: fit?.titleGap ?? 6 * grow),
        BrowseMetadataLink(
          label: currentTrack?.performer?.name ?? '\u2014',
          item: ref.read(nowPlayingMetadataLinksProvider).artist,
          onOpen: _openItem,
          style:
              fit?.artistStyle ??
              _grown(
                KalinkaTextStyles.expandedArtist,
                grow,
                maxFontSize: _maxArtistFontSize,
              ),
          textAlign: textAlign,
          maxLines: lines,
        ),
        if (currentTrack?.album case final album?
            when fit?.showAlbum ?? true) ...[
          SizedBox(height: 4 * grow),
          BrowseMetadataLink(
            label: _albumLine(album),
            item: ref.read(nowPlayingMetadataLinksProvider).album,
            onOpen: _openItem,
            style:
                fit?.albumStyle ??
                _grown(
                  KalinkaTextStyles.expandedAlbum,
                  grow,
                  maxFontSize: _maxAlbumFontSize,
                ),
            textAlign: textAlign,
            maxLines: 1,
          ),
        ],
        if (currentTrack != null) ...[
          if (fit?.showStream ?? true) ...[
            const SizedBox(height: 4),
            _buildSourceAttributionRow(
              currentTrack: currentTrack,
              sourceInfo: sourceInfo,
              mimeLabel: mimeLabel,
              qualityLabel: qualityLabel,
              leftAligned: leftAligned,
            ),
          ],
          const _PlaybackErrorNote(),
          _ExclusivePlaybackNote(textAlign: textAlign),
        ],
      ],
    );
  }

  Widget _buildSourceAttributionRow({
    required Track currentTrack,
    required SourceDisplayInfo? sourceInfo,
    required String mimeLabel,
    required String qualityLabel,
    required bool leftAligned,
  }) {
    final attributionText = streamAttribution(
      sourceInfo?.title,
      mimeLabel,
      qualityLabel,
    );
    final showBadge = sourceBadgeVisible(ref, currentTrack.id);

    // The line that names the stream is also the way into its details.
    return Builder(
      builder: (triggerContext) => Semantics(
        label: 'Signal path',
        button: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            mouseCursor: clickCursor(interactive: true),
            onTap: () {
              final open = _opener();
              showKalinkaDialog<void>(
                context: triggerContext,
                builder: (_) => StreamInfoDialog(onOpenItem: open),
              );
            },
            child: Padding(
              padding: EdgeInsets.fromLTRB(leftAligned ? 0 : 6, 4, 6, 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (showBadge) SourceBadge(entityId: currentTrack.id),
                  if (attributionText.isNotEmpty) ...[
                    if (showBadge) const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        attributionText,
                        style: KalinkaTextStyles.expandedAttribution,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  const PlaybackFormatBadge(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader({
    required bool showingQueue,
    required bool away,
    Widget? output,
  }) {
    if (widget.showOverlayHeader || widget.isTablet) {
      return PlayerHeader(
        key: _headerKey,
        isTablet: widget.isTablet && !widget.showOverlayHeader,
        showingQueue: showingQueue,
        onClose: widget.onClose,
        output: output,
      );
    }

    // Embedded mode: label centred, kiosk entry pinned right.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Text('NOW PLAYING', style: KalinkaTextStyles.nowPlayingLabel),
          const Align(
            alignment: Alignment.centerRight,
            child: KioskEnterButton(),
          ),
        ],
      ),
    );
  }
}

/// Keep the note's space while the popup is up so Play never shifts
/// when the inline warning takes over.
class _PlaybackErrorNote extends ConsumerWidget {
  const _PlaybackErrorNote();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(currentPlaybackFailedProvider)) {
      return const SizedBox.shrink();
    }
    return Opacity(
      opacity: ref.watch(playbackErrorNoticeProvider) ? 0 : 1,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.warning_rounded,
              size: 14,
              color: KalinkaColors.statusPendingLight,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Couldn’t play this track',
                style: KalinkaTextStyles.expandedAttribution.copyWith(
                  color: KalinkaColors.statusPendingLight,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Inline note under the track metadata while a plugin plays exclusively, so
/// it is plain the controls reach that playback and not Kalinka's queue.
class _ExclusivePlaybackNote extends ConsumerWidget {
  final TextAlign textAlign;

  const _ExclusivePlaybackNote({required this.textAlign});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final control = ref.watch(playbackControlProvider);
    if (!control.isExclusive) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.speaker_outlined,
            size: 14,
            color: KalinkaColors.textSecondary,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Playing via ${control.title}',
              style: KalinkaTextStyles.expandedAttribution,
              textAlign: textAlign,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// A 48dp action beside the title, whatever the text size: [icon] at 20dp in
/// the neutral `textSecondary`, named [label] by its tooltip and to assistive
/// technology. Inert while the server is away, and where [onTap] is null.
class _TitleAction extends ConsumerWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  const _TitleAction({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  static const size = 48.0;

  /// Between the title and the actions beside it.
  static const gap = 4.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final away = ref.watch(
      connectionStateProvider.select((s) => s.isInterrupted),
    );
    return AwayLock(
      away: away,
      child: Semantics(
        label: label,
        button: true,
        enabled: onTap != null,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: TransportButton(
            hitDiameter: size,
            onTap: onTap,
            child: Icon(icon, size: 20, color: KalinkaColors.textSecondary),
          ),
        ),
      ),
    );
  }
}

/// Turns the playing track down for this queue and skips it. Inert while its
/// last tap is answered, so one tap never skips twice.
class _DislikeButton extends ConsumerStatefulWidget {
  const _DislikeButton();

  @override
  ConsumerState<_DislikeButton> createState() => _DislikeButtonState();
}

class _DislikeButtonState extends ConsumerState<_DislikeButton> {
  bool _sending = false;

  Future<void> _dislike() async {
    final toast = ref.read(toastProvider.notifier);
    setState(() => _sending = true);
    try {
      if (await ref.read(kalinkaProxyProvider).dislikeCurrent()) {
        toast.show(
          'Skipped — this queue will avoid tracks like it',
          inPanel: true,
        );
      }
    } catch (e) {
      toast.show(
        e is ServerRefusalException ? '$e' : 'Could not skip this track',
        isError: true,
        inPanel: true,
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => _TitleAction(
    label: 'Not like this',
    icon: Icons.thumb_down_outlined,
    onTap: _sending ? null : _dislike,
  );
}

/// The playing track's heart: [FavoriteToggle] as a title action, its
/// failures told over the player's pane.
class _FavoriteButton extends StatelessWidget {
  final String trackId;

  const _FavoriteButton(this.trackId);

  @override
  Widget build(BuildContext context) => FavoriteToggle(
    id: trackId,
    inPanel: true,
    builder: (context, mark) =>
        _TitleAction(label: mark.label, icon: mark.icon, onTap: mark.toggle),
  );
}

/// Transport controls row (shuffle, prev, play/pause, next, repeat).
/// Extracted so only this widget rebuilds on playerState / playbackMode changes,
/// leaving the rest of NowPlayingContent (album art, metadata) untouched.
class _TransportControls extends ConsumerWidget {
  final bool compact;
  final bool spread;
  const _TransportControls({this.compact = false, this.spread = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transport = ref.watch(transportStateProvider);
    final playerState = transport.playerState;
    final exclusive = transport.exclusive;

    // No track loaded → the transport buttons (prev / play-pause / next) go
    // inactive. Shuffle and repeat are switches that apply to whatever the
    // queue plays next, so they stay live, but only while the queue plays —
    // a plugin's playback takes neither.
    return RepaintBoundary(
      child: Row(
        mainAxisAlignment: spread
            ? MainAxisAlignment.spaceBetween
            : MainAxisAlignment.spaceEvenly,
        children: [
          if (!exclusive) ShuffleButton(hitDiameter: spread ? 48 : 44),
          const SkipButton(next: false),
          Opacity(
            opacity: transport.hasTrack ? 1.0 : 0.4,
            child: PlaybackErrorAnchor(
              child: TransportButton(
                hitDiameter: compact ? 60 : 68,
                background: Colors.white,
                // Ripple has to read against the white face of the play/pause
                // disc, so use a dark tint instead of the default white-on-dark.
                splashColor: KalinkaColors.background.withValues(alpha: 0.18),
                highlightColor: KalinkaColors.background.withValues(
                  alpha: 0.08,
                ),
                onTap: transport.playPauseDisabled
                    ? null
                    : () => sendPlayPauseCommand(
                        ref,
                        playerState,
                        exclusive: exclusive,
                      ),
                child: PlayPauseGlyph(
                  playerState: playerState,
                  iconSize: compact ? 32 : 38,
                  spinnerSize: 30,
                  spinnerStrokeWidth: 3,
                ),
              ),
            ),
          ),
          const SkipButton(next: true),
          if (!exclusive) RepeatButton(hitDiameter: spread ? 48 : 44),
        ],
      ),
    );
  }
}

/// The cover keeps its natural square frame; spare height belongs below the
/// playback controls, where it can hold a queue preview.
class _AlbumArtSection extends StatelessWidget {
  final double size;
  final String? trackId;
  final String? resolvedImageUrl;
  final double? aspectRatio;

  const _AlbumArtSection({
    required this.size,
    required this.trackId,
    required this.resolvedImageUrl,
    required this.aspectRatio,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('now-playing-artwork'),
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(22),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.5),
          blurRadius: 40,
          offset: const Offset(0, 20),
        ),
      ],
    ),
    clipBehavior: Clip.antiAlias,
    child: resolvedImageUrl != null
        ? Image.network(
            resolvedImageUrl!,
            // A resize keeps the cover until it is decoded anew; the next
            // track's never waits under this one's.
            key: ValueKey(resolvedImageUrl),
            gaplessPlayback: true,
            width: size,
            height: size,
            fit: BoxFit.cover,
            cacheWidth: coverDecodeWidth(
              context,
              size,
              aspectRatio: aspectRatio,
              step: 128,
            ),
            errorBuilder: (_, _, _) =>
                ProceduralAlbumArt(trackId: trackId ?? '', size: size),
          )
        : ProceduralAlbumArt(trackId: trackId ?? '', size: size),
  );
}
