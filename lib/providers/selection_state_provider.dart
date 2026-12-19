import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import 'browse_detail_provider.dart';

/// State for multi-select mode in search results.
class SelectionState {
  final bool isActive;
  final Set<String> selectedIds;
  final Set<String> selectedContainerIds;
  final Map<String, Set<String>> containerExclusions;

  /// What the rows that took a track said it is, by id. A track taken by
  /// Select all is known by its id alone.
  final Map<String, Track> tracks;

  const SelectionState({
    this.isActive = false,
    this.selectedIds = const {},
    this.selectedContainerIds = const {},
    this.containerExclusions = const {},
    this.tracks = const {},
  });

  int get count => selectedIds.length + selectedContainerIds.length;

  /// The track, where it is all that is selected and its row said what it is.
  Track? get soleTrack =>
      selectedContainerIds.isEmpty && selectedIds.length == 1
      ? tracks[selectedIds.single]
      : null;

  bool isContainerSelected(String id) => selectedContainerIds.contains(id);

  bool isContainerPartial(String id) =>
      selectedContainerIds.contains(id) &&
      (containerExclusions[id]?.isNotEmpty ?? false);

  bool isTrackInContainerSelected(String containerId, String trackId) =>
      selectedContainerIds.contains(containerId) &&
      !(containerExclusions[containerId]?.contains(trackId) ?? false);

  /// How many of [trackIds] the selection holds, whether they were taken one
  /// by one or by taking the container they sit in.
  int selectedWithin(String containerId, Iterable<String> trackIds) {
    final excluded = containerExclusions[containerId] ?? const <String>{};
    final whole = selectedContainerIds.contains(containerId);
    return trackIds
        .where(
          (id) => selectedIds.contains(id) || (whole && !excluded.contains(id)),
        )
        .length;
  }

  SelectionState copyWith({
    bool? isActive,
    Set<String>? selectedIds,
    Set<String>? selectedContainerIds,
    Map<String, Set<String>>? containerExclusions,
    Map<String, Track>? tracks,
  }) {
    return SelectionState(
      isActive: isActive ?? this.isActive,
      selectedIds: selectedIds ?? this.selectedIds,
      selectedContainerIds: selectedContainerIds ?? this.selectedContainerIds,
      containerExclusions: containerExclusions ?? this.containerExclusions,
      tracks: tracks ?? this.tracks,
    );
  }
}

class SelectionStateNotifier extends Notifier<SelectionState> {
  @override
  SelectionState build() {
    return const SelectionState();
  }

  /// Starts a selection of the track [id], which [track] is where its row
  /// knows.
  void enterSelectionMode(String id, {Track? track}) {
    state = SelectionState(
      isActive: true,
      selectedIds: {id},
      tracks: {id: ?track},
    );
  }

  void toggle(String id, {Track? track}) {
    if (!state.isActive) {
      enterSelectionMode(id, track: track);
      return;
    }
    final ids = {...state.selectedIds};
    final tracks = {...state.tracks};
    if (ids.contains(id)) {
      ids.remove(id);
      tracks.remove(id);
      if (ids.isEmpty && state.selectedContainerIds.isEmpty) {
        state = const SelectionState();
        return;
      }
    } else {
      ids.add(id);
      if (track != null) tracks[id] = track;
    }
    state = state.copyWith(selectedIds: ids, tracks: tracks);
  }

  void toggleContainer(String containerId) {
    if (!state.isActive) {
      state = SelectionState(
        isActive: true,
        selectedContainerIds: {containerId},
      );
      return;
    }
    final containers = {...state.selectedContainerIds};
    final exclusions = Map<String, Set<String>>.from(state.containerExclusions);
    if (containers.contains(containerId)) {
      containers.remove(containerId);
      exclusions.remove(containerId);
      if (containers.isEmpty && state.selectedIds.isEmpty) {
        state = const SelectionState();
        return;
      }
    } else {
      containers.add(containerId);
    }
    state = state.copyWith(
      selectedContainerIds: containers,
      containerExclusions: exclusions,
    );
  }

