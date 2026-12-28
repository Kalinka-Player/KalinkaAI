import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show PictureLayer, RenderParagraph, RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/display_date_format.dart';
import 'package:kalinka/data_model/ext_device_events.dart';
import 'package:kalinka/data_model/kalinka_ws_api.dart';
import 'package:kalinka/data_model/playqueue_events.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/bit_perfect_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/display_power_provider.dart';
import 'package:kalinka/providers/display_settings_provider.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/kalinka_ws_api_provider.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/level_feed_provider.dart';
import 'package:kalinka/providers/playback_time_provider.dart';
import 'package:kalinka/providers/renderer_host_provider.dart';
import 'package:kalinka/providers/renderer_provider.dart';
import 'package:kalinka/providers/source_modules_provider.dart';
import 'package:kalinka/providers/toast_provider.dart';
import 'package:kalinka/providers/url_resolver.dart';
import 'package:kalinka/renderer/renderer_identity.dart';
import 'package:kalinka/screens/kiosk_screen.dart';
import 'package:kalinka/utils/display_power.dart';
import 'package:kalinka/widgets/gradient_progress_line.dart';
import 'package:kalinka/widgets/kiosk/kiosk_backdrop.dart';
import 'package:kalinka/widgets/kiosk/kiosk_cover_flow.dart';
import 'package:kalinka/widgets/kiosk/kiosk_header.dart';
import 'package:kalinka/widgets/kiosk/kiosk_display_layout.dart';
import 'package:kalinka/utils/flutter_pi_keyboard.dart';
import 'package:kalinka/widgets/kiosk/kiosk_output_panel.dart';
import 'package:kalinka/widgets/kiosk/kiosk_progress_bar.dart';
import 'package:kalinka/widgets/kiosk/kiosk_splash.dart';
import 'package:kalinka/widgets/kiosk/kiosk_track_text.dart';
import 'package:kalinka/widgets/kiosk/kiosk_transport.dart';
import 'package:kalinka/widgets/kiosk/kiosk_volume_control.dart';
import 'package:kalinka/widgets/kiosk/local_kiosk_host.dart';
import 'package:kalinka/widgets/keyboard/app_keyboard_navigation.dart';
import 'package:kalinka/widgets/meters/level_meters.dart';
import 'package:kalinka/widgets/now_playing_content.dart';
import 'package:kalinka/widgets/procedural_album_art.dart';
import 'package:kalinka/widgets/transport_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/favorites_server.dart' show captureForReview;
import 'support/focus.dart';
import 'support/settings_fonts.dart';

class _Queue extends PlayQueueStateStore {
  _Queue(this._initial);
  final PlayQueueState _initial;

  @override
  PlayQueueState build() => _initial;

  void set(PlayQueueState next) => state = next;
}

class _Device extends ExtDeviceStateStore {
  _Device(this._volume);
  final DeviceVolume _volume;

  @override
  ExtDeviceState build() =>
      ExtDeviceState(powerOn: true, volume: _volume, seq: 0);

  /// The volume moved, from somewhere other than the display.
  void setLevel(int level) => state = ExtDeviceState(
    powerOn: true,
    volume: DeviceVolume(
      currentVolume: level,
      maxVolume: _volume.maxVolume,
      volumeGain: _volume.volumeGain,
      supported: _volume.supported,
    ),
    seq: state.seq + 1,
  );
}

final _adjustable = DeviceVolume(
  currentVolume: 40,
  maxVolume: 100,
  volumeGain: 0,
  supported: true,
);

class _Time extends PlaybackTimeMsNotifier {
  @override
  int build() => 60000;

  void setPosition(int ms) => state = ms;
}

class _Connection extends ConnectionStateNotifier {
  _Connection(this._status);
  final ConnectionStatus _status;

  @override
  ConnectionStatus build() => _status;

  void set(ConnectionStatus next) => state = next;
}

class _Renderers extends RendererListNotifier {
  _Renderers(this._hostname, {this.alone = false});
  final String _hostname;

  /// The one output there is.
  final bool alone;
  final List<String> selected = [];

  void addOutputs(List<RendererInfo> outputs) {
    state = state.copyWith(renderers: [...state.renderers, ...outputs]);
  }

  @override
  RendererListState build() => RendererListState(
    loaded: true,
    renderers: [
      RendererInfo(
        rendererId: 'r1',
        friendlyName: 'Living Room',
        status: 'connected',
        active: true,
        hostname: _hostname,
      ),
      if (!alone) ...[
        const RendererInfo(
          rendererId: 'r2',
          friendlyName: 'Den',
          status: 'connected',
        ),
        const RendererInfo(
          rendererId: 'r3',
          friendlyName: 'Kitchen',
          status: 'disconnected',
        ),
      ],
    ],
  );

  // The panel re-reads the list on opening; the fake's list is all there is.
  // Like the real one, it says so at once.
  @override
  Future<void> refresh() async {
    state = state.copyWith(loading: true);
    await Future<void>.value();
    state = state.copyWith(loading: false);
  }

  @override
  Future<void> select(String rendererId, {String? rendererName}) async {
    selected.add(rendererId);
    state = state.copyWith(
      renderers: [
        for (final r in state.renderers)
          r.copyWith(active: r.rendererId == rendererId),
      ],
    );
  }
}

/// Stands in for the REST client, which the output picker reaches for.
class _Proxy implements KalinkaPlayerProxy {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Library extends _Proxy {
  static const root = 'kalinka:localfiles:catalog:my-root';
  static const suggestions = 'kalinka:localfiles:catalog:for-you';
  final requests = <String>[];
  final commands = <Object>[];
  bool offered = true;
  bool shortPages = false;
  bool artwork = false;
  bool fail = false;
  Completer<void>? hold;

  @override
  Future<BrowseItemsList> browse(
    String id, {
    int offset = 0,
    int limit = 10,
    String? filter,
  }) async {
    requests.add(id);
    if (fail && id == suggestions) throw StateError('Searcher unavailable');
    final items = switch (id) {
      '' => [const BrowseItem(id: root, canBrowse: true, canAdd: false)],
      root => [
        for (final shelf in [
          'kalinka:localfiles:catalog:related',
          if (offered) suggestions,
        ])
          BrowseItem(
            id: shelf,
            canBrowse: true,
            canAdd: false,
            catalog: Catalog(
              id: shelf,
              title: 'Localised title',
              role: CatalogRole.discovery,
              previewConfig: Preview(
                type: PreviewType.imageText,
                contentType: PreviewContentType.album,
                // Another discovery shelf can share the suggestion icon.
                icon: shelf == suggestions ? null : 'ai_suggestions',
              ),
            ),
          ),
      ],
      suggestions => [
        BrowseItem(
          id: 'unplayable',
          canAdd: false,
          canBrowse: true,
          album: Album(id: 'locked', title: 'Unavailable album'),
        ),
        for (var i = 1; i <= 9; i++)
          BrowseItem(
            id: 'kalinka:localfiles:album:$i',
            canBrowse: true,
            canAdd: true,
            album: Album(
              id: '$i',
              title: 'Album $i',
              image: artwork
                  ? AlbumImage(small: 'https://art.example/$i.jpg')
                  : null,
              artist: Artist(id: 'a$i', name: 'Performer $i'),
            ),
          ),
      ],
      _ => throw StateError('Unexpected request for $id'),
    };
    final size = shortPages && id == root ? 1 : limit;
    return BrowseItemsList(
      offset,
      limit,
      items.length,
      items.skip(offset).take(size).toList(),
    );
  }

  @override
  Future<StatusMessage> replace(List<String> items) async {
    commands.add(items);
    await hold?.future;
    return StatusMessage(count: 7);
  }

  @override
  Future<StatusMessage> play([int? index]) async {
    commands.add('play $index');
    return StatusMessage();
  }
}

class _Api extends KalinkaWsApi {
  _Api(super.ref);
  final List<QueueCommand> sent = [];
  final List<DeviceCommand> deviceSent = [];
  bool queueDisconnected = false;

  @override
  Future<void> sendQueueCommand(QueueCommand command) async {
    if (queueDisconnected) throw StateError('Queue socket closed');
    sent.add(command);
  }

  @override
  Future<void> sendDeviceCommand(DeviceCommand command) async {
    deviceSent.add(command);
  }
}

Track _track(int n) => Track(
  id: 'kalinka:qobuz:track:$n',
  title: 'Song $n',
  duration: 240,
  performer: Artist(id: 'p', name: 'Artist $n'),
);

PlayQueueState _queue(
  PlayerStateType state, {
  int index = 0,
  int seq = 1,
  PlaybackMode? mode,
  String? message,
}) {
  final tracks = [_track(1), _track(2), _track(3)];
  return PlayQueueState(
    playbackUpdate: PlaybackUpdate.live,
    playbackState: PlaybackState(
      state: state,
      currentTrack: tracks[index],
      message: message,
      index: index,
      mimeType: 'audio/flac',
      audioInfo: AudioInfo(
        sampleRate: 96000,
        bitsPerSample: 24,
        channels: 2,
        durationMs: 0,
      ),
    ),
    trackList: tracks,
    playbackMode: mode ?? PlaybackMode.empty,
    seq: seq,
    playbackControl: const PlaybackControl.queue(),
  );
}

final _emptyQueue = PlayQueueState(
  playbackState: PlaybackState(state: PlayerStateType.stopped),
  trackList: const [],
  playbackMode: PlaybackMode.empty,
  seq: 1,
  playbackControl: const PlaybackControl.queue(),
);

typedef _Harness = ({ProviderContainer container, _Api api, _Queue queue});

class _DisplayPower implements DisplayPower {
  final calls = <bool>[];
  @override
  Future<bool> get available async => true;
  @override
  Future<bool> setBlanked(bool blanked) async {
    calls.add(blanked);
    return true;
  }
}

Future<_Harness> _pump(
  WidgetTester tester,
  PlayQueueState state, {
  Size size = const Size(1024, 600),
  double devicePixelRatio = 1,
  double? diagonalInches,
  bool launched = false,
  bool localDisplay = false,
  bool idleHost = false,
  bool reducedMotion = false,
  String rendererHost = '',
  bool aloneOutput = false,
  Widget home = const KioskScreen(),
  _Library? library,
  ConnectionStatus connection = ConnectionStatus.connected,
  bool bitPerfect = false,
  DeviceVolume? volume,
  Map<String, Object> preferences = const {},
  DisplayPower? displayPower,
  bool meterLevels = false,
  bool meterSpectrum = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = devicePixelRatio;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    ConnectionSettingsNotifier.sharedPrefName: 'Den server',
    ConnectionSettingsNotifier.sharedPrefHost: '10.0.0.2',
    ConnectionSettingsNotifier.sharedPrefPort: 8000,
    ...preferences,
  });
  final prefs = await SharedPreferences.getInstance();
  final queue = _Queue(state);
  final container = ProviderContainer(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      kioskLaunchProvider.overrideWithValue(launched),
      localDisplayKioskProvider.overrideWithValue(localDisplay),
      kioskDisplayDiagonalInchesProvider.overrideWithValue(diagonalInches),
      meterSupportProvider.overrideWith(
        (ref) async =>
            (levels: meterLevels, spectrum: meterLevels && meterSpectrum),
      ),
      levelFeedProvider.overrideWith((ref, spectrum) {
        final feed = LevelFeed(null);
        ref.onDispose(feed.close);
        return feed;
      }),
      if (displayPower != null)
        displayPowerProvider.overrideWithValue(displayPower),
      playQueueStateStoreProvider.overrideWith(() => queue),
      extDeviceStateStoreProvider.overrideWith(
        () => _Device(volume ?? DeviceVolume.empty),
      ),
      playbackTimeMsProvider.overrideWith(() => _Time()),
      connectionStateProvider.overrideWith(() => _Connection(connection)),
      rendererListProvider.overrideWith(
        () => _Renderers(rendererHost, alone: aloneOutput),
      ),
      rendererIdentityProvider.overrideWith(
        (ref) => Completer<RendererIdentity>().future,
      ),
      urlResolverProvider.overrideWithValue(UrlResolver('')),
      kalinkaWsApiProvider.overrideWith((ref) => _Api(ref)),
      kalinkaProxyProvider.overrideWithValue(library ?? _Proxy()),
      bitPerfectProvider.overrideWithValue(bitPerfect),
      sourceModulesProvider.overrideWith(
        (ref) => [
          if (library != null)
            ModuleInfo(
              name: 'localfiles',
              title: 'My Library',
              enabled: true,
              state: ModuleState.ready,
              capabilities: [ModuleCapability.catalogs],
            ),
          ModuleInfo(
            name: 'qobuz',
            title: 'Qobuz',
            enabled: true,
            state: ModuleState.ready,
          ),
        ],
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    // Each independent harness owns its listeners until its subtree unmounts.
    UncontrolledProviderScope(
      key: ObjectKey(container),
      container: container,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: reducedMotion),
          child: idleHost ? LocalKioskHost(child: child!) : child!,
        ),
        home: home,
      ),
    ),
  );
  await tester.pump();
  return (
    container: container,
    api: container.read(kalinkaWsApiProvider) as _Api,
    queue: queue,
  );
}

Finder backdropGradient() => find.descendant(
  of: find.byType(KioskBackdrop),
  matching: find.byType(DecoratedBox),
);

Finder openPanel() => find.byType(KioskOutputPanel);

/// Only the slider inside the output picker.
Finder panelSlider() =>
    find.descendant(of: openPanel(), matching: find.byType(KioskVolumeSlider));

Finder logo() => find.descendant(
  of: find.byType(KioskLogo),
  matching: find.byType(SvgPicture),
);

