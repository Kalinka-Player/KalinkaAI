import 'dart:async' show Completer;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/playqueue_events.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/onboarding_provider.dart';
import 'package:kalinka/providers/playback_time_provider.dart';
import 'package:kalinka/providers/shell_nav_provider.dart';
import 'package:kalinka/providers/source_modules_provider.dart';
import 'package:kalinka/providers/url_resolver.dart';
import 'package:kalinka/providers/websocket_provider.dart';
import 'package:kalinka/screens/music_player_screen.dart';
import 'package:kalinka/widgets/mini_player.dart';
import 'package:kalinka/widgets/kalinka_dialog.dart';
import 'package:kalinka/widgets/now_playing_content.dart';
import 'package:kalinka/widgets/playback_error.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'support/server_answer.dart';

class _SettableQueueNotifier extends PlayQueueStateStore {
  _SettableQueueNotifier(this._initial);
  final PlayQueueState _initial;
  @override
  PlayQueueState build() => _initial;
  void set(PlayQueueState s) => state = s;
}

class _FakeConnectionNotifier extends ConnectionStateNotifier {
  @override
  ConnectionStatus build() => ConnectionStatus.connected;
}

class _FakePlaybackTimeNotifier extends PlaybackTimeMsNotifier {
  @override
  int build() => 0;
}

