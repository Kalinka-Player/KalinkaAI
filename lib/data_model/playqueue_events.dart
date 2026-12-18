import 'package:freezed_annotation/freezed_annotation.dart';

import '../data_model/data_model.dart';
import 'storage.dart';
import 'receiver_control.dart';

part 'playqueue_events.freezed.dart';
part 'playqueue_events.g.dart';

// To regenerate code, run:
// dart run build_runner build --delete-conflicting-outputs

/// Custom converter for EntityId that handles string serialization
class EntityIdConverter implements JsonConverter<EntityId, String> {
  const EntityIdConverter();

  @override
  EntityId fromJson(String json) {
    return EntityId.fromString(json);
  }

  @override
  String toJson(EntityId object) {
    return 'kalinka:${object.source}:${object.type.toValue()}:${object.id}';
  }
}

/// How the server delivered the playback state in this update.
enum PlaybackUpdate { live, replay }

/// Immutable state for a play queue.
@JsonSerializable()
class PlayQueueState {
  final PlaybackState playbackState;
  final List<Track> trackList;
  final PlaybackMode playbackMode;
  final int seq;

  /// Null for queue edits and other events that carry no playback report.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final PlaybackUpdate? playbackUpdate;

  /// Renderer topology as the replay reported it. Null on a server that
  /// predates the renderer events — distinct from [], which is a server
  /// saying "no renderers".
  @JsonKey(includeToJson: false)
  final List<RendererInfo>? renderers;
  @JsonKey(includeToJson: false)
  final String? currentRendererId;
  @JsonKey(includeToJson: false)
  final String? selectedRendererId;

  /// Whether the queue drives the output, or a plugin plays exclusively.
  @JsonKey(includeToJson: false, fromJson: PlaybackControl.fromJson)
  final PlaybackControl playbackControl;

  /// The module listing as the replay reported it. Null on a server before
  /// API 0.19, where `GET /server/modules` is the only source.
  @JsonKey(includeToJson: false)
  final ModulesAndDevices? modules;
  @JsonKey(includeToJson: false)
  final ReceiversSnapshot? receivers;

  /// Whether the server's Keep playing is on: the queue reaching its last
  /// track is then carried on with tracks like the ones queued. Null from a
  /// server without the setting (before API 0.27).
  @JsonKey(includeToJson: false)
  final bool? keepPlaying;

  /// What the current renderer reported happening in each play, taken in
  /// wire order with the states that name the plays. No replay carries them.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final PlaybackEvents playbackEvents;

  const PlayQueueState({
    required this.playbackState,
    required this.trackList,
    required this.playbackMode,
    required this.seq,
    this.playbackUpdate,
    this.renderers,
    this.currentRendererId,
    this.selectedRendererId,
    this.playbackControl = const PlaybackControl.queue(),
    this.modules,
    this.receivers,
    this.keepPlaying,
    this.playbackEvents = PlaybackEvents.none,
  });

  static final PlayQueueState empty = PlayQueueState(
    playbackState: PlaybackState.empty,
    trackList: <Track>[],
    playbackMode: PlaybackMode.empty,
    seq: 0,
  );

  PlayQueueState copyWith({
    PlaybackState? playbackState,
    PlaybackUpdate? playbackUpdate,
    List<Track>? trackList,
    PlaybackMode? playbackMode,
    ModulesAndDevices? modules,
    ReceiversSnapshot? receivers,
    bool? keepPlaying,
    PlaybackEvents? playbackEvents,
    required int seq,
  }) => PlayQueueState(
    playbackState: playbackState ?? this.playbackState,
    playbackUpdate: playbackUpdate,
    trackList: trackList ?? this.trackList,
    playbackMode: playbackMode ?? this.playbackMode,
    seq: seq,
    renderers: renderers,
    currentRendererId: currentRendererId,
    selectedRendererId: selectedRendererId,
    playbackControl: playbackControl,
    modules: modules ?? this.modules,
    receivers: receivers ?? this.receivers,
    keepPlaying: keepPlaying ?? this.keepPlaying,
    playbackEvents: playbackEvents ?? this.playbackEvents,
  );

