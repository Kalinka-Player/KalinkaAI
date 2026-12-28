import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/playqueue_events.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';

class _Queue extends PlayQueueStateStore {
  _Queue(this._initial);
  final PlayQueueState _initial;

  @override
  PlayQueueState build() => _initial;

  void set(PlayQueueState next) => state = next;
}

class _Connection extends ConnectionStateNotifier {
  _Connection(this._status);
  final ConnectionStatus _status;

  @override
  ConnectionStatus build() => _status;

  void set(ConnectionStatus next) => state = next;
}

PlayQueueState _queue(PlayerStateType state) => PlayQueueState(
  playbackState: PlaybackState(state: state),
  trackList: const [],
  playbackMode: PlaybackMode.empty,
  seq: 1,
);

typedef _Harness = ({
  ProviderContainer container,
  _Queue queue,
  _Connection connection,
});

_Harness _container(PlayerStateType state, ConnectionStatus status) {
  final queue = _Queue(_queue(state));
  final connection = _Connection(status);
  final container = ProviderContainer(
    overrides: [
      playQueueStateStoreProvider.overrideWith(() => queue),
      connectionStateProvider.overrideWith(() => connection),
    ],
  );
  addTearDown(container.dispose);
  return (container: container, queue: queue, connection: connection);
}

void main() {
  test('connected, it is the state the server reports', () {
    final h = _container(PlayerStateType.playing, ConnectionStatus.connected);
    expect(h.container.read(livePlayerStateProvider), PlayerStateType.playing);
    h.queue.set(_queue(PlayerStateType.paused));
    expect(h.container.read(livePlayerStateProvider), PlayerStateType.paused);
  });

  for (final status in [
    ConnectionStatus.none,
    ConnectionStatus.connecting,
    ConnectionStatus.reconnecting,
    ConnectionStatus.offline,
  ]) {
    test('${status.name}, the last state reported is not live', () {
      final h = _container(PlayerStateType.playing, status);
      expect(h.container.read(livePlayerStateProvider), isNull);
    });
  }

  test('back from an outage, it waits for the server\'s first report', () {
    final h = _container(PlayerStateType.playing, ConnectionStatus.connected);
    expect(h.container.read(livePlayerStateProvider), PlayerStateType.playing);
    h.connection.set(ConnectionStatus.reconnecting);
    expect(h.container.read(livePlayerStateProvider), isNull);
    h.connection.set(ConnectionStatus.connected);
    expect(h.container.read(livePlayerStateProvider), isNull);
    h.queue.set(_queue(PlayerStateType.playing));
    expect(h.container.read(livePlayerStateProvider), PlayerStateType.playing);
  });

  test('a queue emptied while away stays not live until the replay', () {
    final h = _container(PlayerStateType.playing, ConnectionStatus.connected);
    expect(h.container.read(livePlayerStateProvider), PlayerStateType.playing);
    h.connection.set(ConnectionStatus.reconnecting);
    expect(h.container.read(livePlayerStateProvider), isNull);
    h.queue.set(PlayQueueState.empty);
    expect(h.container.read(livePlayerStateProvider), isNull);
    h.connection.set(ConnectionStatus.connected);
    expect(h.container.read(livePlayerStateProvider), isNull);
    h.queue.set(_queue(PlayerStateType.stopped));
    expect(h.container.read(livePlayerStateProvider), PlayerStateType.stopped);
  });

  test('only playback other than paused or stopped keeps a display awake', () {
    expect(keepsDisplayAwake(null), isFalse);
    expect(keepsDisplayAwake(PlayerStateType.paused), isFalse);
    expect(keepsDisplayAwake(PlayerStateType.stopped), isFalse);
    expect(keepsDisplayAwake(PlayerStateType.playing), isTrue);
    expect(keepsDisplayAwake(PlayerStateType.buffering), isTrue);
    expect(keepsDisplayAwake(PlayerStateType.error), isTrue);
  });
}
