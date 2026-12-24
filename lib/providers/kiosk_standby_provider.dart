import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import '../data_model/kalinka_ws_api.dart';
import 'app_state_provider.dart';
import 'catalog_sources_provider.dart';
import 'kalinka_player_api_provider.dart';
import 'playback_failure_provider.dart';
import 'source_modules_provider.dart';

/// The display and the remote's Play key must start the same occurrence.
/// A failure offers a retry of the current track in place of a preview.
final kioskQueueStartProvider =
    Provider.autoDispose<({Track? track, QueueCommand command})?>((ref) {
      final queue = ref.watch(playQueueStateStoreProvider);
      final tracks = queue.trackList;
      if (queue.playbackControl.isExclusive || tracks.isEmpty) return null;
      if (ref.watch(currentPlaybackFailedProvider)) {
        return (track: null, command: const QueueCommand.play());
      }

      final state = queue.playbackState;
      final index = state.index ?? -1;
      final fresh = index == 0 && state.currentTrack == null;
      final next = fresh || index < 0 || index + 1 >= tracks.length
          ? 0
          : index + 1;
      return (track: tracks[next], command: QueueCommand.play(index: next));
    });

/// My Library advertises "Albums you may like" only when it can rank albums.
/// Keep one ordered preview for this stay on standby, including across resizes
/// and page turns. An unavailable shelf can wait until the next visit.
final kioskAlbumsProvider = FutureProvider.autoDispose<List<BrowseItem>>((
  ref,
) async {
  const local = {kLocalSourceName};
  if (!watchSourcesCan(ref, local, ModuleCapability.catalogs)) return const [];
  final api = ref.watch(kalinkaProxyProvider);
  final sources = await ref.watch(catalogSourcesProvider.future);
  final library = sources
      .where((s) => isLocalSource(s.module.name))
      .firstOrNull;
  if (library == null) return const [];

  // Match the advertised ID even if another shelf uses the same icon.
  // A short page need not be the end of the library root.
  const forYou = 'kalinka:localfiles:catalog:for-you';
  var offset = 0;
  while (ref.mounted) {
    final page = await api.browse(library.root.id, offset: offset, limit: 20);
    if (!ref.mounted || page.items.isEmpty) break;
    for (final shelf in page.items) {
      if (shelf.id != forYou || !shelf.canBrowse) continue;
      final count = shelf.catalog?.previewConfig?.itemsCount ?? 10;
      final albums = await api.browse(shelf.id, limit: count.clamp(1, 10));
      return [
        for (final item in albums.items)
          if (item.canAdd && item.album != null) item,
      ];
    }
    offset += page.items.length;
    if (offset >= page.total) break;
  }
  return const [];
}, retry: (_, _) => null);
