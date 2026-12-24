import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/data_model.dart';
import '../../providers/search_session_provider.dart';
import '../../providers/selection_state_provider.dart';
import '../../theme/app_theme.dart';
import '../keyboard/keyboard_activation.dart';
import '../keyboard/remote_long_press.dart';
import '../modifier_click.dart';
import '../tap_highlight.dart';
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

  const SearchFolderRow({super.key, required this.item});

  @override
  ConsumerState<SearchFolderRow> createState() => _SearchFolderRowState();
}

class _SearchFolderRowState extends ConsumerState<SearchFolderRow>
    with LongPressRingMixin {
  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final subname = item.subname ?? '';
    // What is directly inside, as the source words it: "2 folders · 5 tracks
    // · 45 min". A wide row sets it in its details column in place of the
    // count its second line gives.
    final contents = item.catalog?.description ?? '';
    final details = contents.isNotEmpty ? contents : subname;
    final selectionMode = ref.watch(
      selectionStateProvider.select((s) => s.isActive),
    );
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

    return RemoteLongPress(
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
          child: HoverHighlight(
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
                    padding: const EdgeInsets.symmetric(
                      vertical: SearchFolderRow.verticalPadding,
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: SearchFolderRow.artwork,
                          height: SearchFolderRow.artwork,
                          child: Stack(
                            children: [
                              TrackThumb(
                                item: item,
                                size: SearchFolderRow.artwork,
                                radius: SearchFolderRow.radius,
                              ),
                              // Unless the thumbnail is already the folder icon.
                              if (!drawsItemIcon(item)) SearchFolderRow.glyph,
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
                        const SizedBox(width: SearchFolderRow.gap),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                item.name ?? '',
                                style: KalinkaTextStyles.trackRowTitle.copyWith(
                                  color: selected
                                      ? KalinkaColors.accentTint
                                      : null,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 3),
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
                        RowColumnCells(
                          columns: columns,
                          detail: details,
                          sourceOf: item.id,
                        ),
                        RowTrailing(
                          columns: columns,
                          child: const Icon(
                            Icons.chevron_right,
                            size: 22,
                            color: KalinkaColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
