import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/data_model.dart';
import '../../providers/favorites_provider.dart';
import '../../providers/selection_state_provider.dart';
import '../../providers/source_modules_provider.dart';
import '../../theme/app_theme.dart';
import '../../utils/playback_utils.dart';
import '../source_badge.dart';
import '../track_format_badge.dart';
import 'item_menu.dart';
import 'row_enqueue_button.dart';

/// The columns a listing row adds as it widens, each taking over what the
/// row's second line said: the details first — a track's album, an album's
/// year and size, what a folder or playlist holds — then the artist, then the
/// source. Every width here comes from the row's own width and the columns
/// end a fixed [gutter] from its right edge, so rows of one listing —
/// whatever they list — align their metadata with the same headings.
class RowColumns {
  /// The row's full width, edge to edge.
  final double width;

  /// False where no row of the listing has details to show, so none keeps
  /// an empty column for them.
  final bool details;

  /// False where no row of the listing names an artist; the details take
  /// that column's room instead.
  final bool artists;

  /// Whether the listing's folders say what they hold. Their rows do so in
  /// the artist column, which the listing then has whoever its rows name.
  final bool contents;
  final bool showSource;
  final bool tracks;

  /// False where no track of the listing can be marked a favourite, so no
  /// row keeps room for a heart.
  final bool favorites;
  final double textScale;

  const RowColumns(
    this.width, {
    this.details = true,
    this.artists = true,
    this.contents = false,
    this.showSource = true,
    this.tracks = false,
    this.favorites = false,
    this.textScale = 1,
  });

  static const none = RowColumns(0);

  /// What a row keeps right of its columns for its own controls: a gap, a
  /// play button, a chevron and the ⋮, and a track's heart where the listing
  /// keeps room for one.
  double get gutter => gap + 92 + ItemMenuButton.width + _favoriteRoom;
  static const double gap = 16;

  bool get detail => details && width >= (tracks ? 576 : 600) * textScale;
  bool get _artistFits => width >= (tracks ? 1000 : 800) * textScale;
  bool get _middle => artists || contents;
  bool get artist => _middle && _artistFits;
  bool get source => showSource && width >= (tracks ? 1200 : 1000) * textScale;
  bool get any => detail || artist || source;

  /// Wide enough for a track's Album column; a track row then has room for
  /// its own enqueue button, where it otherwise relies on a swipe, and an
  /// album's, playlist's or collection's for its play button, where it
  /// otherwise relies on the ⋮.
  bool get wide => width >= 576 * textScale;

  /// Wide enough for a track's title to share its line with its format's
  /// badge. A narrower row, or larger text, keeps the line for the title.
  bool get format => width >= TrackFormatBadge.minRowWidth * textScale;

  /// A track's heart: the +'s square beside it on a wide row, and at a
  /// narrow row's end, where there is no +, a whole touch target.
  double get favoriteSize => wide ? RowEnqueueButton.size : 48;

  /// Between a wide row's heart and its +, so a click meant for one never
  /// lands on the other.
  static const double favoriteGap = 16;

  double get _favoriteRoom =>
      favorites ? favoriteSize + (wide ? favoriteGap : 0) : 0;

  /// What a track row sets between its time and its right padding: the
  /// heart where the listing keeps room for one, then on a wide row the +,
  /// then the ⋮. All of them go while tracks are picked, leaving the time a
  /// small inset from the edge. The header holds TIME as far in, so it stays
  /// over the times.
  double afterTime({required bool selecting}) => selecting
      ? RowEnqueueButton.gap
      : RowEnqueueButton.gap +
            _favoriteRoom +
            (wide ? RowEnqueueButton.size : 0) +
            ItemMenuButton.width;

  double get detailWidth =>
      (width * (tracks ? 0.26 : 0.2)).clamp(
        // A folder's "12 folders · 120 tracks · 12 hr 45 min" fits in 208,
        // kept only beside its type: without that column the name has both.
        (tracks
                ? 200.0
                : contents && _artistFits
                ? 208.0
                : 140.0) *
            textScale,
        (tracks ? 320.0 : 280.0) * textScale,
      ) +
      (!_middle && _artistFits ? artistWidth + gap : 0);
  double get artistWidth =>
      (width * 0.16).clamp(120.0 * textScale, 220.0 * textScale);
  static const double sourceWidth = 160;

  /// The row's trailing slot, sized so its columns end at [gutter] from the
  /// edge; [inset] is what the row already holds between the slot and it.
  double trailingWidth(double inset) => gutter - inset;
}

/// Hands each row of a listing the columns its width earns. Placed outside
/// the row's own padding so its width is the row's.
class RowColumnsScope extends StatelessWidget {
  final Widget Function(BuildContext context, RowColumns columns) builder;

