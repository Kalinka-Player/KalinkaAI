import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/data_model.dart';
import '../../providers/favorites_provider.dart';
import '../../providers/kalinka_player_api_provider.dart';
import '../../providers/source_modules_provider.dart';
import '../../providers/toast_provider.dart';
import '../../theme/app_theme.dart';
import '../../utils/browse_links.dart';
import '../../utils/play_next.dart';
import '../favorite_toggle.dart';
import '../kalinka_bottom_sheet.dart';
import '../kalinka_popover.dart';
import '../keyboard/ink_focus_outline.dart';
import '../modifier_click.dart';
import '../search/add_to_collection_sheet.dart';
import '../tap_highlight.dart';
import '../track_file_sheet.dart';
import 'browse_navigation_scope.dart';

/// What a track's, album's or playlist's ⋮ menu can do.
enum ItemMenuAction {
  play('Play now', Icons.play_arrow_rounded),
  playNext('Play next', Icons.playlist_play_rounded),
  enqueue('Add to queue', Icons.playlist_add_rounded),
  album('Go to album', Icons.album_outlined),
  artist('Go to artist', Icons.person_outline_rounded),
  folder('Open folder', Icons.folder_open_outlined),
  file('Show file path', Icons.description_outlined),
  favorite('Add to favourites', Icons.favorite_border_rounded),
  collect('Add to collection', Icons.library_add_rounded);

  final String label;
  final IconData icon;

  const ItemMenuAction(this.label, this.icon);
}

/// Opens an [ItemMenuButton]'s menu from elsewhere, such as a grid card's
/// keyboard shortcut, as though its button were activated from the keyboard.
class ItemMenuHandle {
  VoidCallback? _open;

  void open() => _open?.call();
}

/// One row of the menu as it stands.
typedef _Entry = ({
  ItemMenuAction action,
  String label,
  IconData icon,
  bool enabled,
});

/// The ⋮ at a row's end or beside a grid card's name. It opens a popup menu
/// under itself on a wide window and a bottom sheet on a phone: playing,
/// then where the item leads, then keeping it.
class ItemMenuButton extends ConsumerStatefulWidget {
  final BrowseItem item;

  /// Play now, where the row plays more than [item]: a track in its album or
  /// listing, as tapping the row does. Null plays [item] alone.
  final VoidCallback? onPlay;

  /// The row is on its own album's page, so the album is not offered.
  final bool onAlbumPage;

  /// The row is in a page of its own folder, so the folder is not offered.
  final bool inFolder;

  final ItemMenuHandle? handle;

  /// Kept out of traversal where the button's owner is one stop with it.
  final bool skipTraversal;

  /// The size beside a grid card's name rather than at a row's end.
  final bool compact;

  const ItemMenuButton({
    super.key,
    required this.item,
    this.onPlay,
    this.onAlbumPage = false,
    this.inFolder = false,
    this.handle,
    this.skipTraversal = false,
    this.compact = false,
  });

  /// The room a row keeps for it, as tall as the row's cover.
  static const double width = 40;
  static const double height = 44;

  /// The width a grid card's name gives up for it.
  static const double compactWidth = 32;

  /// What [item] is called in the menu and its toasts.
  static String nameOf(BrowseItem item) =>
      item.track?.title ??
      item.album?.title ??
      item.playlist?.name ??
      item.name ??
      'Unknown';

  @override
  ConsumerState<ItemMenuButton> createState() => _ItemMenuButtonState();
}

class _ItemMenuButtonState extends ConsumerState<ItemMenuButton> {
  final _menu = MenuController();
  late final _button = FocusNode(
    debugLabel: 'Item menu',
    skipTraversal: widget.skipTraversal,
  );
  final _firstItem = FocusNode(debugLabel: 'Item menu first');

  @override
  void initState() {
    super.initState();
    widget.handle?._open = _openFromKeyboard;
  }

