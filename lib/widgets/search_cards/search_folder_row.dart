import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/data_model.dart';
import '../../providers/search_session_provider.dart';
import '../../providers/selection_state_provider.dart';
import '../../theme/app_theme.dart';
import '../../utils/playback_utils.dart';
import '../keyboard/keyboard_activation.dart';
import '../keyboard/remote_long_press.dart';
import '../modifier_click.dart';
import '../tap_highlight.dart';
import '../track_format_badge.dart';
import 'long_press_ring_painter.dart';
import 'row_columns.dart';
import 'selection_mark.dart';
import 'track_row_support.dart';

/// A folder of a file-backed source: its cover — composed from the covers
/// under it — how many tracks it holds, and a tap that shows it in place of
/// the folder it is listed in. It never unrolls. Held, it joins a selection
/// whole, every track below it included; while one is open, a tap toggles it.
class SearchFolderRow extends ConsumerStatefulWidget {
  final BrowseItem item;

  static const artwork = 68.0;
  static const gap = 16.0;
  static const verticalPadding = 5.0;
  static const radius = 8.0;
  static const glyph = Positioned(
    right: 4,
    bottom: 4,
    child: CornerGlyph(Icons.folder_outlined),
  );

  /// Mounted volumes use the compact device icon and status from Settings.
  final Widget? volumeLabel;

  /// Shares the row highlight, with its own gestures and keyboard focus.
  final Widget? volumeAction;

  const SearchFolderRow({
    super.key,
    required this.item,
    this.volumeLabel,
    this.volumeAction,
  });

  @override
  ConsumerState<SearchFolderRow> createState() => _SearchFolderRowState();
}

/// What a folder holds, in the words its page would use: "Folders", then the
/// badges of the formats among its own tracks. [rest] follows them.
class _FolderType extends StatelessWidget {
  final CatalogContents contents;
  final String rest;
  final int maxLines;

