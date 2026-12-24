import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/browse_filters.dart';
import '../../data_model/data_model.dart';
import '../../providers/box_control_provider.dart';
import '../../providers/catalog_section_provider.dart';
import '../../providers/pinned_catalogs_provider.dart';
import '../../providers/search_session_provider.dart';
import '../../providers/shelf_preview_provider.dart';
import '../../theme/app_theme.dart';
import '../browse_rows_shimmer.dart';
import '../home/home_preview_layout.dart';
import '../home/home_preview_switch.dart';
import '../home/preview_shelf.dart';
import '../pull_to_refresh.dart';
import '../search_cards/browse_item_rows.dart';
import '../search_cards/browse_navigation_scope.dart';
import '../shelf_heading.dart';
import 'browse_visit_scope.dart';

/// Items a shelf shows when its source did not say.
const _defaultPreviewLimit = 5;

/// How many tracks a shelf of them lists before View All.
const _trackPreviewLimit = 5;

/// The fewest covers a rail of them asks for: it scrolls, and builds only
/// the cards in view.
const _coverPreviewLimit = 12;

// My Library declares its shelves up front as image previews. Only a
// shelf discovered among ordinary grid cards needs a carousel hint.
bool _isBrowsableShelf(BrowseItem item) =>
    item.canBrowse &&
    (item.catalog?.role == CatalogRole.discovery ||
        item.catalog?.role == CatalogRole.library);

/// A catalog supplied by the listing itself can ask for a preview on this
/// page. Other carousels, such as a source's featured card, stay links.
bool previewsInPlace(BrowseItem item, {BrowseFilterQuery? query}) {
  final catalog = item.catalog;
  if (catalog == null ||
      !_isBrowsableShelf(item) ||
      catalog.previewConfig?.type != PreviewType.carousel) {
    return false;
  }
  // A result returned by the parent is still a destination when its own
  // listing can't apply the parent's filter. Leave it as an ordinary card.
  return query == null ||
      query.isEmpty ||
      query.isHonouredBy(_shelfFilters(item, catalog));
}

BrowseFilterCapabilities _shelfFilters(BrowseItem section, Catalog catalog) =>
    BrowseFilterCapabilities.fromSpecs(catalog.filters, catalogId: section.id);

/// Albums, artists and playlists, which a shelf shows as covers.
bool _coverKind(BrowseType type) =>
    type == BrowseType.album ||
    type == BrowseType.artist ||
    type == BrowseType.playlist;

/// Prefer the declared content type. An untyped carousel can mix kinds.
/// For other untyped shelves, wait for the first item to decide.
bool? _coverShelf(Catalog catalog, [List<BrowseItem>? items]) =>
    switch (catalog.previewConfig?.contentType) {
      PreviewContentType.album ||
      PreviewContentType.artist ||
      PreviewContentType.playlist => true,
      PreviewContentType.track => false,
      PreviewContentType.catalog =>
        catalog.previewConfig?.type == PreviewType.carousel,
      // An explicitly mixed carousel keeps the source's order, even when
      // a track happens to come first.
      _ when catalog.previewConfig?.type == PreviewType.carousel => true,
      _ =>
        items == null || items.isEmpty
            ? null
            : _coverKind(items.first.browseType),
    };

/// How many rows a shelf shows: what its source asked for, tracks at most
/// [_trackPreviewLimit].
int _rowLimit(Catalog catalog, [List<BrowseItem>? items]) {
  final asked = catalog.previewConfig?.itemsCount ?? _defaultPreviewLimit;
  final declared = catalog.previewConfig?.contentType;
  final tracks =
      declared == PreviewContentType.track ||
      ((declared == null || declared == PreviewContentType.unknown) &&
          items != null &&
          items.isNotEmpty &&
          items.first.browseType == BrowseType.track);
  return tracks ? math.min(asked, _trackPreviewLimit) : asked;
}