  @override
  void didUpdateWidget(ItemMenuButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.handle != widget.handle) {
      if (oldWidget.handle?._open == _openFromKeyboard) {
        oldWidget.handle?._open = null;
      }
      widget.handle?._open = _openFromKeyboard;
    }
    _button.skipTraversal = widget.skipTraversal;
  }

  @override
  void dispose() {
    if (widget.handle?._open == _openFromKeyboard) widget.handle?._open = null;
    _button.dispose();
    _firstItem.dispose();
    super.dispose();
  }

  void _openFromKeyboard() => _open(keyboard: true);

  void _open({required bool keyboard}) {
    if (_menu.isOpen) {
      _menu.close();
      return;
    }
    if (!kalinkaUsesPopovers(context)) {
      _showSheet(keyboard: keyboard);
      return;
    }
    _menu.open();
    // A pointer leaves the choice to hover; keys start on the first row.
    if (keyboard) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _menu.isOpen) _firstItem.requestFocus();
      });
    }
  }

  Future<void> _showSheet({required bool keyboard}) async {
    final chosen = await showKalinkaBottomSheet<ItemMenuAction>(
      context: context,
      contentBuilder: (sheet) => _ItemMenuSheet(
        menu: widget,
        keyboard: keyboard,
        onChosen: (action) => Navigator.pop(sheet, action),
      ),
    );
    // Acted on from the row: the sheet's own context went with the sheet.
    if (chosen != null && mounted) _run(chosen);
  }

  void _run(ItemMenuAction action) {
    final item = widget.item;
    final api = ref.read(kalinkaProxyProvider);
    final name = ItemMenuButton.nameOf(item);
    final track = item.browseType == BrowseType.track;
    String tracks(int? n) =>
        n == null ? '' : ' — $n ${n == 1 ? 'track' : 'tracks'}';
    switch (action) {
      case ItemMenuAction.play:
        if (widget.onPlay case final play?) {
          play();
        } else {
          runQueueActivity(
            pending: 'Starting playback…',
            action: () async {
              final added = await api.replace([item.id]);
              await api.play(0);
              return added;
            },
            done: (r) => 'Playing $name${track ? '' : tracks(r.count)}',
            failed: (e) => 'Failed to play: $e',
          );
        }
      case ItemMenuAction.playNext:
        final index = playNextInsertIndex(ref);
        runQueueActivity(
          pending: 'Queueing next…',
          action: () => api.add([item.id], index: index),
          done: (_) => track ? '"$name" playing next' : '$name playing next',
          failed: (e) => 'Failed to add: $e',
        );
      case ItemMenuAction.enqueue:
        runQueueActivity(
          pending: 'Adding to queue…',
          action: () => api.add([item.id]),
          done: (r) => track
              ? '"$name" added to queue'
              : '$name${tracks(r.count)} added to queue',
          failed: (e) => 'Failed to add: $e',
        );
      case ItemMenuAction.album || ItemMenuAction.artist:
        final links = _linksOf(widget, ref.read(browsableSourcesProvider));
        final to = action == ItemMenuAction.album ? links.album : links.artist;
        if (to != null) openBrowsable(context, ref, to);
      case ItemMenuAction.folder:
        _openFolder();
      case ItemMenuAction.file:
        _showFile();
      case ItemMenuAction.favorite:
        final source = favoriteSourceOf(
          item.id,
          ref.read(favoriteSourcesProvider),
        );
        if (source != null) toggleFavorite(ref, source, item.id);
      case ItemMenuAction.collect:
        showAddToCollectionSheet(context, CollectionAddition.item(item));
    }
  }

  Future<void> _showFile() async {
    final track = widget.item.track;
    if (track == null) return;
    final open = browsableOpener(context, ref);
    final folder = await showTrackFile(
      context,
      track,
      openFolder: !widget.inFolder,
    );
    if (folder != null && mounted) open(folder);
  }

  Future<void> _openFolder() async {
    final folderId = widget.item.track?.folderId;
    if (folderId == null) return;
    final open = browsableOpener(context, ref);
    final toast = ref.read(toastProvider.notifier);
    try {
      open(await ref.read(kalinkaProxyProvider).getMetadata(folderId));
    } catch (_) {
      toast.show("Couldn't open the folder", isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    // Nothing to offer, its room kept so columns stay in line.
    if (!_watchAny(ref, widget)) {
      return compact
          ? const SizedBox.square(dimension: ItemMenuButton.compactWidth)
          : const SizedBox(
              width: ItemMenuButton.width,
              height: ItemMenuButton.height,
            );
    }
    final width = math.min(
      MediaQuery.textScalerOf(context).scale(256),
      MediaQuery.sizeOf(context).width - 24,
    );
    final button = ClickAtOnce(
      child: IconButton(
        focusNode: _button,
        tooltip: 'More for ${ItemMenuButton.nameOf(widget.item)}',
        // Pressed while showing focus: a key or a remote pressed it.
        onPressed: () => _open(
          keyboard:
              _button.hasPrimaryFocus &&
              FocusManager.instance.highlightMode ==
                  FocusHighlightMode.traditional,
        ),
        style: kalinkaIconButtonStyle.copyWith(
          minimumSize: WidgetStatePropertyAll(
            compact
                ? const Size.square(ItemMenuButton.compactWidth)
                : const Size(ItemMenuButton.width, ItemMenuButton.height),
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: const Icon(
          Icons.more_vert_rounded,
          size: 20,
          color: KalinkaColors.textSecondary,
        ),
      ),
    );
    return MenuAnchor(
      controller: _menu,
      childFocusNode: _button,
      consumeOutsideTap: true,
      // Held to [width], so its right edge lands under the button's and it
      // opens back over the row.
      crossAxisUnconstrained: false,
      alignmentOffset: Offset(-width, 4),
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomEnd,
        minimumSize: WidgetStatePropertyAll(Size(width, 0)),
        maximumSize: WidgetStatePropertyAll(
          Size(width, MediaQuery.sizeOf(context).height * .8),
        ),
        elevation: const WidgetStatePropertyAll(8),
        shadowColor: WidgetStatePropertyAll(
          Colors.black.withValues(alpha: 0.5),
        ),
        backgroundColor: const WidgetStatePropertyAll(
          KalinkaColors.surfaceDialog,
        ),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 8),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: KalinkaColors.borderDefault),
          ),
        ),
      ),
      menuChildren: [
        _ItemMenuList(menu: widget, firstItem: _firstItem, onChosen: _run),
      ],
      child: button,
    );
  }
}

