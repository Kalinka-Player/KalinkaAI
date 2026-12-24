import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import '../data_model/playqueue_events.dart';
import '../data_model/problem_report.dart';
import '../utils/renderer_fault_text.dart';
import 'app_state_provider.dart';
import 'renderer_host_provider.dart' show rendererIdentityProvider;
import 'renderer_provider.dart';

/// Only the current failure belongs on Play and the kiosk. The queue keeps
/// older reasons by track id until a successful retry or an empty queue.
typedef PlaybackFailures = ({
  String? current,
  ReportIncident? incident,
  bool visible,
  Map<String, String> tracks,
});

final playbackFailuresProvider =
    NotifierProvider<PlaybackFailuresNotifier, PlaybackFailures>(
      PlaybackFailuresNotifier.new,
    );

final currentPlaybackFailedProvider = playbackFailuresProvider.select(
  (failures) => failures.current != null,
);

final playbackErrorNoticeProvider = playbackFailuresProvider.select(
  (failures) => failures.visible,
);

final playbackErrorMessageProvider = Provider<String?>((ref) {
  final message = ref.watch(playbackFailuresProvider.select((s) => s.current));
  return message == null ? null : ref.watch(playbackErrorTextProvider(message));
});

/// Resolve stored messages when displayed so a renderer list that arrives
/// after the queue snapshot can still supply the friendly output names.
final playbackErrorTextProvider = Provider.autoDispose.family<String, String>((
  ref,
  message,
) {
  final renderers = ref.watch(rendererListProvider.select((s) => s.renderers));
  if (renderers.isEmpty) return message;
  final ownId = ref.watch(rendererIdentityProvider).value?.rendererId;
  return nameRenderersIn(message, {
    for (final r in renderers)
      r.rendererId: rendererDisplayName(r, isSelf: r.rendererId == ownId),
  });
});

class PlaybackFailuresNotifier extends Notifier<PlaybackFailures> {
  Timer? _timer;
  bool _hasPlaybackSnapshot = true;

  @override
  PlaybackFailures build() {
    ref.onDispose(() => _timer?.cancel());
    ref.listen(playQueueStateStoreProvider, _update);
    // A screen opened on a failed track starts with the badge alone.
    final queue = ref.read(playQueueStateStoreProvider);
    final message = _message(queue);
    final id = queue.nowPlayingTrack?.id;
    return (
      current: message,
      incident: null,
      visible: false,
      tracks: {
        if (message != null && id != null && !queue.playbackControl.isExclusive)
          id: message,
      },
    );
  }

  static String? _message(PlayQueueState queue) =>
      queue.playbackState.state == PlayerStateType.error
      ? playbackFaultText(queue.playbackState.message)
      : null;

  void _update(PlayQueueState? previous, PlayQueueState next) {
    final id = next.nowPlayingTrack?.id;
    final exclusive = next.playbackControl.isExclusive;
    final sameTrack =
        previous != null &&
        previous.playbackControl.pluginId == next.playbackControl.pluginId &&
        previous.nowPlayingTrack?.id == id;
    final status = next.playbackState.state;
    final update = next.playbackUpdate;
    // A renderer switch or queue edit can keep the old playback state
    // until the new output sends its first report.
    final lastPlayback = _hasPlaybackSnapshot ? previous : null;
    _hasPlaybackSnapshot =
        update != null ||
        (_hasPlaybackSnapshot &&
            sameTrack &&
            previous.currentRendererId == next.currentRendererId);
    var tracks = state.tracks;
    if (next.trackList.isEmpty && tracks.isNotEmpty) tracks = const {};

    // Queue edits can remove the current track, but they cannot transfer
    // its error to the next row or start a new countdown.
    if (update == null && sameTrack && status == previous.playbackState.state) {
      if (!identical(tracks, state.tracks)) {
        state = (
          current: state.current,
          incident: state.incident,
          visible: state.visible,
          tracks: tracks,
        );
      }
      return;
    }

    final message = update == null ? null : _message(next);
    if (!exclusive && id != null && update != null) {
      if (message != null && tracks[id] != message) {
        tracks = {...tracks, id: message};
      } else if (status == PlayerStateType.playing && tracks.containsKey(id)) {
        tracks = {...tracks}..remove(id);
      }
    }

    if (update == PlaybackUpdate.live && sameTrack && state.current != null) {
      // Some outputs follow the error with a stop. Keep that incident on
      // Play, without looking up a historical failure for this track.
      if (status == PlayerStateType.stopped) return;
      if (previous.playbackState.state == PlayerStateType.error &&
          message == state.current) {
        return;
      }
    }

    _timer?.cancel();
    final visible = update == PlaybackUpdate.live && message != null;
    if (visible) _timer = Timer(const Duration(seconds: 5), dismiss);
    state = (
      current: message,
      incident: visible
          ? ReportIncident.playback(next, previous: lastPlayback)
          : null,
      visible: visible,
      tracks: tracks,
    );
  }

  void dismiss() {
    _timer?.cancel();
    state = (
      current: state.current,
      incident: state.incident,
      visible: false,
      tracks: state.tracks,
    );
  }
}