class _FakeApi implements KalinkaPlayerProxy {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Track _track(String id) => Track(
  id: id,
  title: 'Track $id',
  duration: 200000,
  performer: Artist(id: 'a', name: 'Someone'),
);

PlayQueueState _queue({
  required PlayerStateType state,
  required int index,
  String? message,
  required int seq,
}) => PlayQueueState(
  playbackUpdate: PlaybackUpdate.live,
  playbackState: PlaybackState(
    state: state,
    index: index,
    currentTrack: _track('t$index'),
    message: message,
  ),
  trackList: [_track('t0'), _track('t1'), _track('t2')],
  playbackMode: PlaybackMode.empty,
  seq: seq,
);

Future<_SettableQueueNotifier> _pumpScreen(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({
    'Kalinka.host': 'localhost',
    'Kalinka.port': 8080,
    'Kalinka.name': 'Test',
    OnboardingStatusNotifier.sharedPrefOobeComplete: true,
    OnboardingStatusNotifier.sharedPrefCoachMarksShown: true,
  });
  final prefs = await SharedPreferences.getInstance();
  final queueNotifier = _SettableQueueNotifier(
    _queue(state: PlayerStateType.playing, index: 0, seq: 0),
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        kalinkaProxyProvider.overrideWithValue(_FakeApi()),
        playQueueStateStoreProvider.overrideWith(() => queueNotifier),
        connectionStateProvider.overrideWith(() => _FakeConnectionNotifier()),
        serverAnswering('box-1'),
        playbackTimeMsProvider.overrideWith(() => _FakePlaybackTimeNotifier()),
        sourceModulesProvider.overrideWith((ref) => <ModuleInfo>[]),
        // The real family dials a socket and arms a 5s connect timeout that
        // outlives the test; a never-completing future keeps it inert.
        webSocketProvider.overrideWith(
          (ref, path) => Completer<WebSocketChannel>().future,
        ),
        sourceCountProvider.overrideWithValue(1),
        urlResolverProvider.overrideWithValue(UrlResolver('')),
      ],
      child: const MaterialApp(home: MusicPlayerScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return queueNotifier;
}

void main() {
  testWidgets('a track change from the server closes the error popup', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final queue = await _pumpScreen(tester);

    queue.set(
      _queue(
        state: PlayerStateType.error,
        index: 0,
        message: 'Unsupported codec',
        seq: 1,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Unsupported codec'), findsOneWidget);

    // Another client hits "next": the server pushes the new track, playing.
    queue.set(_queue(state: PlayerStateType.playing, index: 1, seq: 2));
    await tester.pumpAndSettle();

    expect(find.text('Unsupported codec'), findsNothing);
    expect(find.text('Playback error'), findsNothing);
  });

  testWidgets('recovering on the same track closes the error popup', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final queue = await _pumpScreen(tester);

    queue.set(
      _queue(
        state: PlayerStateType.error,
        index: 0,
        message: 'Network down',
        seq: 1,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Playback error'), findsOneWidget);

    queue.set(_queue(state: PlayerStateType.playing, index: 0, seq: 2));
    await tester.pumpAndSettle();

    expect(find.text('Playback error'), findsNothing);
  });

  testWidgets('the queue reports the failure in its header and on the row', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final queue = await _pumpScreen(tester);
    ProviderScope.containerOf(tester.element(find.byType(MusicPlayerScreen)))
        .read(playerViewProvider.notifier)
        .show(PlayerView.queue);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.error_outline), findsNothing);

    queue.set(
      _queue(
        state: PlayerStateType.error,
        index: 0,
        message: 'Unsupported codec',
        seq: 1,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text("CAN'T PLAY"), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsWidgets);

    // The marker outlives the popup: another client skips on, the row the
    // user just watched fail stays flagged.
    queue.set(_queue(state: PlayerStateType.playing, index: 1, seq: 2));
    await tester.pumpAndSettle();

    expect(find.text('Playback error'), findsNothing);
    expect(find.byIcon(Icons.error_outline), findsWidgets);
    expect(find.byTooltip('Unsupported codec'), findsOneWidget);
  });

  testWidgets('a second error on a new track replaces the popup', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final queue = await _pumpScreen(tester);

    queue.set(
      _queue(
        state: PlayerStateType.error,
        index: 0,
        message: 'Unsupported codec',
        seq: 1,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Unsupported codec'), findsOneWidget);

    queue.set(
      _queue(
        state: PlayerStateType.error,
        index: 1,
        message: 'File not found',
        seq: 2,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Unsupported codec'), findsNothing);
    expect(find.text('File not found'), findsOneWidget);
    expect(find.text('Playback error'), findsOneWidget);
  });

  const reason =
      'The audio device may be disconnected. Check its power and cable, then try again.';
  final failure = _queue(
    state: PlayerStateType.error,
    index: 0,
    message: 'Internal error: Poll error',
    seq: 1,
  );
  final popup = find.byType(PlaybackErrorPopup);
  final badge = find.byKey(const ValueKey('playback-error-badge'));

  testWidgets(
    'report keeps the failed play after stop and a subsequent retry',
    (tester) async {
      final queue = await _pumpScreen(tester);
      final playing = _queue(state: PlayerStateType.playing, index: 0, seq: 0);
      playing.playbackState.playId = 'private-play-id';
      playing.playbackState.audioInfo = AudioInfo(
        sampleFormat: 'DSD',
        sampleRate: 2822400,
        output: const OutputInfo(
          sampleRate: 176400,
          signalPath: SignalPath(
            steps: [SignalStep(kind: 'dsd_to_pcm', summary: 'Private preset')],
          ),
        ),
      );
      queue.set(playing);
      queue.set(failure);
      queue.set(_queue(state: PlayerStateType.stopped, index: 0, seq: 2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Report problem'));
      await tester.pumpAndSettle();
      expect(popup, findsNothing);
      expect(
        find.text('Playback failed with an audio device poll error.'),
        findsOneWidget,
      );
      final retry = _queue(state: PlayerStateType.playing, index: 1, seq: 3);
      retry.playbackState.audioInfo = AudioInfo(sampleRate: 48000);
      queue.set(retry);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Review report'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review report'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Signal path · dsd_to_pcm'), findsOneWidget);
      expect(find.textContaining('176400 Hz'), findsOneWidget);
      expect(find.textContaining('Private preset'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Playback and audio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('App and controls'));
      await tester.pumpAndSettle();
      expect(find.text('Not sure'), findsOneWidget);
      await tester.ensureVisible(find.text('Review report'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review report'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Signal path'), findsNothing);
      expect(find.textContaining('48000 Hz'), findsNothing);
      expect(find.textContaining('Observed at'), findsNothing);
    },
  );

  testWidgets(
    'dismiss, navigate and reconnect without reporting an old failure again',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final queue = await _pumpScreen(tester);
      queue.set(failure);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Dismiss playback error'));
      await tester.pumpAndSettle();
      expect(popup, findsNothing);
      expect(badge, findsOneWidget);
      expect(find.byTooltip(reason), findsOneWidget);

      for (final destination in ['configuration', 'home']) {
        await tester.tap(find.byKey(ValueKey('navigation-$destination')));
        await tester.pumpAndSettle();
        expect(popup, findsNothing);
      }

      queue.set(PlayQueueState.empty);
      await tester.pumpAndSettle();
      queue.set(
        PlayQueueState.empty.apply(
          PlayQueueEvent.replayEvent(
            state: failure,
            serverTimeNs: 100,
            seq: 12,
          ),
          101,
        ),
      );
      await tester.pumpAndSettle();
      expect(popup, findsNothing);
      expect(find.byTooltip(reason), findsOneWidget);
      // A duplicate state update is still the same failure.
      queue.set(failure);
      await tester.pumpAndSettle();
      expect(popup, findsNothing);
      queue.set(_queue(state: PlayerStateType.buffering, index: 0, seq: 13));
      await tester.pump();
      queue.set(failure);
      await tester.pumpAndSettle();
      expect(popup, findsOneWidget);
    },
  );

  testWidgets(
    'phone playback error opens a page and Back preserves the edited report',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final queue = await _pumpScreen(tester);
      queue.set(failure);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Report problem'));
      await tester.pumpAndSettle();
      expect(find.byType(KalinkaDialog), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(
        find.text('Playback failed with an audio device poll error.'),
        findsOneWidget,
      );
      const description = 'First line\nPlayback stopped during the transition.';
      await tester.enterText(find.byType(TextField), description);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Report details'));
      await tester.pumpAndSettle();
      expect(find.text('Last 5 minutes'), findsOneWidget);
      await tester.tap(find.text('Playback and audio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('App and controls'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Review report'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review report'));
      await tester.pumpAndSettle();
      expect(find.byType(KalinkaDialog), findsNothing);
      expect(find.textContaining('KalinkaAI'), findsOneWidget);
      expect(find.textContaining('Observed at'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('settings-back')));
      await tester.pumpAndSettle();
      expect(find.text(description), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MiniPlayer), findsOneWidget);
      expect(find.text('Report details'), findsNothing);
    },
  );

  testWidgets(
    'phone popup follows Play into Now Playing without restarting its timer',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final queue = await _pumpScreen(tester);
      final start = tester.binding.clock.now();
      queue.set(failure);
      await tester.pumpAndSettle();
      void expectAbovePlay(Finder surface) {
        final play = find.descendant(
          of: surface,
          matching: find.byType(PlaybackErrorAnchor),
        );
        final disc = tester.getRect(play);
        final card = tester.getRect(popup);
        expect(
          find.descendant(
            of: popup,
            matching: find.byIcon(Icons.warning_rounded),
          ),
          findsOneWidget,
        );
        expect(card.bottom, lessThan(disc.top));
        expect(disc.center.dx, inInclusiveRange(card.left, card.right));
        expect(play.hitTestable(), findsOneWidget);
      }

      expectAbovePlay(find.byType(MiniPlayer));
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      expect(popup, findsOneWidget);
      expectAbovePlay(find.byType(NowPlayingContent));
      await tester.pump(
        const Duration(milliseconds: 4999) -
            tester.binding.clock.now().difference(start),
      );
      expect(popup, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(popup, findsNothing);
      final player = find.byType(NowPlayingContent);
      expect(find.descendant(of: player, matching: badge), findsOneWidget);
      final target = find.descendant(
        of: player,
        matching: find.byTooltip(reason),
      );
      expect(target, findsOneWidget);
      await tester.longPress(target);
      await tester.pumpAndSettle();
      expect(find.text(reason), findsOneWidget);
      queue.set(_queue(state: PlayerStateType.playing, index: 0, seq: 2));
      await tester.pumpAndSettle();
      expect(badge, findsNothing);
      expect(find.byTooltip(reason), findsNothing);
    },
  );
}