/// A catalog made of several shelves — one per entity kind it holds — each
/// filled by its own browse request.
///
/// The page shows this only while no kind is chosen; choosing one narrows the
/// catalog itself to a flat list, which is the same listing a shelf shows.
/// Shelves load independently, so a slow one never holds up the rest, and a
/// shelf that cannot honour the page's filter is not shown at all.
class CatalogSectionsView extends ConsumerStatefulWidget {
  final CatalogPage page;
  final BrowseFilterQuery query;

  /// Refetches shelves after a collection changes.
  final int revision;

  /// Content below the pinned header, scrolling with the shelves.
  final Widget header;
  final Widget? sliverHeader;
  final double topInset;

  /// Shown when all eligible shelves are empty.
  final Widget empty;

  /// Opens one shelf in full, by narrowing the page to that kind.
  final ValueChanged<SearchType> onViewAll;

  const CatalogSectionsView({
    super.key,
    required this.page,
    required this.query,
    required this.revision,
    required this.header,
    this.sliverHeader,
    this.topInset = 0,
    required this.empty,
    required this.onViewAll,
  });

  @override
  ConsumerState<CatalogSectionsView> createState() =>
      _CatalogSectionsViewState();
}

class _CatalogSectionsViewState extends ConsumerState<CatalogSectionsView> {
  // Empty shelves take no height, so later shelves load until one has rows
  // or all have reported empty.
  final _empty = <CatalogSectionRequest>{};

  late List<_ShelfPlan> _shelves = _planShelves();

  List<_ShelfPlan> _planShelves() => [
    for (final section in widget.page.sections)
      ?_plan(section, widget.query, widget.revision),
  ];

  @override
  void didUpdateWidget(CatalogSectionsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.page == oldWidget.page &&
        widget.revision == oldWidget.revision &&
        widget.query.facetsChangedFrom(oldWidget.query).isEmpty) {
      return;
    }
    _shelves = _planShelves();
    _empty.retainAll({for (final shelf in _shelves) shelf.request});
  }

  void _reportEmpty(CatalogSectionRequest request) {
    if (mounted && !_empty.contains(request)) {
      setState(() => _empty.add(request));
    }
  }

  /// Fetches every shelf again, each showing what it had until its own
  /// answer lands. One that was empty may not be any more; one that failed
  /// says so in its own space.
  Future<void> _refresh() async {
    // One out of view loads when it comes into view; one left out as empty
    // must be asked whether it still is.
    final requests = [
      for (final shelf in _shelves)
        if (ref.read(catalogSectionProvider(shelf.request).exists) ||
            _empty.contains(shelf.request))
          shelf.request,
    ];
    // Read before it is held: holding builds one that was not alive, which
    // fetches it already.
    final alive = [
      for (final request in requests)
        ref.read(catalogSectionProvider(request).exists),
    ];
    // A shelf left out as empty watches nothing meanwhile.
    final held = [
      for (final request in requests)
        ref.listenManual(catalogSectionProvider(request), (_, _) {}),
    ];
    try {
      final lists = await Future.wait([
        for (var i = 0; i < requests.length; i++)
          (alive[i]
                  ? ref.refresh(catalogSectionProvider(requests[i]).future)
                  : ref.read(catalogSectionProvider(requests[i]).future))
              .then<BrowseItemsList?>((list) => list, onError: (_) => null),
      ]);
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < requests.length; i++) {
          if (lists[i]?.items.isNotEmpty ?? false) _empty.remove(requests[i]);
        }
      });
    } finally {
      // Let go once a shelf this brings back is built and watching.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        for (final subscription in held) {
          subscription.close();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => PullToRefresh(
    onRefresh: _refresh,
    edgeOffset: widget.topInset,
    child: _buildShelves(),
  );

  Widget _buildShelves() {
    const physics = AlwaysScrollableScrollPhysics();
    final shelves = _shelves;
    if (widget.sliverHeader != null) {
      final empty = shelves.every((shelf) => _empty.contains(shelf.request));
      return CustomScrollView(
        physics: physics,
        slivers: [
          widget.sliverHeader!,
          SliverToBoxAdapter(child: widget.header),
          SliverPadding(
            padding: const EdgeInsets.only(bottom: 24),
            sliver: empty
                ? SliverToBoxAdapter(child: widget.empty)
                : SliverList.builder(
                    itemCount: shelves.length,
                    itemBuilder: (context, index) => _SectionShelf(
                      shelf: shelves[index],
                      onViewAll: widget.onViewAll,
                      onEmpty: _reportEmpty,
                    ),
                  ),
          ),
        ],
      );
    }
    if (shelves.every((shelf) => _empty.contains(shelf.request))) {
      return CustomScrollView(
        physics: physics,
        slivers: [
          SliverToBoxAdapter(child: widget.header),
          // Not filled to the end, which would ask the empty state its
          // intrinsic height.
          SliverLayoutBuilder(
            builder: (context, constraints) => SliverToBoxAdapter(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight:
                      (constraints.viewportMainAxisExtent -
                              constraints.precedingScrollExtent)
                          .clamp(0.0, double.infinity),
                ),
                child: widget.empty,
              ),
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      physics: physics,
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: shelves.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) return widget.header;
        return _SectionShelf(
          shelf: shelves[index - 1],
          onViewAll: widget.onViewAll,
          onEmpty: _reportEmpty,
        );
      },
    );
  }
}