  /// Queue position takes precedence over the last reported track, which
  /// can outlive a queue edit. An exclusive stream owns its own metadata.
  Track? get nowPlayingTrack {
    final current = playbackState.currentTrack;
    if (playbackControl.isExclusive) return current;
    final index = playbackState.index ?? 0;
    if (index >= 0 && index < trackList.length) return trackList[index];
    return trackList.isNotEmpty ? current : null;
  }

  /// The latest details of each kind reported in the play the state names.
  Map<String, Map<String, Object?>> get currentPlaybackEvents =>
      playbackEvents.of(playbackState.playId);

  /// Apply an event to produce a new state (immutable pattern).
  PlayQueueState apply(PlayQueueEvent event, int timestamp) {
    switch (event) {
      case PlaybackStateChangedEvent(:final state, :final seq):
        final nextPlaybackState = _normalizePlaybackIndex(
          playbackState.copyWith(state)..timestampNs = timestamp,
          trackList.length,
        );
        return copyWith(
          playbackState: nextPlaybackState,
          playbackUpdate: PlaybackUpdate.live,
          playbackEvents: playbackEvents.following(
            playbackState,
            nextPlaybackState,
          ),
          seq: seq,
        );
      case TracksAddedEvent(:final tracks, :final seq, :final index):
        final insertAt = _clampInsertionIndex(
          index ?? trackList.length,
          trackList.length,
        );
        final nextTrackList = [...trackList]..insertAll(insertAt, tracks);
        final nextPlaybackState = _remapPlaybackIndexForInsertion(
          playbackState,
          insertAt,
          tracks.length,
        );
        return copyWith(
          trackList: nextTrackList,
          playbackState: _normalizePlaybackIndex(
            nextPlaybackState,
            nextTrackList.length,
          ),
          seq: seq,
        );
      case TracksRemovedEvent(:final indices, :final seq):
        final nextTrackList = [
          for (var i = 0; i < trackList.length; i++)
            if (!indices.contains(i)) trackList[i],
        ];
        return copyWith(
          trackList: nextTrackList,
          playbackState: _normalizePlaybackIndex(
            playbackState,
            nextTrackList.length,
          ),
          seq: seq,
        );
      case PlaybackModeChangedEvent(:final mode, :final seq):
        return copyWith(playbackMode: mode, seq: seq);
      case RequestMoreTracksEvent():
        // Ignore - no state change.
        return this;
      case TrackMovedEvent(:final fromIndex, :final toIndex, :final seq):
        final list = [...trackList];
        final item = list.removeAt(fromIndex);
        list.insert(toIndex, item);
        final oldPlaybackIndex = playbackState.index ?? 0;
        final newPlaybackIndex = _remapIndex(
          oldPlaybackIndex,
          fromIndex,
          toIndex,
        );
        final newPlaybackState = newPlaybackIndex != oldPlaybackIndex
            ? playbackState.copyWithFields(index: newPlaybackIndex)
            : playbackState;
        return copyWith(
          trackList: list,
          playbackState: _normalizePlaybackIndex(newPlaybackState, list.length),
          seq: seq,
        );
      case TrackUnavailableEvent(
        :final index,
        :final unavailable,
        :final reason,
        :final seq,
      ):
        if (index < 0 || index >= trackList.length) {
          return this;
        }
        final nextTrackList = [...trackList];
        nextTrackList[index] = nextTrackList[index].copyWith(
          unavailable: unavailable,
          unavailableReason: unavailable ? reason : null,
        );
        return copyWith(trackList: nextTrackList, seq: seq);
      case PlaybackErrorEvent():
        // Ignore - no state change.
        return this;
      case RenderersChangedEvent(:final renderers, :final seq):
        return PlayQueueState(
          playbackState: playbackState,
          trackList: trackList,
          playbackMode: playbackMode,
          seq: seq,
          renderers: renderers,
          currentRendererId: currentRendererId,
          selectedRendererId: selectedRendererId,
          playbackControl: playbackControl,
          modules: modules,
          receivers: receivers,
          keepPlaying: keepPlaying,
          playbackEvents: playbackEvents,
        );
      case CurrentRendererChangedEvent(
        :final rendererId,
        :final selectedRendererId,
        :final seq,
      ):
        // Not copyWith: a null id here means "nothing", not "keep".
        return PlayQueueState(
          playbackState: playbackState,
          trackList: trackList,
          playbackMode: playbackMode,
          seq: seq,
          renderers: renderers,
          currentRendererId: rendererId,
          selectedRendererId: selectedRendererId,
          playbackControl: playbackControl,
          modules: modules,
          receivers: receivers,
          keepPlaying: keepPlaying,
          playbackEvents: playbackEvents,
        );
      case PlaybackControlChangedEvent(:final control, :final seq):
        // Back to the queue, the plugin's track goes with it; the queue's own
        // state follows and brings its track back.
        return PlayQueueState(
          playbackState: control.isExclusive
              ? playbackState
              : playbackState.withoutTrack(),
          trackList: trackList,
          playbackMode: playbackMode,
          seq: seq,
          renderers: renderers,
          currentRendererId: currentRendererId,
          selectedRendererId: selectedRendererId,
          playbackControl: control,
          modules: modules,
          receivers: receivers,
          keepPlaying: keepPlaying,
          playbackEvents: playbackEvents,
        );
      case ModulesChangedEvent(:final modules, :final seq):
        return copyWith(modules: modules, seq: seq);
      case ReceiversChangedEvent(:final seq):
        // The receiver provider owns live snapshots and command reconciliation.
        return copyWith(seq: seq);
      case VolumesChangedEvent(:final seq):
        // Kept by the volumes provider, which fetches them on every connect.
        return copyWith(seq: seq);
      case KeepPlayingChangedEvent(:final enabled, :final seq):
        return copyWith(keepPlaying: enabled, seq: seq);
      case FavoriteChangedEvent():
        // Kept by the favourites of the entity's source.
        return this;
      case final PlaybackEvent event:
        // The seq stays: what watches it would rebuild on every event.
        return copyWith(
          playbackEvents: playbackEvents.add(event, playbackState),
          seq: seq,
        );
      case ReplayPlayQueueEvent(:final state, :final serverTimeNs, :final seq):
        final nextPlaybackState = _normalizePlaybackIndex(
          state.playbackState.copyWith(state.playbackState)
            ..timestampNs = timestamp
            ..position = _estimatePosition(state.playbackState, serverTimeNs),
          state.trackList.length,
        );
        return PlayQueueState(
          playbackUpdate: PlaybackUpdate.replay,
          playbackState: nextPlaybackState,
          trackList: state.trackList,
          playbackMode: state.playbackMode,
          seq: seq,
          renderers: state.renderers,
          currentRendererId: state.currentRendererId,
          selectedRendererId: state.selectedRendererId,
          playbackControl: state.playbackControl,
          modules: state.modules,
          receivers: state.receivers,
          keepPlaying: state.keepPlaying,
          playbackEvents: playbackEvents.following(
            playbackState,
            nextPlaybackState,
          ),
        );
    }
  }

