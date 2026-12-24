import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/data_model.dart';
import '../../providers/collection_edit_provider.dart';
import '../../providers/search_session_provider.dart';
import '../../theme/app_theme.dart';
import '../search_cards/action_pill_button.dart';
import '../search_cards/collection_row.dart';
import 'collections_edit_bar.dart';
import 'track_group_actions.dart';

/// What a playlist's, a collection's or a queueable catalog's page does with
/// the whole of it: Play all and Enqueue, and for a collection, editing its
/// tracks and the menu that renames or deletes it. While collections are
/// being edited, the editing bar takes the row over.
class ContainerPageActions extends ConsumerWidget {
  final CatalogPage page;

  /// How many items it lists, as its source said; null until known.
  final int? total;

  /// A filter, search or chosen kind narrows the listing. The server queues
  /// a catalog whole, so its actions wait until the listing is whole again.
  final bool narrowed;

  const ContainerPageActions({
    super.key,
    required this.page,
    this.total,
    this.narrowed = false,
  });

  /// Play all and Enqueue belong on [page]: a playlist, or a catalog the
  /// server can queue, other than the collections screen with its own.
  static bool appliesTo(CatalogPage page) =>
      page.isPlaylist || (page.isCatalog && page.canAdd && !page.canEdit);

  /// A collection: a playlist the server will edit for you.
  static bool isCollection(CatalogPage page) => page.isPlaylist && page.canEdit;

  /// Play all and Enqueue for the whole of [id]. While [narrowed] they are
  /// held, saying why: the server queues it whole, not the listing shown.
  static List<Widget> queueChips({
    required String id,
    String? name,
    int? trackCount,
    bool narrowed = false,
    bool iconOnly = false,
  }) => [
    for (final chip in [
      PlayAllChip(
        trackIds: [id],
        trackCount: trackCount,
        enabled: !narrowed,
        iconOnly: iconOnly,
      ),
      AddAllChip(
        trackIds: [id],
        trackCount: trackCount,
        name: name,
        enabled: !narrowed,
        iconOnly: iconOnly,
      ),
    ])
      narrowed
          ? Tooltip(
              message:
                  'Clear the filters to queue all of '
                  '${name ?? 'the catalog'}',
              child: chip,
            )
          : chip,
  ];

  /// The item the page stands for, made up from the page when it was opened
  /// without one.
  static BrowseItem itemOf(CatalogPage page) =>
      page.item ??
      BrowseItem(
        id: page.id!,
        name: page.title,
        canBrowse: true,
        canAdd: page.canAdd,
        canEdit: page.canEdit,
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = itemOf(page);
    final collection = isCollection(page);
    final editing =
        collection && ref.watch(collectionEditProvider.select((s) => s.active));
    final empty = total == 0;
    final name = item.playlist?.name ?? item.name ?? page.title;
    // A playlist lists tracks; a catalog's items may each hold many.
    final tracks = page.isPlaylist ? total : null;

    return Padding(
      padding: kKalinkaActionRowPadding,
      child: editing
          ? const CollectionEditingBar()
          : Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    children: [
                      if (item.canAdd && !empty)
                        ...queueChips(
                          id: item.id,
                          name: name,
                          trackCount: tracks,
                          narrowed: page.isCatalog && narrowed,
                        ),
                      if (collection)
                        ActionPillButton(
                          label: 'Edit',
                          // Not tune_rounded: that is the filters glyph.
                          icon: Icons.edit_note_rounded,
                          enabled: !empty && total != null,
                          semanticsLabel: 'Edit $name',
                          onTap: () => beginCollectionEditing(ref),
                        ),
                    ],
                  ),
                ),
                if (collection) CollectionMenuButton(item: item),
              ],
            ),
    );
  }
}