typedef _ShelfPlan = ({
  BrowseItem section,
  Catalog catalog,
  CatalogSectionRequest request,
});

/// Null for a section that is no catalog, and for one the query would reach
/// only in part: a shelf that dropped a constraint would list unfiltered,
/// which reads as filtered and is not, so it stays off the page instead.
_ShelfPlan? _plan(BrowseItem section, BrowseFilterQuery query, int revision) {
  final catalog = section.catalog;
  if (catalog == null) return null;
  // Built from what this shelf declared, never the page's: a constraint the
  // shelf cannot honour is dropped here rather than refused by its source.
  final capabilities = _shelfFilters(section, catalog);
  if (!query.isHonouredBy(capabilities)) return null;
  return (
    section: section,
    catalog: catalog,
    request: (
      id: section.id,
      filter: query.encoded(capabilities),
      // Respect a discovery preview's limit: going past it may require
      // fetching the full list. Other cover rails ask for at least a dozen.
      limit: previewsInPlace(section) || _coverShelf(catalog) == false
          ? _rowLimit(catalog)
          : math.max(_rowLimit(catalog), _coverPreviewLimit),
      revision: revision,
    ),
  );
}

/// Shelves in a page's own scroll. A browsable shelf opens under its own
/// id, so two shelves of the same kind can each have a View All.
class SectionShelves extends StatelessWidget {
  final List<BrowseItem> sections;

  /// The page's filter, which narrows each shelf as it does the page.
  final BrowseFilterQuery query;

  const SectionShelves({
    super.key,
    required this.sections,
    this.query = const BrowseFilterQuery(),
  });

  /// Fetches [sections]' shelves under [query] again, each keeping what it
  /// shows until its answer lands; one that fails says so in its own space.
  static Future<void> refresh(
    WidgetRef ref,
    Iterable<BrowseItem> sections, [
    BrowseFilterQuery query = const BrowseFilterQuery(),
  ]) => Future.wait([
    for (final section in sections)
      if (_plan(section, query, 0) case final shelf?)
        if (ref.read(catalogSectionProvider(shelf.request).exists))
          ref
              .refresh(catalogSectionProvider(shelf.request).future)
              .then<void>((_) {}, onError: (_) {}),
  ]);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final section in sections)
          if (_plan(section, query, 0) case final shelf?)
            _SectionShelf(shelf: shelf, onViewAll: null, onEmpty: (_) {}),
      ],
    );
  }
}

class _SectionShelf extends ConsumerWidget {
  final _ShelfPlan shelf;
  final ValueChanged<SearchType>? onViewAll;
  final ValueChanged<CatalogSectionRequest> onEmpty;

