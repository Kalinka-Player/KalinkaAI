import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'box_control_provider.dart';
import 'connection_settings_provider.dart';
import 'pinned_catalogs_provider.dart';

const shelfPreviewChoices = [
  HomePreviewType.automatic,
  HomePreviewType.preview,
  HomePreviewType.large,
];

/// A discovery shelf can move or change title. Only its source ID identifies
/// it. Keep overrides separate from Home pins and bound ephemeral entries.
class ShelfPreviews extends Notifier<Map<String, HomePreviewType>> {
  String _key(ServerStorageKey server) =>
      'Kalinka.shelfPreviews.v1:${server.scope}';

  @override
  Map<String, HomePreviewType> build() {
    final server = ref.watch(serverStorageKeyProvider);
    if (server == null) return const {};
    final raw = ref.read(sharedPrefsProvider).getString(_key(server));
    if (raw == null) return const {};
    try {
      final saved = jsonDecode(raw);
      if (saved is! Map<String, dynamic>) return const {};
      final sizes = {for (final size in shelfPreviewChoices) size.name: size};
      return {
        for (final entry in saved.entries) entry.key: ?sizes[entry.value],
      };
    } on FormatException {
      return const {};
    }
  }

  void set(String id, HomePreviewType size) {
    final server = ref.read(serverStorageKeyProvider);
    if (server == null || !server.confirmed) return;
    final next = {...state}..remove(id);
    if (size != HomePreviewType.automatic) next[id] = size;
    while (next.length > 200) {
      next.remove(next.keys.first);
    }
    state = next;
    ref
        .read(sharedPrefsProvider)
        .setString(
          _key(server),
          jsonEncode(next.map((id, size) => MapEntry(id, size.name))),
        );
  }
}

final shelfPreviewsProvider =
    NotifierProvider<ShelfPreviews, Map<String, HomePreviewType>>(
      ShelfPreviews.new,
    );
