import 'dart:async' show scheduleMicrotask;

import 'package:flutter_riverpod/flutter_riverpod.dart'
    show
        AsyncValueExtensions,
        Notifier,
        NotifierProvider,
        Provider,
        ProviderListenableSelect;

import '../data_model/data_model.dart' show PlaybackState, PlayerStateType;
import '../data_model/ext_device_events.dart';
import '../data_model/playqueue_events.dart'
    show PlaybackErrorEvent, PlayQueueState, PlayQueueEvent, TrackMovedEvent;
import '../providers/connection_state_provider.dart'
    show ConnectionStatus, connectionStateProvider;
import '../providers/monotonic_clock_provider.dart' show monotonicClockProvider;
import '../providers/toast_provider.dart' show toastProvider;
import '../providers/wire_event_provider.dart'
    show playQueueEventBusProvider, extDeviceEventBusProvider;

import 'package:logger/logger.dart';

final logger = Logger();

class PlayQueueStateStore extends Notifier<PlayQueueState> {
  /// Tracks moves issued by this client that have not yet been confirmed by
  /// the server.  When the matching `track_moved` event arrives we consume
  /// the pending entry and skip re-applying the move (it was already applied
  /// optimistically), preventing a double-move.
  final List<({int from, int to})> _pendingMoves = [];
  bool _disposed = false;

  @override
  PlayQueueState build() {
    state = PlayQueueState.empty;
    _disposed = false;
    ref.onDispose(() => _disposed = true);

    ref.listen(playQueueEventBusProvider, (prev, next) {
      next.when(
        data: (PlayQueueEvent event) {
          final timestamp = ref
              .read(monotonicClockProvider)
              .elapsedMilliseconds;
          scheduleMicrotask(() {
            if (_disposed) return;
            if (event is PlaybackErrorEvent) {
              ref
                  .read(toastProvider.notifier)
                  .show(event.message, isError: true);
              return;
            }
            if (event is TrackMovedEvent) {
              final idx = _pendingMoves.indexWhere(
                (m) => m.from == event.fromIndex && m.to == event.toIndex,
              );
              if (idx != -1) {
                // Our own move — already applied optimistically. Just sync seq.
                _pendingMoves.removeAt(idx);
                state = state.copyWith(seq: event.seq);
                return;
              }
            }
            state = state.apply(event, timestamp);
          });
        },
        loading: () => scheduleMicrotask(_disconnected),
        error: (Object error, StackTrace stackTrace) {
          logger.e('Error occurred: $error', stackTrace: stackTrace);
          scheduleMicrotask(_disconnected);
        },
      );
    });

    return state;
  }

  void _disconnected() {
    if (_disposed) return;
    _pendingMoves.clear();
    // A reconnect to the same play keeps what was reported in it.
    state = PlayQueueState.empty.copyWith(
      playbackEvents: state.playbackEvents,
      seq: 0,
    );
  }

  static int _remapIndex(int idx, int from, int to) {
    if (idx == from) return to;
    if (from < to) {
      if (from < idx && idx <= to) return idx - 1;
    } else {
      if (to <= idx && idx < from) return idx + 1;
    }
    return idx;
  }

  static int _clampPlaybackIndex(int index, int trackCount) {
    if (trackCount <= 0) return 0;
    if (index < 0) return 0;
    final maxIndex = trackCount - 1;
    if (index > maxIndex) return maxIndex;
    return index;
  }

  void optimisticallyReorder(int oldIndex, int newIndex) {
    final list = [...state.trackList];
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    _pendingMoves.add((from: oldIndex, to: newIndex));
    final oldPlaybackIndex = state.playbackState.index ?? 0;
    final remappedPlaybackIndex = _remapIndex(
      oldPlaybackIndex,
      oldIndex,
      newIndex,
    );
    final normalizedPlaybackIndex = _clampPlaybackIndex(
      remappedPlaybackIndex,
      list.length,
    );
    final newPlaybackState = normalizedPlaybackIndex != oldPlaybackIndex
        ? state.playbackState.copyWithFields(index: normalizedPlaybackIndex)
        : state.playbackState;
    state = state.copyWith(
      trackList: list,
      playbackState: newPlaybackState,
      seq: state.seq,
    );
  }
}

class ExtDeviceStateStore extends Notifier<ExtDeviceState> {
  bool _disposed = false;

