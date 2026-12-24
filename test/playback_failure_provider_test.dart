import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/playqueue_events.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/playback_failure_provider.dart';

// The server only marks a track `unavailable` when a plugin can't produce a
// URL. Everything else surfaces as a transient error state, so the app has to
// remember which track it was for the queue to keep showing it.

class _SettableQueueNotifier extends PlayQueueStateStore {
  @override
  PlayQueueState build() => _state(state: null, index: 0);

  void set(PlayQueueState s) => state = s;
}

Track _track(String id) => Track(
  id: id,
  title: 'Track $id',
  duration: 100,
  performer: Artist(id: 'a', name: 'Someone'),
);

PlayQueueState _state({
  required PlayerStateType? state,
  required int index,
  List<Track>? tracks,
}) => PlayQueueState(
  playbackUpdate: PlaybackUpdate.live,
  playbackState: PlaybackState(
    state: state,
    index: index,
    currentTrack: _track('t$index'),
  ),
  trackList: tracks ?? [_track('t0'), _track('t1')],
  playbackMode: PlaybackMode.empty,
  seq: 0,
);

void main() {
  late ProviderContainer container;
  late _SettableQueueNotifier queue;

  setUp(() {
    queue = _SettableQueueNotifier();
    container = ProviderContainer(
      overrides: [playQueueStateStoreProvider.overrideWith(() => queue)],
    );
    // Instantiate the notifier so its listener is armed before the first
    // state change — the app does the same from MusicPlayerScreen.
    container.read(playbackFailuresProvider);
    addTearDown(container.dispose);
  });

  test('remembers the track that failed', () {
    queue.set(_state(state: PlayerStateType.error, index: 0));
    expect(container.read(playbackFailuresProvider).tracks, {
      't0': 'This track couldn’t be played.',
    });
  });

  test('a cleared play ID recovers details only from the failed play', () {
    final playing = _state(state: PlayerStateType.playing, index: 0);
    playing.playbackState
      ..playId = 'first'
      ..audioInfo = AudioInfo(sampleRate: 96000);
    final clipped = playing.apply(
      const PlayQueueEvent.playbackEvent(
        kind: 'clipping',
        details: {'clipped_samples': 12},
        playId: 'first',
        seq: 1,
      ),
      0,
    );
    Map<String, String> fail({
      int index = 0,
      String? playId,
      bool switchRenderer = false,
    }) {
      queue.set(playing);
      queue.set(clipped);
      if (switchRenderer) {
        queue.set(
          clipped.apply(
            const PlayQueueEvent.currentRendererChanged(
              rendererId: 'other',
              seq: 2,
            ),
            0,
          ),
        );
      }
      queue.set(
        container
            .read(playQueueStateStoreProvider)
            .apply(
              PlayQueueEvent.playbackStateChanged(
                state: PlaybackState(
                  state: PlayerStateType.error,
                  index: index,
                  playId: playId,
                ),
                seq: 3,
              ),
              0,
            ),
      );
      return container.read(playbackFailuresProvider).incident!.details;
    }

    expect(fail(), {'Decoded audio': '96000 Hz', 'Clipped samples': '12'});
    expect(fail(index: 1), isEmpty);
    expect(fail(playId: 'second'), isEmpty);
    expect(fail(switchRenderer: true), isEmpty);
  });

  test('keeps the mark once playback moves to another track', () {
    queue.set(_state(state: PlayerStateType.error, index: 0));
    queue.set(_state(state: PlayerStateType.playing, index: 1));

    expect(container.read(playbackFailuresProvider).tracks, {
      't0': 'This track couldn’t be played.',
    });
  });

  test('clears the mark when the same track plays', () {
    queue.set(_state(state: PlayerStateType.error, index: 0));
    queue.set(_state(state: PlayerStateType.playing, index: 0));

    expect(container.read(playbackFailuresProvider).tracks, isEmpty);
  });

  test('a pause does not clear the mark', () {
    queue.set(_state(state: PlayerStateType.error, index: 0));
    queue.set(_state(state: PlayerStateType.paused, index: 0));

    expect(container.read(playbackFailuresProvider).tracks, {
      't0': 'This track couldn’t be played.',
    });
  });

  test('emptying the queue drops every mark', () {
    queue.set(_state(state: PlayerStateType.error, index: 0));
    queue.set(_state(state: PlayerStateType.stopped, index: 0, tracks: []));

    expect(container.read(playbackFailuresProvider).tracks, isEmpty);
  });

  test(
    'a normal stop cannot revive the failure of a previously skipped track',
    () {
      queue.set(_state(state: PlayerStateType.error, index: 0));
      queue.set(_state(state: PlayerStateType.playing, index: 1));
      queue.set(_state(state: PlayerStateType.stopped, index: 0));

      final failures = container.read(playbackFailuresProvider);
      expect(failures.current, isNull);
      expect(failures.visible, isFalse);
      expect(failures.tracks, contains('t0'));
    },
  );

  test('a stop on the failed item keeps its reason until a new attempt', () {
    queue.set(_state(state: PlayerStateType.error, index: 1));
    queue.set(_state(state: PlayerStateType.stopped, index: 1));
    expect(container.read(playbackErrorNoticeProvider), isTrue);
    container.read(playbackFailuresProvider.notifier).dismiss();
    expect(container.read(playbackFailuresProvider).current, isNotNull);

    queue.set(_state(state: PlayerStateType.buffering, index: 1));
    expect(container.read(playbackFailuresProvider).current, isNull);
    queue.set(_state(state: PlayerStateType.error, index: 1));
    expect(container.read(playbackErrorNoticeProvider), isTrue);
  });

  test('replayed errors cannot move to a different track during an edit', () {
    final failed = PlayQueueState.empty.apply(
      PlayQueueEvent.replayEvent(
        state: _state(state: PlayerStateType.error, index: 0),
        serverTimeNs: 0,
        seq: 1,
      ),
      0,
    );
    queue.set(failed);
    expect(container.read(playbackErrorNoticeProvider), isFalse);
    expect(container.read(playbackFailuresProvider).current, isNotNull);

    final edited = failed.apply(
      const PlayQueueEvent.tracksRemoved(indices: [0], seq: 2),
      10,
    );
    queue.set(edited);
    final failures = container.read(playbackFailuresProvider);
    expect(failures.current, isNull);
    expect(failures.visible, isFalse);
    expect(failures.tracks, isNot(contains('t1')));
    queue.set(
      edited.apply(
        PlayQueueEvent.playbackStateChanged(
          state: PlaybackState(state: PlayerStateType.error, index: 0),
          seq: 3,
        ),
        20,
      ),
    );
    expect(container.read(playbackErrorNoticeProvider), isTrue);
    expect(container.read(playbackFailuresProvider).tracks, contains('t1'));
  });

  test('a streaming plugin does not mark a track in the queue', () {
    final plugin = _state(state: PlayerStateType.playing, index: 0).apply(
      const PlayQueueEvent.playbackControlChanged(
        control: PlaybackControl.exclusive(pluginId: 'radio', title: 'Radio'),
        seq: 1,
      ),
      0,
    );
    queue.set(plugin);
    queue.set(
      plugin.apply(
        PlayQueueEvent.playbackStateChanged(
          state: PlaybackState(
            state: PlayerStateType.error,
            message: 'Stream failed',
          ),
          seq: 2,
        ),
        1,
      ),
    );
    expect(container.read(playbackFailuresProvider).current, 'Stream failed');
    expect(container.read(playbackFailuresProvider).tracks, isEmpty);
  });
}