  const _FolderType({
    required this.contents,
    this.rest = '',
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    final parts = <InlineSpan>[
      if (contents.folders > 0) const TextSpan(text: 'Folders'),
      for (final mark in formatMarks(contents.formats))
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          // The text already scales what it holds.
          child: MediaQuery.withNoTextScaling(
            child: TrackFormatBadge(mark: mark, opens: false),
          ),
        ),
      if (rest.isNotEmpty) TextSpan(text: '\u00B7 $rest'),
    ];
    return Text.rich(
      TextSpan(
        children: [
          for (final (i, part) in parts.indexed) ...[
            if (i > 0) const TextSpan(text: ' '),
            part,
          ],
        ],
      ),
      style: KalinkaTextStyles.trackRowSubtitle,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _SearchFolderRowState extends ConsumerState<SearchFolderRow>
    with LongPressRingMixin {
  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final volume = widget.volumeLabel != null;
    const volumeChevronWidth = 52.0;
    const chevron = Icon(
      Icons.chevron_right,
      size: 22,
      color: KalinkaColors.textMuted,
    );
    final side = volume ? 24.0 : SearchFolderRow.artwork;
    final subname = item.subname ?? '';
    // What is directly inside, as the source words it: "2 folders · 5 tracks
    // · 45 min". A wide row sets it in its details column in place of the
    // count its second line gives.
    final contents = item.catalog?.description ?? '';
    final details = contents.isNotEmpty ? contents : subname;
    final held = item.catalog?.contents;
    final type = namesContents(held) ? held : null;
    final selectionMode = ref.watch(
      selectionStateProvider.select((s) => s.isActive),
    );
    final action = selectionMode ? null : widget.volumeAction;
    final selected = ref.watch(
      selectionStateProvider.select((s) => s.isContainerSelected(item.id)),
    );
    void toggle() =>
        ref.read(selectionStateProvider.notifier).toggleContainer(item.id);

    void activate() {
      if (selectionMode) {
        toggle();
      } else {
        ref.read(searchSessionProvider.notifier).openFolder(item);
      }
    }

    final folder = RemoteLongPress(
      onLongPress: selectionMode ? null : toggle,
      onHoldChanged: remoteHoldRing,
      child: ModifierClick(
        onModifiedClick: selectionMode ? null : toggle,
        child: Semantics(
          button: true,
          selected: selectionMode ? selected : null,
          label: selectionMode
              ? '${selected ? 'Deselect' : 'Select'} folder ${item.name}'
              : 'Open folder ${item.name}',
          child: KeyboardActivation(
            onActivate: activate,
            showFocusOutline: false,
            child: GestureDetector(
              onTap: activate,
              onLongPressStart: selectionMode
                  ? null
                  : (_) => startLongPressRing(toggle),
              onLongPressEnd: selectionMode
                  ? null
                  : (_) => cancelLongPressRing(),
              onLongPressCancel: selectionMode ? null : cancelLongPressRing,
              behavior: HitTestBehavior.opaque,
              child: RowColumnsScope(
                builder: (context, columns) => AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  color: selected
                      ? KalinkaColors.accent.withValues(alpha: 0.07)
                      : Colors.transparent,
                  padding: volume
                      ? const EdgeInsets.fromLTRB(16, 14, 0, 14)
                      : const EdgeInsets.symmetric(
                          vertical: SearchFolderRow.verticalPadding,
                        ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: side,
                        height: side,
                        child: Stack(
                          children: [
                            if (volume)
                              Icon(
                                itemIcon(item.icon) ?? Icons.folder_outlined,
                                size: side,
                                color: KalinkaColors.textSecondary,
                              )
                            else
                              TrackThumb(
                                item: item,
                                size: SearchFolderRow.artwork,
                                radius: SearchFolderRow.radius,
                              ),
                            // Unless the thumbnail is already the folder icon.
                            if (!volume && !drawsItemIcon(item))
                              SearchFolderRow.glyph,
                            if (longPressing && longPressProgress > 0)
                              Positioned.fill(
                                child: CustomPaint(
                                  painter: LongPressRingPainter(
                                    progress: longPressProgress,
                                    color: KalinkaColors.accent,
                                  ),
                                ),
                              ),
                            if (selectionMode)
                              SelectionMark(
                                selected: selected,
                                radius: SearchFolderRow.radius,
                              ),
                          ],
                        ),
                      ),
                      SizedBox(width: volume ? 12 : SearchFolderRow.gap),
                      Expanded(
                        child:
                            widget.volumeLabel ??
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  item.name ?? '',
                                  style: KalinkaTextStyles.trackRowTitle
                                      .copyWith(
                                        color: selected
                                            ? KalinkaColors.accentTint
                                            : null,
                                      ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 3),
                                if (type != null && !columns.artist)
                                  _FolderType(
                                    contents: type,
                                    rest: columns.detail ? '' : subname,
                                  )
                                else
                                  Text(
                                    subname.isEmpty || columns.detail
                                        ? 'Folder'
                                        : 'Folder · $subname',
                                    style: KalinkaTextStyles.trackRowSubtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                      ),
                      const SizedBox(width: 12),
                      if (volume) ...[
                        if (action != null)
                          const SizedBox(width: kKalinkaPillTarget),
                        const SizedBox(
                          width: volumeChevronWidth,
                          child: chevron,
                        ),
                      ] else ...[
                        RowColumnCells(
                          columns: columns,
                          detail: details,
                          type: type == null
                              ? null
                              : _FolderType(contents: type, maxLines: 2),
                          sourceOf: item.id,
                        ),
                        RowTrailing(columns: columns, child: chevron),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (!volume) return HoverHighlight(child: folder);
    return HoverHighlight(
      position: DecorationPosition.background,
      child: Stack(
        alignment: Alignment.center,
        children: [
          folder,
          if (action != null)
            PositionedDirectional(end: volumeChevronWidth, child: action),
        ],
      ),
    );
  }
}
