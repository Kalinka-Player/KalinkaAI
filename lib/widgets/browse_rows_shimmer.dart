import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import '../providers/selection_state_provider.dart';
import '../theme/app_theme.dart';
import 'loading_shimmer.dart';
import 'search_cards/row_columns.dart';
import 'search_cards/search_folder_row.dart';
import 'search_cards/search_track_row.dart';
import 'track_tile_layout.dart';

/// The geometry of the row being loaded. Folder tracks keep a number
/// before their cover. On an album the number takes the cover's place.
enum ShimmerRowShape {
  row(kTrackTileArtworkSize, 10, kTrackTileVerticalPadding, lineGap: 2),
  album(60, 12, 8, radius: 10, topAligned: true),
  artist(60, 12, 10, radius: 30),
  playlist(56, 12, 8, radius: 10, topAligned: true),
  catalog(60, 12, 0, radius: 10),
  collection(64, 14, 10, radius: 10, lineGap: 5, dividerHeight: 1),
  listedCollection(64, 14, 10, radius: 10, lineGap: 5),
  folder(
    SearchFolderRow.artwork,
    SearchFolderRow.gap,
    SearchFolderRow.verticalPadding,
    radius: SearchFolderRow.radius,
    lineGap: 3,
  ),
  folderTrack(kTrackTileArtworkSize, 10, kTrackTileVerticalPadding, lineGap: 2),
  albumTrack(
    kTrackTileArtworkSize,
    10,
    kTrackTileVerticalPadding,
    dividerHeight: 1,
  ),
  compactAlbumTrack(kTrackTileArtworkSize, 10, 4, dividerHeight: 1);

  final double artwork;
  final double gap;
  final double verticalPadding;
  final double radius;
  final double lineGap;
  final double dividerHeight;
  final bool topAligned;

  const ShimmerRowShape(
    this.artwork,
    this.gap,
    this.verticalPadding, {
    this.radius = 6,
    this.lineGap = 0,
    this.dividerHeight = 14,
    this.topAligned = false,
  });

  static ShimmerRowShape forPreview(PreviewContentType? type) => switch (type) {
    PreviewContentType.album => album,
    PreviewContentType.artist => artist,
    PreviewContentType.playlist => playlist,
    PreviewContentType.catalog => catalog,
    _ => row,
  };

  bool get inAlbum => this == albumTrack || this == compactAlbumTrack;
  bool get track => this == row || this == folderTrack || inAlbum;

  double get left => this == folder ? 0 : 3;
  double get textInset =>
      left +
      artwork +
      gap +
      (this == folderTrack ? SearchTrackRow.folderNumberWidth : 0);
  // A single-line catalog ListTile caps its leading widget at 56.
  double get artworkHeight => this == catalog ? 56 : artwork;
  double get height => artworkHeight + verticalPadding * 2;
}

/// A block of rows with a single pulse. Places in paged listings stay still.
class BrowseRowsShimmer extends ConsumerWidget {
  final int count;
  final bool leadingDivider;
  final ShimmerRowShape shape;
  final bool still;
  final bool header;

  const BrowseRowsShimmer({
    super.key,
    this.count = 3,
    this.leadingDivider = false,
    this.shape = ShimmerRowShape.row,
    this.still = false,
    this.header = false,
  });