  /// Select a single track within a container (marks container as partially selected).
  /// All other tracks in the container are excluded.
  void selectSingleTrackInContainer(String containerId, String trackId) {
    final browseData = ref.read(browseDetailProvider(containerId));
    final items = browseData.value?.items ?? [];
    final trackItems = items.where((item) => item.track != null).toList();

    // Build exclusion set with all OTHER tracks excluded
    final exclusions = <String>{};
    for (final item in trackItems) {
      if (item.id != trackId) {
        exclusions.add(item.id);
      }
    }

    state = SelectionState(
      isActive: true,
      selectedContainerIds: {containerId},
      containerExclusions: exclusions.isEmpty ? {} : {containerId: exclusions},
    );
  }

  void toggleTrackInContainer(String containerId, String trackId) {
    if (!state.selectedContainerIds.contains(containerId)) return;
    final exclusions = Map<String, Set<String>>.from(state.containerExclusions);
    final trackExcl = {...(exclusions[containerId] ?? <String>{})};
    if (trackExcl.contains(trackId)) {
      trackExcl.remove(trackId);
    } else {
      trackExcl.add(trackId);
    }

    // Check if all tracks are now excluded by comparing to browse data
    bool shouldDeselect = false;
    if (trackExcl.isNotEmpty) {
      final browseData = ref.read(browseDetailProvider(containerId));
      final items = browseData.value?.items ?? [];
      final trackItems = items.where((item) => item.track != null).toList();
      // If all track items are excluded, deselect the container
      shouldDeselect =
          trackExcl.length == trackItems.length &&
          trackItems.every((item) => trackExcl.contains(item.id));
    }

    if (shouldDeselect) {
      // All tracks excluded - deselect the container
      final containers = {...state.selectedContainerIds};
      containers.remove(containerId);
      exclusions.remove(containerId);
      if (containers.isEmpty && state.selectedIds.isEmpty) {
        state = const SelectionState();
        return;
      }
      state = state.copyWith(
        selectedContainerIds: containers,
        containerExclusions: exclusions,
      );
    } else {
      if (trackExcl.isEmpty) {
        exclusions.remove(containerId);
      } else {
        exclusions[containerId] = trackExcl;
      }
      state = state.copyWith(containerExclusions: exclusions);
    }
  }

  /// Activate selection mode (if needed) and add the given track [ids] to the
  /// selection. Used by the AI-results "Select all" affordance, which must also
  /// reach tracks hidden behind collapsed sections. Any selected containers
  /// (albums/artists/playlists) are left untouched — tracks are independent.
  void selectTracks(Iterable<String> ids) {
    final idSet = {...ids};
    if (idSet.isEmpty) return;
    state = state.copyWith(
      isActive: true,
      selectedIds: {...state.selectedIds, ...idSet},
    );
  }

  /// Remove the given track [ids] from the selection, leaving any selected
  /// containers (albums/artists/playlists) intact. The inverse of
  /// [selectTracks] — used by the AI-results "Clear" affordance, which is
  /// scoped to tracks only (unlike [exitSelectionMode]). Fully exits selection
  /// mode only if nothing remains selected.
  void deselectTracks(Iterable<String> ids) {
    final remaining = {...state.selectedIds}..removeAll(ids);
    if (remaining.isEmpty && state.selectedContainerIds.isEmpty) {
      state = const SelectionState();
      return;
    }
    state = state.copyWith(selectedIds: remaining);
  }

  void exitSelectionMode() {
    state = const SelectionState();
  }

  List<String> resolveIdsForApi() {
    final ids = <String>{...state.selectedIds};
    for (final containerId in state.selectedContainerIds) {
      final exclusions = state.containerExclusions[containerId];
      if (exclusions == null || exclusions.isEmpty) {
        ids.add(containerId);
      } else {
        final browseData = ref.read(browseDetailProvider(containerId));
        final items = browseData.value?.items ?? [];
        for (final item in items) {
          if (!exclusions.contains(item.id)) {
            ids.add(item.id);
          }
        }
      }
    }
    return ids.toList();
  }
}

final selectionStateProvider =
    NotifierProvider<SelectionStateNotifier, SelectionState>(
      SelectionStateNotifier.new,
    );