  const RowColumnsScope({super.key, required this.builder});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => builder(
      context,
      RowColumns(
        constraints.maxWidth,
        details:
            RowColumnsListing.tableOf(context) &&
            RowColumnsListing.detailsOf(context),
        artists:
            RowColumnsListing.tableOf(context) &&
            RowColumnsListing.artistsOf(context),
        contents:
            RowColumnsListing.tableOf(context) &&
            RowColumnsListing.contentsOf(context),
        showSource:
            RowColumnsListing.tableOf(context) &&
            SourceAttributionScope.of(context) == null,
        tracks: RowColumnsListing.tracksOf(context),
        favorites: RowColumnsListing.favoritesOf(context),
        textScale: MediaQuery.textScalerOf(context).scale(14) / 14,
      ),
    ),
  );
}

/// Tells a listing's rows and its header whether any row has details, so
/// a listing whose source sends none — albums without a year, size or genre
/// — draws no Details column at all.
class RowColumnsListing extends InheritedWidget {
  final bool details;
  final bool artists;

  /// As [RowColumns.contents].
  final bool contents;
  final bool tracks;
  final bool hideTrackType;

  /// Whether any of the listing's tracks can be marked a favourite. Every
  /// track row then keeps the heart's room, so times stay in one column; a
  /// listing where none can gives up no width for it.
  final bool favorites;

  /// False where the listing's heading already says the one format all its
  /// tracks share, an album's as a rule, so no row repeats it.
  final bool formats;

  /// False where the rows are of more than one kind: a column would hold an
  /// album under one row and an artist's count under the next, so each row
  /// says what it is on its own second line and no header names columns.
  final bool table;

  const RowColumnsListing({
    super.key,
    required this.details,
    this.artists = true,
    this.contents = false,
    this.tracks = false,
    this.hideTrackType = false,
    this.favorites = false,
    this.formats = true,
    this.table = true,
    required super.child,
  });

  static bool tableOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RowColumnsListing>()?.table ??
      true;

  /// Whether [items] are all of one kind, and so read as a table.
  static bool oneKind(Iterable<BrowseItem> items) =>
      items.map((item) => item.browseType).toSet().length <= 1;

  static bool detailsOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<RowColumnsListing>()
          ?.details ??
      true;

  static bool artistsOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<RowColumnsListing>()
          ?.artists ??
      true;

  static bool contentsOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<RowColumnsListing>()
          ?.contents ??
      false;

  static bool tracksOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RowColumnsListing>()?.tracks ??
      false;

  static bool hideTrackTypeOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<RowColumnsListing>()
          ?.hideTrackType ??
      false;

  static bool favoritesOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<RowColumnsListing>()
          ?.favorites ??
      false;

  static bool formatsOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<RowColumnsListing>()
          ?.formats ??
      true;

  /// Whether any of [items] would fill the Details column. Only albums are
  /// known to come without; any other row is taken to have some.
  static bool anyDetails(Iterable<BrowseItem> items) => items.any((item) {
    final album = item.album;
    if (item.browseType != BrowseType.album || album == null) return true;
    return album.year != null ||
        album.trackCount != null ||
        album.genres.isNotEmpty;
  });

  /// Whether any of [items] would fill the Artist column: only tracks and
  /// albums name one.
  static bool anyArtists(Iterable<BrowseItem> items) => items.any(
    (item) =>
        item.browseType == BrowseType.track ||
        item.browseType == BrowseType.album,
  );

  /// Whether any of [items] is a folder that says what it holds.
  static bool anyContents(Iterable<BrowseItem> items) =>
      items.any((item) => namesContents(item.catalog?.contents));

  /// Whether any track among [items] can be marked a favourite, [keeping]
  /// being the sources that keep them.
  static bool anyFavorites(Iterable<BrowseItem> items, Set<String> keeping) =>
      keeping.isNotEmpty &&
      items.any(
        (item) =>
            item.browseType == BrowseType.track &&
            favoriteSourceOf(item.id, keeping) != null,
      );

  @override
  bool updateShouldNotify(RowColumnsListing oldWidget) =>
      details != oldWidget.details ||
      artists != oldWidget.artists ||
      contents != oldWidget.contents ||
      tracks != oldWidget.tracks ||
      hideTrackType != oldWidget.hideTrackType ||
      favorites != oldWidget.favorites ||
      formats != oldWidget.formats ||
      table != oldWidget.table;
}

/// Cells align with the header through shared widths and quiet whitespace.
class RowColumnCells extends ConsumerWidget {
  final RowColumns columns;

  /// A track's album; for any other row, what its second line said of it.
  final String? detail;
  final String? artist;

  /// In place of [artist], the type of what a folder holds.
  final Widget? type;

  /// The entity whose source the source column names.
  final String? sourceOf;

  /// In place of [sourceOf]'s, where a row draws its sources itself.
  final Widget? sourceCell;

  /// The track's format in figures — FLAC 24/96, MP3 — said after the source
  /// where the source gives one, so a listing without formats keeps no empty
  /// column.
  final String? format;

  /// [format] in words, for a screen reader.
  final String? formatSpoken;