  const _SectionShelf({
    required this.shelf,
    required this.onViewAll,
    required this.onEmpty,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(catalogSectionProvider(shelf.request));
    final section = shelf.section;
    final catalog = shelf.catalog;
    final title = section.name ?? catalog.title;
    final type = CatalogPage.typeOf(section);
    final navigation = BrowseNavigationScope.maybeOf(context);
    final visit = visitOf(context, ref);
    final declaredCovers = _coverShelf(catalog);
    final adaptive =
        _isBrowsableShelf(section) &&
        declaredCovers == true &&
        (catalog.previewConfig?.aspectRatio ?? 1) == 1;
    final size = adaptive
        ? ref.watch(
                shelfPreviewsProvider.select((sizes) => sizes[section.id]),
              ) ??
              HomePreviewType.automatic
        : HomePreviewType.automatic;
    final canChoose =
        adaptive &&
        ref.watch(
          serverStorageKeyProvider.select(
            (server) => server?.confirmed == true,
          ),
        );
    void openSection() {
      final page = CatalogPage.fromItem(
        section,
        provider: visit.catalogPage.provider,
      );
      final filter = visit.catalogFilter.fittedTo(page.filterCapabilities);
      ref.read(searchSessionProvider.notifier).openPage(page, filter: filter);
    }

    Preview covers(int count) => Preview(
      type: PreviewType.imageText,
      contentType: catalog.previewConfig?.contentType,
      itemsCount: count,
      cardSize: switch (size) {
        HomePreviewType.preview => CardSize.small,
        HomePreviewType.large => CardSize.large,
        _ => catalog.previewConfig?.cardSize,
      },
      aspectRatio: catalog.previewConfig?.aspectRatio,
    );

    Widget shelfCovers([List<BrowseItem>? items]) => _ShelfCovers(
      items: items,
      sectionId: section.id,
      preview: covers(items?.length ?? shelf.request.limit),
      adaptive: adaptive,
      onOpen: (item) => openBrowsable(context, ref, item),
    );
    const coverInset = 16 - homeAlbumInset;
    return preview.when(
      loading: () => _Shelf(
        title: title,
        action: canChoose
            ? const SizedBox.square(dimension: kMinInteractiveDimension)
            : null,
        childInset: declaredCovers == true ? coverInset : 16,
        // A shelf that does not say what it holds waits on a spinner rather
        // than shimmer in a shape it may not take.
        child: switch (declaredCovers) {
          true => shelfCovers(),
          false => BrowseRowsShimmer.listing(
            count: _rowLimit(catalog),
            shape: ShimmerRowShape.forPreview(
              catalog.previewConfig?.contentType,
            ),
          ),
          null => const LoadingSpinner(),
        },
      ),
      // A shelf that failed says so in its own space; the rest of the page,
      // and the filters that could undo it, stay usable.
      error: (_, _) => _Shelf(
        title: title,
        onViewAll: navigation != null && previewsInPlace(section)
            ? openSection
            : null,
        child: Text(
          'Could not load',
          style: KalinkaTextStyles.trackRowSubtitle.copyWith(
            color: KalinkaColors.textMuted,
          ),
        ),
      ),
      data: (list) {
        if (list.items.isEmpty) {
          // A shelf in the listing is also its catalog's only link. Keep
          // it accessible even when the library has no favourites yet.
          if (previewsInPlace(section)) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: BrowseItemRows.buildRow(section),
            );
          }
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => onEmpty(shelf.request),
          );
          return const SizedBox.shrink();
        }
        final cover = _coverShelf(catalog, list.items) ?? false;
        // Rows are a short list; View All has the rest.
        final shown = cover
            ? list.items
            : list.items.take(_rowLimit(catalog, list.items)).toList();
        final trackIds = <String>[
          if (!catalog.playIndividually)
            for (final item in shown)
              if (item.track != null) item.id,
        ];
        return _Shelf(
          title: title,
          action: canChoose
              ? PreviewSizeSwitch(
                  key: ValueKey(section.id),
                  id: section.id,
                  title: title,
                  selected: size,
                  choices: shelfPreviewChoices,
                  onSelected: (next) => ref
                      .read(shelfPreviewsProvider.notifier)
                      .set(section.id, next),
                )
              : null,
          // A partial discovery shelf can advertise one more item simply
          // to indicate that View All continues on another upstream page.
          count:
              catalog.role == CatalogRole.discovery &&
                  previewsInPlace(section) &&
                  list.total > list.items.length
              ? null
              : list.total,
          onViewAll: navigation != null && section.canBrowse
              ? openSection
              : type == null || onViewAll == null || list.total <= shown.length
              ? null
              : () => onViewAll!(type),
          // Cover frames already contribute half the gap on each side.
          childInset: cover ? coverInset : 16,
          child: cover
              ? shelfCovers(shown)
              : BrowseItemRows(
                  items: shown,
                  queueContextIds: trackIds.isEmpty ? null : trackIds,
                ),
        );
      },
    );
  }
}