/// Where the menu's item leads, among sources whose pages open.
({BrowseItem? album, BrowseItem? artist}) _linksOf(
  ItemMenuButton menu,
  Set<String> sources,
) {
  BrowseItem? open(BrowseItem? link) =>
      link != null && sources.contains(sourceOfId(link.id)) ? link : null;
  final track = menu.item.track;
  if (track != null) {
    return (
      album: menu.onAlbumPage ? null : open(albumBrowseLink(track.album)),
      artist:
          open(artistBrowseLink(track.performer)) ??
          open(artistBrowseLink(track.album?.artist)),
    );
  }
  return (album: null, artist: open(artistBrowseLink(menu.item.album?.artist)));
}

/// Whether [_watchGroups] would list anything, without watching a source's
/// favourites themselves.
bool _watchAny(WidgetRef ref, ItemMenuButton menu) {
  final item = menu.item;
  final track = item.track;
  if (item.canAdd || track?.filePath != null) return true;
  if (track?.folderId != null && !menu.inFolder) return true;
  if (ref.watch(
    favoriteSourcesProvider.select(
      (keeping) => favoriteSourceOf(item.id, keeping) != null,
    ),
  )) {
    return true;
  }
  final links = _linksOf(menu, ref.watch(browsableSourcesProvider));
  return links.album != null || links.artist != null;
}

/// The menu's rows in their groups, as its item stands now.
List<List<_Entry>> _watchGroups(WidgetRef ref, ItemMenuButton menu) {
  final item = menu.item;
  _Entry entry(
    ItemMenuAction action, {
    String? label,
    IconData? icon,
    bool enabled = true,
  }) => (
    action: action,
    label: label ?? action.label,
    icon: icon ?? action.icon,
    enabled: enabled,
  );
  final links = _linksOf(menu, ref.watch(browsableSourcesProvider));
  final track = item.track;
  final source = ref.watch(
    favoriteSourcesProvider.select(
      (keeping) => favoriteSourceOf(item.id, keeping),
    ),
  );
  final favorite = source == null
      ? null
      : ref.watch(
          favoritesProvider(source).select(
            (ids) => (ids.value?.contains(item.id) ?? false, ids.hasValue),
          ),
        );
  return [
    if (item.canAdd)
      [
        entry(ItemMenuAction.play),
        entry(ItemMenuAction.playNext),
        entry(ItemMenuAction.enqueue),
      ],
    [
      if (links.album != null) entry(ItemMenuAction.album),
      if (links.artist != null) entry(ItemMenuAction.artist),
      if (track?.folderId != null && !menu.inFolder)
        entry(ItemMenuAction.folder),
      if (track?.filePath != null) entry(ItemMenuAction.file),
    ],
    [
      if (favorite case (final marked, final known))
        entry(
          ItemMenuAction.favorite,
          label: marked ? 'Remove from favourites' : null,
          icon: marked ? Icons.favorite_rounded : null,
          enabled: known,
        ),
      if (item.canAdd) entry(ItemMenuAction.collect),
    ],
  ].where((group) => group.isNotEmpty).toList();
}