  PlaybackState _normalizePlaybackIndex(
    PlaybackState nextPlaybackState,
    int trackCount,
  ) {
    final currentIndex = nextPlaybackState.index;
    if (currentIndex == null) {
      return nextPlaybackState;
    }

    final normalizedIndex = _clampPlaybackIndex(currentIndex, trackCount);
    if (normalizedIndex == currentIndex) {
      return nextPlaybackState;
    }

    return nextPlaybackState.copyWithFields(index: normalizedIndex);
  }

  int _clampPlaybackIndex(int index, int trackCount) {
    if (trackCount <= 0) {
      return 0;
    }
    if (index < 0) {
      return 0;
    }
    final maxIndex = trackCount - 1;
    if (index > maxIndex) {
      return maxIndex;
    }
    return index;
  }

  int _clampInsertionIndex(int index, int trackCount) {
    if (index < 0) {
      return 0;
    }
    if (index > trackCount) {
      return trackCount;
    }
    return index;
  }

  PlaybackState _remapPlaybackIndexForInsertion(
    PlaybackState state,
    int insertionIndex,
    int insertedCount,
  ) {
    if (insertedCount <= 0) {
      return state;
    }

    final currentIndex = state.index;
    if (currentIndex == null || insertionIndex > currentIndex) {
      return state;
    }

    return state.copyWithFields(index: currentIndex + insertedCount);
  }