/// Small always uses the compact rail. Automatic can promote that same rail
/// to Home's large layout without changing the browse request.
class _ShelfCovers extends StatelessWidget {
  final List<BrowseItem>? items;
  final String sectionId;
  final Preview preview;
  final bool adaptive;
  final ValueChanged<BrowseItem> onOpen;

  const _ShelfCovers({
    required this.items,
    required this.sectionId,
    required this.preview,
    required this.adaptive,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final loaded = items;
    // The rail extends into the page gutters for sideways scrolling.
    final rail = Padding(
      padding: const EdgeInsets.symmetric(horizontal: homeAlbumInset),
      child: loaded == null
          ? PreviewShelfShimmer(preview: preview)
          : PreviewShelf(
              items: loaded,
              preview: preview,
              storageId: sectionId,
              onOpenItem: onOpen,
            ),
    );
    if (!adaptive || preview.cardSize == CardSize.small) return rail;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        if (width < 800 * scale) return rail;
        if (preview.cardSize != CardSize.large &&
            (loaded == null || !_fitsMoreMixes(context, width, loaded))) {
          return rail;
        }
        if (loaded == null) {
          return AdaptiveAlbumPreview.largePlaceholder(preview);
        }
        return AdaptiveAlbumPreview(
          items: loaded,
          wide: true,
          large: true,
          storageId: sectionId,
          onOpen: onOpen,
        );
      },
    );
  }

  // Promote an unhinted mix shelf only when the collage can show every
  // fetched mix and the compact rail would need scrolling.
  bool _fitsMoreMixes(
    BuildContext context,
    double width,
    List<BrowseItem> items,
  ) {
    if (!items.every((item) => item.hasPlayableCover)) return false;
    if (items.length <= PreviewShelf.compactCapacity(context, width)) {
      return false;
    }
    final collage = homeAlbumLayout(
      width: width,
      captionExtent: homeAlbumCaptionExtent(context),
      count: items.length,
      wide: true,
      large: true,
    );
    return collage.count == items.length;
  }
}

/// One shelf: its heading, then whatever stands in for its items.
class _Shelf extends StatelessWidget {
  final String title;
  final Widget? action;
  final int? count;
  final VoidCallback? onViewAll;
  final Widget child;
  final double childInset;

  const _Shelf({
    required this.title,
    this.action,
    required this.child,
    this.childInset = 16,
    this.count,
    this.onViewAll,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      // The preview button's 48dp tap target supplies its own spacing.
      padding: EdgeInsets.only(top: action == null ? 21 : 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ShelfHeading(
              title: title.toUpperCase(),
              action: action,
              count: count,
              onViewAll: onViewAll,
            ),
          ),
          if (action == null) const SizedBox(height: 10),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: childInset),
            child: child,
          ),
        ],
      ),
    );
  }
}