void main() {
  testWidgets('kiosk displays the codec and follows codec-only updates', (
    tester,
  ) async {
    PlayQueueState playing(String codec) {
      final state = _queue(PlayerStateType.playing);
      state.playbackState
        ..mimeType = 'application/dash+xml'
        ..audioCodec = codec;
      return state;
    }

    final harness = await _pump(tester, playing('flac'));
    expect(find.text('Qobuz · FLAC 24-bit • 96 kHz'), findsOneWidget);
    expect(find.textContaining('DASH+XML'), findsNothing);
    harness.queue.set(playing('aac'));
    await tester.pump();
    expect(find.text('Qobuz · AAC 96 kHz'), findsOneWidget);
  });

  group('launch flag', () {
    final page = Uri.parse('http://streamer.local:8080/');

    test('off unless asked for', () {
      expect(parseKioskLaunch('', null, page), isFalse);
    });

    test('any value but an off word turns it on', () {
      expect(parseKioskLaunch('true', null, page), isTrue);
      expect(parseKioskLaunch('locked', null, page), isTrue);
      expect(parseKioskLaunch('false', null, page), isFalse);
      expect(parseKioskLaunch('', 'true', page), isTrue);
    });

    test('a browser asks through the page URL', () {
      expect(parseKioskLaunch('', null, page.replace(query: 'kiosk')), isTrue);
      expect(
        parseKioskLaunch('', null, page.replace(query: 'kiosk=off')),
        isFalse,
      );
    });

    test('the build flag outranks the URL', () {
      expect(
        parseKioskLaunch('false', null, page.replace(query: 'kiosk')),
        isFalse,
      );
    });
  });

  group('the way out', () {
    Future<ProviderContainer> container({bool launched = false}) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          kioskLaunchProvider.overrideWithValue(launched),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('opened from the player, the exit button leaves', () async {
      final c = await container();
      final kiosk = c.read(kioskProvider.notifier);
      expect(c.read(kioskActiveProvider), isFalse);

      kiosk.enter();
      expect(c.read(kioskProvider).lock, KioskLock.none);
      kiosk.exit();
      expect(c.read(kioskActiveProvider), isFalse);
    });

    test('started by the launch flag, nothing leaves', () async {
      final c = await container(launched: true);
      final kiosk = c.read(kioskProvider.notifier);
      expect(c.read(kioskProvider).lock, KioskLock.launch);

      kiosk.exit();
      expect(c.read(kioskActiveProvider), isTrue);
    });
  });

  test('the date reads plainly, without the year', () {
    expect(
      DisplayDateFormat.dayMonth.format(DateTime(2026, 9, 29), compact: false),
      'Tuesday, 29 September',
    );
  });

  group('server display idle mode', () {
    const mainInterface = Scaffold(body: Center(child: Text('Main interface')));

    testWidgets(
      'Home and Now Playing share the calibrated viewport across idle return',
      (tester) async {
        const screen = Size(3840, 2160);
        await _pump(
          tester,
          _queue(PlayerStateType.paused),
          size: screen,
          diagonalInches: 65,
          launched: true,
          localDisplay: true,
          idleHost: true,
          home: mainInterface,
        );
        await tester.pumpAndSettle();
        final home = find.byIcon(Icons.home_outlined);
        expect(
          MediaQuery.sizeOf(tester.element(home)),
          const Size(1368, 769.5),
        );
        await tester.tap(home);
        await tester.pumpAndSettle();
        final main = tester.element(find.text('Main interface'));
        expect(MediaQuery.sizeOf(main), const Size(1368, 769.5));
        await tester.pump(const Duration(seconds: 30));
        expect(
          MediaQuery.sizeOf(tester.element(home)),
          const Size(1368, 769.5),
        );
      },
    );

    testWidgets('Home adapts to panel size, resolution, density and rotation', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      const sample = SizedBox(key: ValueKey('Home sample'));
      for (final (pixels, inches, dpr, expectedWidth) in [
        (const Size(1024, 600), 7.0, 1.0, 1024.0),
        (const Size(1024, 600), 7.0, 1.75, 1024 / 1.75),
        (const Size(2560, 1440), 27.0, 1.0, 1878.1),
        (const Size(2560, 1440), 55.0, 1.0, 1368.0),
        (const Size(3840, 2160), 54.65, 1.0, 1374.5),
        (const Size(3840, 2160), 55.0, 0.835, 1368.0),
        (const Size(3840, 2160), 60.0, 1.0, 1368.0),
        (const Size(3840, 2160), 65.0, 1.0, 1368.0),
        (const Size(2160, 3840), 55.0, 1.0, 769.5),
        (const Size(3840, 2160), 55.0, 3.0, 1280.0),
      ]) {
        tester.view.physicalSize = pixels;
        tester.view.devicePixelRatio = dpr;
        await tester.pumpWidget(
          MaterialApp(
            builder: (_, _) =>
                KioskDisplayLayout(diagonalInches: inches, child: sample),
          ),
        );
        final element = tester.element(find.byWidget(sample));
        final media = MediaQuery.of(element);
        expect(media.size.width, closeTo(expectedWidth, 1));
        expect(tester.getSize(find.byWidget(sample)), media.size);
        expect(
          media.devicePixelRatio * media.size.width,
          closeTo(pixels.width, 0.01),
        );
      }
    });

    Future<_Harness> pumpLocal(
      WidgetTester tester, {
      Widget home = mainInterface,
      bool reducedMotion = false,
      bool localDisplay = true,
      bool openHome = true,
      Map<String, Object> preferences = const {},
      DisplayPower? displayPower,
    }) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.paused),
        launched: true,
        localDisplay: localDisplay,
        idleHost: true,
        reducedMotion: reducedMotion,
        home: home,
        preferences: preferences,
        displayPower: displayPower,
      );
      if (localDisplay && openHome) {
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.home_outlined));
        await tester.pump();
      }
      return h;
    }

    testWidgets(
      'flutter-pi forwards rounded transport, seek and volume symbols',
      (tester) async {
        final h = await _pump(
          tester,
          _queue(PlayerStateType.playing),
          volume: _adjustable,
          localDisplay: true,
          launched: true,
          idleHost: true,
        );
        final messenger = tester.binding.defaultBinaryMessenger;
        final channel = BasicMessageChannel<dynamic>(
          SystemChannels.keyEvent.name,
          SystemChannels.keyEvent.codec,
          binaryMessenger: FlutterPiKeyboardMessenger(messenger),
        );
        final dispatch =
            // ignore: deprecated_member_use
            ServicesBinding.instance.keyEventManager.handleRawKeyMessage;
        channel.setMessageHandler(dispatch);
        addTearDown(() => SystemChannels.keyEvent.setMessageHandler(dispatch));
        for (final scan in [209, 171, 176, 216, 123, 122]) {
          for (final type in ['keydown', 'keyup']) {
            await messenger.handlePlatformMessage(
              channel.name,
              channel.codec.encodeMessage(<String, dynamic>{
                'keymap': 'linux',
                'toolkit': 'gtk',
                'type': type,
                'keyCode': 2.69025e8,
                'scanCode': scan,
                'unicodeScalarValues': 0,
                'modifiers': 0,
              }),
              (_) {},
            );
          }
        }
        expect(h.api.sent, [
          const QueueCommand.pause(paused: true),
          const QueueCommand.next(),
          const QueueCommand.seek(positionMs: 55000),
          const QueueCommand.seek(positionMs: 60000),
        ]);
        expect(h.api.deviceSent, [
          const DeviceCommand.setVolume(volume: 41),
          const DeviceCommand.setVolume(volume: 40),
        ]);
        await tester.pump(const Duration(seconds: 1));
      },
    );

    testWidgets(
      'dedicated seek accelerates a hold and resets on release, reversal and track change',
      (tester) async {
        final h = await _pump(
          tester,
          _queue(PlayerStateType.paused),
          launched: true,
          localDisplay: true,
          idleHost: true,
        );
        const forward = LogicalKeyboardKey.mediaFastForward,
            rewind = LogicalKeyboardKey.mediaRewind;
        List<int> positions() => h.api.sent
            .whereType<SeekCommand>()
            .map((c) => c.positionMs)
            .toList();
        await tester.sendKeyDownEvent(forward);
        await tester.sendKeyRepeatEvent(forward);
        expect(positions(), [65000]);
        for (var i = 0; i < 7; i++) {
          await tester.pump(const Duration(milliseconds: 400));
        }
        expect(positions(), [
          65000,
          70000,
          75000,
          85000,
          95000,
          105000,
          135000,
          165000,
        ]);
        await tester.sendKeyDownEvent(rewind);
        expect(positions().last, 160000);
        await tester.sendKeyUpEvent(forward);
        await tester.pump(const Duration(milliseconds: 400));
        expect(positions().last, 155000);
        await tester.sendKeyUpEvent(rewind);
        await tester.pump(const Duration(seconds: 1));
        expect(positions(), hasLength(10));
        await tester.sendKeyDownEvent(rewind);
        expect(positions().last, 150000);
        h.queue.set(_queue(PlayerStateType.paused, index: 1, seq: 2));
        await tester.pump(const Duration(seconds: 1));
        await tester.sendKeyUpEvent(rewind);
        expect(positions(), hasLength(11));
        await tester.sendKeyEvent(forward);
        expect(positions().last, 65000);
      },
    );

    testWidgets('seek stops at track bounds and ignores an unseekable stream', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.paused),
        launched: true,
        localDisplay: true,
        idleHost: true,
      );
      for (final (key, expected) in [
        (LogicalKeyboardKey.mediaRewind, 0),
        (LogicalKeyboardKey.mediaFastForward, 240000),
      ]) {
        await tester.sendKeyDownEvent(key);
        await tester.pump(const Duration(seconds: 9));
        expect(h.api.sent.last, QueueCommand.seek(positionMs: expected));
        final count = h.api.sent.length;
        await tester.pump(const Duration(seconds: 2));
        expect(h.api.sent, hasLength(count));
        await tester.sendKeyUpEvent(key);
      }
      final queue = _queue(PlayerStateType.playing);
      h.queue.set(
        PlayQueueState(
          playbackState: queue.playbackState,
          trackList: queue.trackList,
          seq: 2,
          playbackMode: queue.playbackMode,
          playbackControl: const PlaybackControl.exclusive(
            pluginId: 'airplay',
            title: 'AirPlay',
            seekable: false,
          ),
        ),
      );
      await tester.pump();
      h.api.sent.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.mediaRewind);
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.mediaRewind);
      expect(h.api.sent, isEmpty);
    });

    testWidgets(
      'directed volume keys accumulate against the active renderer and respect its range',
      (tester) async {
        final h = await _pump(
          tester,
          _queue(PlayerStateType.paused),
          volume: _adjustable,
          localDisplay: true,
          launched: true,
          idleHost: true,
        );
        await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeUp);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.audioVolumeUp);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeUp);
        await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
        expect(h.api.deviceSent, [
          const DeviceCommand.setVolume(volume: 41),
          const DeviceCommand.setVolume(volume: 42),
          const DeviceCommand.setVolume(volume: 41),
        ]);
        final device =
            h.container.read(extDeviceStateStoreProvider.notifier) as _Device;
        await tester.pump(const Duration(seconds: 2));
        device.setLevel(100);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
        expect(h.api.deviceSent, hasLength(3));
        await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
        expect(
          h.api.deviceSent.last,
          const DeviceCommand.setVolume(volume: 99),
        );
        expect(h.api.sent, isEmpty);
        await tester.pump(const Duration(seconds: 1));
      },
    );

    testWidgets('remote transport honors state, queue bounds and held keys', (
      tester,
    ) async {
      final h = await pumpLocal(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      expect(h.api.deviceSent, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackPrevious);
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPause);
      expect(h.api.sent, isEmpty);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.mediaTrackNext);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.mediaTrackNext);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.mediaTrackNext);
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
      expect(h.api.sent, [
        const QueueCommand.next(),
        const QueueCommand.pause(paused: false),
      ]);
    });

    testWidgets(
      'remote Play follows the standby preview and still retries failures',
      (tester) async {
        final h = await _pump(
          tester,
          _queue(PlayerStateType.stopped, index: 1),
          localDisplay: true,
          launched: true,
          idleHost: true,
          home: mainInterface,
        );
        await tester.pumpAndSettle();
        expect(find.text('Song 3'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
        expect(h.api.sent.single, const QueueCommand.play(index: 2));
        h.queue.set(_queue(PlayerStateType.stopped, index: 2, seq: 2));
        await tester.pumpAndSettle();
        expect(find.text('Song 1'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
        expect(h.api.sent.last, const QueueCommand.play(index: 0));

        h.queue.set(_queue(PlayerStateType.error, index: 2, seq: 3));
        await tester.pump();
        h.queue.set(_queue(PlayerStateType.stopped, index: 2, seq: 4));
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();
        expect(find.text('Resume'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
        expect(h.api.sent.last, const QueueCommand.play());

        h.queue.set(_queue(PlayerStateType.stopped, seq: 5));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('Home'));
        await tester.pumpAndSettle();
        expect(find.text('Main interface'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
        expect(h.api.sent, [
          const QueueCommand.play(index: 2),
          const QueueCommand.play(index: 0),
          const QueueCommand.play(),
          const QueueCommand.play(),
        ]);
      },
    );

    testWidgets(
      'local standby shows playback failures and meter choices above the display',
      (tester) async {
        final h = await _pump(
          tester,
          _queue(PlayerStateType.stopped),
          localDisplay: true,
          launched: true,
          idleHost: true,
          home: mainInterface,
          meterLevels: true,
        );
        await tester.pumpAndSettle();
        h.container.read(toastProvider.notifier).show('Browsing message');
        h.api.queueDisconnected = true;
        await tester.tap(find.text('Play queue'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Queue socket closed'), findsOneWidget);
        expect(find.text('Browsing message'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('kiosk-meters')));
        await tester.pumpAndSettle();
        expect(find.text('Now Playing will show Classic'), findsOneWidget);
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();
        expect(find.textContaining('Queue socket closed'), findsNothing);
      },
    );

    testWidgets('the next remote press works after a transport failure', (
      tester,
    ) async {
      final h = await pumpLocal(tester);
      h.api.queueDisconnected = true;
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
      await tester.pump();
      expect(h.api.sent, isEmpty);
      h.api.queueDisconnected = false;
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
      expect(h.api.sent, [const QueueCommand.next()]);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'combined remote button pauses even with kiosk controls hidden',
      (tester) async {
        final h = await _pump(
          tester,
          _queue(PlayerStateType.playing),
          localDisplay: true,
          launched: true,
          idleHost: true,
        );
        await tester.pump(const Duration(seconds: 35));
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
        expect(h.api.sent, isEmpty);
        await tester.sendKeyEvent(
          LogicalKeyboardKey.mediaPlay,
          physicalKey: PhysicalKeyboardKey.mediaPlayPause,
        );
        expect(h.api.sent, [const QueueCommand.pause(paused: true)]);
      },
    );

    testWidgets(
      'remote Home restores browsing and Back works on the first press',
      (tester) async {
        final home = AppKeyboardNavigation(
          controller: AppKeyboardNavigationController(localKiosk: true),
          child: Scaffold(
            body: Row(
              children: [
                for (final area in [
                  AppKeyboardArea.navigation,
                  AppKeyboardArea.content,
                ])
                  AppKeyboardRegion(
                    area: area,
                    child: TextButton(onPressed: () {}, child: Text(area.name)),
                  ),
              ],
            ),
          ),
        );
        final h = await pumpLocal(tester, home: home, openHome: false);
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        final content = find.widgetWithText(TextButton, 'content');
        for (var visit = 0; visit < 2; visit++) {
          await tester.pumpAndSettle();
          final homeButton = find.ancestor(
            of: find.byIcon(Icons.home_outlined),
            matching: find.byType(TransportButton),
          );
          traversableFocusNodesIn(homeButton).single.requestFocus();
          await tester.pump();
          await press(LogicalKeyboardKey.enter);
          expect(find.byType(KioskScreen), findsNothing);
          if (visit == 1) expect(focusIsOn(content), isTrue);
          await press(LogicalKeyboardKey.escape);
          expect(
            focusIsOn(find.widgetWithText(TextButton, 'navigation')),
            isTrue,
          );
          await press(LogicalKeyboardKey.arrowRight);
          expect(focusIsOn(content), isTrue);
          if (visit == 0) h.container.read(kioskProvider.notifier).enter();
        }
      },
    );

    testWidgets('starts in kiosk; Home opens the interface until 30s idle', (
      tester,
    ) async {
      final h = await pumpLocal(tester, openHome: false);
      expect(find.text('Main interface'), findsNothing);
      expect(find.byType(KioskScreen), findsOneWidget);
      expect(h.container.read(kioskActiveProvider), isTrue);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(h.container.read(kioskActiveProvider), isTrue);

      for (var cycle = 0; cycle < 2; cycle++) {
        await tester.tap(find.byIcon(Icons.home_outlined));
        await tester.pump();
        expect(
          h.container.read(kioskProvider),
          const KioskState(active: false, lock: KioskLock.server),
        );
        expect(find.text('Main interface'), findsOneWidget);
        expect(find.byType(KioskScreen), findsNothing);
        await tester.pump(const Duration(seconds: 29));
        expect(h.container.read(kioskActiveProvider), isFalse);
        await tester.pump(const Duration(seconds: 1));
        expect(h.container.read(kioskActiveProvider), isTrue);
        expect(find.text('Main interface'), findsNothing);
        expect(find.byIcon(Icons.home_outlined), findsOneWidget);
        expect(find.byIcon(Icons.fullscreen_exit_rounded), findsNothing);
        expect(find.byType(KioskSplash), findsNothing);
      }
    });

    testWidgets('touch, mouse, scroll and handled keys restart the deadline', (
      tester,
    ) async {
      final h = await pumpLocal(
        tester,
        home: Focus(
          autofocus: true,
          onKeyEvent: (_, _) => KeyEventResult.handled,
          child: mainInterface,
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(10, 10));
      addTearDown(mouse.removePointer);
      final activities = <Future<void> Function()>[
        () => tester.tap(find.text('Main interface')),
        () => mouse.moveTo(const Offset(20, 20)),
        () => tester.sendEventToBinding(
          const PointerScrollEvent(
            position: Offset(20, 20),
            scrollDelta: Offset(0, 100),
          ),
        ),
        () => tester.sendKeyEvent(LogicalKeyboardKey.keyA),
      ];
      for (final activity in activities) {
        await tester.pump(const Duration(seconds: 28));
        await activity();
        await tester.pump(const Duration(seconds: 1));
        expect(h.container.read(kioskActiveProvider), isFalse);
      }
      await tester.pump(const Duration(seconds: 29));
      expect(h.container.read(kioskActiveProvider), isTrue);
    });

    testWidgets('holding a touch is not idle; releasing starts 30 seconds', (
      tester,
    ) async {
      final h = await pumpLocal(tester);
      final touch = await tester.startGesture(const Offset(20, 20));
      await tester.pump(const Duration(seconds: 60));
      expect(h.container.read(kioskActiveProvider), isFalse);
      await touch.up();
      await tester.pump(const Duration(seconds: 29));
      expect(h.container.read(kioskActiveProvider), isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(h.container.read(kioskActiveProvider), isTrue);
    });

    testWidgets('covers dialogs and preserves unfinished input on Home', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final h = await pumpLocal(
        tester,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text('Pending edit'),
                  content: TextField(controller: controller),
                ),
              ),
              child: const Text('Edit'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Keep this draft');
      await tester.pump(const Duration(seconds: 29));
      await tester.tap(find.text('Pending edit'));
      await tester.pump(const Duration(seconds: 1));
      expect(h.container.read(kioskActiveProvider), isFalse);
      await tester.pump(const Duration(seconds: 29));
      await tester.pumpAndSettle();
      expect(find.text('Pending edit'), findsNothing);
      expect(find.byIcon(Icons.home_outlined), findsOneWidget);

      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Pending edit'), findsOneWidget);
      expect(find.text('Keep this draft'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reduced motion switches immediately in both directions', (
      tester,
    ) async {
      await pumpLocal(tester, reducedMotion: true);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(find.text('Main interface'), findsNothing);
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump();
      expect(find.text('Main interface'), findsOneWidget);
      expect(find.byType(KioskScreen), findsNothing);
    });

    testWidgets('a remote launch flag never enables the local Home behavior', (
      tester,
    ) async {
      final h = await pumpLocal(tester, localDisplay: false);
      expect(h.container.read(kioskProvider).lock, KioskLock.launch);
      expect(find.byIcon(Icons.home_outlined), findsNothing);
      h.container.read(kioskProvider.notifier).exit();
      expect(h.container.read(kioskActiveProvider), isTrue);
    });

    testWidgets('disposal cancels the idle deadline', (tester) async {
      final h = await pumpLocal(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 31));
      expect(h.container.read(kioskActiveProvider), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('track changes neither enter kiosk nor postpone idle return', (
      tester,
    ) async {
      final h = await pumpLocal(tester);
      await tester.pump(const Duration(seconds: 5));
      h.queue.set(_queue(PlayerStateType.playing, index: 1, seq: 2));
      await tester.pump();
      expect(h.container.read(kioskActiveProvider), isFalse);
      expect(find.text('Main interface'), findsOneWidget);
      expect(find.byType(KioskScreen), findsNothing);
      await tester.pump(const Duration(seconds: 24));
      h.queue.set(_queue(PlayerStateType.playing, index: 2, seq: 3));
      await tester.pump();
      expect(h.container.read(kioskActiveProvider), isFalse);
      expect(find.text('Main interface'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(h.container.read(kioskActiveProvider), isTrue);
      expect(find.byType(KioskScreen), findsOneWidget);
    });

    testWidgets('waits for a configured server before starting the deadline', (
      tester,
    ) async {
      final h = await pumpLocal(tester);
      final connection = h.container.read(connectionSettingsProvider.notifier);
      await connection.clearDevice();
      await tester.pump(const Duration(seconds: 60));
      expect(h.container.read(kioskActiveProvider), isFalse);
      await connection.setDevice('Den server', '10.0.0.2', 8000);
      await tester.pump(const Duration(seconds: 29));
      expect(h.container.read(kioskActiveProvider), isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(h.container.read(kioskActiveProvider), isTrue);
    });

    testWidgets('uses the saved kiosk timeout', (tester) async {
      final h = await pumpLocal(
        tester,
        preferences: {DisplaySettingsNotifier.kioskKey: 12},
      );
      await tester.pump(const Duration(seconds: 11));
      expect(h.container.read(kioskActiveProvider), isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(h.container.read(kioskActiveProvider), isTrue);
    });

    testWidgets('blanks at five minutes total and consumes the waking touch', (
      tester,
    ) async {
      final power = _DisplayPower();
      final h = await pumpLocal(tester, displayPower: power);
      await tester.pump(const Duration(seconds: 30));
      expect(h.container.read(kioskActiveProvider), isTrue);
      final homePoint = tester.getCenter(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(seconds: 269));
      expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('display-blanked')), findsOneWidget);
      expect(power.calls, [true]);

      final wakeTouch = await tester.startGesture(homePoint);
      await tester.pump();
      expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
      await wakeTouch.up();
      await tester.pump();
      expect(power.calls, [true, false]);
      expect(h.container.read(kioskActiveProvider), isTrue);
      // No second dim layer or wake gesture remains over the Home button.
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump();
      expect(h.container.read(kioskActiveProvider), isFalse);
    });

    testWidgets('playing and buffering prevent blanking; playback wakes it', (
      tester,
    ) async {
      final power = _DisplayPower();
      final h = await pumpLocal(tester, displayPower: power);
      for (final state in [
        PlayerStateType.playing,
        PlayerStateType.buffering,
        PlayerStateType.error,
      ]) {
        h.queue.set(_queue(state));
        await tester.pump();
        await tester.pump(const Duration(minutes: 6));
        expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
      }
      h.queue.set(_queue(PlayerStateType.paused));
      await tester.pump();
      await tester.pump(const Duration(seconds: 299));
      expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('display-blanked')), findsOneWidget);
      h.queue.set(_queue(PlayerStateType.playing, index: 1));
      await tester.pump();
      expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
      expect(h.container.read(kioskActiveProvider), isTrue);
      expect(power.calls, [true, false]);
    });

    testWidgets('losing the server mid-track blanks until the server plays', (
      tester,
    ) async {
      final h = await pumpLocal(tester);
      h.queue.set(_queue(PlayerStateType.playing, seq: 2));
      await tester.pump();
      await tester.pump(const Duration(minutes: 6));
      expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
      final connection =
          h.container.read(connectionStateProvider.notifier) as _Connection;
      connection.set(ConnectionStatus.reconnecting);
      await tester.pump();
      await tester.pump(const Duration(seconds: 299));
      expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('display-blanked')), findsOneWidget);
      connection.set(ConnectionStatus.connected);
      await tester.pump();
      h.queue.set(_queue(PlayerStateType.stopped, seq: 3));
      await tester.pump();
      expect(find.byKey(const ValueKey('display-blanked')), findsOneWidget);
      h.queue.set(_queue(PlayerStateType.playing, seq: 4));
      await tester.pump();
      expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
    });

    testWidgets('a stop after a pause gets a fresh blanking interval', (
      tester,
    ) async {
      final h = await pumpLocal(tester);
      await tester.pump(const Duration(seconds: 200));
      h.queue.set(_queue(PlayerStateType.stopped, seq: 2));
      await tester.pump();
      await tester.pump(const Duration(seconds: 299));
      expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('display-blanked')), findsOneWidget);
    });

    testWidgets(
      'zero disables blanking and changing it to zero wakes the screen',
      (tester) async {
        final h = await pumpLocal(
          tester,
          preferences: {DisplaySettingsNotifier.blankKey: 0},
        );
        await tester.pump(const Duration(minutes: 6));
        expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
        final prefs = h.container.read(displaySettingsProvider.notifier);
        await prefs.setBlankSeconds(2);
        await tester.pump(const Duration(seconds: 2));
        expect(find.byKey(const ValueKey('display-blanked')), findsOneWidget);
        await prefs.setBlankSeconds(0);
        await tester.pump();
        expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
      },
    );

    testWidgets('the waking key cannot activate a control', (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      var keys = 0;
      final h = await pumpLocal(
        tester,
        home: Focus(
          focusNode: focus,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent) keys++;
            return KeyEventResult.handled;
          },
          child: mainInterface,
        ),
      );
      await h.container
          .read(displaySettingsProvider.notifier)
          .setBlankSeconds(2);
      focus.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const ValueKey('display-blanked')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.byKey(const ValueKey('display-blanked')), findsNothing);
      expect(keys, 0);
      await tester.pump();
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(keys, 1);
    });

    testWidgets('remote navigation resumes in Now Playing after blanking', (
      tester,
    ) async {
      final h = await pumpLocal(tester, openHome: false);
      final pill = find.byType(KioskOutputPill);
      expect(await tabTo(tester, pill), isTrue);
      await h.container
          .read(displaySettingsProvider.notifier)
          .setBlankSeconds(5);
      await tester.pump(const Duration(seconds: 5));
      expect(find.byKey(const ValueKey('display-blanked')), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      expect(openPanel(), findsNothing);
      expect(focusIsOn(pill), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(focusIsOn(openPanel()), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final den = find.ancestor(
        of: find.text('Den'),
        matching: find.byType(InkWell),
      );
      expect(focusIsOn(den), isTrue);

      // The picker can time out while the display is black.
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 20));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final focused = FocusManager.instance.primaryFocus;
      expect(focusIsOn(find.byType(KioskScreen)), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(focusIsOn(find.byType(KioskScreen)), isTrue);
      expect(FocusManager.instance.primaryFocus, isNot(same(focused)));
    });

    testWidgets('wake focuses Now Playing if Home timed out while blank', (
      tester,
    ) async {
      final homeFocus = FocusNode();
      addTearDown(homeFocus.dispose);
      final h = await pumpLocal(
        tester,
        home: Focus(focusNode: homeFocus, child: mainInterface),
        preferences: {
          DisplaySettingsNotifier.blankKey: 5,
          DisplaySettingsNotifier.kioskKey: 15,
        },
      );
      homeFocus.requestFocus();
      await tester.pump();
      expect(homeFocus.hasPrimaryFocus, isTrue);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 10));
      expect(h.container.read(kioskActiveProvider), isTrue);
      expect(find.byKey(const ValueKey('display-blanked')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final focused = FocusManager.instance.primaryFocus;
      expect(focusIsOn(find.byType(KioskScreen)), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(focusIsOn(find.byType(KioskScreen)), isTrue);
      expect(FocusManager.instance.primaryFocus, isNot(same(focused)));
    });

    testWidgets('unmounting a blanked display restores hardware power', (
      tester,
    ) async {
      final power = _DisplayPower();
      await pumpLocal(
        tester,
        preferences: {DisplaySettingsNotifier.blankKey: 2},
        displayPower: power,
        openHome: false,
      );
      await tester.pump(const Duration(seconds: 2));
      expect(power.calls, [true]);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(power.calls, [true, false]);
    });

    for (final (size, textScale) in const [
      (Size(1024, 600), 1.0),
      (Size(375, 812), 1.0),
      (Size(300, 300), 1.0),
      (Size(1024, 600), 1.5),
    ]) {
      testWidgets('Home stays reachable at $size with ${textScale}x text', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        try {
          tester.platformDispatcher.textScaleFactorTestValue = textScale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final h = await _pump(
            tester,
            _queue(PlayerStateType.playing),
            launched: true,
            localDisplay: true,
            size: size,
          );
          h.container.read(kioskProvider.notifier).enter();
          await tester.pumpAndSettle();
          final home = find.byIcon(Icons.home_outlined);
          final target = tester.getRect(
            find
                .ancestor(of: home, matching: find.byType(TransportButton))
                .first,
          );
          expect(target.width, greaterThanOrEqualTo(48));
          expect(target.right, lessThanOrEqualTo(size.width));
          expect(target.top, greaterThanOrEqualTo(0));
          expect(find.bySemanticsLabel('Home'), findsOneWidget);
          await tester.tap(home);
          expect(h.container.read(kioskActiveProvider), isFalse);
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      });
    }
  });

  test('under the header\'s clock, the date is short', () {
    expect(
      DisplayDateFormat.dayMonth.format(DateTime(2026, 10, 2), compact: true),
      'Fri 2 Oct 2026',
    );
  });

  test('a renderer left at its default name goes by its machine', () {
    const named = RendererInfo(
      rendererId: 'a',
      friendlyName: 'Living Room',
      status: 'connected',
    );
    const unnamed = RendererInfo(
      rendererId: 'b',
      friendlyName: 'Kalinka Renderer on raspberrypi',
      status: 'connected',
    );
    expect(
      kioskOutputLabel(named, isSelf: false, localDisplay: false).name,
      'Living Room',
    );
    expect(
      kioskOutputLabel(unnamed, isSelf: false, localDisplay: false).name,
      'raspberrypi',
    );
    expect(
      kioskOutputLabel(unnamed, isSelf: false, localDisplay: true).name,
      'Kalinka Renderer on raspberrypi',
    );
  });

  testWidgets('shows the track and where it plays', (tester) async {
    await _pump(tester, _queue(PlayerStateType.playing));

    expect(find.text('Song 1'), findsOneWidget);
    expect(find.text('Artist 1'), findsOneWidget);
    expect(find.textContaining('Living Room'), findsOneWidget);
    expect(find.text('NOW PLAYING'), findsNothing);
    // The player's stream line: source first, then the format.
    expect(find.text('Qobuz · FLAC 24-bit • 96 kHz'), findsOneWidget);
    expect(find.byType(KioskProgressBar), findsOneWidget);
    // Elapsed and the whole length, not what is left.
    expect(find.text('1:00'), findsOneWidget);
    expect(find.text('4:00'), findsOneWidget);
  });

  group('playback shell', () {
    for (final (physical, ratio) in [
      (const Size(800, 480), 1.0),
      (const Size(1024, 600), 1.0),
      (const Size(1280, 720), 1.0),
      (const Size(1920, 1080), 1.0),
      (const Size(3840, 2160), 1.0),
      (const Size(3840, 2160), 2.0),
      (const Size(390, 844), 1.0),
    ]) {
      testWidgets(
        'fixed controls and aligned credits at $physical, DPR $ratio',
        (tester) async {
          final h = await _pump(
            tester,
            _queue(PlayerStateType.playing, index: 1),
            size: physical,
            devicePixelRatio: ratio,
            volume: _adjustable,
            meterLevels: true,
            localDisplay: true,
          );
          await tester.pumpAndSettle();
          final home = find.byIcon(Icons.home_outlined);
          final selector = find.byKey(const ValueKey('kiosk-meters'));
          expect(
            tester.getRect(home).right,
            lessThan(tester.getRect(selector).left),
          );
          final controls = [
            find.byType(KioskLogo),
            find.byType(KioskOutputPill),
            find.byType(KioskProgressBar),
            home,
            selector,
            find.byType(KioskTransport),
            find.byType(KioskVolumeSlider),
          ];
          List<Rect> bounds() => controls.map(tester.getRect).toList();
          final artwork = bounds();
          final centre = physical.width / ratio / 2;
          expect(
            tester.getCenter(find.byType(KioskTransport)).dx,
            closeTo(centre, .01),
          );
          final progress = tester.getRect(find.byType(KioskProgressBar));
          expect(progress.height, greaterThanOrEqualTo(48));
          expect(find.byType(KioskCoverFlow), findsOneWidget);
          final background = backdropGradient();
          final colours = tester.widget<DecoratedBox>(background).decoration;
          Rect? credits;
          for (final style in [MeterStyle.spectrum, MeterStyle.classic]) {
            await h.container.read(kioskMetersProvider.notifier).set(style);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(bounds(), artwork);
            expect(find.byType(KioskCoverFlow), findsNothing);
            expect(find.byType(ProceduralAlbumArt), findsNothing);
            expect(
              tester.widget<DecoratedBox>(background).decoration,
              same(colours),
            );
            final meters = tester.widget<LevelMeters>(find.byType(LevelMeters));
            expect(meters.style, style);
            if (physical.width == 3840) expect(meters.maxFrameRate, 15);
            final text = tester.getRect(find.byType(KioskTrackText));
            credits ??= text;
            expect(text, credits);
            expect(text.bottom, lessThanOrEqualTo(progress.top + .01));
            expect(
              tester.getRect(find.byType(LevelMeters)).bottom,
              lessThanOrEqualTo(text.top + .01),
            );
          }
          for (final stopped in [
            _queue(PlayerStateType.stopped, seq: 2),
            _emptyQueue,
          ]) {
            h.queue.set(stopped);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(
              tester.widget<DecoratedBox>(background).decoration,
              same(colours),
            );
            expect(find.byType(KioskTrackText), findsNothing);
            expect(find.byType(KioskTransport), findsNothing);
            expect(find.byType(KioskProgressBar), findsNothing);
            expect(find.byType(LevelMeters), findsNothing);
            expect(
              find.text('Play queue'),
              stopped.trackList.isEmpty ? findsNothing : findsOneWidget,
            );
          }
          expect(h.api.deviceSent, isEmpty);
          expect(h.api.sent, isEmpty);
        },
      );
    }

    testWidgets(
      'pause keeps the selected face but releases its feed until playback resumes',
      (tester) async {
        tester.view.display.refreshRate = 30;
        addTearDown(tester.view.display.resetRefreshRate);
        final h = await _pump(
          tester,
          _queue(PlayerStateType.playing),
          meterLevels: true,
          preferences: {KioskMetersNotifier.preferenceKey: 'spectrum'},
        );
        await tester.pumpAndSettle();
        final face = tester.state(find.byType(LevelMeters));
        expect(
          tester.widget<LevelMeters>(find.byType(LevelMeters)).maxFrameRate,
          15,
        );
        bool listening() => h.container.read(levelFeedProvider(true).exists);
        expect(listening(), isTrue);
        h.queue.set(_queue(PlayerStateType.paused, seq: 2));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 20));
        expect(listening(), isFalse);
        expect(tester.state(find.byType(LevelMeters)), same(face));
        expect(find.byType(KioskTransport), findsOneWidget);
        h.queue.set(_queue(PlayerStateType.playing, seq: 3));
        await tester.pumpAndSettle();
        expect(listening(), isTrue);
        expect(tester.state(find.byType(LevelMeters)), same(face));
        h.queue.set(_emptyQueue);
        await tester.pumpAndSettle();
        expect(listening(), isFalse);
      },
    );

    testWidgets('live radio with sparse metadata and long names cannot seek', (
      tester,
    ) async {
      final title = 'An unusually long radio programme name ' * 6;
      final output = 'Living room speakers ' * 8;
      final live = Track(
        id: 'kalinka:radio:track:1',
        title: title,
        duration: 0,
      );
      final h = await _pump(
        tester,
        PlayQueueState(
          playbackState: PlaybackState(
            state: PlayerStateType.playing,
            currentTrack: live,
          ),
          trackList: const [],
          playbackMode: PlaybackMode.empty,
          seq: 1,
          playbackControl: const PlaybackControl.exclusive(
            pluginId: 'radio',
            title: 'Radio',
            seekable: false,
          ),
        ),
        size: const Size(800, 480),
        meterLevels: true,
      );
      final renderers =
          h.container.read(rendererListProvider.notifier) as _Renderers;
      renderers.addOutputs([
        RendererInfo(
          rendererId: 'long',
          friendlyName: output,
          status: 'connected',
        ),
      ]);
      await renderers.select('long');
      for (final style in [null, MeterStyle.classic, MeterStyle.spectrum]) {
        await h.container.read(kioskMetersProvider.notifier).set(style);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(title), findsOneWidget);
        expect(find.textContaining('Living room speakers'), findsOneWidget);
        final lines = tester
            .widget<KioskTrackText>(find.byType(KioskTrackText))
            .lines;
        expect(lines.artist, isNull);
        expect(lines.album, isNull);
        expect(lines.stream, isNull);
        final bar = find.byType(KioskProgressBar);
        expect(tester.widget<KioskProgressBar>(bar).durationMs, 0);
        await tester.tap(bar);
      }
      expect(h.api.sent, isEmpty);
      expect(h.api.deviceSent, isEmpty);
    });

    testWidgets(
      'a drag started on the previous track never seeks the next one',
      (tester) async {
        final h = await _pump(tester, _queue(PlayerStateType.playing));
        final drag = await tester.startGesture(
          tester.getCenter(find.byType(KioskProgressBar)),
        );
        await drag.moveBy(const Offset(80, 0));
        await tester.pump();
        h.queue.set(_queue(PlayerStateType.buffering, index: 1, seq: 2));
        await tester.pump();
        expect(find.byType(KioskTransport), findsOneWidget);
        expect(find.text('Resume'), findsNothing);
        h.queue.set(_queue(PlayerStateType.playing, index: 1, seq: 3));
        await tester.pump();
        await drag.moveBy(const Offset(40, 0));
        await drag.up();
        await tester.pumpAndSettle();
        expect(h.api.sent, isEmpty);
      },
    );
  });

  group('meters', () {
    MeterStyle? shown(WidgetTester tester) {
      final meters = find.byType(LevelMeters);
      return meters.evaluate().isEmpty
          ? null
          : tester.widget<LevelMeters>(meters).style;
    }

    testWidgets('a tap on the cover brings the meters, each tap on them the '
        'next style, and past the last the cover again', (tester) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.playing),
        meterLevels: true,
      );
      await tester.pump();
      expect(shown(tester), isNull);

      await tester.tap(find.byType(KioskCoverFlow));
      await tester.pumpAndSettle();
      expect(shown(tester), MeterStyle.classic);
      expect(find.byType(KioskCoverFlow), findsNothing);
      // The track and its controls stay at the meters' foot.
      expect(find.text('Song 1'), findsOneWidget);
      expect(find.byType(KioskProgressBar), findsOneWidget);

      for (final next in [...MeterStyle.values.skip(1), null]) {
        await tester.tap(find.byType(LevelMeters));
        await tester.pumpAndSettle();
        expect(shown(tester), next);
      }
      expect(find.byType(KioskCoverFlow), findsOneWidget);
      expect(
        h.container
            .read(sharedPrefsProvider)
            .getString(KioskMetersNotifier.preferenceKey),
        isNull,
      );
    });

    for (final size in const [Size(1024, 600), Size(480, 480)]) {
      testWidgets('exit during rapid spectrum and cover changes at $size', (
        tester,
      ) async {
        final h = await _pump(
          tester,
          _queue(PlayerStateType.playing),
          size: size,
          meterLevels: true,
          preferences: {KioskMetersNotifier.preferenceKey: 'spectrum'},
          home: Consumer(
            builder: (context, ref, _) => ref.watch(kioskActiveProvider)
                ? const KioskScreen()
                : const Text('Main interface'),
          ),
        );
        h.container.read(kioskProvider.notifier).enter();
        await tester.pumpAndSettle();
        await tester.drag(find.byType(LevelMeters), const Offset(60, 0));
        await tester.pump();
        expect(shown(tester), MeterStyle.spectrum);

        // Cycle rapidly to exercise disposal during view changes.
        await tester.tap(find.byType(LevelMeters));
        await tester.pump();
        for (var i = 0; i <= MeterStyle.values.length; i++) {
          await tester.pump(const Duration(milliseconds: 40));
          await tester.tap(find.byKey(const ValueKey('kiosk-meters')));
          await tester.pump();
        }
        expect(h.container.read(kioskMetersProvider), isNull);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byIcon(Icons.fullscreen_exit_rounded));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 11));
        expect(find.text('Main interface'), findsOneWidget);
        expect(find.byType(KioskScreen), findsNothing);
        expect(h.container.read(levelFeedProvider(true).exists), isFalse);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'switching to artwork immediately releases the spectrum on resize',
      (tester) async {
        await _pump(
          tester,
          _queue(PlayerStateType.playing),
          size: const Size(1920, 1080),
          meterLevels: true,
          preferences: {KioskMetersNotifier.preferenceKey: 'spectrum'},
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(LevelMeters));
        await tester.pump();
        tester.view.physicalSize = const Size(800, 480);
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        expect(find.byType(LevelMeters), findsNothing);
        await tester.pumpAndSettle();
        expect(find.byType(KioskCoverFlow), findsOneWidget);
        expect(find.byType(LevelMeters), findsNothing);
      },
    );

    testWidgets('back on the cover the meters let their level feed go', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.playing),
        meterLevels: true,
        preferences: {KioskMetersNotifier.preferenceKey: 'classic'},
      );
      await tester.pump();
      bool held(bool spectrum) =>
          h.container.read(levelFeedProvider(spectrum).exists);
      expect(held(false), isTrue);

      while (shown(tester) != null) {
        if (shown(tester)!.wantsSpectrum) expect(held(true), isTrue);
        await tester.tap(find.byType(LevelMeters));
        await tester.pumpAndSettle();
      }
      expect(held(false), isFalse);
      expect(held(true), isFalse);
    });

    testWidgets('the style chosen is kept for the next time', (tester) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.playing),
        meterLevels: true,
        preferences: {KioskMetersNotifier.preferenceKey: 'night'},
      );
      await tester.pump();
      expect(shown(tester), MeterStyle.night);
      await tester.tap(find.byType(LevelMeters));
      await tester.pumpAndSettle();
      expect(
        h.container
            .read(sharedPrefsProvider)
            .getString(KioskMetersNotifier.preferenceKey),
        'silver',
      );
    });

    testWidgets('a server without the spectrum steps past it, and shows the '
        'cover for a spectrum chosen before', (tester) async {
      await _pump(
        tester,
        _queue(PlayerStateType.playing),
        meterLevels: true,
        meterSpectrum: false,
        preferences: {KioskMetersNotifier.preferenceKey: 'spectrum'},
      );
      await tester.pumpAndSettle();
      expect(shown(tester), isNull);
      expect(find.byType(KioskCoverFlow), findsOneWidget);
      final seen = <MeterStyle?>[];
      for (var i = 0; i < MeterStyle.values.length; i++) {
        await tester.tap(
          find.byType(
            seen.isEmpty || seen.last == null ? KioskCoverFlow : LevelMeters,
          ),
        );
        await tester.pumpAndSettle();
        seen.add(shown(tester));
      }
      expect(seen, [
        for (final style in MeterStyle.values)
          if (!style.wantsSpectrum) style,
        null,
      ]);
    });

    testWidgets('a server without levels keeps the cover, and a tap on it '
        'does nothing', (tester) async {
      await _pump(
        tester,
        _queue(PlayerStateType.playing),
        preferences: {KioskMetersNotifier.preferenceKey: 'classic'},
      );
      await tester.pump();
      expect(shown(tester), isNull);
      await tester.tap(find.byType(KioskCoverFlow));
      await tester.pumpAndSettle();
      expect(shown(tester), isNull);
    });

    testWidgets('the meters share the kiosk gradient', (tester) async {
      await _pump(
        tester,
        _queue(PlayerStateType.playing),
        meterLevels: true,
        preferences: {KioskMetersNotifier.preferenceKey: 'classic'},
      );
      await tester.pumpAndSettle();
      expect(find.byType(LevelMeters), findsOneWidget);
      expect(find.byType(KioskBackdrop), findsOneWidget);
    });

    for (final (size, local, rate) in [
      (const Size(3840, 2160), true, 15),
      (const Size(2560, 1440), true, 15),
      (const Size(1920, 1080), true, 60),
      (const Size(3840, 2160), false, 60),
    ]) {
      testWidgets('on a ${size.width.toInt()}x${size.height.toInt()} '
          '${local ? 'local display' : 'client'} the needles step at most '
          '$rate times a second', (tester) async {
        await _pump(
          tester,
          _queue(PlayerStateType.playing),
          size: size,
          localDisplay: local,
          meterLevels: true,
          preferences: {KioskMetersNotifier.preferenceKey: 'classic'},
        );
        await tester.pump();
        expect(
          tester.widget<LevelMeters>(find.byType(LevelMeters)).maxFrameRate,
          rate,
        );
      });
    }

    for (final size in [
      const Size(1024, 600),
      const Size(390, 844),
      const Size(600, 600),
    ]) {
      testWidgets('a remote reaches the meters button in the footer and '
          'steps through the styles with OK at $size', (tester) async {
        await _pump(
          tester,
          _queue(PlayerStateType.playing),
          size: size,
          meterLevels: true,
        );
        await tester.pumpAndSettle();
        Future<void> key(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        final button = find.byKey(const ValueKey('kiosk-meters'));
        expect(button, findsOneWidget);
        final exit = find.byIcon(Icons.fullscreen_exit_rounded);
        expect(
          tester.getRect(exit).right,
          lessThan(tester.getRect(button).left),
        );
        expect(await tabTo(tester, button), isTrue);
        expect(focusIsOn(button), isTrue);
        for (final next in [...MeterStyle.values, null]) {
          await key(LogicalKeyboardKey.select);
          expect(shown(tester), next);
          // Still there for the next press.
          expect(focusIsOn(button), isTrue);
        }
      });
    }

    testWidgets('the meters button says what shows and what is next', (
      tester,
    ) async {
      await _pump(
        tester,
        _queue(PlayerStateType.playing),
        meterLevels: true,
        preferences: {
          KioskMetersNotifier.preferenceKey: MeterStyle.values.last.name,
        },
      );
      await tester.pumpAndSettle();
      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.byKey(const ValueKey('kiosk-meters'))),
        matchesSemantics(
          label: 'Meters: ${MeterStyle.values.last.label}',
          hint: 'Shows the cover',
          isButton: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
    });

    testWidgets('standby can choose meters when the server provides levels', (
      tester,
    ) async {
      await _pump(tester, _queue(PlayerStateType.playing));
      await tester.pumpAndSettle();
      final selector = find.byKey(const ValueKey('kiosk-meters'));
      expect(selector, findsNothing);
      final h = await _pump(
        tester,
        _queue(PlayerStateType.stopped),
        meterLevels: true,
      );
      await tester.pumpAndSettle();
      await tester.tap(selector);
      await tester.pumpAndSettle();
      expect(shown(tester), isNull);
      h.queue.set(_queue(PlayerStateType.playing, seq: 2));
      await tester.pumpAndSettle();
      expect(shown(tester), MeterStyle.classic);
    });

    testWidgets('standby shows its clock, not the meters', (tester) async {
      await _pump(
        tester,
        _queue(PlayerStateType.stopped),
        meterLevels: true,
        preferences: {KioskMetersNotifier.preferenceKey: 'classic'},
      );
      await tester.pump();
      expect(shown(tester), isNull);
    });

    testWidgets('on a small screen, a tap on the cover brings '
        'the meters', (tester) async {
      await _pump(
        tester,
        _queue(PlayerStateType.playing),
        size: const Size(480, 480),
        meterLevels: true,
      );
      await tester.pump();
      await tester.tapAt(const Offset(240, 160));
      await tester.pumpAndSettle();
      expect(shown(tester), MeterStyle.classic);
    });
  });

  testWidgets(
    'a playback tick updates the clock without starting an animation',
    (tester) async {
      final h = await _pump(tester, _queue(PlayerStateType.playing));
      await tester.pumpAndSettle();
      final clock = h.container.read(playbackTimeMsProvider.notifier) as _Time;
      clock.setPosition(61000);
      await tester.pump();
      expect(find.text('1:01'), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets('pixel shift respects saved Off and resets when switched off', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      localDisplay: true,
      launched: true,
      preferences: {KioskPixelShiftNotifier.preferenceKey: false},
    );
    await tester.pumpAndSettle();
    final art = find.byType(KioskCoverFlow);
    final origin = tester.getTopLeft(art);
    await tester.pump(const Duration(minutes: 2));
    expect(tester.getTopLeft(art), origin);

    final shift = h.container.read(kioskPixelShiftProvider.notifier);
    await shift.setEnabled(true);
    await tester.pump(const Duration(seconds: 59));
    expect(tester.getTopLeft(art), origin);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getTopLeft(art), origin + const Offset(3, -2));

    await shift.setEnabled(false);
    await tester.pump();
    expect(tester.getTopLeft(art), origin);
    await tester.pump(const Duration(minutes: 2));
    expect(tester.getTopLeft(art), origin);
  });

  testWidgets('one opaque gradient covers the TV across ticks and rotation', (
    tester,
  ) async {
    const tv = Size(3840, 2160);
    final h = await _pump(
      tester,
      _queue(PlayerStateType.stopped, index: 1),
      size: tv,
      localDisplay: true,
      launched: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('Play queue'), findsOneWidget);
    final backdrop = find.byType(KioskBackdrop);
    final decoration =
        tester.widget<DecoratedBox>(backdropGradient()).decoration
            as BoxDecoration;
    expect(decoration.gradient, isA<LinearGradient>());
    expect(decoration.gradient!.colors.every((c) => c.a == 1), isTrue);
    expect(
      find.descendant(of: backdrop, matching: find.byType(RawImage)),
      findsNothing,
    );
    expect(tester.getRect(backdrop), Offset.zero & tv);
    final background = tester.renderObject(backdrop);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(minutes: 1));
      expect(tester.renderObject(backdrop), same(background));
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
    tester.view.physicalSize = const Size(2160, 3840);
    h.queue.set(_queue(PlayerStateType.playing, seq: 2));
    await tester.pumpAndSettle();
    expect(tester.getRect(backdrop), Offset.zero & tester.view.physicalSize);
    expect(
      tester.widget<DecoratedBox>(backdropGradient()).decoration,
      same(decoration),
    );
  });

  testWidgets('the kiosk blurs the artwork only when the cover changes', (
    tester,
  ) async {
    if (Platform.environment.containsKey('KALINKA_REVIEW_DIR')) {
      await tester.runAsync(loadSettingsFonts);
    }
    // The standby preview and the backdrop must share this one decode.
    const first = 'https://art.example/first.jpg';
    const second = 'https://art.example/second.jpg';
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..drawColor(const Color(0xFF1478BB), BlendMode.src)
      ..drawRect(
        const Rect.fromLTWH(96, 0, 96, 192),
        Paint()..color = const Color(0xFFF23E21),
      )
      ..drawCircle(const Offset(96, 61), 28, Paint()..color = Colors.white);
    final picture = recorder.endRecording();
    final frame = (await tester.runAsync(() => picture.toImage(192, 192)))!;
    picture.dispose();
    addTearDown(frame.dispose);
    for (final source in const [
      ResizeImage(NetworkImage(first), width: 192),
      ResizeImage(
        NetworkImage(second),
        width: 128,
        height: 128,
        policy: ResizeImagePolicy.fit,
      ),
    ]) {
      final key = await source.obtainKey(ImageConfiguration.empty);
      imageCache.putIfAbsent(
        key,
        () => OneFrameImageStreamCompleter(
          Future.value(ImageInfo(image: frame.clone())),
        ),
      );
      addTearDown(() => imageCache.evict(key));
    }

    PlayQueueState queue(PlayerStateType state, int index, int seq) {
      final q = _queue(state, index: index, seq: seq);
      for (var i = 0; i < 3; i++) {
        final url = i == 2 ? second : first;
        q.trackList[i].album = Album(
          id: url,
          title: 'Still Water',
          image: AlbumImage(small: url),
        );
      }
      return q;
    }

    final raw = find.descendant(
      of: find.byType(KioskBackdrop),
      matching: find.byType(RawImage),
    );
    Future<RawImage> waitForCover([RawImage? old]) async {
      for (var i = 0; i < 100; i++) {
        await tester.pump();
        if (raw.evaluate().isNotEmpty && tester.widget<RawImage>(raw) != old) {
          return tester.widget<RawImage>(raw);
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      fail('The new cover did not reach the backdrop');
    }

    final key = GlobalKey();
    final h = await _pump(
      tester,
      queue(PlayerStateType.stopped, 0, 1),
      library: _Library(),
      meterLevels: true,
      reducedMotion: true,
      preferences: {KioskMetersNotifier.preferenceKey: 'classic'},
      home: RepaintBoundary(key: key, child: const KioskScreen()),
    );
    final layer = await waitForCover();
    await tester.pumpAndSettle();
    expect(layer.image!.width, 128);
    expect(layer.image!.height, 128);
    expect(layer.opacity!.value, lessThanOrEqualTo(.16));
    // Either side of the formerly sharp red/blue edge now contains both.
    final data = (await tester.runAsync(() => layer.image!.toByteData()))!;
    for (final x in [62, 66]) {
      final offset = 4 * (88 * 128 + x);
      expect(data.getUint8(offset), inInclusiveRange(60, 200));
      expect(data.getUint8(offset + 2), inInclusiveRange(60, 170));
    }
    await captureForReview(tester, key, 'kiosk-standby-blur');
    // A repaint would replace the recorded picture even if it drew the
    // same blurred image. Playback updates should reuse both.
    final boundary =
        tester.renderObject(find.byType(KioskBackdrop)).parent!
            as RenderRepaintBoundary;
    final background = boundary.debugLayer!.firstChild;
    expect(background, isA<PictureLayer>());
    h.queue.set(queue(PlayerStateType.playing, 1, 2));
    await tester.pumpAndSettle();
    expect(find.byType(LevelMeters), findsOneWidget);
    expect(tester.widget<RawImage>(raw), same(layer));
    await captureForReview(tester, key, 'kiosk-playing-blur');
    final clock = h.container.read(playbackTimeMsProvider.notifier) as _Time;
    for (var i = 1; i <= 5; i++) {
      clock.setPosition(60000 + i * 1000);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<RawImage>(raw), same(layer));
      expect(boundary.debugLayer!.firstChild, same(background));
    }
    await h.container
        .read(kioskMetersProvider.notifier)
        .set(MeterStyle.spectrum);
    h.queue.set(queue(PlayerStateType.playing, 0, 3));
    await tester.pumpAndSettle();
    expect(boundary.debugLayer!.firstChild, same(background));
    tester.view.physicalSize = const Size(600, 1024);
    await tester.pumpAndSettle();
    expect(tester.widget<RawImage>(raw), same(layer));
    expect(tester.getRect(raw), Offset.zero & tester.view.physicalSize);
    h.queue.set(queue(PlayerStateType.playing, 2, 4));
    final next = await waitForCover(layer);
    expect(next.image, isNot(same(layer.image)));
    h.queue.set(_emptyQueue);
    await tester.pumpAndSettle();
    expect(tester.widget<RawImage>(raw), same(next));
    h.queue.set(_queue(PlayerStateType.playing, seq: 6));
    await tester.pumpAndSettle();
    expect(raw, findsNothing);
    expect(backdropGradient(), findsOneWidget);
  });

  testWidgets('the standby gradient schedules no frames while idle', (
    tester,
  ) async {
    await tester.pumpWidget(const KioskBackdrop());
    await tester.pumpAndSettle();
    await tester.binding.delayed(const Duration(hours: 1));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the format line is only shown, not a way into details', (
    tester,
  ) async {
    await _pump(tester, _queue(PlayerStateType.paused));

    await tester.tap(find.textContaining('FLAC'));
    await tester.pumpAndSettle();
    expect(find.text('Stream info'), findsNothing);
  });

  testWidgets('carries the Kalinka mark on the left, output centred and '
      'the time at the top right', (tester) async {
    await _pump(tester, _queue(PlayerStateType.paused), launched: true);
    await tester.pumpAndSettle();

    final mark = tester.getRect(logo());
    final output = tester.getRect(find.byType(KioskOutputPill));
    final cover = tester.getRect(find.byType(KioskCoverFlow));
    expect(mark.left, closeTo(cover.left, 0.5));
    expect(mark.bottom, lessThan(cover.top));
    expect(output.left, greaterThan(mark.right));
    expect(output.center.dx, closeTo(512, 0.5));
    expect(find.text('OPEN SOURCE MUSIC STREAMER'), findsNothing);
    expect(find.text('Powered by'), findsNothing);
  });

  testWidgets('an output on this device is called that, not by its name', (
    tester,
  ) async {
    await _pump(
      tester,
      _queue(PlayerStateType.paused),
      rendererHost: Platform.localHostname,
    );

    expect(find.text('THIS DEVICE'), findsOneWidget);
    expect(find.textContaining('Living Room'), findsNothing);
  });

  for (final (label, launched, localDisplay) in const [
    ('the launch flag', true, false),
    ('the server display', true, true),
  ]) {
    testWidgets(
      'locked by $label, the renderer picker opens and switches output',
      (tester) async {
        final h = await _pump(
          tester,
          _queue(PlayerStateType.paused),
          launched: launched,
          localDisplay: localDisplay,
          idleHost: localDisplay,
          home: localDisplay
              ? const Scaffold(body: Text('Main interface'))
              : const KioskScreen(),
          rendererHost: Platform.localHostname,
        );
        await tester.pumpAndSettle();

        // Fixed volume must not disable the picker when other outputs exist.
        expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsOneWidget);
        await tester.tap(
          find.text(localDisplay ? 'Living Room' : 'THIS DEVICE'),
        );
        await tester.pumpAndSettle();
        expect(find.byType(KioskOutputPanel), findsOneWidget);
        expect(
          find.descendant(
            of: openPanel(),
            matching: find.text(localDisplay ? 'Living Room' : 'This device'),
          ),
          findsOneWidget,
        );
        expect(find.text('OTHER OUTPUTS'), findsOneWidget);
        await tester.tap(find.text('Den'));
        await tester.pumpAndSettle();
        final renderers =
            h.container.read(rendererListProvider.notifier) as _Renderers;
        expect(renderers.selected, ['r2']);
        expect(find.byType(KioskOutputPanel), findsNothing);
        expect(find.textContaining('Den'), findsOneWidget);
        expect(h.container.read(kioskActiveProvider), isTrue);
        if (localDisplay) {
          await tester.tap(find.text('Den'));
          await tester.pumpAndSettle();
          expect(find.textContaining('This device'), findsNothing);
          await tester.tap(find.text('Living Room'));
          await tester.pumpAndSettle();
          expect(renderers.selected, ['r2', 'r1']);
          expect(find.text('Living Room'), findsOneWidget);
        }
      },
    );
  }

  for (final size in [
    const Size(1024, 600),
    const Size(844, 390),
    const Size(390, 844),
  ]) {
    testWidgets(
      'keyboard selects a kiosk output and keeps focus inside the picker at $size',
      (tester) async {
        final h = await _pump(
          tester,
          _queue(PlayerStateType.paused, index: 1),
          size: size,
          volume: _adjustable,
        );
        await tester.pumpAndSettle();
        final pill = find.byType(KioskOutputPill);
        final targets = [
          pill,
          find.byType(KioskProgressBar),
          for (final icon in [
            Icons.shuffle_rounded,
            Icons.skip_previous_rounded,
            Icons.play_arrow_rounded,
            Icons.skip_next_rounded,
            Icons.repeat_rounded,
            Icons.fullscreen_exit_rounded,
          ])
            find.ancestor(
              of: find.byIcon(icon),
              matching: find.byType(TransportButton),
            ),
        ];
        for (final target in targets) {
          expect(await tabTo(tester, target), isTrue, reason: '$target');
        }
        expect(await tabTo(tester, pill), isTrue);
        Future<void> key(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        await key(LogicalKeyboardKey.enter);
        final panel = openPanel();
        final close = find.descendant(
          of: panel,
          matching: find.byType(InkResponse),
        );
        final den = find.ancestor(
          of: find.text('Den'),
          matching: find.byType(InkWell),
        );
        expect(focusIsOn(close), isTrue);
        await key(LogicalKeyboardKey.arrowDown);
        expect(panelSlider(), findsNothing);
        expect(focusIsOn(den), isTrue);
        await key(LogicalKeyboardKey.arrowUp);
        expect(focusIsOn(close), isTrue);
        for (final target in targets) {
          expect(traversableFocusNodesIn(target), isEmpty);
        }
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await key(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        expect(focusIsOn(den), isTrue);
        await key(LogicalKeyboardKey.tab);
        expect(focusIsOn(close), isTrue);
        await key(LogicalKeyboardKey.arrowDown);
        expect(h.api.deviceSent, isEmpty);
        expect(focusIsOn(den), isTrue);
        await key(LogicalKeyboardKey.space);
        expect(
          (h.container.read(
            rendererListProvider.notifier,
          ) as _Renderers).selected,
          ['r2'],
        );
        expect(panel, findsNothing);
        expect(focusIsOn(pill), isTrue);
        expect(h.api.sent, isEmpty);
        await key(LogicalKeyboardKey.space);
        await key(LogicalKeyboardKey.escape);
        expect(panel, findsNothing);
        expect(focusIsOn(pill), isTrue);
      },
    );
  }

  testWidgets('locked, the stopped output panel holds the volume and other '
      'outputs', (tester) async {
    await _pump(
      tester,
      _queue(PlayerStateType.stopped),
      launched: true,
      volume: _adjustable,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(KioskOutputPill));
    await tester.pumpAndSettle();
    expect(panelSlider(), findsOneWidget);
    expect(find.text('OTHER OUTPUTS'), findsOneWidget);
    expect(find.text('Den'), findsOneWidget);
  });

  testWidgets('with a footer the picker omits the active volume; '
      'choosing one plays there', (tester) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.paused),
      volume: _adjustable,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Living Room'));
    await tester.pumpAndSettle();
    expect(openPanel(), findsOneWidget);
    expect(panelSlider(), findsNothing);
    expect(find.byType(KioskVolumeSlider), findsOneWidget);
    final others = tester.getRect(find.text('OTHER OUTPUTS'));

    expect(tester.getRect(find.text('Den')).top, greaterThan(others.bottom));

    // An output that is offline is listed but cannot be chosen.
    final renderers =
        h.container.read(rendererListProvider.notifier) as _Renderers;
    await tester.tap(find.text('Kitchen'));
    await tester.pumpAndSettle();
    expect(renderers.selected, isEmpty);

    await tester.tap(find.text('Den'));
    await tester.pumpAndSettle();
    expect(renderers.selected, ['r2']);
    expect(openPanel(), findsNothing);
    expect(find.textContaining('Den'), findsOneWidget);
    expect(h.api.deviceSent, isEmpty);
  });

  testWidgets('with no other output there is no outputs section; with a '
      'fixed volume too, the pill opens nothing', (tester) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.stopped),
      volume: _adjustable,
      aloneOutput: true,
      launched: true,
      localDisplay: true,
      idleHost: true,
    );
    await tester.pumpAndSettle();

    final pill = find.byType(KioskOutputPill);
    traversableFocusNodesIn(pill).single.requestFocus();
    await tester.pump();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    await press(LogicalKeyboardKey.enter);
    expect(panelSlider(), findsOneWidget);
    expect(find.text('OTHER OUTPUTS'), findsNothing);
    expect(find.textContaining('Looking'), findsNothing);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.arrowDown);
    expect(focusIsOn(panelSlider()), isTrue);
    await press(LogicalKeyboardKey.enter);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(h.api.deviceSent, [const DeviceCommand.setVolume(volume: 35)]);
    await press(LogicalKeyboardKey.escape);
    expect(focusIsOn(panelSlider()), isTrue);
    await press(LogicalKeyboardKey.escape);
    expect(openPanel(), findsNothing);
    expect(focusIsOn(pill), isTrue);

    await _pump(tester, _queue(PlayerStateType.stopped), aloneOutput: true);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
    expect(traversableFocusNodesIn(find.byType(KioskOutputPill)), isEmpty);
    await tester.tap(find.byType(KioskOutputPill));
    await tester.pumpAndSettle();
    expect(openPanel(), findsNothing);
  });

  testWidgets('the panel\'s slider sets the volume without the volume bar', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.stopped),
      volume: _adjustable,
    );
    await tester.tap(find.byType(KioskOutputPill));
    await tester.pumpAndSettle();

    final bar = tester.getRect(
      find
          .descendant(of: panelSlider(), matching: find.byType(CustomPaint))
          .last,
    );
    await tester.dragFrom(
      bar.centerLeft + const Offset(4, 0),
      Offset(bar.width * 0.8, 0),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final last = h.api.deviceSent.last as SetVolumeCommand;
    expect(last.volume, greaterThan(70));
    expect(find.byType(KioskVolumeSlider), findsOneWidget);
  });

  for (final (size, place) in const [
    (Size(1024, 600), 'under'),
    (Size(800, 480), 'under'),
    (Size(980, 950), 'under'),
    (Size(390, 844), 'under'),
    (Size(844, 390), 'full'),
    (Size(300, 300), 'full'),
  ]) {
    testWidgets('at ${size.width}x${size.height} the panel '
        '${place == 'full' ? 'fills the screen' : 'floats $place the pill'}', (
      tester,
    ) async {
      await _pump(
        tester,
        _queue(PlayerStateType.paused),
        size: size,
        volume: _adjustable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(KioskOutputPill));
      await tester.pumpAndSettle();

      final panel = tester.getRect(openPanel());
      final pill = tester.getRect(find.byType(KioskOutputPill));
      final screen = Offset.zero & size;
      switch (place) {
        case 'full':
          expect(panel, screen);
        case 'under':
          expect(panel.top, greaterThan(pill.bottom));
          expect(panel.center.dx, closeTo(pill.center.dx, 0.5));
          expect(panel.width, lessThan(size.width));
      }
      expect(screen.contains(panel.topLeft), isTrue);
      expect(screen.contains(panel.bottomRight - const Offset(1, 1)), isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the panel closes on a tap beside it, and when left alone', (
    tester,
  ) async {
    await _pump(tester, _queue(PlayerStateType.paused), volume: _adjustable);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(KioskOutputPill));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 580));
    await tester.pumpAndSettle();
    expect(openPanel(), findsNothing);

    await tester.tap(find.byType(KioskOutputPill));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 10));
    // Used, it stays a while longer.
    await tester.tap(find.text('OTHER OUTPUTS'));
    await tester.pump(const Duration(seconds: 10));
    expect(openPanel(), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(openPanel(), findsNothing);
  });

  testWidgets(
    'remote focus follows newly discovered output rows through both scroll hints',
    (tester) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.paused),
        localDisplay: true,
        reducedMotion: true,
      );
      await tester.tap(find.byType(KioskOutputPill));
      await tester.pumpAndSettle();
      final renderers =
          h.container.read(rendererListProvider.notifier) as _Renderers;
      renderers.addOutputs([
        for (var i = 0; i < 20; i++)
          RendererInfo(
            rendererId: 'room-$i',
            friendlyName: 'Room $i',
            status: 'connected',
          ),
      ]);
      await tester.pumpAndSettle();
      final up = find.byKey(const ValueKey('dialog-overflow-up'));
      final down = find.byKey(const ValueKey('dialog-overflow-down'));
      expect(up, findsNothing);
      expect(down, findsOneWidget);
      Finder row(int i) => find.widgetWithText(InkWell, 'Room $i');
      expect(await tabTo(tester, row(0)), isTrue);
      for (var i = 1; i < 20; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(focusIsOn(row(i)), isTrue);
      }
      expect(up, findsOneWidget);
      expect(row(19).hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(focusIsOn(row(18)), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(focusIsOn(row(19)), isTrue);
      expect(traversableFocusNodesIn(up), hasLength(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(renderers.selected, ['room-19']);
    },
  );

  testWidgets('Escape closes the panel before it leaves the display', (
    tester,
  ) async {
    final h = await _pump(tester, _queue(PlayerStateType.paused));
    h.container.read(kioskProvider.notifier).enter();
    await tester.pumpAndSettle();

    await tester.tap(find.byType(KioskOutputPill));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(openPanel(), findsNothing);
    expect(h.container.read(kioskActiveProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(h.container.read(kioskActiveProvider), isFalse);
  });

  testWidgets('marks bit-perfect playback 1:1', (tester) async {
    await _pump(tester, _queue(PlayerStateType.playing), bitPerfect: true);

    // After the stream line, as in the player.
    expect(
      tester.getRect(find.text('1:1')).left,
      greaterThan(tester.getRect(find.textContaining('FLAC')).right),
    );
  });

  for (final size in ['large', 'small', 'thumbnail']) {
    testWidgets('a $size-only image supplies the cover and backdrop', (
      tester,
    ) async {
      const url = 'https://art.example/album.jpg';
      final track = Track(
        id: 'kalinka:spotify:track:1',
        title: 'Spotify song',
        duration: 200,
        album: Album(
          id: 'kalinka:spotify:album:1',
          title: 'Spotify album',
          image: AlbumImage.fromJson({
            for (final name in ['large', 'small', 'thumbnail'])
              name: name == size ? url : '',
          }),
        ),
      );
      await _pump(
        tester,
        PlayQueueState(
          playbackState: PlaybackState(
            state: PlayerStateType.playing,
            currentTrack: track,
            index: 0,
          ),
          trackList: const [],
          playbackMode: PlaybackMode.empty,
          seq: 1,
          playbackControl: const PlaybackControl.exclusive(
            pluginId: 'spotify',
            title: 'Spotify Connect',
          ),
        ),
      );
      expect(
        tester.widget<KioskBackdrop>(find.byType(KioskBackdrop)).imageUrl,
        url,
      );
      expect(
        tester.widget<KioskCoverFlow>(find.byType(KioskCoverFlow)).imageUrl,
        url,
      );
    });
  }

  testWidgets('standby pages through My Library and plays the chosen album', (
    tester,
  ) async {
    final library = _Library();
    final h = await _pump(
      tester,
      _queue(PlayerStateType.stopped),
      library: library,
    );
    await tester.pumpAndSettle();
    expect(find.text('From your library'), findsOneWidget);
    expect(find.text('Song 2'), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.text('Album 5'), findsOneWidget);
    expect(find.text('Album 6'), findsNothing);
    expect(find.byType(ProceduralAlbumArt), findsNWidgets(6));
    expect(
      tester.getTopLeft(find.text('Album 1')).dy,
      tester.getTopLeft(find.text('Album 5')).dy,
    );
    expect(
      tester.getBottomRight(find.text('Play queue')).dy,
      lessThan(tester.getTopLeft(find.text('From your library')).dy),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byTooltip('Next albums')));
    await mouse.down(tester.getCenter(find.byTooltip('Next albums')));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text('Album 1'), findsNothing);
    expect(find.text('Album 9'), findsOneWidget);
    expect(find.byType(ProceduralAlbumArt), findsNWidgets(5));
    expect(library.commands, isEmpty);

    library.hold = Completer();
    await tester.tap(find.text('Album 7'));
    await tester.tap(find.text('Album 8'));
    await tester.tap(find.text('Play queue'));
    await tester.pump();
    expect(h.api.sent, isEmpty);
    expect(library.commands, [
      ['kalinka:localfiles:album:7'],
    ]);
    library.hold!.complete();
    await tester.pumpAndSettle();
    expect(library.commands, [
      ['kalinka:localfiles:album:7'],
      'play 0',
    ]);

    await tester.fling(find.text('Album 8'), const Offset(180, 0), 800);
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.drag(find.text('Album 4'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(library.requests, ['', _Library.root, _Library.suggestions]);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a remote can play a recommendation with an empty queue', (
    tester,
  ) async {
    final library = _Library()..shortPages = true;
    await _pump(tester, _emptyQueue, library: library);
    await tester.pumpAndSettle();
    expect(find.text('Play queue'), findsNothing);
    expect(find.text('NEXT IN QUEUE'), findsNothing);
    expect(find.text('Choose music in the Kalinka app'), findsNothing);
    expect(library.requests, [
      '',
      _Library.root,
      _Library.root,
      _Library.suggestions,
    ]);
    expect(find.text('Unavailable album'), findsNothing);
    final first = find.bySemanticsLabel('Play Album 1 by Performer 1');
    expect(await tabTo(tester, first), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(library.commands, [
      ['kalinka:localfiles:album:2'],
      'play 0',
    ]);
  });

  testWidgets(
    'standby only requests an advertised shelf while connected and stopped',
    (tester) async {
      final library = _Library()..offered = false;
      final h = await _pump(
        tester,
        _queue(PlayerStateType.playing),
        library: library,
      );
      await tester.pumpAndSettle();
      expect(library.requests, isEmpty);
      final connection =
          h.container.read(connectionStateProvider.notifier) as _Connection;
      connection.set(ConnectionStatus.reconnecting);
      h.queue.set(_queue(PlayerStateType.stopped, seq: 2));
      await tester.pump();
      expect(library.requests, isEmpty);
      expect(find.text('Play queue'), findsNothing);
      connection.set(ConnectionStatus.connected);
      await tester.pumpAndSettle();
      expect(library.requests, ['', _Library.root]);
      expect(find.text('From your library'), findsNothing);
      expect(find.text('Play queue'), findsOneWidget);
      h.queue.set(_queue(PlayerStateType.playing, seq: 3));
      await tester.pumpAndSettle();
      library
        ..offered = true
        ..fail = true;
      h.queue.set(_queue(PlayerStateType.stopped, seq: 4));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 20));
      expect(library.requests, [
        '',
        _Library.root,
        _Library.root,
        _Library.suggestions,
      ]);
      expect(find.text('From your library'), findsNothing);
      await tester.tap(find.text('Play queue'));
      expect(h.api.sent, [const QueueCommand.play(index: 1)]);
    },
  );

  testWidgets('standby adapts to the panel, portrait and large text', (
    tester,
  ) async {
    if (Platform.environment.containsKey('KALINKA_REVIEW_DIR')) {
      await tester.runAsync(loadSettingsFonts);
    }
    final key = GlobalKey();
    final library = _Library();
    final queue = _queue(PlayerStateType.stopped);
    queue.trackList[1].album = Album(id: 'album', title: 'Still Water');
    await _pump(
      tester,
      queue,
      library: library,
      meterLevels: true,
      reducedMotion: true,
      home: RepaintBoundary(key: key, child: const KioskScreen()),
    );
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final (size, textScale) in [
      (const Size(1024, 600), 1.0),
      (const Size(390, 844), 1.0),
      (const Size(480, 320), 1.0),
      (const Size(300, 300), 1.5),
      (const Size(1024, 600), 1.6),
      (const Size(1368, 770), 1.0),
    ]) {
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Artist 2 · Still Water'), findsOneWidget);
      expect(find.text('Play queue').hitTestable(), findsOneWidget);
      expect(find.text('Album 1').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Next albums').hitTestable(), findsOneWidget);
      await captureForReview(tester, key, 'kiosk-${size.width}-$textScale');
    }
    expect(library.requests, ['', _Library.root, _Library.suggestions]);
  });

  testWidgets(
    'standby loads only the next cover and the visible recommendations',
    (tester) async {
      final library = _Library()..artwork = true;
      const next = 'https://art.example/next.jpg';
      final queue = _queue(PlayerStateType.stopped);
      queue.trackList[1].album = Album(
        id: 'next',
        title: 'Next record',
        image: AlbumImage(small: next, large: 'https://art.example/full.jpg'),
      );
      final h = await _pump(tester, queue, library: library);
      await tester.pumpAndSettle();
      final covers = tester.widgetList<Image>(find.byType(Image)).map((widget) {
        final source = widget.image as ResizeImage;
        expect(source.width, inInclusiveRange(156, 224));
        return (source.imageProvider as NetworkImage).url;
      });
      expect(covers, [
        next,
        for (var i = 1; i <= 5; i++) 'https://art.example/$i.jpg',
      ]);
      // Move the previewed track behind another occurrence without changing
      // the reported playback position.
      h.queue.set(
        queue.copyWith(
          seq: 2,
          trackList: [_track(1), _track(9), ...queue.trackList.skip(1)],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Song 9'), findsOneWidget);
      expect(find.text('Song 2'), findsNothing);
      expect(library.requests, ['', _Library.root, _Library.suggestions]);
      await tester.tap(find.text('Play queue'));
      expect(h.api.sent, [const QueueCommand.play(index: 1)]);
      expect(library.commands, isEmpty);
    },
  );

  testWidgets(
    'standby starts a fresh queue at the first track and respects exclusive playback',
    (tester) async {
      final fresh = _emptyQueue.copyWith(
        seq: 2,
        trackList: [_track(1), _track(2)],
      );
      final h = await _pump(tester, fresh);
      await tester.pumpAndSettle();
      expect(find.text('Song 1'), findsOneWidget);
      await tester.tap(find.text('Play queue'));
      expect(h.api.sent, [const QueueCommand.play(index: 0)]);
      final library = _Library();
      await _pump(
        tester,
        PlayQueueState(
          playbackState: fresh.playbackState,
          trackList: fresh.trackList,
          playbackMode: fresh.playbackMode,
          seq: 3,
          playbackControl: const PlaybackControl.exclusive(
            pluginId: 'radio',
            title: 'Radio',
          ),
        ),
        library: library,
      );
      await tester.pumpAndSettle();
      expect(library.requests, isEmpty);
      expect(find.text('Play queue'), findsNothing);
      expect(find.text('From your library'), findsNothing);
    },
  );

  testWidgets('with nothing queued, it is a clock ready to play', (
    tester,
  ) async {
    await _pump(tester, _emptyQueue);

    expect(find.text('Ready to play'), findsNothing);
    expect(find.text('Choose music in the Kalinka app'), findsOneWidget);
    expect(find.byType(KioskProgressBar), findsNothing);
    expect(find.text('Play queue'), findsNothing);
  });

  testWidgets('stopped at the end of the queue, it offers to play it again', (
    tester,
  ) async {
    final h = await _pump(tester, _queue(PlayerStateType.stopped, index: 2));

    expect(find.text('Ready to play'), findsNothing);
    expect(find.text('Song 3'), findsNothing);
    expect(find.text('Song 1'), findsOneWidget);
    await tester.tap(find.text('Play queue'));
    expect(h.api.sent, [const QueueCommand.play(index: 0)]);
  });

  testWidgets(
    'a live error stays on the playing screen for five seconds, then Resume retries even the last track',
    (tester) async {
      const reason =
          'The audio device may be disconnected. Check its power and cable, then try again.';
      final h = await _pump(tester, _queue(PlayerStateType.playing, index: 2));
      h.queue.set(
        _queue(
          PlayerStateType.error,
          index: 2,
          message: 'Internal error: Poll error',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 4999));
      expect(find.text(reason), findsOneWidget);
      expect(find.byIcon(Icons.warning_rounded), findsOneWidget);
      expect(find.byType(KioskTransport), findsOneWidget);
      expect(find.text('Resume'), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(KioskTransport), findsNothing);
      expect(find.text(reason), findsOneWidget);
      expect(find.byIcon(Icons.warning_rounded), findsOneWidget);
      expect(find.text('Ready to play'), findsNothing);
      expect(find.text('Play again'), findsNothing);
      await tester.tap(find.text('Resume'));
      expect(h.api.sent, [const QueueCommand.play()]);
      h.queue.set(_queue(PlayerStateType.playing, index: 2));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(reason), findsNothing);
      expect(find.byIcon(Icons.warning_rounded), findsNothing);
      expect(find.byType(KioskTransport), findsOneWidget);
      h.queue.set(_queue(PlayerStateType.stopped, index: 2));
      await tester.pump();
      expect(find.text('Play queue'), findsOneWidget);
    },
  );

  testWidgets('kiosk explains a replayed failure on standby without a popup', (
    tester,
  ) async {
    const reason = 'Output unavailable';
    final h = await _pump(tester, _emptyQueue, size: const Size(480, 320));
    final failure = _queue(PlayerStateType.error, message: reason);
    h.queue.set(
      PlayQueueState.empty.apply(
        PlayQueueEvent.replayEvent(state: failure, serverTimeNs: 100, seq: 12),
        101,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(reason), findsOneWidget);
    expect(find.text('Resume'), findsOneWidget);
    expect(find.byType(KioskTransport), findsNothing);
    expect(find.byTooltip('Dismiss playback error'), findsNothing);
    h.queue.set(_queue(PlayerStateType.stopped));
    await tester.pump();
    expect(find.text(reason), findsOneWidget);
    h.queue.set(_queue(PlayerStateType.stopped, index: 1));
    await tester.pump();
    expect(find.text(reason), findsNothing);
  });

  testWidgets('a successful retry cancels the pending switch to standby', (
    tester,
  ) async {
    final h = await _pump(tester, _queue(PlayerStateType.playing));
    h.queue.set(_queue(PlayerStateType.error));
    await tester.pump();
    expect(find.text('This track couldn’t be played.'), findsOneWidget);
    h.queue.set(_queue(PlayerStateType.playing));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Playback error'), findsNothing);
    expect(find.byType(KioskTransport), findsOneWidget);
    expect(find.text('Resume'), findsNothing);
  });

  testWidgets('dismissing a kiosk error moves to Resume and keeps the reason', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      size: const Size(300, 300),
    );
    final message = 'Output unavailable. ' * 30;
    h.queue.set(_queue(PlayerStateType.error, message: message));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Dismiss playback error'));
    await tester.pumpAndSettle();
    expect(find.text('Resume').hitTestable(), findsOneWidget);
    expect(find.text(message.trim()), findsOneWidget);
    expect(find.byType(KioskTransport), findsNothing);
    expect(h.api.sent, isEmpty);
  });

  testWidgets('stopped mid-queue, it plays the next occurrence it previews', (
    tester,
  ) async {
    final h = await _pump(tester, _queue(PlayerStateType.stopped, index: 1));

    expect(find.text('Song 2'), findsNothing);
    expect(find.text('Song 3'), findsOneWidget);
    await tester.tap(find.text('Play queue'));
    expect(h.api.sent, [const QueueCommand.play(index: 2)]);
  });

  testWidgets('a lost connection says so, not "ready"', (tester) async {
    await _pump(tester, _emptyQueue, connection: ConnectionStatus.reconnecting);

    expect(find.text('Ready to play'), findsNothing);
    expect(find.text('Preparing…'), findsOneWidget);
    expect(
      find.text('Waiting for Den server. This screen picks up by itself.'),
      findsOneWidget,
    );
    expect(find.text('Waiting for Den server…'), findsOneWidget);
  });

  testWidgets('offline reads the same as reconnecting, never "ready"', (
    tester,
  ) async {
    await _pump(tester, _emptyQueue, connection: ConnectionStatus.offline);

    expect(find.text('Ready to play'), findsNothing);
    expect(find.text('Preparing…'), findsOneWidget);
    expect(
      find.text('Waiting for Den server. This screen picks up by itself.'),
      findsOneWidget,
    );
    expect(find.text('Waiting for Den server…'), findsOneWidget);
  });

  for (final (size, cover) in [
    (const Size(1024, 600), find.byType(KioskCoverFlow)),
    (const Size(300, 300), find.byType(KioskCoverFlow)),
  ]) {
    testWidgets('at ${size.width}x${size.height}, while the server is away, '
        'the track dims and its controls send nothing', (tester) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.playing),
        size: size,
        connection: ConnectionStatus.reconnecting,
      );
      expect(cover, findsOneWidget);
      expect(find.text('Song 1'), findsOneWidget);
      expect(find.byType(KioskVolumeSlider), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.position == DecorationPosition.foreground &&
              w.decoration == const BoxDecoration(color: Color(0x88000000)),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<GradientProgressLine>(
              find.descendant(
                of: find.byType(KioskProgressBar),
                matching: find.byType(GradientProgressLine),
              ),
            )
            .mode,
        GradientProgressLineMode.reconnecting,
      );

      await tester.tap(
        find.byIcon(Icons.skip_next_rounded),
        warnIfMissed: false,
      );
      await tester.tap(find.byIcon(Icons.pause_rounded), warnIfMissed: false);
      final bar = tester.getRect(find.byType(KioskProgressBar));
      await tester.tapAt(Offset(bar.left + bar.width / 4, bar.bottom - 22));
      await tester.pump();
      expect(h.api.sent, isEmpty);
    });
  }

  testWidgets('while the server is away, Tab never reaches the transport', (
    tester,
  ) async {
    final play = find.ancestor(
      of: find.byIcon(Icons.pause_rounded),
      matching: find.byType(TransportButton),
    );
    final connected = await _pump(tester, _queue(PlayerStateType.playing));
    expect(await tabTo(tester, play), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(connected.api.sent, [const QueueCommand.pause(paused: true)]);

    final away = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      connection: ConnectionStatus.reconnecting,
    );
    for (final icon in [Icons.pause_rounded, Icons.skip_next_rounded]) {
      expect(
        await tabTo(
          tester,
          find.ancestor(
            of: find.byIcon(icon),
            matching: find.byType(TransportButton),
          ),
        ),
        isFalse,
      );
    }
    expect(away.api.sent, isEmpty);
  });

  testWidgets('paused, the cover and track stay', (tester) async {
    await _pump(tester, _queue(PlayerStateType.paused));

    expect(find.text('Song 1'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
  });

  testWidgets(
    'landscape kiosk groups track credits above stream and transport',
    (tester) async {
      // Measure wrapping with the kiosk's actual display and album fonts.
      await tester.runAsync(() async {
        for (final (family, file) in [
          ('Playfair Display', 'PlayfairDisplay-Medium.ttf'),
          ('IBM Plex Sans', 'IBMPlexSans-Medium.ttf'),
        ]) {
          await (FontLoader(
            family,
          )..addFont(rootBundle.load('assets/fonts/$file'))).load();
        }
      });
      Future<({Rect cover, Rect bar, Rect play})> checkLayout(
        String title, {
        Size size = const Size(1024, 600),
        double devicePixelRatio = 1,
        bool localTV = false,
        String? album = 'Album',
        String? artist = 'Artist',
        bool hasStream = true,
      }) async {
        final t = Track(
          id: hasStream ? 'kalinka:qobuz:track:$title' : 'unattributed',
          title: title,
          duration: 240,
          performer: artist == null ? null : Artist(id: 'p', name: artist),
          album: album == null
              ? null
              : Album(id: 'a', title: album, year: 1991),
        );
        await _pump(
          tester,
          PlayQueueState(
            playbackState: PlaybackState(
              state: PlayerStateType.paused,
              currentTrack: t,
              index: 0,
              mimeType: hasStream ? 'audio/flac' : null,
            ),
            trackList: [t],
            playbackMode: PlaybackMode.empty,
            seq: 1,
            playbackControl: const PlaybackControl.queue(),
          ),
          size: size,
          devicePixelRatio: devicePixelRatio,
          localDisplay: localTV,
          idleHost: localTV,
          diagonalInches: localTV ? 65 : null,
          home: localTV ? const SizedBox.shrink() : const KioskScreen(),
        );
        await tester.pumpAndSettle();
        final cover = tester.getRect(find.byType(KioskCoverFlow));
        final play = tester.getRect(
          find
              .ancestor(
                of: find.byIcon(Icons.play_arrow_rounded),
                matching: find.byType(TransportButton),
              )
              .first,
        );
        final bar = tester.getRect(find.byType(KioskProgressBar));
        expect(find.text('NOW PLAYING'), findsNothing);
        final credits = [
          if (artist != null && artist.trim().isNotEmpty) artist,
          if (album != null && album.trim().isNotEmpty) '$album · 1991',
        ];
        final labels = [title, ...credits, if (hasStream) 'Qobuz · FLAC'];
        final trackText = find.descendant(
          of: find.byType(KioskTrackText),
          matching: find.byType(Text),
        );
        expect(tester.widgetList<Text>(trackText).map((t) => t.data), labels);
        final lines = [
          for (final label in labels) tester.getRect(find.text(label)),
        ];
        expect(cover.width, closeTo(cover.height, 0.1));
        expect(cover.left, closeTo(bar.left, 0.5));
        expect(bar.top, greaterThan(cover.bottom));
        expect(bar.width, greaterThan(cover.width * 2));
        expect(lines.first.left, greaterThan(cover.right));
        expect(lines.last.bottom, lessThan(bar.top));
        for (var i = 1; i < lines.length; i++) {
          expect(lines[i].left, closeTo(lines.first.left, 0.5));
          expect(lines[i].top, greaterThan(lines[i - 1].bottom));
        }
        final fontSizes = [
          for (final label in labels)
            tester.widget<Text>(find.text(label)).style!.fontSize!,
        ];
        for (var i = 1; i < fontSizes.length; i++) {
          expect(fontSizes[i], lessThan(fontSizes[i - 1]));
        }

        expect(tester.takeException(), isNull);
        return (cover: cover, bar: bar, play: play);
      }

      const long =
          'A rather long title that will certainly need two lines here';
      final short = await checkLayout('Short');
      expect(await checkLayout(long), short);
      await checkLayout(long, size: const Size(667, 375));
      const orbTitle = 'Supernova At The End Of The Universe';
      const orbAlbum = "The Orb's Adventures Beyond The Ultraworld";
      const logicalTV = Size(1368, 769.5);
      List<Rect>? windowBounds;
      for (final (size, pixelRatio, localTV) in [
        (logicalTV, 1.0, false),
        (const Size(3840, 2160), 1.0, true),
        (const Size(3840, 2160), 2.0, true),
      ]) {
        final anchors = await checkLayout(
          'Short',
          size: size,
          devicePixelRatio: pixelRatio,
          localTV: localTV,
        );
        expect(
          await checkLayout(
            orbTitle,
            album: orbAlbum,
            artist: 'The Orb',
            size: size,
            devicePixelRatio: pixelRatio,
            localTV: localTV,
          ),
          anchors,
        );
        final kiosk = tester.renderObject<RenderBox>(find.byType(KioskScreen));
        expect(kiosk.size, logicalTV);
        expect(
          tester.widget<KioskCoverFlow>(find.byType(KioskCoverFlow)).confined,
          localTV,
        );
        final media = MediaQuery.of(tester.element(find.text(orbTitle)));
        expect(media.size, logicalTV);
        expect(
          media.devicePixelRatio * media.size.width,
          closeTo(size.width, 0.01),
        );
        for (final label in [orbTitle, '$orbAlbum · 1991']) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(label),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: label);
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: label.length),
          );
          expect(
            boxes.map((box) => box.top).toSet().length,
            lessThanOrEqualTo(2),
          );
        }
        final bounds = [
          for (final finder in [
            find.byType(KioskCoverFlow),
            find.text(orbTitle),
            find.text('$orbAlbum · 1991'),
            find.text('The Orb'),
            find.textContaining('FLAC'),
            find.byType(KioskProgressBar),
          ])
            MatrixUtils.transformRect(
              tester.renderObject<RenderBox>(finder).getTransformTo(kiosk),
              Offset.zero & tester.getSize(finder),
            ),
        ];
        final albumArtistGap = bounds[2].top - bounds[3].bottom;
        expect(albumArtistGap, greaterThan(0));
        windowBounds ??= bounds;
        for (var i = 0; i < bounds.length; i++) {
          expect(
            bounds[i],
            rectMoreOrLessEquals(windowBounds[i], epsilon: 0.5),
          );
        }
      }
      expect(await checkLayout('Without album', album: null), short);
      expect(await checkLayout('Without artist', artist: null), short);
      expect(await checkLayout('Without stream', hasStream: false), short);
      expect(
        await checkLayout(
          'Title only',
          artist: null,
          album: null,
          hasStream: false,
        ),
        short,
      );
      expect(
        await checkLayout('Blank credits', album: '  ', artist: '  '),
        short,
      );
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await checkLayout(long);
    },
  );

  for (final size in const [Size(700, 700), Size(300, 300), Size(480, 320)]) {
    testWidgets('a square cover and accessible controls at $size', (
      tester,
    ) async {
      await _pump(tester, _queue(PlayerStateType.paused), size: size);
      await tester.pumpAndSettle();

      final cover = tester.getRect(find.byType(KioskCoverFlow));
      expect(cover.height, closeTo(cover.width, 0.5));
      expect(cover.height, greaterThan(0));
      final title = tester.getRect(find.text('Song 1'));
      final stream = tester.getRect(find.textContaining('FLAC'));
      final bar = tester.getRect(find.byType(KioskProgressBar));
      final play = tester.getRect(
        find
            .ancestor(
              of: find.byIcon(Icons.play_arrow_rounded),
              matching: find.byType(TransportButton),
            )
            .first,
      );
      final pill = tester.getRect(find.byType(KioskOutputPill));
      expect(title.top, greaterThan(pill.bottom));
      expect(stream.bottom, lessThanOrEqualTo(bar.top + 0.01));
      expect(bar.bottom, lessThanOrEqualTo(play.top + 0.01));
      expect(play.bottom, lessThanOrEqualTo(size.height));
      // Everything the wide screen shows is here too.
      expect(find.byType(KioskLogo), findsOneWidget);
      expect(find.byType(KioskOutputPill), findsOneWidget);
      expect(find.textContaining('Qobuz'), findsOneWidget);
      expect(find.text('Artist 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('on a phone everything sits on the centre line', (tester) async {
    const size = Size(390, 844);
    await _pump(tester, _queue(PlayerStateType.paused), size: size);
    await tester.pumpAndSettle();

    for (final finder in [
      find.byType(KioskCoverFlow),
      find.text('Song 1'),
      find.text('Artist 1'),
      find.byType(KioskProgressBar),
      find.byType(KioskOutputPill),
      find
          .ancestor(
            of: find.byIcon(Icons.play_arrow_rounded),
            matching: find.byType(TransportButton),
          )
          .first,
    ]) {
      expect(tester.getCenter(finder).dx, closeTo(size.width / 2, 0.5));
    }
    final cover = tester.getRect(find.byType(KioskCoverFlow));
    expect(tester.getRect(logo()).bottom, lessThan(cover.top));
    expect(
      tester.getRect(find.byType(KioskOutputPill)).bottom,
      lessThanOrEqualTo(cover.top),
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in const [
    Size(1024, 600),
    Size(800, 480),
    Size(1280, 800),
    Size(600, 1024),
    Size(390, 844),
    Size(844, 390),
    Size(300, 300),
    Size(480, 320),
    Size(720, 720),
  ]) {
    testWidgets('lays out without overflow at ${size.width}x${size.height}', (
      tester,
    ) async {
      await _pump(tester, _queue(PlayerStateType.playing), size: size);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a new track swings in and replaces the old one', (tester) async {
    final h = await _pump(tester, _queue(PlayerStateType.playing));

    h.queue.set(_queue(PlayerStateType.playing, index: 1, seq: 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Song 2'), findsWidgets);

    await tester.pumpAndSettle();
    expect(find.text('Song 2'), findsOneWidget);
    expect(find.text('Song 1'), findsNothing);
  });

  testWidgets('the controls stay up while music plays', (tester) async {
    final h = await _pump(tester, _queue(PlayerStateType.playing));

    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.skip_next_rounded));
    await tester.pump();
    expect(h.api.sent, [const QueueCommand.next()]);
  });

  for (final size in const [Size(300, 300), Size(480, 320), Size(800, 480)]) {
    testWidgets(
      'inactivity and track changes keep controls and view at $size',
      (tester) async {
        final h = await _pump(
          tester,
          _queue(PlayerStateType.playing),
          size: size,
          meterLevels: true,
        );
        await tester.pump(const Duration(minutes: 3));
        await tester.tap(find.byType(KioskCoverFlow));
        await tester.pumpAndSettle();
        h.queue.set(_queue(PlayerStateType.buffering, index: 1, seq: 2));
        await tester.pump();
        h.queue.set(_queue(PlayerStateType.playing, index: 1, seq: 3));
        await tester.pump(const Duration(seconds: 15));
        expect(
          tester.widget<LevelMeters>(find.byType(LevelMeters)).style,
          MeterStyle.classic,
        );
        expect(find.text('Song 2'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.skip_next_rounded));
        expect(h.api.sent, [const QueueCommand.next()]);
        expect(await tabTo(tester, find.byType(KioskOutputPill)), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(openPanel(), findsOneWidget);
      },
    );
  }

  testWidgets('paused, the controls stay up', (tester) async {
    final h = await _pump(tester, _queue(PlayerStateType.paused));

    await tester.pump(const Duration(seconds: 11));
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    expect(h.api.sent, [const QueueCommand.pause(paused: false)]);
  });

  test('date formats distinguish day and month and pad numeric dates', () {
    final date = DateTime(2026, 9, 2);
    expect(
      [
        for (final format in DisplayDateFormat.values)
          format.format(date, compact: true),
      ],
      [
        'Wed 2 Sep 2026',
        'Wed Sep 2, 2026',
        'Wed 02/09/2026',
        'Wed 09/02/2026',
        'Wed 2026-09-02',
      ],
    );
    expect(
      DisplayDateFormat.monthDay.format(date, compact: false),
      'Wednesday, September 2',
    );
  });

  testWidgets('the selected date format appears in playback and standby', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      preferences: {DisplayDateFormatNotifier.preferenceKey: 'iso'},
    );
    expect(
      find.textContaining(RegExp(r'^\w{3} \d{4}-\d{2}-\d{2}$')),
      findsOneWidget,
    );
    h.queue.set(_queue(PlayerStateType.stopped, seq: 2));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(RegExp(r'^\w+, \d{4}-\d{2}-\d{2}$')),
      findsOneWidget,
    );
  });

  testWidgets('full-screen idle can go black and a tap wakes without playing', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.stopped, index: 1),
      preferences: {
        NowPlayingIdleNotifier.appearanceKey: 'blank',
        NowPlayingIdleNotifier.secondsKey: 60,
      },
    );
    final layer = find.byWidgetPredicate(
      (w) =>
          w is AnimatedOpacity &&
          w.child is ColoredBox &&
          (w.child! as ColoredBox).color == Colors.black,
    );
    double opacity() => tester.widget<AnimatedOpacity>(layer).opacity;
    await tester.pump(const Duration(seconds: 59));
    expect(opacity(), 0);
    await tester.pump(const Duration(seconds: 1));
    expect(opacity(), 1);
    await tester.tap(find.text('Play queue'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(opacity(), 0);
    expect(h.api.sent, isEmpty);
  });

  testWidgets('buffering wakes a black screen and errors stay visible', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.paused),
      preferences: {
        NowPlayingIdleNotifier.appearanceKey: 'blank',
        NowPlayingIdleNotifier.secondsKey: 60,
      },
    );
    final black = find.byWidgetPredicate(
      (w) =>
          w is AnimatedOpacity &&
          w.opacity == 1 &&
          w.child is ColoredBox &&
          (w.child! as ColoredBox).color == Colors.black,
    );
    await tester.pump(const Duration(minutes: 1));
    expect(black, findsOneWidget);
    h.queue.set(_queue(PlayerStateType.buffering, seq: 2));
    await tester.pump();
    expect(black, findsNothing);
    h.queue.set(_queue(PlayerStateType.error, seq: 3));
    await tester.pump(const Duration(minutes: 2));
    expect(black, findsNothing);
  });

  testWidgets('full-screen idle waits for the last touch to end', (
    tester,
  ) async {
    await _pump(
      tester,
      _queue(PlayerStateType.stopped, index: 1),
      preferences: {NowPlayingIdleNotifier.secondsKey: 60},
    );
    final resume = find.text('Play queue').hitTestable();
    final first = await tester.startGesture(const Offset(20, 20));
    final second = await tester.startGesture(const Offset(100, 100));
    await first.up();
    await tester.pump(const Duration(minutes: 2));
    expect(resume, findsOneWidget);
    await second.cancel();
    await tester.pump(const Duration(seconds: 59));
    expect(resume, findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(resume, findsNothing);
  });

  testWidgets('mouse movement and scrolling reset full-screen idle', (
    tester,
  ) async {
    await _pump(
      tester,
      _queue(PlayerStateType.stopped, index: 1),
      preferences: {NowPlayingIdleNotifier.secondsKey: 60},
    );
    final resume = find.text('Play queue').hitTestable();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(20, 20));
    addTearDown(mouse.removePointer);
    await tester.pump(const Duration(seconds: 45));
    await mouse.moveTo(const Offset(100, 100));
    await tester.pump(const Duration(seconds: 45));
    expect(resume, findsOneWidget);
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(100, 100),
        scrollDelta: Offset(0, 10),
      ),
    );
    await tester.pump(const Duration(seconds: 45));
    expect(resume, findsOneWidget);
    await tester.pump(const Duration(seconds: 15));
    expect(resume, findsNothing);
    await mouse.moveTo(const Offset(200, 200));
    await tester.pump();
    expect(resume, findsOneWidget);
  });

  testWidgets('changing the full-screen timeout replaces a pending timer', (
    tester,
  ) async {
    final h = await _pump(tester, _queue(PlayerStateType.stopped, index: 1));
    final idle = h.container.read(nowPlayingIdleProvider.notifier);
    final resume = find.text('Play queue').hitTestable();
    await idle.setSeconds(60);
    await tester.pump(const Duration(minutes: 1));
    expect(resume, findsNothing);
    await idle.setSeconds(0);
    await tester.pump();
    expect(resume, findsOneWidget);
    await tester.pump(const Duration(minutes: 3));
    expect(resume, findsOneWidget);
  });

  testWidgets('zero leaves a manual display awake', (tester) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.stopped, index: 1),
      preferences: {NowPlayingIdleNotifier.secondsKey: 0},
    );
    await tester.pump(const Duration(minutes: 5));
    await tester.tap(find.text('Play queue'));
    expect(h.api.sent, [const QueueCommand.play(index: 2)]);
  });

  testWidgets('idle, it dims; the touch that wakes it acts on nothing', (
    tester,
  ) async {
    final h = await _pump(tester, _queue(PlayerStateType.stopped, index: 1));

    await tester.pump(const Duration(minutes: 2, seconds: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play queue'), warnIfMissed: false);
    await tester.pump();
    expect(h.api.sent, isEmpty);

    await tester.pumpAndSettle();
    await tester.tap(find.text('Play queue'));
    expect(h.api.sent, [const QueueCommand.play(index: 2)]);
  });

  double dimOpacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.ancestor(
          of: find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == const Color(0xB3000000),
          ),
          matching: find.byType(AnimatedOpacity),
        ),
      )
      .opacity;

  _Connection connectionOf(_Harness h) =>
      h.container.read(connectionStateProvider.notifier) as _Connection;

  testWidgets('music starting on a dimmed display undims it', (tester) async {
    final h = await _pump(tester, _queue(PlayerStateType.stopped, index: 1));

    await tester.pump(const Duration(minutes: 2, seconds: 1));
    await tester.pumpAndSettle();
    expect(dimOpacity(tester), 1);

    h.queue.set(_queue(PlayerStateType.playing, index: 1, seq: 2));
    await tester.pumpAndSettle();
    expect(dimOpacity(tester), 0);
  });

  for (final (status, change) in [
    (ConnectionStatus.reconnecting, 'losing the server'),
    (ConnectionStatus.connecting, 'switching servers'),
  ]) {
    testWidgets('$change mid-track dims after the idle time', (tester) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.playing),
        preferences: {NowPlayingIdleNotifier.secondsKey: 60},
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 3));
      expect(dimOpacity(tester), 0);

      connectionOf(h).set(status);
      await tester.pump(const Duration(seconds: 59));
      expect(dimOpacity(tester), 0);
      await tester.pump(const Duration(seconds: 1));
      expect(dimOpacity(tester), 1);
    });
  }

  testWidgets('a playing state heard while the server is away still dims', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.buffering),
      preferences: {NowPlayingIdleNotifier.secondsKey: 60},
    );
    // Buffering animates, so it never settles.
    await tester.pump(const Duration(seconds: 1));
    connectionOf(h).set(ConnectionStatus.reconnecting);
    await tester.pump();
    h.queue.set(_queue(PlayerStateType.playing, seq: 2));
    await tester.pump(const Duration(seconds: 59));
    expect(dimOpacity(tester), 0);
    await tester.pump(const Duration(seconds: 1));
    expect(dimOpacity(tester), 1);
  });

  testWidgets('an outage while paused keeps the idle time counted so far', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.paused),
      preferences: {NowPlayingIdleNotifier.secondsKey: 60},
    );
    await tester.pumpAndSettle();
    h.queue.set(_queue(PlayerStateType.stopped, seq: 2));
    await tester.pump(const Duration(seconds: 30));
    connectionOf(h).set(ConnectionStatus.reconnecting);
    await tester.pump(const Duration(seconds: 29));
    expect(dimOpacity(tester), 0);
    await tester.pump(const Duration(seconds: 1));
    expect(dimOpacity(tester), 1);
  });

  testWidgets('the server coming back playing undims the display', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      preferences: {NowPlayingIdleNotifier.secondsKey: 60},
    );
    await tester.pumpAndSettle();
    final connection = connectionOf(h);
    connection.set(ConnectionStatus.reconnecting);
    await tester.pump(const Duration(minutes: 1));
    expect(dimOpacity(tester), 1);

    connection.set(ConnectionStatus.connected);
    await tester.pump();
    expect(dimOpacity(tester), 1);
    h.queue.set(_queue(PlayerStateType.playing, seq: 2));
    await tester.pump();
    expect(dimOpacity(tester), 0);
    await tester.pump(const Duration(minutes: 3));
    expect(dimOpacity(tester), 0);
  });

  testWidgets('the server coming back stopped leaves the display dimmed', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      preferences: {NowPlayingIdleNotifier.secondsKey: 60},
    );
    await tester.pumpAndSettle();
    final connection = connectionOf(h);
    connection.set(ConnectionStatus.reconnecting);
    await tester.pump(const Duration(minutes: 1));
    expect(dimOpacity(tester), 1);

    connection.set(ConnectionStatus.connected);
    await tester.pump();
    expect(dimOpacity(tester), 1);
    h.queue.set(_queue(PlayerStateType.stopped, seq: 2));
    await tester.pump();
    expect(dimOpacity(tester), 1);
  });

  testWidgets('the server coming back paused keeps counting the idle time', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      preferences: {NowPlayingIdleNotifier.secondsKey: 60},
    );
    await tester.pumpAndSettle();
    final connection = connectionOf(h);
    connection.set(ConnectionStatus.reconnecting);
    await tester.pump(const Duration(seconds: 30));

    connection.set(ConnectionStatus.connected);
    await tester.pump();
    h.queue.set(_queue(PlayerStateType.paused, seq: 2));
    await tester.pump(const Duration(seconds: 29));
    expect(dimOpacity(tester), 0);
    await tester.pump(const Duration(seconds: 1));
    expect(dimOpacity(tester), 1);
  });

  testWidgets('a server display leaves an outage to its blanking timer', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      launched: true,
      localDisplay: true,
      idleHost: true,
      preferences: {NowPlayingIdleNotifier.secondsKey: 60},
    );
    await tester.pumpAndSettle();
    expect(h.container.read(kioskProvider).lock, KioskLock.server);
    connectionOf(h).set(ConnectionStatus.reconnecting);
    await tester.pump(const Duration(minutes: 3));
    expect(dimOpacity(tester), 0);
  });

  _Device device(_Harness h) =>
      h.container.read(extDeviceStateStoreProvider.notifier) as _Device;

  testWidgets(
    'the footer follows external volume changes and mutes only on a tap',
    (tester) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.playing),
        volume: _adjustable,
      );
      await tester.pumpAndSettle();
      expect(find.text('40%'), findsOneWidget);
      device(h).setLevel(55);
      await tester.pump(const Duration(seconds: 14));
      expect(find.text('55%'), findsOneWidget);
      expect(h.api.deviceSent, isEmpty);
      await tester.tap(find.byIcon(Icons.volume_up_rounded));
      await tester.pump();
      expect(find.text('0%'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.volume_off_rounded));
      await tester.pump();
      expect(h.api.deviceSent, [
        const DeviceCommand.setVolume(volume: 0),
        const DeviceCommand.setVolume(volume: 55),
      ]);
    },
  );

  testWidgets('a late echo of an earlier level keeps the muted level', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      volume: _adjustable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.volume_down_rounded));
    await tester.pump();
    device(h).setLevel(45);
    await tester.pump();
    device(h).setLevel(0);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.volume_off_rounded));
    await tester.pump();
    expect(h.api.deviceSent, [
      const DeviceCommand.setVolume(volume: 0),
      const DeviceCommand.setVolume(volume: 40),
    ]);
  });

  for (final switchOutput in [false, true]) {
    testWidgets(
      'standby can restore only the muted output (switch output: $switchOutput)',
      (tester) async {
        final h = await _pump(
          tester,
          _queue(PlayerStateType.playing),
          volume: _adjustable,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.volume_down_rounded));
        await tester.pump();
        device(h).setLevel(0);
        h.queue.set(_queue(PlayerStateType.stopped, seq: 2));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(KioskOutputPill));
        await tester.pumpAndSettle();
        if (switchOutput) {
          await tester.tap(find.text('Den'));
          await tester.pumpAndSettle();
          await tester.tap(find.byType(KioskOutputPill));
          await tester.pumpAndSettle();
        }
        expect(find.text('0%'), findsOneWidget);
        expect(h.api.deviceSent, [const DeviceCommand.setVolume(volume: 0)]);
        await tester.tap(find.byIcon(Icons.volume_off_rounded));
        await tester.pump();
        expect(h.api.deviceSent, [
          const DeviceCommand.setVolume(volume: 0),
          if (!switchOutput) const DeviceCommand.setVolume(volume: 40),
        ]);
      },
    );
  }

  testWidgets(
    'a cancelled volume drag returns to the renderer without a write',
    (tester) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.playing),
        volume: _adjustable,
      );
      await tester.pumpAndSettle();
      final bar = find.descendant(
        of: find.byType(KioskVolumeSlider),
        matching: find.byType(AppKeyboardSlider),
      );
      final drag = await tester.startGesture(tester.getCenter(bar));
      await drag.moveBy(const Offset(32, 0));
      await tester.pump();
      expect(h.api.deviceSent, isNotEmpty);
      final sent = h.api.deviceSent.length;
      await drag.cancel();
      device(h).setLevel(22);
      await tester.pumpAndSettle();
      expect(h.api.deviceSent, hasLength(sent));
      expect(find.text('22%'), findsOneWidget);
    },
  );

  testWidgets(
    'footer volume uses the selected device range with touch and keyboard',
    (tester) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.paused),
        volume: DeviceVolume(
          currentVolume: 40,
          maxVolume: 160,
          volumeGain: 0,
          supported: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('25%'), findsOneWidget);
      final slider = find.byType(KioskVolumeSlider);
      final bar = find
          .descendant(of: slider, matching: find.byType(CustomPaint))
          .last;
      final rect = tester.getRect(bar);
      await tester.tapAt(rect.center);
      await tester.pump();
      expect(h.api.deviceSent, [const DeviceCommand.setVolume(volume: 80)]);
      await tester.dragFrom(rect.center, Offset(rect.width * 0.32, 0));
      await tester.pump();
      expect(
        (h.api.deviceSent.last as SetVolumeCommand).volume,
        greaterThan(120),
      );
      final nav = find.descendant(
        of: slider,
        matching: find.byType(AppKeyboardSlider),
      );
      expect(await tabTo(tester, nav), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final previous = (h.api.deviceSent.last as SetVolumeCommand).volume;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(
        (h.api.deviceSent.last as SetVolumeCommand).volume,
        lessThan(previous),
      );
    },
  );

  testWidgets('losing the server closes the output panel and the volume, '
      'which stays away until it is back', (tester) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.paused),
      volume: _adjustable,
    );
    await tester.pumpAndSettle();
    final connection =
        h.container.read(connectionStateProvider.notifier) as _Connection;

    await tester.tap(find.byType(KioskOutputPill));
    await tester.pumpAndSettle();
    expect(openPanel(), findsOneWidget);
    connection.set(ConnectionStatus.reconnecting);
    await tester.pump();
    expect(openPanel(), findsNothing);

    connection.set(ConnectionStatus.connected);
    await tester.pump();
    device(h).setLevel(55);
    await tester.pump();
    expect(find.byType(KioskVolumeSlider), findsOneWidget);
    connection.set(ConnectionStatus.reconnecting);
    await tester.pump();
    expect(find.byType(KioskVolumeSlider), findsNothing);

    device(h).setLevel(60);
    await tester.pump();
    expect(find.byType(KioskVolumeSlider), findsNothing);

    connection.set(ConnectionStatus.connected);
    await tester.pump();
    device(h).setLevel(65);
    await tester.pump();
    expect(find.byType(KioskVolumeSlider), findsOneWidget);
  });

  testWidgets('a fixed-volume output shows no volume control', (tester) async {
    await _pump(tester, _queue(PlayerStateType.paused));
    await tester.pump();
    await tester.tap(find.text('Song 1'));
    await tester.pump();

    expect(find.byType(KioskVolumeSlider), findsNothing);
    expect(find.byIcon(Icons.volume_up_rounded), findsNothing);
    expect(find.byIcon(Icons.volume_down_rounded), findsNothing);
  });

  group('the cover turns the way playback went', () {
    testWidgets('the Pi uses the 3D turn up to 1080p in physical pixels', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.playing),
        launched: true,
        localDisplay: true,
      );
      var index = 0;
      var seq = 1;
      for (final (pixels, density, wipe) in const [
        (Size(1024, 600), 1.0, false),
        (Size(1080, 1920), 1.0, false),
        (Size(1920, 1080), 1.0, false),
        (Size(3840, 2160), 2.0, true), // Same logical layout as 1080p.
        (Size(2560, 1440), 1.0, true),
      ]) {
        tester.view
          ..physicalSize = pixels
          ..devicePixelRatio = density;
        await tester.pumpAndSettle();
        final frame = find.byType(KioskCoverFlow);
        final center = tester.getCenter(frame);
        final previousTitle = find.text('Song ${index + 1}');
        index = 1 - index;
        h.queue.set(_queue(PlayerStateType.playing, index: index, seq: ++seq));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        final covers = find.descendant(
          of: frame,
          matching: find.byType(ProceduralAlbumArt),
        );
        expect(covers, findsNWidgets(2));
        final incoming = tester.getCenter(covers.last);
        expect(
          incoming.dx,
          wipe ? closeTo(center.dx, 0.01) : isNot(closeTo(center.dx, 1)),
          reason: '$pixels at ${density}x',
        );
        expect(previousTitle, findsNothing);
      }
      await tester.pumpAndSettle();
    });

    testWidgets('the local TV wipes inside the cover in both directions', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        _queue(PlayerStateType.playing),
        size: const Size(3840, 2160),
        launched: true,
        localDisplay: true,
      );
      await tester.pumpAndSettle();
      final art = find.descendant(
        of: find.byType(KioskCoverFlow),
        matching: find.byType(ProceduralAlbumArt),
      );
      final cover = tester.getRect(art);
      Rect visible(int track) {
        final region = find.byKey(ValueKey(_track(track).id));
        expect(tester.getRect(region), cover);
        return tester.widget<ClipRect>(region).clipper!.getClip(cover.size);
      }

      for (final (before, after) in [(1, 2), (2, 1)]) {
        h.queue.set(
          _queue(
            PlayerStateType.playing,
            index: after - 1,
            seq: after == 2 ? 2 : 3,
          ),
        );
        await tester.pump();
        expect(find.text('Song $before'), findsNothing);
        final title = find.text('Song $after');
        final start = tester.getTopLeft(title);
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.getTopLeft(title), start);
        final old = visible(before);
        final next = visible(after);
        expect(old.width, closeTo(cover.width / 2, 1));
        expect(next.width, closeTo(cover.width / 2, 1));
        expect(old.overlaps(next), isFalse);
        expect(old.expandToInclude(next), Offset.zero & cover.size);
        expect(old.center.dx < next.center.dx, after > before);
        await tester.pumpAndSettle();
        expect(
          tester.widget<ProceduralAlbumArt>(art).trackId,
          _track(after).id,
        );
      }
    });

    Future<void> showConfinedCover(
      WidgetTester tester,
      String id, {
      String? url,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: MediaQuery(
            data: const MediaQueryData(devicePixelRatio: 1),
            child: KioskCoverFlow(
              trackId: id,
              imageUrl: url,
              size: 240,
              direction: 1,
              confined: true,
            ),
          ),
        ),
      ),
    );

    Future<Completer<ImageInfo>> pendingImage(String url) async {
      final key = await ResizeImage(
        NetworkImage(url),
        width: 240,
      ).obtainKey(ImageConfiguration.empty);
      final decode = Completer<ImageInfo>();
      imageCache.putIfAbsent(
        key,
        () => OneFrameImageStreamCompleter(decode.future),
      );
      addTearDown(() => imageCache.evict(key));
      return decode;
    }

    testWidgets('a slow cover cannot replace the result of a later skip', (
      tester,
    ) async {
      const slow = 'https://art.example/slow.jpg';
      final decode = await pendingImage(slow);
      await showConfinedCover(tester, 'first');
      await showConfinedCover(tester, 'waiting', url: slow);
      await tester.pump(const Duration(seconds: 1));
      final art = find.byType(ProceduralAlbumArt);
      expect(tester.widget<ProceduralAlbumArt>(art).trackId, 'first');
      await showConfinedCover(tester, 'last');
      await tester.pumpAndSettle();
      final image = (await tester.runAsync(() => createTestImage(width: 240)))!;
      decode.complete(ImageInfo(image: image));
      await tester.pumpAndSettle();
      expect(tester.widget<ProceduralAlbumArt>(art).trackId, 'last');
      expect(find.byType(Image), findsNothing);
    });

    testWidgets(
      'a failed cover download reveals the fallback without retrying',
      (tester) async {
        const url = 'https://art.example/missing.jpg';
        final decode = await pendingImage(url);
        await showConfinedCover(tester, 'first');
        await showConfinedCover(tester, 'second', url: url);
        decode.completeError(StateError('Cover unavailable'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ProceduralAlbumArt>(find.byType(ProceduralAlbumArt))
              .trackId,
          'second',
        );
        expect(find.byType(Image), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    PlayQueueState held(int n, int seq) => PlayQueueState(
      playbackState: PlaybackState(
        state: PlayerStateType.playing,
        currentTrack: _track(n),
        index: 0,
      ),
      trackList: const [],
      playbackMode: PlaybackMode.empty,
      seq: seq,
      playbackControl: const PlaybackControl.exclusive(
        pluginId: 'spotify',
        title: 'Spotify Connect',
      ),
    );

    /// Where the newcomer is, mid-swing, against the cover's resting centre.
    Future<double> swing(WidgetTester tester, double centre) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final covers = find.descendant(
        of: find.byType(KioskCoverFlow),
        matching: find.byType(ProceduralAlbumArt),
      );
      final x = tester.getCenter(covers.last).dx - centre;
      await tester.pumpAndSettle();
      return x;
    }

    testWidgets('the cover recedes in proportion on a panel and a 4K TV', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(3840, 2160);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Future<double> arrivingHeight(double side) async {
        Future<void> show(String id) => tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: KioskCoverFlow(
                key: ValueKey(side),
                trackId: id,
                imageUrl: null,
                size: side,
                direction: 1,
              ),
            ),
          ),
        );
        await show('first');
        await tester.pumpAndSettle();
        await show('next');
        await tester.pump(const Duration(milliseconds: 150));
        final cover = find.byType(ProceduralAlbumArt).last;
        return (tester.getBottomLeft(cover) - tester.getTopLeft(cover)).dy /
            side;
      }

      final panel = await arrivingHeight(440);
      final tv = await arrivingHeight(1600);
      expect(panel, inExclusiveRange(0, 1));
      expect(tv, closeTo(panel, 0.001));
    });

    testWidgets('by the queue\'s position', (tester) async {
      final h = await _pump(tester, _queue(PlayerStateType.playing, index: 1));
      final centre = tester.getCenter(find.byType(KioskCoverFlow)).dx;

      h.queue.set(_queue(PlayerStateType.playing, index: 2, seq: 2));
      expect(await swing(tester, centre), greaterThan(0));
      h.queue.set(_queue(PlayerStateType.playing, index: 1, seq: 3));
      expect(await swing(tester, centre), lessThan(0));
    });

    testWidgets('by the viewer\'s skip, where the position cannot tell', (
      tester,
    ) async {
      final h = await _pump(tester, held(1, 1));
      final centre = tester.getCenter(find.byType(KioskCoverFlow)).dx;

      await tester.tap(find.byIcon(Icons.skip_next_rounded));
      h.queue.set(held(2, 2));
      expect(await swing(tester, centre), greaterThan(0));

      await tester.tap(find.byIcon(Icons.skip_previous_rounded));
      h.queue.set(held(1, 3));
      expect(await swing(tester, centre), lessThan(0));
    });
  });

  testWidgets('shuffle and repeat switch the queue\'s playback mode', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(
        PlayerStateType.paused,
        mode: PlaybackMode(
          repeatAll: true,
          repeatSingle: false,
          shuffle: false,
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.shuffle_rounded));
    await tester.tap(find.byIcon(Icons.repeat_rounded));
    expect(h.api.sent, [
      const QueueCommand.setPlaybackMode(
        shuffle: true,
        repeatAll: true,
        repeatSingle: false,
      ),
      // All, then one.
      const QueueCommand.setPlaybackMode(
        shuffle: false,
        repeatAll: false,
        repeatSingle: true,
      ),
    ]);
  });

  testWidgets('a plugin\'s playback takes no shuffle or repeat', (
    tester,
  ) async {
    await _pump(
      tester,
      PlayQueueState(
        playbackState: PlaybackState(
          state: PlayerStateType.playing,
          currentTrack: _track(1),
          index: 0,
        ),
        trackList: const [],
        playbackMode: PlaybackMode.empty,
        seq: 1,
        playbackControl: const PlaybackControl.exclusive(
          pluginId: 'spotify',
          title: 'Spotify Connect',
        ),
      ),
    );

    expect(find.byIcon(Icons.shuffle_rounded), findsNothing);
    expect(find.byIcon(Icons.repeat_rounded), findsNothing);
    expect(find.byIcon(Icons.skip_next_rounded), findsOneWidget);
  });

  testWidgets('a cancelled seek drag never commits a position', (tester) async {
    final h = await _pump(tester, _queue(PlayerStateType.playing));
    final bar = find.byType(KioskProgressBar);
    final drag = await tester.startGesture(tester.getCenter(bar));
    await drag.moveBy(const Offset(72, 0));
    await tester.pump();
    await drag.cancel();
    await tester.pump();
    expect(h.api.sent, isEmpty);
    expect(find.text('1:00'), findsOneWidget);
  });

  testWidgets('tapping along the bar seeks there', (tester) async {
    final h = await _pump(tester, _queue(PlayerStateType.playing));

    final bar = tester.getRect(find.byType(KioskProgressBar));
    await tester.tapAt(Offset(bar.left + bar.width / 4, bar.bottom - 22));
    await tester.pump();

    final seek = h.api.sent.single as SeekCommand;
    expect(seek.positionMs, closeTo(60000, 5));
  });

  testWidgets('launched as a display, the logo shows first, then goes', (
    tester,
  ) async {
    await _pump(tester, _queue(PlayerStateType.playing), launched: true);

    expect(find.byType(KioskSplash), findsOneWidget);
    // Two seconds rising, one holding: still fully up just before the fade.
    await tester.pump(const Duration(milliseconds: 2950));
    expect(find.byType(KioskSplash), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byType(KioskSplash), findsNothing);
  });

  testWidgets('entered from the app, there is no logo', (tester) async {
    await _pump(tester, _queue(PlayerStateType.playing));

    expect(find.byType(KioskSplash), findsNothing);
  });

  testWidgets('entered from the app, the way out is in plain sight', (
    tester,
  ) async {
    final h = await _pump(tester, _queue(PlayerStateType.playing));
    h.container.read(kioskProvider.notifier).enter();

    await tester.tap(find.byIcon(Icons.fullscreen_exit_rounded));
    expect(h.container.read(kioskActiveProvider), isFalse);
  });

  for (final size in const [Size(1024, 600), Size(390, 844), Size(300, 300)]) {
    testWidgets('at ${size.width}x${size.height} the way out is never smaller '
        'than a fingertip', (tester) async {
      await _pump(tester, _queue(PlayerStateType.playing), size: size);
      await tester.pumpAndSettle();

      final button = tester.getSize(
        find
            .ancestor(
              of: find.byIcon(Icons.fullscreen_exit_rounded),
              matching: find.byType(TransportButton),
            )
            .first,
      );
      expect(button.width, greaterThanOrEqualTo(44));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the way out grows with the system text size', (tester) async {
    Future<double> diameter(double textScale) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pump(tester, _queue(PlayerStateType.playing));
      await tester.pumpAndSettle();
      return tester
          .getSize(
            find
                .ancestor(
                  of: find.byIcon(Icons.fullscreen_exit_rounded),
                  matching: find.byType(TransportButton),
                )
                .first,
          )
          .width;
    }

    final plain = await diameter(1);
    expect(await diameter(1.5), closeTo(plain * 1.5, 0.5));
  });

  testWidgets('Escape leaves a display opened from the player', (tester) async {
    final h = await _pump(tester, _queue(PlayerStateType.playing));
    h.container.read(kioskProvider.notifier).enter();
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(h.container.read(kioskActiveProvider), isFalse);
  });

  testWidgets('started by the launch flag, there is no way out', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      launched: true,
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.fullscreen_exit_rounded), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(h.container.read(kioskActiveProvider), isTrue);
  });

  testWidgets('the player\'s button opens the display', (tester) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      home: const Scaffold(body: NowPlayingContent()),
    );

    await tester.tap(find.byIcon(Icons.fullscreen_rounded));
    expect(h.container.read(kioskActiveProvider), isTrue);
  });

  testWidgets('from the phone\'s player sheet, the sheet closes first', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _queue(PlayerStateType.playing),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(
                  body: NowPlayingContent(showOverlayHeader: true),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.fullscreen_rounded));
    await tester.pumpAndSettle();

    expect(find.byType(NowPlayingContent), findsNothing);
    expect(h.container.read(kioskActiveProvider), isTrue);
  });
}