  /// A standalone results list or preview, with the columns its kind earns.
  static Widget listing({
    required int count,
    required ShimmerRowShape shape,
    bool table = true,
  }) => RowColumnsListing(
    details: true,
    artists: shape == ShimmerRowShape.album || shape.track,
    tracks: shape.track,
    table: table,
    child: BrowseRowsShimmer(count: count, shape: shape, header: table),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selecting =
        shape.track &&
        ref.watch(selectionStateProvider.select((s) => s.isActive));
    final block = RowColumnsScope(
      builder: (context, columns) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header)
            RowColumnsHeader(tracks: shape.track, titleInset: shape.textInset),
          for (int i = 0; i < count; i++) ...[
            if (leadingDivider || i > 0)
              Padding(
                padding: EdgeInsets.only(left: shape.textInset),
                child: Divider(
                  color: KalinkaColors.borderSubtle,
                  thickness: 1,
                  height: shape.dividerHeight,
                ),
              ),
            _row(context, columns, selecting),
          ],
        ],
      ),
    );
    return still ? ExcludeSemantics(child: block) : ShimmerPulse(child: block);
  }

  Widget _artwork() {
    final box = ShimmerBlock(
      width: shape.artwork,
      height: shape.artworkHeight,
      radius: shape.radius,
    );
    if (shape == ShimmerRowShape.folder) {
      return Stack(children: [box, SearchFolderRow.glyph]);
    }
    if (shape.inAlbum) {
      return SizedBox.square(dimension: shape.artwork, child: _number);
    }
    return box;
  }

  static const _number = Center(
    child: ShimmerBlock(width: 10, height: 10, radius: 3),
  );

  Widget _row(BuildContext context, RowColumns columns, bool selecting) {
    final folder = shape == ShimmerRowShape.folder;
    final catalog = shape == ShimmerRowShape.catalog;
    if (catalog) columns = RowColumns.none;
    final title = switch (shape) {
      ShimmerRowShape.collection ||
      ShimmerRowShape.listedCollection => KalinkaTextStyles.listName,
      _ when shape.inAlbum => KalinkaTextStyles.trackRowTitle.copyWith(
        fontSize: 16,
      ),
      _ => KalinkaTextStyles.trackRowTitle,
    };
    final subtitle = KalinkaTextStyles.trackRowSubtitle;
    final scale = MediaQuery.textScalerOf(context);
    final singleLine =
        catalog ||
        shape.inAlbum ||
        shape.track &&
            columns.artist &&
            RowColumnsListing.hideTrackTypeOf(context);
    // Once the metadata has its own columns only the type label remains.
    final typeOnly = shape.track ? columns.artist : columns.detail;
    final caption = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ShimmerLine(title, widthFactor: .7, maxWidth: scale.scale(320)),
        if (!singleLine) ...[
          SizedBox(height: shape.lineGap),
          ShimmerLine(
            subtitle,
            widthFactor: .45,
            maxWidth: scale.scale(typeOnly ? 44 : 170),
          ),
        ],
      ],
    );

    return Padding(
      padding: EdgeInsets.symmetric(vertical: shape.verticalPadding),
      child: Row(
        crossAxisAlignment: shape.topAligned
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          if (shape == ShimmerRowShape.folderTrack)
            const SizedBox(
              width: SearchTrackRow.folderNumberWidth,
              child: _number,
            ),
          SizedBox(width: shape.left),
          _artwork(),
          SizedBox(width: shape.gap),
          Expanded(child: caption),
          if (columns.any)
            SizedBox(
              height: shape.topAligned ? 60 : null,
              child: RowColumnCells.layout(
                columns,
                artist: folder && !columns.contents
                    ? null
                    : ShimmerLine(subtitle, widthFactor: .65),
                detail: ShimmerLine(subtitle, widthFactor: .65),
                source: ShimmerLine(subtitle, widthFactor: .55),
              ),
            ),
          RowTrailing(
            columns: columns,
            child: folder
                ? const Icon(
                    Icons.chevron_right,
                    size: 22,
                    color: KalinkaColors.textMuted,
                  )
                : shape.track
                ? Padding(
                    padding: EdgeInsets.only(
                      right: columns.afterTime(selecting: selecting),
                    ),
                    child: const ShimmerBlock(width: 26, height: 9, radius: 4),
                  )
                : const SizedBox(width: 48),
          ),
        ],
      ),
    );
  }
}

/// Stands in while it is not yet known what will load, so no placeholder
/// claims a shape the content then breaks.
class LoadingSpinner extends StatelessWidget {
  const LoadingSpinner({super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading',
      child: const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: KalinkaColors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}