/// A row's look in the popup menu, its label as the output picker's are.
final _itemStyle = ButtonStyle(
  minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
  padding: const WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: kSheetGutter),
  ),
  textStyle: WidgetStatePropertyAll(KalinkaTextStyles.trayRowLabel),
  foregroundColor: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.disabled)
        ? KalinkaColors.textMuted
        : KalinkaColors.textPrimary,
  ),
  iconColor: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.disabled)
        ? KalinkaColors.textMuted
        : KalinkaColors.textSecondary,
  ),
  iconSize: const WidgetStatePropertyAll(28),
  overlayColor: WidgetStateProperty.resolveWith(
    (states) => kalinkaOverlay.resolve(states) ?? Colors.transparent,
  ),
  shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
  backgroundBuilder: (_, _, child) =>
      InkFocusOutline(shape: const RoundedRectangleBorder(), child: child!),
);

/// The popup menu's rows, watched only while it is open.
class _ItemMenuList extends ConsumerWidget {
  final ItemMenuButton menu;
  final FocusNode firstItem;
  final ValueChanged<ItemMenuAction> onChosen;

  const _ItemMenuList({
    required this.menu,
    required this.firstItem,
    required this.onChosen,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = _watchGroups(ref, menu);
    final first = groups.firstOrNull?.firstOrNull?.action;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, group) in groups.indexed) ...[
          if (index > 0)
            const Divider(
              height: 17,
              thickness: 1,
              indent: kSheetGutter,
              endIndent: kSheetGutter,
              color: KalinkaColors.borderSubtle,
            ),
          for (final entry in group)
            MenuItemButton(
              key: ValueKey('item-menu-${entry.action.name}'),
              focusNode: entry.action == first ? firstItem : null,
              requestFocusOnHover: false,
              style: _itemStyle,
              leadingIcon: Icon(entry.icon),
              onPressed: entry.enabled ? () => onChosen(entry.action) : null,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 4),
                child: Text(entry.label),
              ),
            ),
        ],
      ],
    );
  }
}

/// The menu as a phone's bottom sheet: the item named over its rows.
class _ItemMenuSheet extends ConsumerWidget {
  final ItemMenuButton menu;
  final bool keyboard;
  final ValueChanged<ItemMenuAction> onChosen;

  const _ItemMenuSheet({
    required this.menu,
    required this.keyboard,
    required this.onChosen,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = menu.item;
    final groups = _watchGroups(ref, menu);
    final (kind, by) = switch (item.browseType) {
      BrowseType.album => ('ALBUM', item.album?.artist?.name),
      BrowseType.playlist => ('PLAYLIST', item.playlist?.owner?.name),
      _ => ('TRACK', item.track?.performer?.name),
    };
    final first = groups.firstOrNull?.firstOrNull?.action;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(
          title: kind,
          summary: [
            ItemMenuButton.nameOf(item),
            if (by != null && by.trim().isNotEmpty) by.trim(),
          ].join(' · '),
        ),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, group) in groups.indexed) ...[
                  if (index > 0) const SheetDivider(),
                  for (final entry in group)
                    SheetRow(
                      key: ValueKey('item-menu-${entry.action.name}'),
                      icon: entry.icon,
                      iconSize: SheetRow.menuIconSize,
                      iconBackground: KalinkaColors.surfaceElevated,
                      iconColor: KalinkaColors.textSecondary,
                      label: entry.label,
                      autofocus: keyboard && entry.action == first,
                      onTap: entry.enabled
                          ? () => onChosen(entry.action)
                          : null,
                    ),
                ],
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