  /// Mirrors the server-side `_remap_index` logic.
  /// Returns the new position of [idx] after an item is moved from
  /// [fromIndex] to [toIndex] in the list.
  int _remapIndex(int idx, int fromIndex, int toIndex) {
    if (idx == fromIndex) return toIndex;
    if (fromIndex < toIndex) {
      // Item moved forward: everything in (fromIndex, toIndex] shifts back by 1
      if (fromIndex < idx && idx <= toIndex) return idx - 1;
    } else {
      // Item moved backward: everything in [toIndex, fromIndex) shifts forward by 1
      if (toIndex <= idx && idx < fromIndex) return idx + 1;
    }
    return idx;
  }

  int _estimatePosition(PlaybackState playbackState, int serverTimeNs) {
    if (playbackState.state == PlayerStateType.playing) {
      final delta = (serverTimeNs - playbackState.timestampNs) / 1_000_000;
      return (playbackState.position ?? 0) + delta.toInt();
    } else {
      return playbackState.position ?? 0;
    }
  }

  factory PlayQueueState.fromJson(Map<String, dynamic> json) =>
      _$PlayQueueStateFromJson(json);

  Map<String, dynamic> toJson() => _$PlayQueueStateToJson(this);
}

/// What the current renderer reported happening in each play: the latest
/// details of each [PlaybackEvent] kind, by the play the event named.
///
/// A play's events are kept from the first, which can come ahead of the state
/// naming the play, until a state names a different play.
class PlaybackEvents {
  final Map<String?, Map<String, Map<String, Object?>>> _byPlay;

  const PlaybackEvents._(this._byPlay);

  static const none = PlaybackEvents._({});

  /// The latest details of each kind reported in the play [playId] names.
  Map<String, Map<String, Object?>> of(String? playId) =>
      _byPlay[playId] ?? const {};

  /// These with [event] filed under its play. An event naming no play is
  /// taken as [current]'s only when that names none either, as from a server
  /// without play ids; otherwise it is dropped.
  PlaybackEvents add(PlaybackEvent event, PlaybackState current) {
    final playId = event.playId;
    if (playId == null && current.playId != null) return this;
    return PlaybackEvents._({
      ..._byPlay,
      playId: {...of(playId), event.kind: event.details},
    });
  }

  /// Those still true once the state moves [from] one playback [to] the next:
  /// all of them within one play, else only those of the play [to] names. A
  /// state naming no play after one that named a play settles nothing, as a
  /// stop the server reports while the same play goes on: the next state
  /// naming a play does.
  PlaybackEvents following(PlaybackState from, PlaybackState to) {
    if (to.isSamePlayAs(from)) return this;
    final playId = to.playId;
    if (playId == null && from.playId != null) return this;
    final kept = _byPlay[playId];
    if (playId == null || kept == null) return none;
    return PlaybackEvents._({playId: kept});
  }
}

/// Wire event types matching PlayQueueEventType from backend.
@JsonEnum(fieldRename: FieldRename.snake, alwaysCreate: true)
enum PlayQueueEventType {
  playbackStateChanged,
  requestMoreTracks,
  tracksAdded,
  tracksRemoved,
  trackUnavailable,
  playbackError,
  playbackModeChanged,
  renderersChanged,
  currentRendererChanged,
  playbackControlChanged,
  modulesChanged,
  volumesChanged,
  receiversChanged,
  playbackEvent,
  keepPlayingChanged,
  favoriteChanged;

  String toJson() => _$PlayQueueEventTypeEnumMap[this]!;

  factory PlayQueueEventType.fromJson(String json) =>
      _$PlayQueueEventTypeEnumMap.map(
        (key, value) => MapEntry(value, key),
      )[json]!;
}

/// Base class for PlayQueue events with event_type and seq.
@freezed
sealed class PlayQueueEvent with _$PlayQueueEvent {
  const factory PlayQueueEvent.playbackStateChanged({
    required PlaybackState state,
    required int seq,
  }) = PlaybackStateChangedEvent;