  const RowColumnCells({
    super.key,
    required this.columns,
    this.detail,
    this.artist,
    this.type,
    this.sourceOf,
    this.sourceCell,
    this.format,
    this.formatSpoken,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!columns.any) return const SizedBox.shrink();
    Widget text(String? value) => Text(
      value ?? '',
      style: KalinkaTextStyles.trackRowSubtitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return layout(
      columns,
      artist: type ?? text(artist),
      detail: text(detail),
      source:
          sourceCell ??
          (sourceOf == null
              ? null
              : _SourceCell(
                  entityId: sourceOf!,
                  format: format,
                  formatSpoken: formatSpoken,
                )),
    );
  }

  /// Keep the same columns for loaded values and their placeholders.
  static Widget layout(
    RowColumns columns, {
    Widget? artist,
    Widget? detail,
    Widget? source,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (columns.artist) ...[
        const SizedBox(width: RowColumns.gap),
        SizedBox(width: columns.artistWidth, child: artist),
      ],
      if (columns.detail) ...[
        const SizedBox(width: RowColumns.gap),
        SizedBox(width: columns.detailWidth, child: detail),
      ],
      if (columns.source) ...[
        const SizedBox(width: RowColumns.gap),
        SizedBox(width: RowColumns.sourceWidth, child: source),
      ],
    ],
  );
}

class _SourceCell extends ConsumerWidget {
  final String entityId;
  final String? format;
  final String? formatSpoken;

  const _SourceCell({required this.entityId, this.format, this.formatSpoken});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = sourceOfId(entityId);
    final title = source == null
        ? null
        : ref.watch(sourceDisplayInfoProvider)[source]?.title;
    return Row(
      children: [
        if (sourceBadgeVisible(ref, entityId)) ...[
          SourceBadge(entityId: entityId),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            title ?? '',
            style: KalinkaTextStyles.trackRowSubtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        // A long source name gives way; the format is never cut.
        if (format != null && format!.isNotEmpty) ...[
          if (title != null && title.isNotEmpty) const SizedBox(width: 8),
          Text(
            format!,
            semanticsLabel: formatSpoken,
            style: KalinkaTextStyles.trackFormatFigures,
            maxLines: 1,
            softWrap: false,
          ),
        ],
      ],
    );
  }
}

/// Names a listing's columns above its first row, while its rows have any,
/// over the same hairline that runs between its rows. A listing of tracks
/// alone calls the details its album and the trailing figure its time; any
/// other listing calls them details.
class RowColumnsHeader extends ConsumerWidget {
  /// Whether every row is a track.
  final bool tracks;

  /// Where the first row's words begin, for the name's label to start too.
  final double titleInset;

  const RowColumnsHeader({
    super.key,
    required this.tracks,
    required this.titleInset,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selecting = ref.watch(
      selectionStateProvider.select((s) => s.isActive),
    );
    return RowColumnsScope(
      builder: (context, columns) {
        if (!columns.any) return const SizedBox.shrink();
        Widget label(String text) => Text(
          text,
          style: KalinkaTextStyles.sectionLabel.copyWith(
            fontSize: KalinkaTypography.baseSize - 3,
            letterSpacing: 1.2,
            color: KalinkaColors.textMuted,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        const line = SizedBox(width: RowColumns.gap);
        final names = Padding(
          // Room from whatever heads the listing.
          padding: EdgeInsets.only(left: titleInset, top: 10),
          child: Row(
            children: [
              Expanded(child: label(tracks ? 'TITLE' : 'NAME')),
              if (columns.artist) ...[
                line,
                SizedBox(
                  width: columns.artistWidth,
                  child: label(!tracks && columns.contents ? 'TYPE' : 'ARTIST'),
                ),
              ],
              if (columns.detail) ...[
                line,
                SizedBox(
                  width: columns.detailWidth,
                  child: label(tracks ? 'ALBUM' : 'DETAILS'),
                ),
              ],
              if (columns.source) ...[
                line,
                SizedBox(width: RowColumns.sourceWidth, child: label('SOURCE')),
              ],
              // Over the duration, which a track row sets before its own
              // controls.
              SizedBox(
                width: columns.gutter,
                child: tracks
                    ? Align(
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: EdgeInsets.only(
                            right: columns.afterTime(selecting: selecting),
                          ),
                          child: label('TIME'),
                        ),
                      )
                    : null,
              ),
            ],
          ),
        );
        return Semantics(
          container: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              names,
              // Drawn as the separators between rows are, from the first
              // row's words to the edge.
              Padding(
                padding: EdgeInsets.only(left: titleInset),
                child: const Divider(
                  height: 14,
                  thickness: 1,
                  color: KalinkaColors.borderSubtle,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A row's trailing controls, held to the slot [RowColumns] keeps for them
/// while the row shows columns; as they are otherwise.
class RowTrailing extends StatelessWidget {
  final RowColumns columns;

  /// Room the row keeps between this slot and its right edge.
  final double inset;
  final Widget child;

  const RowTrailing({
    super.key,
    required this.columns,
    required this.child,
    this.inset = 0,
  });

  @override
  Widget build(BuildContext context) {
    if (!columns.any) return child;
    return SizedBox(
      width: columns.trailingWidth(inset),
      child: Align(alignment: Alignment.centerRight, child: child),
    );
  }
}