  @override
  ExtDeviceState build() {
    state = ExtDeviceState.empty;
    _disposed = false;
    ref.onDispose(() => _disposed = true);

    ref.listen(extDeviceEventBusProvider, (prev, next) {
      next.when(
        data: (ExtDeviceEvent event) {
          scheduleMicrotask(() {
            if (_disposed) return;
            state = state.apply(event);
          });
        },
        loading: () {
          scheduleMicrotask(() {
            if (_disposed) return;
            state = ExtDeviceState.empty;
          });
        },
        error: (Object error, StackTrace stackTrace) {
          logger.e('Error occurred: $error', stackTrace: stackTrace);
          scheduleMicrotask(() {
            if (_disposed) return;
            state = ExtDeviceState.empty;
          });
        },
      );
    });

    return state;
  }
}

final playQueueStateStoreProvider =
    NotifierProvider<PlayQueueStateStore, PlayQueueState>(
      () => PlayQueueStateStore(),
    );

final extDeviceStateStoreProvider =
    NotifierProvider<ExtDeviceStateStore, ExtDeviceState>(
      () => ExtDeviceStateStore(),
    );

final playerStateProvider = Provider(
  (ref) =>
      ref.watch(playQueueStateStoreProvider.select((s) => s.playbackState)),
);

/// The player state the connected server reported. Null while it is not
/// connected, and after connecting until its first report: what it said
/// before may be stale, or another server's.
final livePlayerStateProvider =
    NotifierProvider<_LivePlayerState, PlayerStateType?>(_LivePlayerState.new);

class _LivePlayerState extends Notifier<PlayerStateType?> {
  PlaybackState? _stale;

  @override
  PlayerStateType? build() {
    final playback = ref.watch(playerStateProvider);
    if (ref.watch(connectionStateProvider) != ConnectionStatus.connected) {
      _stale = playback;
      return null;
    }
    if (identical(playback, _stale)) return null;
    _stale = null;
    return playback.state;
  }
}

/// Whether [state] holds a display awake: anything but paused, stopped or no
/// live report.
bool keepsDisplayAwake(PlayerStateType? state) =>
    state != null &&
    state != PlayerStateType.paused &&
    state != PlayerStateType.stopped;

/// Whether going from [previous] to [next] is the connected server changing
/// its state, not the server being lost or its first report after coming back.
bool isServerChange(PlayerStateType? previous, PlayerStateType? next) =>
    previous != null && next != null;

/// What the current renderer reported happening in the play the state names:
/// the latest details of each kind. Events of other plays rebuild nothing.
final playbackEventsProvider = Provider(
  (ref) => ref.watch(
    playQueueStateStoreProvider.select((s) => s.currentPlaybackEvents),
  ),
);

/// Whether the queue drives the output, or a plugin plays exclusively.
final playbackControlProvider = Provider(
  (ref) =>
      ref.watch(playQueueStateStoreProvider.select((s) => s.playbackControl)),
);

final playQueueProvider = Provider(
  (ref) => ref.watch(playQueueStateStoreProvider.select((s) => s.trackList)),
);

final volumeStateProvider = Provider(
  (ref) => ref.watch(extDeviceStateStoreProvider.select((s) => s.volume)),
);

/// Volume belongs to the renderer, and only playback holds one.
final playbackHoldsVolumeProvider = Provider<bool>((ref) {
  final state = ref.watch(playerStateProvider.select((s) => s.state));
  return state == PlayerStateType.playing ||
      state == PlayerStateType.buffering ||
      state == PlayerStateType.paused;
});

/// Whether the output's volume can be set: playback holds it and the device
/// reports a range. A device delegated to a module that is not loaded reads
/// as supported with no range, and its renderer plays at fixed full output.
final volumeAvailableProvider = Provider<bool>((ref) {
  final controllable = ref.watch(
    volumeStateProvider.select((v) => v.supported && v.maxVolume > 0),
  );
  return controllable && ref.watch(playbackHoldsVolumeProvider);
});

final playbackModeProvider = Provider(
  (ref) => ref.watch(playQueueStateStoreProvider.select((s) => s.playbackMode)),
);

// Queue expansion state
class QueueExpansionNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
  void expand() => state = true;
  void collapse() => state = false;
}

final queueExpansionProvider = NotifierProvider<QueueExpansionNotifier, bool>(
  QueueExpansionNotifier.new,
);