  const factory PlayQueueEvent.requestMoreTracks({required int seq}) =
      RequestMoreTracksEvent;

  const factory PlayQueueEvent.tracksAdded({
    required List<Track> tracks,
    required int seq,
    int? index,
  }) = TracksAddedEvent;

  const factory PlayQueueEvent.tracksRemoved({
    required List<int> indices,
    required int seq,
  }) = TracksRemovedEvent;

  const factory PlayQueueEvent.trackMoved({
    required int fromIndex,
    required int toIndex,
    required int seq,
  }) = TrackMovedEvent;

  const factory PlayQueueEvent.trackUnavailable({
    required int index,
    required bool unavailable,
    required int seq,
    String? reason,
  }) = TrackUnavailableEvent;

  const factory PlayQueueEvent.playbackError({
    required String message,
    required int seq,
  }) = PlaybackErrorEvent;

  const factory PlayQueueEvent.playbackModeChanged({
    required PlaybackMode mode,
    required int seq,
  }) = PlaybackModeChangedEvent;

  const factory PlayQueueEvent.replayEvent({
    required PlayQueueState state,
    required int serverTimeNs,
    required int seq,
  }) = ReplayPlayQueueEvent;

  /// Full renderer snapshot; rows carry no current/selected marker — that is
  /// [CurrentRendererChangedEvent]'s fact alone.
  const factory PlayQueueEvent.renderersChanged({
    required List<RendererInfo> renderers,
    required int seq,
  }) = RenderersChangedEvent;

  const factory PlayQueueEvent.currentRendererChanged({
    String? rendererId,
    String? selectedRendererId,
    required int seq,
  }) = CurrentRendererChangedEvent;

  /// Who drives the output changed: the queue, or a plugin playing
  /// exclusively. A state change describing the new controller's playback
  /// always follows.
  const factory PlayQueueEvent.playbackControlChanged({
    required PlaybackControl control,
    required int seq,
  }) = PlaybackControlChangedEvent;

  /// Every module and device as `GET /server/modules` lists them, sent when a
  /// health check finds one reporting something new (API 0.19).
  const factory PlayQueueEvent.modulesChanged({
    required ModulesAndDevices modules,
    required int seq,
  }) = ModulesChangedEvent;

  /// Every volume as `GET /server/storage/volumes` lists them, sent when one
  /// is mounted, unmounted or changes state (API 0.21).
  const factory PlayQueueEvent.volumesChanged({
    required List<StorageVolume> volumes,
    required int seq,
  }) = VolumesChangedEvent;

  /// The server's Keep playing was turned on or off (API 0.27), from its
  /// settings or `PUT /queue/keep_playing`. Sent as the server starts too, so
  /// a replay always carries the setting.
  const factory PlayQueueEvent.keepPlayingChanged({
    required bool enabled,
    required int seq,
  }) = KeepPlayingChangedEvent;

  const factory PlayQueueEvent.receiversChanged({
    required List<ReceiverSnapshot> receivers,
    required int seq,
  }) = ReceiversChangedEvent;

  /// The entity [id] was marked a favourite of its source, or no longer is,
  /// through the server: by this client or any other.
  const factory PlayQueueEvent.favoriteChanged({
    required String id,
    required bool favorite,
    required int seq,
  }) = FavoriteChangedEvent;

  /// Something that happened while the current renderer played, named by
  /// [kind] with that kind's [details], in the play [playId] names: null from
  /// a server that does not know it (API 0.24). It states nothing that lasts,
  /// so no replay carries it. More kinds will come: any is taken as it
  /// arrived, and read only by what knows it.
  const factory PlayQueueEvent.playbackEvent({
    required String kind,
    required Map<String, Object?> details,
    String? playId,
    required int seq,
  }) = PlaybackEvent;

  factory PlayQueueEvent.fromJson(Map<String, dynamic> json) {
    final eventTypeStr = json['event_type'] as String;
    final seq = json['seq'] as int? ?? 0;

    switch (eventTypeStr) {
      case 'state_changed':
        return PlayQueueEvent.playbackStateChanged(
          state: PlaybackState.fromJson(json['state'] as Map<String, dynamic>),
          seq: seq,
        );
      case 'request_more_tracks':
        return PlayQueueEvent.requestMoreTracks(seq: seq);
      case 'tracks_added':
        final rawIndex = json['index'];
        final insertionIndex = rawIndex is int
            ? rawIndex
            : rawIndex is num
            ? rawIndex.toInt()
            : null;
        return PlayQueueEvent.tracksAdded(
          tracks: (json['tracks'] as List)
              .map((e) => Track.fromJson(e))
              .toList(),
          seq: seq,
          index: insertionIndex,
        );
      case 'tracks_removed':
        return PlayQueueEvent.tracksRemoved(
          indices: List<int>.from(json['indices'] as List),
          seq: seq,
        );
      case 'track_moved':
        return PlayQueueEvent.trackMoved(
          fromIndex: json['from_index'] as int,
          toIndex: json['to_index'] as int,
          seq: seq,
        );
      case 'track_unavailable':
        final reason = json['reason'] as String?;
        final rawIndex = json['index'];
        final index = rawIndex is int
            ? rawIndex
            : rawIndex is num
            ? rawIndex.toInt()
            : throw ArgumentError(
                'track_unavailable event missing valid index: $rawIndex',
              );
        return PlayQueueEvent.trackUnavailable(
          index: index,
          unavailable: json['unavailable'] as bool? ?? true,
          seq: seq,
          // Blank reasons count as absent — an empty Tooltip message asserts.
          reason: (reason == null || reason.trim().isEmpty) ? null : reason,
        );
      case 'playback_error':
        return PlayQueueEvent.playbackError(
          message: json['message'] as String,
          seq: seq,
        );
      case 'playback_mode_changed':
        return PlayQueueEvent.playbackModeChanged(
          mode: PlaybackMode.fromJson(json['mode'] as Map<String, dynamic>),
          seq: seq,
        );
      case 'replay_event':
        if (json['state_type'] == 'PlayQueueState') {
          return PlayQueueEvent.replayEvent(
            state: PlayQueueState.fromJson(
              json['state'] as Map<String, dynamic>,
            ),
            serverTimeNs: json['server_time_ns'] as int,
            seq: seq,
          );
        } else {
          throw ArgumentError(
            'Unknown state_type for replay_event: ${json['state_type']}',
          );
        }
      case 'renderers_changed':
        return PlayQueueEvent.renderersChanged(
          renderers: [
            for (final r in (json['renderers'] ?? const []) as List)
              RendererInfo.fromJson(Map<String, dynamic>.from(r as Map)),
          ],
          seq: seq,
        );
      case 'current_renderer_changed':
        return PlayQueueEvent.currentRendererChanged(
          rendererId: json['renderer_id'] as String?,
          selectedRendererId: json['selected_renderer_id'] as String?,
          seq: seq,
        );
      case 'playback_control_changed':
        return PlayQueueEvent.playbackControlChanged(
          control: PlaybackControl.fromJson(json['control']),
          seq: seq,
        );
      case 'modules_changed':
        return PlayQueueEvent.modulesChanged(
          modules: ModulesAndDevices.fromJson(json),
          seq: seq,
        );
      case 'receivers_changed':
        return PlayQueueEvent.receiversChanged(
          receivers: ReceiverSnapshot.listFromJson(json['receivers']),
          seq: seq,
        );
      case 'volumes_changed':
        return PlayQueueEvent.volumesChanged(
          volumes: StorageVolume.listFromJson(json['volumes']),
          seq: seq,
        );
      case 'keep_playing_changed':
        return PlayQueueEvent.keepPlayingChanged(
          enabled: json['enabled'] as bool,
          seq: seq,
        );
      case 'favorite_changed':
        return PlayQueueEvent.favoriteChanged(
          id: json['id'] as String,
          favorite: json['favorite'] as bool,
          seq: seq,
        );
      case 'playback_event':
        final details = json['details'];
        return PlayQueueEvent.playbackEvent(
          kind: json['kind'] as String,
          details: details is Map ? Map<String, Object?>.from(details) : {},
          playId: json['play_id'] as String?,
          seq: seq,
        );
      default:
        throw ArgumentError('Unknown event_type: $eventTypeStr');
    }
  }
}
