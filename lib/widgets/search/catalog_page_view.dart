import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/browse_filters.dart';
import '../../data_model/data_model.dart';
import '../../providers/catalog_cards_provider.dart';
import '../../providers/artist_relations_provider.dart';
import '../../providers/box_control_provider.dart';
import '../../providers/collection_edit_provider.dart';
import '../../providers/collections_provider.dart';
import '../../providers/connection_settings_provider.dart';
import '../../providers/favorites_provider.dart';
import '../../providers/indexer_status_provider.dart';
import '../../providers/kalinka_player_api_provider.dart';
import '../../providers/listing_presentation_provider.dart';
import '../../providers/search_session_provider.dart';
import '../../providers/playback_time_provider.dart' show appLifecycleProvider;
import '../../providers/source_modules_provider.dart';
import '../../providers/server_info_provider.dart';
import '../../providers/storage_volumes_provider.dart';
import '../../providers/url_resolver.dart';
import '../../theme/app_theme.dart';
import '../../utils/compact_pane_layout.dart';
import '../../utils/library_alphabet.dart';
import '../../utils/playback_utils.dart';
import '../alphabetical_list.dart';
import '../browse_filters/active_filter_chips.dart';
import '../browse_filters/browse_filter_form.dart' show filterTypeLabel;
import '../browse_filters/filters_match_nothing.dart';
import '../browse_filters/presentation_toggle.dart';
import '../browse_rows_shimmer.dart';
import '../home/catalog_pin_button.dart';
import '../infinite_list_view.dart';
import '../loading_shimmer.dart';
import '../measure_size.dart';
import '../page_banner.dart';
import '../search_cards/artwork_grid_card.dart';
import '../search_cards/artwork_grid.dart';
import '../search_cards/browse_item_rows.dart';
import '../search_cards/browse_navigation_scope.dart';
import '../search_cards/editable_track_list.dart';
import '../search_cards/row_columns.dart';
import '../search_cards/search_track_row.dart';
import '../shelf_heading.dart';
import '../source_badge.dart';
import '../top_bar_content_fade.dart';
import 'add_queue_chip.dart';
import 'album_page_header.dart';
import 'album_pane_layout.dart';
import 'artist_page_header.dart';
import 'browse_visit_scope.dart';
import 'catalog_sections_view.dart';
import 'catalog_sliver_header.dart';
import 'collections_edit_bar.dart';
import 'collections_section.dart';
import 'container_page_actions.dart';
import 'drive_volume_row.dart';
import 'folder_page_actions.dart';
import 'library_rescan_control.dart';
import 'network_shares.dart';
import '../keyboard/app_keyboard_navigation.dart';

/// Where each folder was left, so that walking back into it finds the same
/// place. Another server's folders are not these.
final _folderPlacesProvider = Provider<Map<String, ListPlace<BrowseItem>>>((
  ref,
) {
  ref.watch(connectionSettingsProvider.select((s) => s.serverChoice));
  final places = <String, ListPlace<BrowseItem>>{};
  // Another server may take over the address; a lost connection is not that.
  String? server = ref.read(serverStorageKeyProvider)?.scope;
  ref.listen(serverStorageKeyProvider, (_, next) {
    final scope = next?.scope;
    if (scope == null || scope == server) return;
    if (server != null) places.clear();
    server = scope;
  });
  return places;
});

/// One browsed page in the browsing history (back lives in the title bar).
/// The banner scrolls away with the items; every row opens its own page. A
/// page of folders shows one folder at a time under a breadcrumb, its
/// subfolders above its tracks. An album, playlist or collection lists its
/// tracks, and a collection is edited here.
/// Items are pulled in chunks by an [InfiniteListView] straight off the
/// browse endpoint (deterministic — never the AI router).
class CatalogPageView extends ConsumerStatefulWidget {
  final CatalogPage page;

  /// When supplied, Home owns the album cover behind the system inset and
  /// navigation. The phone header reports where its cover meets the list.
  final ValueChanged<double>? onAlbumHeaderHeight;
  final ValueChanged<AlbumHeaderInsets>? onAlbumInsets;

  final ValueChanged<bool>? onHeaderCollapsed;

  /// An artist's Grid/List has scrolled under the bar, or come back out.
  final ValueChanged<bool>? onPresentationCollapsed;
  final ValueChanged<FolderActionsPlace>? onFolderActionsPlace;
  final ValueChanged<String?>? onCatalogSummary;

  /// Space reserved inside non-album scroll views for the host's transparent
  /// toolbar, including the system inset. Its controls stay outside the fade.
  final double topBarInset;

  /// The host draws folder actions with its transparent toolbar, outside the
  /// scrolling content's opacity mask. Standalone pages keep their own actions.
  final bool folderActionsInHeader;

  /// Searchable folders hand these actions to the toolbar on collapse. Keep
  /// their expanded geometry even while the host supplies a placeholder.
  final Widget? folderHeaderActions;

  /// The host holds [folderHeaderActions] in a row under its bar, counted in
  /// [topBarInset].
  final bool folderActionsUnderBar;

  /// The host's bar has room in its own row for [folderHeaderActions] as they
  /// are beside the title; see [CatalogSliverHeader.barHasRoom].
  final bool folderActionsFitBar;

  /// The wide album owns its header so it can use the listing's live metadata.
  final VoidCallback? onAlbumBack;
  final VoidCallback? onServerTap;
  final bool titleInBar;
  final bool? searchInBar;

  /// Returns to the Catalogs root — used by the error state's action.
  final VoidCallback onBackToCatalogs;

  const CatalogPageView({
    super.key,
    required this.page,
    required this.onBackToCatalogs,
    this.onAlbumHeaderHeight,
    this.onAlbumInsets,
    this.onHeaderCollapsed,
    this.onPresentationCollapsed,
    this.onFolderActionsPlace,
    this.onCatalogSummary,
    this.topBarInset = 0,
    this.folderActionsInHeader = false,
    this.folderHeaderActions,
    this.folderActionsUnderBar = false,
    this.folderActionsFitBar = true,
    this.onAlbumBack,
    this.onServerTap,
    this.titleInBar = false,
    this.searchInBar,
  });

  /// The Grid/List choice an artist's page offers, once it is known to list
  /// the artist's releases; null while it lists tracks or nothing yet.
  static ListingLayout? artistPresentationOf(
    WidgetRef ref,
    SearchSessionState visit,
  ) {
    final page = visit.catalogPage;
    if (!page.isArtist || page.id == null) return null;
    final relations = ref.watch(artistRelationsProvider(page.id!)).value;
    if (relations == null ||
        _CatalogPageViewState._shownRelation(relations, visit) !=
            ArtistRelation.albums) {
      return null;
    }
    return _CatalogPageViewState._artistLayout(page.id!);
  }

  /// The Grid/List choice a visit's listing offers, if any. Folders, albums
  /// and playlists list tracks, and a catalog of shelves lays them out
  /// itself until one is opened.
  static ListingLayout? presentationLayoutOf(SearchSessionState visit) {
    final page = visit.catalogPage;
    final shelf = visit.expandedShelf;
    final shelves =
        !page.folderLayout &&
        !page.isAlbum &&
        !page.isPlaylist &&
        page.sections.isNotEmpty &&
        visit.catalogFilter.copyWith(type: shelf).type == null;
    if (page.folderLayout || page.isAlbum || page.isPlaylist || shelves) {
      return null;
    }
    return _CatalogPageViewState._layoutOf(page, shelf);
  }

  @override
  ConsumerState<CatalogPageView> createState() => _CatalogPageViewState();
}

/// Hands out a fresh number each time a live listing is shown.
final _liveReadsProvider = Provider<_LiveReads>((ref) => _LiveReads());

class _LiveReads {
  int _last = 0;

  int next() => ++_last;
}

class _CatalogPageViewState extends ConsumerState<CatalogPageView> {
  /// The listing's size as the server last said, -1 before it has. The head
  /// shows it, and its actions have nothing to act on when it is 0.
  int _total = -1;
  String? _reportedItemSummary;

  /// Bumped each time a live listing is shown or the app resumes, so it is
  /// read again behind the rows it had.
  int _liveRead = 0;

  /// Whether this page's visit was the one shown at the last build: a kept
  /// visit is not rebuilt from scratch when Back shows it again.
  bool _wasShown = false;

  /// What each listing shown here led with. Where its catalog does not say
  /// what it holds, the first item decides how it lays out a grid and how
  /// it shimmers when it loads again, never the rest of the listing.
  final _firstKinds =
      <String, ({PreviewContentType type, bool playableCover})>{};
  String? _listingKey;
  ({PreviewContentType type, bool playableCover})? get _firstKind =>
      _firstKinds[_listingKey];

  // Named shelves the source could only supply once this page was opened.
  String? _discoveryKey;
  final _discoveryShelves = <BrowseItem>{};

  final _albumTrackDurations = <int, int>{};
  int? _reportedAlbumDuration;
  int? _albumDuration;
  int? _albumYear;

  /// What every loaded track of the album would say of its format, null
  /// while they differ or their source says none: the format in full where
  /// they share it, else the grade their rows would all repeat. The head
  /// says it once, and then no row does.
  final _albumTrackFormats = <int, TrackFormatMark?>{};
  String? _albumFormat;

  /// What this page's own build last read of what the fetches found.
  Object? _builtFrom;
  Object get _fetched => (
    _total,
    _albumDuration,
    _albumYear,
    _albumFormat,
    _firstKind,
    _discoveryShelves.isNotEmpty,
  );

  /// The year the album was opened with, else its first loaded track's.
  int? get _shownAlbumYear => widget.page.item?.album?.year ?? _albumYear;

  void _rowsLoaded(Iterable<BrowseItem> shelves, bool appended) {
    if (!appended) {
      _discoveryKey = _listingKey;
      _discoveryShelves.clear();
    }
    if (widget.page.isCatalog && !widget.page.folderLayout) {
      _discoveryShelves.addAll(shelves);
    }
    // The head reads the total, duration and year a fetch just read; a
    // refresh may correct them without changing how many rows there are. A
    // chunk that only adds rows leaves the page, and the rows already built,
    // alone.
    if (appended && _fetched == _builtFrom) return;
    setState(() {});
  }

  void _readAlbumDetails(BrowseItemsList list, int offset) {
    if (offset == 0) {
      _albumTrackDurations.clear();
      _albumTrackFormats.clear();
      _albumYear = null;
      final reported = widget.page.totalDurationSeconds;
      _reportedAlbumDuration = reported != null && reported > 0
          ? reported
          : null;
    }
    for (var i = 0; i < list.items.length; i++) {
      final track = list.items[i].track;
      _albumTrackDurations[offset + i] = track?.duration ?? 0;
      _albumTrackFormats[offset + i] = trackFormatMark(track);
      final reported = track?.album?.duration;
      if (reported != null && reported > 0) _reportedAlbumDuration ??= reported;
      _albumYear ??= track?.album?.year;
    }
    // Never present a paginated subtotal as the album's length. Zero/missing
    // track durations also mean that a reliable sum is not available yet.
    final complete =
        list.total > 0 && _albumTrackDurations.length == list.total;
    _albumDuration =
        _reportedAlbumDuration ??
        (complete && _albumTrackDurations.values.every((seconds) => seconds > 0)
            ? _albumTrackDurations.values.fold<int>(
                0,
                (sum, seconds) => sum + seconds,
              )
            : null);
    _albumFormat = _sharedFormat(_albumTrackFormats.values.toList());
  }

  static String? _sharedFormat(List<TrackFormatMark?> marks) {
    final known = marks.nonNulls.toList();
    if (known.isEmpty || known.length != marks.length) return null;
    for (final said in <String Function(TrackFormatMark)>[
      (mark) => mark.detail,
      (mark) => mark.label,
    ]) {
      final first = said(known.first);
      if (known.every((mark) => said(mark) == first)) return first;
    }
    return null;
  }

  /// A folder's header and the actions in it. Where the actions sit in the
  /// header is measured while both are laid out, since a header scrolled far
  /// enough away is kept without being laid out again.
  final _headerKey = GlobalKey();
  final _actionsKey = GlobalKey();
  double? _actionsTop;

  /// The folder's actions have scrolled up to the trail and are held there.
  bool _actionsHeld = false;
  String? _shownListingId;

  /// Where the folder shown was left, if it was shown before.
  ListPlace<BrowseItem>? _place;
  static const _keptPlaces = 32;

  static void _keepPlace(
    Map<String, ListPlace<BrowseItem>> places,
    String id,
    ListPlace<BrowseItem> place,
  ) {
    places.remove(id);
    places[id] = place;
    if (places.length > _keptPlaces) places.remove(places.keys.first);
  }

  /// Folders list by name, so the fast scroller names each by its initial;
  /// tracks follow by file name, which their titles do not show.
  static String? _initialOf(BrowseItem item) {
    if (item.browseTypeIn(folder: true) != BrowseType.folder) return null;
    final name = item.name?.trim() ?? '';
    return name.isEmpty ? null : name.characters.first.toUpperCase();
  }

  static const _heldInset = 4.0;

  bool _holdActions(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    _holdActionsAt(notification.metrics.pixels);
    return false;
  }

  void _holdActionsAt(double pixels, {bool restored = false}) {
    final actions = _actionsKey.currentContext?.findRenderObject();
    final header = _headerKey.currentContext?.findRenderObject();
    if (actions is RenderBox && header is RenderBox && actions.hasSize) {
      _actionsTop = actions.localToGlobal(Offset.zero, ancestor: header).dy;
    }
    final top = _actionsTop;
    // The header is the list's first row, so its offsets are scroll offsets.
    // Reopened far down, the header is gone and its actions long passed.
    // Unmeasured otherwise, it stays as it was.
    final reached = top == null
        ? (restored ? pixels > 0 : _actionsHeld)
        : pixels >= top - _heldInset;
    if (reached != _actionsHeld) setState(() => _actionsHeld = reached);
  }

  /// See [_pollWhileComposing].
  static const _artPollInterval = Duration(seconds: 4);
  static const _maxArtPolls = 8;
  int _artRefresh = 0;
  int _artPolls = 0;
  Timer? _artTimer;

  /// The server composes a collection's cover in the background after the
  /// first listing that shows it with tracks, and nothing announces it. So
  /// while a collection is listed with tracks and no cover, ask again every
  /// few seconds, refreshing in place — bounded like the Discover cards' art
  /// poll, and renewed by each write.
  void _pollWhileComposing(List<BrowseItem> items) {
    if (!mounted) return;
    _artTimer?.cancel();
    final builtin = ref.read(builtinSourcesProvider);
    final composing = items.any(
      (item) =>
          ownedByServer(builtin, item.id) &&
          (item.playlist?.trackCount ?? 0) > 0 &&
          artPathOf(item) == null,
    );
    if (!composing || _artPolls >= _maxArtPolls) return;
    _artTimer = Timer(_artPollInterval, () {
      if (!mounted) return;
      _artPolls++;
      setState(() => _artRefresh++);
    });
  }

  @override
  void dispose() {
    _artTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => BrowseNavigationScope(
    onOpen: ref.read(searchSessionProvider.notifier).openBrowseItem,
    child: widget.page.isAlbum
        ? _buildPage(context)
        : TopBarContentFade(
            key: const ValueKey('catalog-content-fade'),
            extent: widget.topBarInset,
            child: _buildPage(context),
          ),
  );

  Widget _buildPage(BuildContext context) {
    final page = widget.page;
    // Parses the id; read once rather than per row.
    final isAlbum = page.isAlbum;
    final catalogChrome = CatalogSliverHeader.appliesTo(page);
    final capabilities = page.filterCapabilities;
    final visit = visitOf(context, ref);
    final filter = visit.catalogFilter;
    final expandedShelf = visit.expandedShelf;
    final query = filter.copyWith(type: expandedShelf);
    // Per filter too: a shelf or a filter can lead with another kind, and a
    // response to an earlier one must not decide this one's layout.
    final listingKey =
        '${(page.folderLayout ? visit.shownListing : page).id}|'
        '${query.serverKey(capabilities)}';
    _listingKey = listingKey;
    _builtFrom = _fetched;
    // A listing the server takes writes for can change under the page, so a
    // write restarts it the way a filter does.
    final revision = ref.watch(collectionsRevisionProvider);
    final libraryRevision = sourceOfId(page.id ?? '') == 'localfiles'
        ? ref.watch(indexerStatusProvider.select((s) => s.libraryRevision))
        : 0;
    ref.listen(collectionsRevisionProvider, (_, _) => _artPolls = 0);
    // Recomputed per chunk, not per row (O(n²) otherwise).
    final trackIdsMemo = _TrackIdsMemo(ref.watch(favoriteSourcesProvider));

    final notifier = ref.read(searchSessionProvider.notifier);
    void setQuery(BrowseFilterQuery next) {
      // A pending text debounce must not edit another visit after navigation.
      if (ref.read(searchSessionProvider).visitId == visit.visitId) {
        notifier.setCatalogFilter(next);
      }
    }

    if (page.isArtist) return _buildArtist(page, visit);
    final listing = page.folderLayout ? visit.shownListing : page;
    final drives = listing.isDrivesRoot && ref.watch(smbSupportedProvider);
    final showFolderActions =
        !drives &&
        !widget.folderActionsInHeader &&
        page.folderLayout &&
        FolderPageActions.anyFor(page, listing);
    // A catalog made of shelves shows them until a kind is chosen; choosing
    // one narrows the catalog to that kind's flat listing, which is the same
    // listing its shelf was previewing.
    // An album is its tracks, whatever sections it claims.
    final shelves =
        !page.folderLayout &&
        !isAlbum &&
        !page.isPlaylist &&
        page.sections.isNotEmpty &&
        query.type == null;
    // A listing laid out as its catalog's preview says, or as chosen for it
    // on this device.
    final layout = CatalogPageView.presentationLayoutOf(visit);
    final grid =
        layout != null &&
        watchPresentation(ref, layout) == ListingPresentation.grid;
    // The artwork view previews each named shelf across the pane. List
    // keeps the same catalogs as compact rows, in the same order.
    final previewShelves =
        grid && _discoveryKey == listingKey && _discoveryShelves.isNotEmpty;
    // Use the declared item kind for both presentations, falling back
    // to the first item the listing returned for this filter.
    final contentType = switch (layout?.contentType) {
      null || PreviewContentType.unknown => _firstKind?.type,
      final type => type,
    };
    // Covers take the shape their shelf declares; a category's card is 3:1.
    final coverShape = layout?.itemAspectRatio ?? 1.0;
    final banners =
        contentType == PreviewContentType.catalog &&
        _firstKind?.playableCover != true;
    final cardShape = banners ? 3.0 : coverShape;
    // A folder walked back into opens where it was left, with what it had
    // loaded, which the rows' headings count from.
    final places = ref.read(_folderPlacesProvider);
    // A drive mounted where another was has the same page ids, so a page on
    // storage is read again as volumes come and go, in place.
    final volumes = listing.onStorage
        ? ref.watch(
            storageVolumesProvider.select(
              (v) => (mountedVolumeIds(
                v.value ?? const [],
              ).toList()..sort()).join(' '),
            ),
          )
        : '';
    final reloadKey =
        '${listing.id}|${query.serverKey(capabilities)}|$revision';
    final shown =
        ref.watch(searchSessionProvider.select((s) => s.visitId)) ==
        visit.visitId;
    if (listing.live && shown) {
      ref.listen(appLifecycleProvider, (previous, next) {
        if (next == AppLifecycleState.resumed && previous != next) {
          setState(() => _liveRead = ref.read(_liveReadsProvider).next());
        }
      });
    }
    final reshown = shown && !_wasShown;
    _wasShown = shown;
    if (listing.live && (reshown || listing.id != _shownListingId)) {
      _liveRead = ref.read(_liveReadsProvider).next();
    }
    if (listing.id != _shownListingId) {
      _shownListingId = listing.id;
      _actionsTop = null;
      _actionsHeld = false;
      // A place left under another reload key is not reopened.
      _place = switch (page.folderLayout ? places[listing.id] : null) {
        final place? when place.reloadKey == reloadKey => place,
        _ => null,
      };
      if (_place case final place?) {
        _total = place.total;
        // Opening there scrolls nothing, so no notification holds the
        // actions.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _shownListingId == listing.id) {
            _holdActionsAt(place.offset, restored: true);
          }
        });
      }
    }

    final itemSummary = _total < 0
        ? null
        : '$_total ${switch (contentType) {
            PreviewContentType.album => _total == 1 ? 'album' : 'albums',
            PreviewContentType.artist => _total == 1 ? 'artist' : 'artists',
            PreviewContentType.track => _total == 1 ? 'track' : 'tracks',
            _ => _total == 1 ? 'item' : 'items',
          }}';
    if (_reportedItemSummary != itemSummary) {
      _reportedItemSummary = itemSummary;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onCatalogSummary?.call(itemSummary);
      });
    }
    final sliverHeader = catalogChrome
        ? CatalogSliverHeader(
            page: listing,
            query: query,
            onCollapsed: widget.onHeaderCollapsed,
            onActionsPlace: widget.onFolderActionsPlace,
            topInset: widget.topBarInset,
            titleInBar: widget.titleInBar,
            summaryInBar:
                drives || widget.titleInBar && widget.onCatalogSummary != null,
            barTakesActions: widget.folderHeaderActions != null,
            barHasRoom: widget.folderActionsFitBar,
            actionsUnderBar: widget.folderActionsUnderBar,
            actionsWidth: widget.folderHeaderActions == null
                ? null
                : FolderPageActions.widthFor(context, page, listing),
            itemSummary: itemSummary,
            actions:
                widget.folderHeaderActions ??
                (showFolderActions
                    ? FolderPageActions(
                        page: page,
                        listing: listing,
                        narrowed: !filter.isEmpty,
                      )
                    : null),
          )
        : !isAlbum && widget.topBarInset > 0
        ? PinnedHeaderSliver(child: SizedBox(height: widget.topBarInset))
        : null;
    final Widget header = isAlbum
        ? MeasureSize(
            onChange: (size) => widget.onAlbumHeaderHeight?.call(size.height),
            child: AppKeyboardRegion(
              area: AppKeyboardArea.toolbar,
              child: AlbumPageHeader(
                page: page,
                year: _shownAlbumYear,
                trackCount: _total < 0 ? null : _total,
                totalDurationSeconds: _albumDuration,
                format: _albumFormat,
                showArtwork: widget.onAlbumHeaderHeight == null,
                onInsets: widget.onAlbumInsets,
              ),
            ),
          )
        : page.folderLayout
        ? _FolderHeader(
            key: _headerKey,
            page: page,
            listing: listing,
            query: filter,
            onQueryChanged: setQuery,
            actionsKey: _actionsKey,
            showIdentity: !catalogChrome,
            showActions: !widget.folderActionsInHeader,
            searchInBar: widget.searchInBar,
          )
        : AppKeyboardRegion(
            area: AppKeyboardArea.toolbar,
            child: _CatalogHeader(
              page: page,
              capabilities: capabilities,
              query: filter,
              onQueryChanged: setQuery,
              expandedShelf: expandedShelf,
              onCollapse: () => notifier.expandShelf(null),
              total: _total < 0 ? null : _total,
              layout: catalogChrome ? null : layout,
              showBanner: !catalogChrome,
              searchInBar: widget.searchInBar,
            ),
          );

    // A collection being edited lists its tracks to be moved and dropped
    // rather than played, all of them at once, since an edit names them all.
    // Only the shown visit: one kept for Back would load its whole list too.
    if (ContainerPageActions.isCollection(page) &&
        ref.watch(collectionEditProvider.select((s) => s.active)) &&
        ref.watch(searchSessionProvider.select((s) => s.visitId)) ==
            visit.visitId) {
      return CustomScrollView(
        slivers: [
          ?sliverHeader,
          SliverPadding(
            padding: const EdgeInsets.only(bottom: 24),
            sliver: SliverList.list(
              children: [
                header,
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: EditableTrackList(
                    item: ContainerPageActions.itemOf(page),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    if (shelves) {
      return CatalogSectionsView(
        page: page,
        query: query,
        revision: revision + libraryRevision,
        header: header,
        sliverHeader: sliverHeader,
        topInset: widget.topBarInset,
        empty: _emptyState(page, filter, onReset: setQuery),
        onViewAll: notifier.expandShelf,
      );
    }

    // Tracks on a folder page carry a position column before their cover.
    bool numberedInFolder(BrowseItem item) =>
        page.folderLayout && item.track != null;

    final alphabet = previewShelves ? null : libraryAlphabetFor(listing.id);

    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    InfiniteListView<BrowseItem> listOf(
      Widget? head, {
      int columns = 1,
      bool grid = false,
      bool compact = false,
      double topInset = 0,
      Size pane = Size.infinite,
    }) {
      // An album's rows vary too much in height, under their headings, to hold
      // places for; a drive's folders change as they are read.
      final holdsPlaces =
          !isAlbum &&
          !previewShelves &&
          (!page.folderLayout || alphabet != null || listing.letterIndex);
      final rowShape = switch (contentType) {
        _ when page.folderLayout => ShimmerRowShape.folder,
        _ when isAlbum =>
          compact
              ? ShimmerRowShape.compactAlbumTrack
              : ShimmerRowShape.albumTrack,
        _ when page.canEdit && !page.isPlaylist =>
          ShimmerRowShape.listedCollection,
        _ => ShimmerRowShape.forPreview(contentType),
      };
      final rowExtent = grid && contentType != PreviewContentType.track
          ? artworkGridRowExtent(
              pane.width - 2 * (16 - ArtworkGridCard.inset),
              scale,
              columns: columns,
              shape: banners ? 3 : coverShape,
              bare: banners,
            )
          : rowShape.height + (grid ? 0 : rowShape.dividerHeight);
      // Rows of places to fill the pane with until the first items land.
      // A folder can consist entirely of the shorter, numbered tracks.
      final shortest = page.folderLayout
          ? ShimmerRowShape.folderTrack.height +
                ShimmerRowShape.folderTrack.dividerHeight
          : rowExtent;
      final paneRows = pane.height.isFinite && shortest > 0
          ? (pane.height / shortest).ceil().clamp(1, 40)
          : 8;
      // A single column carries its own inset. InfiniteListView supplies
      // the outer padding for rows spanning multiple columns.
      final gridPlace = contentType == PreviewContentType.track
          ? Padding(
              padding: columns == 1
                  ? const EdgeInsets.symmetric(horizontal: 16)
                  : _GridTrack.padding,
              child: const BrowseRowsShimmer(count: 1, still: true),
            )
          : Padding(
              padding: EdgeInsets.symmetric(
                horizontal: columns == 1 ? 16 - ArtworkGridCard.inset : 0,
              ),
              child: ArtworkGridPlaceholder(
                catalog: banners,
                round: contentType == PreviewContentType.artist,
                shape: coverShape,
                compact: compact,
              ),
            );

      String? attributedSource(List<BrowseItem> loaded) =>
          page.isCatalog &&
              (listing.provider?.trim().isNotEmpty == true ||
                  listing.description?.trim().isNotEmpty == true) &&
              (loaded.isEmpty ||
                  trackIdsMemo.source(loaded) == sourceOfId(listing.id!))
          ? sourceOfId(listing.id!)
          : null;

      Widget waiting(
        ListPlaceholder<BrowseItem> place,
        int count, {
        required bool still,
      }) {
        if (!grid) {
          return _waitingRows(
            place,
            count,
            rowShape,
            trackIdsMemo,
            still: still,
            source: attributedSource(place.loaded),
            // A source that counts the folders in this one says what each
            // of them holds too.
            contents: (listing.item?.catalog?.contents?.folders ?? 0) > 0,
          );
        }
        if (contentType == null) return const LoadingSpinner();
        return ArtworkGridShimmer.layout(
          columns: columns,
          rows: count,
          cell: gridPlace,
          still: still,
          padding: columns == 1
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(
                  horizontal: 16 - ArtworkGridCard.inset,
                ),
        );
      }

      return InfiniteListView(
        firstChunk: holdsPlaces
            ? InfiniteListView.firstChunkFor(
                height: pane.height,
                rowExtent: rowExtent,
                columns: columns,
              )
            : null,
        forget: holdsPlaces ? _forget : null,
        // Scroll kept for this visit only: the same page opened again starts
        // at its top. A folder's place is kept in [_folderPlacesProvider].
        key: page.folderLayout
            ? ValueKey(listing.id)
            : PageStorageKey((visit.visitId, listing.id)),
        // Only the facets the server honours restart the list, so touching an
        // inert placeholder never costs a refetch.
        reloadKey: reloadKey,
        refreshKey: (_artRefresh, libraryRevision, _liveRead, volumes),
        onLoaded: (rows, appended) => _rowsLoaded(
          rows.where((item) => previewsInPlace(item, query: query)),
          appended,
        ),
        place: _place,
        onLeave: page.folderLayout
            ? (place) => _keepPlace(places, listing.id!, place)
            : null,
        pullToRefresh: true,
        refreshEdgeOffset: isAlbum ? 0 : widget.topBarInset,
        // The shelves its header holds reload with it.
        onPullToRefresh: previewShelves
            ? () => SectionShelves.refresh(ref, _discoveryShelves, query)
            : identical(listing, page) && page.sections.isNotEmpty
            ? () => SectionShelves.refresh(ref, page.sections, query)
            : null,
        fastScroll: !previewShelves,
        alphabetLabel: alphabet,
        // Asked of the library's own lists whether or not they say they have
        // an index: a page kept from before the server had one does not.
        fetchLetters: holdsPlaces && (alphabet != null || listing.letterIndex)
            ? () async {
                final index = await ref
                    .read(kalinkaProxyProvider)
                    .letterIndex(
                      listing.id!,
                      filter: query.encoded(capabilities),
                    );
                return index == null
                    ? null
                    : (total: index.total, runs: letterRuns(index));
              }
            : null,
        // A folder heads its folders and tracks, not each letter.
        alphabetHeadings: !page.folderLayout,
        alphabetMinimum: page.folderLayout
            ? AlphabeticalList.folderMinimumItems
            : AlphabeticalList.minimumItems,
        fastScrollLabel: page.folderLayout ? _initialOf : null,
        fastScrollPadding: EdgeInsets.only(
          // Without the chrome, the actions are held over the list instead.
          top:
              topInset +
              (isAlbum ? 0 : widget.topBarInset) +
              CatalogSliverHeader.pinnedExtent(
                context,
                actions: showFolderActions,
              ),
          bottom: 8,
        ),
        // Album headings change as later chunks land.
        rowsDependOn: isAlbum
            ? null
            : (loaded) => (
                drives,
                drives && shown,
                trackIdsMemo.source(loaded),
                trackIdsMemo.details(loaded),
                trackIdsMemo.artists(loaded),
                trackIdsMemo.tracksOnly(loaded),
                trackIdsMemo.favorites(loaded),
                page.folderLayout
                    ? (
                        trackIdsMemo.foldersIn(loaded, _total),
                        _total,
                        trackIdsMemo.folderTagged(loaded, loaded),
                        trackIdsMemo.contents(loaded),
                      )
                    : null,
              ),
        // No horizontal list padding — the banner bleeds edge to edge; rows and
        // separators carry their own 16px inset instead.
        padding: const EdgeInsets.only(bottom: 24),
        header: head,
        // Register the overlaid toolbar as an obstruction for keyboard reveal,
        // while still letting tracks paint behind its transparent fade.
        sliverHeader: topInset > 0
            ? PinnedHeaderSliver(child: SizedBox(height: topInset))
            : sliverHeader,
        columns: columns,
        fullWidth: previewShelves ? _discoveryShelves.contains : null,
        rowPadding: EdgeInsets.symmetric(
          horizontal: grid ? 16 - ArtworkGridCard.inset : 16,
        ),
        // A grid's frames abut, as a Home rail's do.
        columnGap: grid ? 0 : 16,
        rowGap: grid ? 0 : 6,
        fetchChunk: (offset, limit) async {
          final api = ref.read(kalinkaProxyProvider);
          final list = await api.browse(
            listing.id!,
            offset: offset,
            limit: limit,
            filter: query.encoded(capabilities),
          );
          _pollWhileComposing(list.items);
          if (offset == 0 && list.items.isNotEmpty) {
            final first = list.items.first;
            _firstKinds[listingKey] = (
              type: PreviewContentTypeExtension.fromBrowseType(
                first.browseType,
              ),
              playableCover: first.hasPlayableCover,
            );
          }
          _total = list.total;
          if (isAlbum) _readAlbumDetails(list, offset);
          return ItemChunk(items: list.items, total: list.total);
        },
        // Inset past the artwork of the row it follows, so the thumbnails read
        // as one uninterrupted column down the page.
        separatorBuilder: (context, _, above) => grid || drives
            ? const SizedBox.shrink()
            : Padding(
                padding: EdgeInsets.only(
                  left:
                      16 +
                      BrowseItemRows.textInsetOf(
                        above,
                        inFolder: page.folderLayout,
                      ) +
                      (numberedInFolder(above)
                          ? SearchTrackRow.folderNumberWidth
                          : 0),
                  right: 16,
                ),
                child: Divider(
                  color: KalinkaColors.borderSubtle,
                  thickness: 1,
                  height: isAlbum ? 1 : 14,
                ),
              ),
        itemBuilder: (context, item, index, loaded) {
          if (previewShelves && _discoveryShelves.contains(item)) {
            return SectionShelves(sections: [item], query: query);
          }
          // A folder's tracks may be loaded without all the folders above
          // them. Their columns go by both, so as not to change on the way.
          final apart = page.folderLayout && index >= loaded.length;
          final run = apart
              ? InfiniteListView.runAt<BrowseItem>(context, index)
              : loaded;
          final memo = apart ? trackIdsMemo.apart(run) : trackIdsMemo;
          final folders = page.folderLayout
              ? trackIdsMemo.foldersIn(loaded, _total) ??
                    InfiniteListView.namedIn<BrowseItem>(context)
              : null;
          Widget attributed(Widget child) => SourceAttributionScope(
            source: attributedSource(loaded),
            child: child,
          );
          if (grid && _inGrid(item)) {
            final card = ArtworkGridCard(
              item: item,
              shape: coverShape,
              compact: compact,
            );
            return attributed(
              columns == 1
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16 - ArtworkGridCard.inset,
                      ),
                      child: card,
                    )
                  : card,
            );
          }
          // Most listings play their loaded tracks from the tapped row.
          // Station listings ask to play only the chosen track.
          final trackIds = listing.playIndividually
              ? const <String>[]
              : index < loaded.length
              ? trackIdsMemo.of(loaded)
              : trackIdsMemo.ofRun(InfiniteListView.runAt(context, index));
          if (grid && columns > 1) {
            return attributed(
              _GridTrack(
                item: item,
                queueContextIds: trackIds.isEmpty ? null : trackIds,
                favorites: trackIdsMemo.favorites(loaded),
              ),
            );
          }
          if (drives) {
            final network = item.icon == 'network_share';
            final first =
                index == 0 ||
                (network &&
                    index <= loaded.length &&
                    loaded[index - 1].icon != 'network_share');
            final end = index == _total - 1;
            final last =
                end ||
                (!network &&
                    index + 1 < loaded.length &&
                    loaded[index + 1].icon == 'network_share');
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (first)
                    DriveSectionHeading(
                      title: network ? 'Network shares' : 'Drives',
                    ),
                  DriveVolumeRow(
                    key: ValueKey(item.id),
                    item: item,
                    first: first,
                    last: last,
                  ),
                  if (end && shown) const NetworkShares(),
                ],
              ),
            );
          }
          // Unfiltered, a row's place in the listing is its place in the
          // container, which then plays whole from it.
          final inContainer =
              (isAlbum || page.isPlaylist) &&
              item.track != null &&
              query.isEmpty;
          final row = isAlbum && item.track != null
              ? SearchTrackRow(
                  item: item,
                  queueContextIds: trackIds.isEmpty ? null : trackIds,
                  containerId: inContainer ? page.id : null,
                  containerIndex: inContainer ? index : null,
                  containerSize: _total < 0 ? null : _total,
                  albumTrackNumber: trackIdsMemo.albumNumberAt(index, loaded),
                  compact: compact,
                  albumArtist: page.description,
                  labelled: false,
                )
              : inContainer
              ? SearchTrackRow(
                  item: item,
                  queueContextIds: trackIds.isEmpty ? null : trackIds,
                  containerId: page.id,
                  containerIndex: index,
                  containerSize: _total < 0 ? null : _total,
                )
              : numberedInFolder(item)
              ? SearchTrackRow(
                  item: item,
                  queueContextIds: trackIds.isEmpty ? null : trackIds,
                  queueBefore: apart && folders != null
                      ? () => _tracksBetween(
                          listing.id!,
                          folders,
                          index,
                          query.encoded(capabilities),
                        )
                      : null,
                  folderTrackNumber: trackIdsMemo.folderTagged(loaded, run)
                      ? item.track!.trackNumber
                      : folders == null
                      ? null
                      : index - folders + 1,
                )
              : BrowseItemRows.buildRow(
                  item,
                  queueContextIds: trackIds.isEmpty ? null : trackIds,
                  // A folder draws the folders it holds as folders; anywhere
                  // else they are the catalogs they are.
                  inFolder: page.folderLayout,
                );
          final heading = isAlbum
              ? _discHeading(index, loaded, trackIdsMemo.multiDisc(loaded))
              : page.folderLayout
              ? _groupHeading(item, index, folders)
              : null;
          // An album's numbered rows keep no columns to name; a folder names
          // them under each group's heading, in that group's terms.
          final titles = isAlbum
              ? null
              : page.folderLayout
              ? (heading == null
                    ? null
                    : RowColumnsHeader(
                        tracks: item.browseType == BrowseType.track,
                        titleInset:
                            BrowseItemRows.textInsetOf(item, inFolder: true) +
                            (numberedInFolder(item)
                                ? SearchTrackRow.folderNumberWidth
                                : 0),
                      ))
              : index == 0
              ? _columnTitles(loaded)
              : null;
          return attributed(
            RowColumnsListing(
              details: trackIdsMemo.details(loaded) || memo.details(run),
              artists: trackIdsMemo.artists(loaded) || memo.artists(run),
              contents:
                  page.folderLayout &&
                  (trackIdsMemo.contents(loaded) || memo.contents(run)),
              tracks: trackIdsMemo.tracksOnly(loaded),
              hideTrackType: trackIdsMemo.tracksOnly(loaded),
              favorites: trackIdsMemo.favorites(loaded) || memo.favorites(run),
              formats: !isAlbum || _albumFormat == null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: heading == null && titles == null
                    ? row
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [?heading, ?titles, row],
                      ),
              ),
            ),
          );
        },
        initialPlaceholder: (place) => waiting(
          place,
          holdsPlaces
              ? paneRows
              : grid
              ? 3
              : 8,
          still: holdsPlaces,
        ),
        loadMorePlaceholder: (place) =>
            waiting(place, grid ? 1 : 3, still: false),
        itemPlaceholder: holdsPlaces
            ? (place) => grid ? gridPlace : waiting(place, 1, still: true)
            : null,
        emptyBuilder: (context) => drives && shown
            ? const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: NetworkShares(),
              )
            : _emptyState(page, filter, onReset: setQuery),
        // The error state replaces only the rows, never the header — a filter
        // that failed has to stay reachable to be undone.
        errorBuilder: (context, _) => topInset > 0 || sliverHeader != null
            ? _CatalogError(onReturn: widget.onBackToCatalogs)
            : CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (head != null) SliverToBoxAdapter(child: head),
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _CatalogError(onReturn: widget.onBackToCatalogs),
                  ),
                ],
              ),
      );
    }

    if (isAlbum) {
      // Keep the list at the same keyed location across width changes so
      // its fetched tracks and pagination survive switching to/from phone.
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final wide = width >= kAlbumSideLayoutWidth;
          final compact = compactPaneLayout(
            width,
            MediaQuery.textScalerOf(context),
          );
          final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
          final shortPane = constraints.maxHeight < 300;
          final metadata = WideAlbumMetadata(
            key: const ValueKey('album-metadata'),
            page: page,
            year: _shownAlbumYear,
            trackCount: _total < 0 ? null : _total,
            totalDurationSeconds: _albumDuration,
            format: _albumFormat,
            compact: shortPane,
          );
          return AlbumPaneLayout(
            // Leave at least a readable row and its clearance below the bar.
            // The actual measured header decides where metadata belongs;
            // even a tall pane can run out of room with long, enlarged text.
            minimumBodyHeight: math.max(
              120,
              MediaQuery.textScalerOf(context).scale(52) + 24,
            ),
            headerBuilder: wide
                ? (context, metadataInTracks) => AppKeyboardRegion(
                    area: AppKeyboardArea.toolbar,
                    child: WideAlbumHeader(
                      page: page,
                      metadata: metadata,
                      compactToolbar: compact,
                      metadataInTracks: metadataInTracks,
                      onBack: widget.onAlbumBack ?? widget.onBackToCatalogs,
                      onServerTap: widget.onServerTap,
                      trackCount: _total < 0 ? null : _total,
                      shortPane: shortPane,
                    ),
                  )
                : null,
            builder: (context, barHeight, metadataInTracks) {
              final minTracks = math.min(552 * scale, width * .69);
              final cover = math.max(
                0.0,
                math.min(
                  constraints.maxHeight - barHeight - 24,
                  width - minTracks - 32,
                ),
              );
              return Row(
                key: const ValueKey('album-columns'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide)
                    SizedBox(
                      width: cover + 32,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          barHeight + 12,
                          16,
                          12,
                        ),
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: SizedBox.square(
                            dimension: cover,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: AlbumArtwork(page: page),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    key: const ValueKey('album-tracks'),
                    child: FocusTraversalGroup(
                      child: TopBarContentFade(
                        key: const ValueKey('album-content-fade'),
                        extent: barHeight,
                        child: listOf(
                          wide
                              ? metadataInTracks
                                    ? Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          0,
                                          16,
                                          16,
                                        ),
                                        child: metadata,
                                      )
                                    : null
                              : header,
                          topInset: wide ? barHeight + 12 : 0,
                          compact: compact,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      );
    }
    // List is always a table, one row per line; only Grid goes across. Both
    // share one tree, so switching keeps what has loaded and where it is.
    final listView = LayoutBuilder(
      builder: (context, constraints) => grid
          ? listOf(
              header,
              grid: true,
              pane: constraints.biggest,
              compact: compactPaneLayout(
                constraints.maxWidth,
                MediaQuery.textScalerOf(context),
              ),
              columns: artworkGridColumns(
                constraints.maxWidth - 2 * (16 - ArtworkGridCard.inset),
                scale,
                wide: cardShape > 1,
                tracks: contentType == PreviewContentType.track,
                compact: compactPaneLayout(
                  constraints.maxWidth,
                  MediaQuery.textScalerOf(context),
                ),
              ),
            )
          : listOf(header, pane: constraints.biggest),
    );
    // A folder's trail is the bar's, in place of its title.
    if (!page.folderLayout || catalogChrome || widget.folderActionsInHeader) {
      return listView;
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _holdActions,
          child: listView,
        ),
        if (_actionsHeld && FolderPageActions.anyFor(page, listing))
          Positioned(
            top: widget.topBarInset,
            left: 0,
            right: 0,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                color: KalinkaColors.background,
                border: Border(
                  bottom: BorderSide(color: KalinkaColors.borderSubtle),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: _heldInset,
                ),
                child: AppKeyboardRegion(
                  area: AppKeyboardArea.toolbar,
                  child: FolderPageActions(
                    page: page,
                    listing: listing,
                    narrowed: !filter.isEmpty,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Where in the artist's mixed listing each relation's chunk ends, by
  /// relation and item count: a chunk landing late, past a reload, cannot
  /// move where the next one starts.
  final _relationOffsets = <(ArtistRelation, int), int>{};

  /// One of an artist's relations as a listing of its own, paged through the
  /// artist's mixed listing so its order is the source's.
  ChunkFetcher<BrowseItem> _relationFetch(String id, ArtistRelation relation) {
    bool keep(BrowseItem item) =>
        isArtistRelease(item) == (relation == ArtistRelation.albums);
    return (offset, limit) async {
      final api = ref.read(kalinkaProxyProvider);
      final kept = <BrowseItem>[];
      // Advanced only once the chunk is whole, so a failed read is retried
      // from where it began rather than skipping what it had kept.
      var from = offset == 0 ? 0 : (_relationOffsets[(relation, offset)] ?? 0);
      while (kept.length < limit) {
        final list = await api.browse(id, offset: from, limit: limit);
        from += list.items.length;
        kept.addAll(list.items.where(keep));
        // A source that does not say its total ends on a short page.
        final ended = list.total < 0
            ? list.items.length < limit
            : from >= list.total;
        if (list.items.isEmpty || ended) {
          _relationOffsets[(relation, offset + kept.length)] = from;
          // Read to its end: what is kept is all there is.
          return ItemChunk(items: kept, total: offset + kept.length);
        }
      }
      _relationOffsets[(relation, offset + kept.length)] = from;
      return ItemChunk(items: kept);
    };
  }

  /// The artist header's Pin and heart, and its Grid/List, which the bar
  /// takes over each once it has scrolled under it.
  final _artistActions = _UnderBar(CatalogPinButton.iconSize);
  final _artistPresentation = _UnderBar(kKalinkaPillHeight);

  bool _onArtistScroll(Notification notification) {
    final (depth, metrics) = switch (notification) {
      ScrollNotification n => (n.depth, n.metrics),
      ScrollMetricsNotification n => (n.depth, n.metrics),
      _ => (-1, null),
    };
    if (depth != 0 || metrics == null || metrics.axis != Axis.vertical) {
      return false;
    }
    final building =
        SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks;
    void tell(bool? gone, ValueChanged<bool>? to) {
      if (gone == null || to == null) return;
      // The bar takes it in the frame the page lets it go, unless that frame
      // is being built.
      if (building) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) to(gone);
        });
      } else {
        to(gone);
      }
    }

    tell(
      _artistActions.passed(metrics.pixels, measure: !building),
      widget.onHeaderCollapsed,
    );
    tell(
      _artistPresentation.passed(metrics.pixels, measure: !building),
      widget.onPresentationCollapsed,
    );
    return false;
  }

  /// An artist's page: who they are, then their releases or their tracks,
  /// a tab apiece only where they have both.
  Widget _buildArtist(CatalogPage page, SearchSessionState visit) {
    return NotificationListener<Notification>(
      onNotification: _onArtistScroll,
      child: _buildArtistListing(page, visit),
    );
  }

  Widget _buildArtistListing(CatalogPage page, SearchSessionState visit) {
    final relations = ref.watch(artistRelationsProvider(page.id!));
    final notifier = ref.read(searchSessionProvider.notifier);
    final available =
        relations.value ??
        (relations.hasError ? ArtistRelation.values : const <ArtistRelation>[]);
    final shown = _shownRelation(available, visit);
    final releases = shown == ArtistRelation.albums;
    final layout = _artistLayout(page.id!);
    final grid =
        releases && watchPresentation(ref, layout) == ListingPresentation.grid;
    final header = AppKeyboardRegion(
      area: AppKeyboardArea.toolbar,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Offered once it is known the page lists releases.
          ArtistPageHeader(
            page: page,
            presentation: releases && relations.hasValue ? layout : null,
            actionsKey: _artistActions.key,
            presentationKey: _artistPresentation.key,
          ),
          if (available.length > 1)
            ArtistRelationTabs(
              relations: available,
              shown: shown,
              onShow: notifier.setArtistTab,
            ),
        ],
      ),
    );
    // Whether it lists releases or tracks is not known yet, so not how they
    // will look either. Pulled to reload, it keeps what it knew meanwhile.
    if (!relations.hasValue && !relations.hasError) {
      return CustomScrollView(
        slivers: [
          PinnedHeaderSliver(child: SizedBox(height: widget.topBarInset)),
          SliverList.list(children: [header, const LoadingSpinner()]),
        ],
      );
    }
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final trackIdsMemo = _TrackIdsMemo(ref.watch(favoriteSourcesProvider));
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = grid
            ? artworkGridColumns(
                width - 2 * (16 - ArtworkGridCard.inset),
                scale,
                compact: compactPaneLayout(
                  constraints.maxWidth,
                  MediaQuery.textScalerOf(context),
                ),
              )
            : 1;
        final shape = releases ? ShimmerRowShape.album : ShimmerRowShape.row;
        Widget separator(double inset) => Padding(
          padding: EdgeInsets.only(left: 16 + inset, right: 16),
          child: const Divider(
            color: KalinkaColors.borderSubtle,
            thickness: 1,
            height: 14,
          ),
        );
        Widget waiting(ListPlaceholder<BrowseItem> place, int count) {
          if (!grid) {
            return _waitingRows(
              place,
              count,
              shape,
              trackIdsMemo,
              still: false,
              artistPage: true,
            );
          }
          if (columns > 1) {
            return ArtworkGridShimmer(columns: columns, rows: count);
          }
          // In one column the list separates release cards like other rows.
          return ShimmerPulse(
            child: Column(
              children: [
                for (var i = 0; i < count; i++) ...[
                  if (place.index + i > 0) separator(shape.textInset),
                  const ArtworkGridPlaceholder(),
                ],
              ],
            ),
          );
        }

        return InfiniteListView<BrowseItem>(
          key: ValueKey('${page.id}|$shown'),
          padding: const EdgeInsets.only(bottom: 24),
          header: header,
          sliverHeader: widget.topBarInset > 0
              ? PinnedHeaderSliver(child: SizedBox(height: widget.topBarInset))
              : null,
          columns: columns,
          rowPadding: EdgeInsets.symmetric(
            horizontal: grid ? 16 - ArtworkGridCard.inset : 16,
          ),
          columnGap: grid ? 0 : 16,
          rowGap: grid ? 0 : 6,
          firstChunk: InfiniteListView.firstChunkFor(
            height: constraints.maxHeight,
            rowExtent: grid
                ? artworkGridRowExtent(
                    width - 2 * (16 - ArtworkGridCard.inset),
                    scale,
                    columns: columns,
                  )
                : shape.height + shape.dividerHeight,
            columns: columns,
          ),
          fetchChunk: _relationFetch(page.id!, shown),
          pullToRefresh: true,
          refreshEdgeOffset: widget.topBarInset,
          onPullToRefresh: () =>
              ref.refresh(artistRelationsProvider(page.id!).future),
          fastScroll: true,
          fastScrollPadding: EdgeInsets.only(
            top: widget.topBarInset,
            bottom: 8,
          ),
          rowsDependOn: (loaded) => (
            trackIdsMemo.details(loaded),
            trackIdsMemo.artists(loaded),
            trackIdsMemo.tracksOnly(loaded),
            trackIdsMemo.favorites(loaded),
          ),
          separatorBuilder: (context, _, above) =>
              separator(BrowseItemRows.textInsetOf(above)),
          itemBuilder: (context, item, index, loaded) {
            if (grid && _inGrid(item)) return ArtworkGridCard(item: item);
            final trackIds = trackIdsMemo.of(loaded);
            if (grid && columns > 1) {
              return _GridTrack(
                item: item,
                queueContextIds: trackIds.isEmpty ? null : trackIds,
                favorites: trackIdsMemo.favorites(loaded),
              );
            }
            final row = BrowseItemRows.buildRow(
              item,
              queueContextIds: trackIds.isEmpty ? null : trackIds,
            );
            return RowColumnsListing(
              details: trackIdsMemo.details(loaded),
              artists: trackIdsMemo.artists(loaded),
              favorites: trackIdsMemo.favorites(loaded),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: index == 0
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [_columnTitles(loaded), row],
                      )
                    : row,
              ),
            );
          },
          initialPlaceholder: (place) => waiting(place, grid ? 2 : 6),
          loadMorePlaceholder: (place) => waiting(place, grid ? 1 : 3),
          emptyBuilder: (context) => const _CatalogEmpty(),
          errorBuilder: (context, _) => widget.topBarInset > 0
              ? _CatalogError(onReturn: widget.onBackToCatalogs)
              : CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(child: header),
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _CatalogError(onReturn: widget.onBackToCatalogs),
                    ),
                  ],
                ),
        );
      },
    );
  }

  static PreviewContentType? _contentTypeOf(SearchType? type) => switch (type) {
    SearchType.album => PreviewContentType.album,
    SearchType.artist => PreviewContentType.artist,
    SearchType.playlist => PreviewContentType.playlist,
    SearchType.track => PreviewContentType.track,
    _ => null,
  };

  /// How [page] lays out, or the shelf it was narrowed to: that shelf's own
  /// listing, under its own id and as its own preview says.
  /// Kept under the artist: one artist's releases may read best as covers,
  /// another's as rows.
  static ListingLayout _artistLayout(String artistId) => ListingLayout(
    artistId,
    contentType: PreviewContentType.album,
    byDefault: ListingPresentation.grid,
  );

  /// What an artist's page shows of [available]: the visit's tab where it
  /// has one, else the first.
  static ArtistRelation _shownRelation(
    List<ArtistRelation> available,
    SearchSessionState visit,
  ) => available.contains(visit.artistTab)
      ? visit.artistTab
      : (available.firstOrNull ?? ArtistRelation.albums);

  static ListingLayout? _layoutOf(CatalogPage page, SearchType? shelf) {
    final id = page.id;
    if (id == null) return null;
    if (shelf == null) return ListingLayout.of(id, page.preview);
    final section = page.sections
        .where((section) => CatalogPage.typeOf(section) == shelf)
        .firstOrNull;
    return ListingLayout.of(
      section?.id ?? '$id#${shelf.name}',
      section?.catalog?.previewConfig ??
          Preview(type: PreviewType.none, contentType: _contentTypeOf(shelf)),
    );
  }

  /// What an artwork grid shows as a card: anything but a track, which keeps
  /// its row.
  static bool _inGrid(BrowseItem item) => item.browseType != BrowseType.track;

  /// The names of the listing's columns, over its first row; nothing while
  /// its rows are too narrow for any.
  static Widget _columnTitles(List<BrowseItem> loaded) => RowColumnsHeader(
    tracks: loaded.every((item) => item.browseType == BrowseType.track),
    titleInset: BrowseItemRows.textInsetOf(loaded.first),
  );

  /// Over each disc's first track, a section heading from the rows' own
  /// edge, a shade under the titles so it reads apart from them.
  Widget? _discHeading(int index, List<BrowseItem> loaded, bool multiDisc) {
    final disc = loaded[index].track?.discNumber;
    // A single-disc album needs no "Disc 1" heading.
    if (!multiDisc ||
        disc == null ||
        (index > 0 && loaded[index - 1].track?.discNumber == disc)) {
      return null;
    }
    return Padding(
      padding: EdgeInsets.only(top: index == 0 ? 8 : 24, bottom: 10),
      child: Semantics(
        header: true,
        child: ShelfHeading(
          title: 'DISC $disc',
          titleColor: KalinkaColors.textSectionLabel,
          showDivider: false,
        ),
      ),
    );
  }

  /// The tracks of folder [id] listed from [from] up to [to], for one of them
  /// played without those above it loaded.
  Future<List<String>> _tracksBetween(
    String id,
    int from,
    int to,
    String? filter,
  ) async {
    final api = ref.read(kalinkaProxyProvider);
    final ids = <String>[];
    while (from < to) {
      final chunk = await api.browse(
        id,
        offset: from,
        limit: math.min(to - from, 500),
        filter: filter,
      );
      if (chunk.items.isEmpty) break;
      from += chunk.items.length;
      ids.addAll([
        for (final item in chunk.items)
          if (item.track != null) item.id,
      ]);
    }
    return ids;
  }

  /// The heading over the first of a folder's subfolders and over the first
  /// of its tracks; a folder lists all its subfolders first, so both counts
  /// follow from how many [folders] there are, null while that is not known.
  Widget? _groupHeading(BrowseItem item, int index, int? folders) {
    final folder = _isFolder(item);
    if (index > 0 && index != folders) return null;

    final int? count = folder
        ? folders
        : (_total >= 0 && folders != null ? _total - folders : null);
    return _folderHeading(
      index,
      ShelfHeading(title: folder ? 'FOLDERS' : 'TRACKS', count: count),
    );
  }

  /// What stands where the rows would be. A filter that matched nothing says
  /// so; a listing the server would take writes for — the collections screen
  /// with none made yet — shows what a collection is; anything else is plain
  /// empty.
  Widget _emptyState(
    CatalogPage page,
    BrowseFilterQuery query, {
    required ValueChanged<BrowseFilterQuery> onReset,
  }) {
    if (!query.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: FiltersMatchNothing(
            onReset: () => onReset(const BrowseFilterQuery()),
          ),
        ),
      );
    }
    if (ContainerPageActions.isCollection(page)) {
      return Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Nothing in this collection yet',
                style: KalinkaTextStyles.trackRowSubtitle,
              ),
              const SizedBox(height: 10),
              AddQueueChip(item: ContainerPageActions.itemOf(page)),
            ],
          ),
        ),
      );
    }
    if (page.canEdit) {
      return const Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: CollectionsEmptyCard(),
        ),
      );
    }
    return const _CatalogEmpty();
  }
}

/// Content following the catalog's pinned header: presentation, container
/// actions and active filters. Other entity pages can retain a plain banner.
class _CatalogHeader extends StatelessWidget {
  final CatalogPage page;
  final BrowseFilterCapabilities capabilities;
  final BrowseFilterQuery query;
  final ValueChanged<BrowseFilterQuery> onQueryChanged;
  final SearchType? expandedShelf;
  final VoidCallback onCollapse;

  /// How many items the listing holds, once its source has said.
  final int? total;

  /// How the listing lays out, offered as a Grid/List choice; null where it
  /// has only rows.
  final ListingLayout? layout;
  final bool showBanner;
  final bool? searchInBar;

  const _CatalogHeader({
    required this.page,
    required this.capabilities,
    required this.query,
    required this.onQueryChanged,
    required this.expandedShelf,
    required this.onCollapse,
    required this.total,
    this.layout,
    this.showBanner = true,
    this.searchInBar,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showBanner)
          _CatalogBanner(
            page: page,
            showLibraryRescan: LibraryRescanControl.isLibraryPage(page.id),
          )
        else if (LibraryRescanControl.isLibraryPage(page.id))
          const LibraryRescanControl(),
        if (layout case final layout?)
          Padding(
            padding: EdgeInsets.fromLTRB(16, showBanner ? 0 : 12, 16, 12),
            child: Align(
              alignment: Alignment.centerRight,
              child: PresentationToggle(layout: layout),
            ),
          ),
        if (ContainerPageActions.appliesTo(page))
          ContainerPageActions(
            page: page,
            total: total,
            narrowed: query.activeCount > 0 || expandedShelf != null,
          )
        else if (page.canEdit)
          const CollectionsActions(),
        _AppliedFilters(
          capabilities: capabilities,
          query: query,
          onChanged: onQueryChanged,
          inChrome: !showBanner,
          searchInBar: searchInBar,
          leading: [
            if (expandedShelf case final type?)
              ActiveFilterChip(
                label: filterTypeLabel(type),
                onRemove: onCollapse,
              ),
          ],
        ),
      ],
    );
  }
}

/// A page's applied filters as chips. The search is a chip of its own where
/// no field in the bar shows it.
class _AppliedFilters extends StatelessWidget {
  final BrowseFilterCapabilities capabilities;
  final BrowseFilterQuery query;
  final ValueChanged<BrowseFilterQuery> onChanged;

  /// The page is under the catalog chrome, whose bar holds the search field
  /// where it has room.
  final bool inChrome;
  final bool? searchInBar;
  final List<Widget> leading;

  const _AppliedFilters({
    required this.capabilities,
    required this.query,
    required this.onChanged,
    required this.inChrome,
    this.searchInBar,
    this.leading = const [],
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => ActiveFilterChips(
        capabilities: capabilities,
        query: query,
        showText:
            capabilities.text == FacetSupport.hidden ||
            (inChrome &&
                !(searchInBar ??
                    CatalogSliverHeader.searchInBar(
                      constraints.maxWidth,
                      MediaQuery.textScalerOf(context).scale(16) / 16,
                    ))),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        onChanged: onChanged,
        leading: leading,
      ),
    );
  }
}

Widget _folderHeading(int index, Widget child) => Padding(
  padding: EdgeInsets.only(top: index == 0 ? 4 : 18, bottom: 10),
  child: child,
);

/// The index can arrive before the rows. Until it or a loaded track marks
/// the end of the subfolders, keep showing folders, including on drives.
Widget _waitingRows(
  ListPlaceholder<BrowseItem> place,
  int count,
  ShimmerRowShape shape,
  _TrackIdsMemo memo, {
  required bool still,
  String? source,
  bool artistPage = false,
  bool contents = false,
}) {
  final (:index, :leading, :loaded, :total, :tracksFrom) = place;
  final inFolder = shape == ShimmerRowShape.folder;
  final folders = inFolder ? memo.foldersIn(loaded, total) ?? tracksFrom : null;
  final end = total < 0 ? index + count : math.min(index + count, total);
  // Artist pages keep the track label and the general column widths.
  final tracksOnly =
      !artistPage &&
      (loaded.isEmpty ? shape.track || folders == 0 : memo.tracksOnly(loaded));
  final rows = <Widget>[];
  void group(int start, int length, ShimmerRowShape kind) {
    if (length <= 0) return;
    final heading = start == 0 || start == folders;
    if (heading && inFolder) {
      if (start > 0) {
        rows.add(
          Padding(
            padding: EdgeInsets.only(left: ShimmerRowShape.folder.textInset),
            child: const Divider(
              height: 14,
              thickness: 1,
              color: KalinkaColors.borderSubtle,
            ),
          ),
        );
      }
      rows.add(
        _folderHeading(
          start,
          ShimmerLine(
            KalinkaTextStyles.sectionLabel,
            widthFactor: .3,
            maxWidth: 92,
          ),
        ),
      );
    }
    rows.add(
      BrowseRowsShimmer(
        count: length,
        shape: kind,
        header: heading && !kind.inAlbum,
        leadingDivider: !heading && !leading,
        still: true,
      ),
    );
  }

  final split = folders == null ? end : math.max(index, math.min(folders, end));
  group(index, split - index, shape);
  group(split, end - split, ShimmerRowShape.folderTrack);

  final block = SourceAttributionScope(
    source: source,
    child: RowColumnsListing(
      table: !shape.inAlbum,
      details: loaded.isEmpty || memo.details(loaded),
      artists: loaded.isEmpty
          ? shape == ShimmerRowShape.album || shape.track || tracksFrom != null
          : memo.artists(loaded) || (folders != null && end > folders),
      contents:
          inFolder &&
          (loaded.isEmpty ? contents && folders != 0 : memo.contents(loaded)),
      tracks: tracksOnly,
      hideTrackType: tracksOnly,
      favorites: memo.favorites(loaded),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        ),
      ),
    ),
  );
  return still ? ExcludeSemantics(child: block) : ShimmerPulse(child: block);
}

/// A track among a grid's artwork cards, which stays a row: in the cards'
/// frame, so it keeps their gutters and the room between them.
class _GridTrack extends StatelessWidget {
  final BrowseItem item;
  final List<String>? queueContextIds;

  /// Whether any track of the listing can be marked a favourite.
  final bool favorites;

  const _GridTrack({
    required this.item,
    this.queueContextIds,
    required this.favorites,
  });

  // Less what the row already keeps beside its cover and its duration.
  static const padding = EdgeInsets.fromLTRB(
    ArtworkGridCard.inset - 3,
    ArtworkGridCard.inset,
    ArtworkGridCard.inset - 8,
    ArtworkGridCard.inset,
  );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: RowColumnsListing(
        details: true,
        favorites: favorites,
        child: SearchTrackRow(item: item, queueContextIds: queueContextIds),
      ),
    );
  }
}

/// The head of a page of folders under its breadcrumb: the folder shown's
/// banner, its actions, its filters and — at the page's own top — the page's
/// shelves, narrowed by them too.
class _FolderHeader extends StatelessWidget {
  final CatalogPage page;

  /// The folder shown, or [page] at its top.
  final CatalogPage listing;

  final BrowseFilterQuery query;
  final ValueChanged<BrowseFilterQuery> onQueryChanged;

  /// Marks the actions, which are held under the trail once scrolled to it.
  final GlobalKey actionsKey;
  final bool showIdentity;
  final bool showActions;
  final bool? searchInBar;

  const _FolderHeader({
    super.key,
    required this.page,
    required this.listing,
    required this.query,
    required this.onQueryChanged,
    required this.actionsKey,
    this.showIdentity = true,
    this.showActions = true,
    this.searchInBar,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppKeyboardRegion(
          area: AppKeyboardArea.toolbar,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showIdentity)
                _CatalogBanner(
                  page: listing,
                  showLibraryRescan:
                      identical(page, listing) &&
                      LibraryRescanControl.isLibraryPage(page.id),
                )
              else if (identical(listing, page) &&
                  LibraryRescanControl.isLibraryPage(page.id))
                const LibraryRescanControl(),
              if (showIdentity &&
                  showActions &&
                  FolderPageActions.anyFor(page, listing))
                Padding(
                  key: actionsKey,
                  padding: kKalinkaActionRowPadding,
                  child: FolderPageActions(
                    page: page,
                    listing: listing,
                    narrowed: !query.isEmpty,
                  ),
                ),
              _AppliedFilters(
                capabilities: page.filterCapabilities,
                query: query,
                onChanged: onQueryChanged,
                inChrome: !showIdentity,
                searchInBar: searchInBar,
              ),
            ],
          ),
        ),
        if (identical(listing, page) && page.sections.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SectionShelves(sections: page.sections, query: query),
          ),
      ],
    );
  }
}

/// One of the artist header's controls, by where it ends down the list: past
/// that, the list has scrolled it under the bar.
class _UnderBar {
  _UnderBar(this.glyph);

  /// How tall the control's visible face is, centred in its box.
  final double glyph;

  final key = GlobalKey();

  /// Where it ends, kept for once the header has scrolled far enough to be
  /// dropped.
  double? _end;
  bool? _gone;

  /// Whether the list at [pixels] has passed it, where that has changed;
  /// null otherwise. Where it sits in the list, not on screen: a scroll is
  /// told before the list is laid out again. Without [measure], while a
  /// frame is built, it goes by where it last was: the header may be on its
  /// way out of the tree.
  bool? passed(double pixels, {required bool measure}) {
    final box = measure ? key.currentContext?.findRenderObject() : null;
    if (box is RenderBox && box.hasSize) {
      if (RenderAbstractViewport.maybeOf(box) case final viewport?) {
        _end =
            viewport.getOffsetToReveal(box, 0).offset +
            (box.size.height + glyph) / 2;
      }
    }
    final end = _end;
    final gone = end != null && pixels >= end;
    if (gone == _gone) return null;
    return _gone = gone;
  }
}

bool _isFolder(BrowseItem item) =>
    item.browseTypeIn(folder: true) == BrowseType.folder;

/// What a listing keeps of [item] scrolled far away: what [_TrackIdsMemo]
/// and the index read of it, without its art, credits and the like.
BrowseItem _forget(BrowseItem item) {
  final BrowseItem(:track, :album, :artist, :playlist) = item;
  return BrowseItem(
    id: item.id,
    name: item.name,
    canBrowse: item.canBrowse,
    canAdd: item.canAdd,
    canEdit: item.canEdit,
    track: track == null
        ? null
        : Track(
            id: track.id,
            title: track.title,
            duration: track.duration,
            trackNumber: track.trackNumber,
          ),
    album: album == null
        ? null
        : Album(
            id: album.id,
            title: album.title,
            trackCount: album.trackCount,
            year: album.year,
            genres: album.genres,
          ),
    artist: artist == null ? null : Artist(id: artist.id, name: artist.name),
    playlist: playlist == null
        ? null
        : Playlist(id: playlist.id, name: playlist.name),
    // Few, and small.
    catalog: item.catalog,
  );
}

/// Caches the queue-context track ids per loaded-chunk count, so row builds
/// share one list instead of rescanning all loaded items each time.
class _TrackIdsMemo {
  _TrackIdsMemo(this.keepingFavorites);

  /// The sources that keep favourites.
  final Set<String> keepingFavorites;

  bool _tracksOnly = false;
  int _tracksForLength = -1;

  bool tracksOnly(List<BrowseItem> loaded) {
    if (_tracksForLength != loaded.length) {
      _tracksForLength = loaded.length;
      _tracksOnly =
          loaded.isNotEmpty &&
          loaded.every((item) => item.browseType == BrowseType.track);
    }
    return _tracksOnly;
  }

  String? _source;
  int _sourceForLength = -1;

  String? source(List<BrowseItem> loaded) {
    if (_sourceForLength != loaded.length) {
      _sourceForLength = loaded.length;
      final first = loaded.isEmpty ? null : sourceOfId(loaded.first.id);
      _source =
          first != null && loaded.every((item) => sourceOfId(item.id) == first)
          ? first
          : null;
    }
    return _source;
  }

  List<String> _ids = [];
  int _forLength = 0;
  bool _details = true;
  int _detailsForLength = -1;

  /// Whether any loaded row would fill the Details column.
  bool details(List<BrowseItem> loaded) {
    if (loaded.length != _detailsForLength) {
      _detailsForLength = loaded.length;
      _details = RowColumnsListing.anyDetails(loaded);
    }
    return _details;
  }

  bool _artists = true;
  int _artistsForLength = -1;

  /// Whether any loaded row would fill the Artist column.
  bool artists(List<BrowseItem> loaded) {
    if (loaded.length != _artistsForLength) {
      _artistsForLength = loaded.length;
      _artists = RowColumnsListing.anyArtists(loaded);
    }
    return _artists;
  }

  bool _contents = false;
  int _contentsForLength = -1;

  /// Whether any loaded folder says what it holds.
  bool contents(List<BrowseItem> loaded) {
    if (loaded.length != _contentsForLength) {
      _contentsForLength = loaded.length;
      _contents = RowColumnsListing.anyContents(loaded);
    }
    return _contents;
  }

  bool _favorites = false;
  int _favoritesForLength = -1;

  /// Whether any loaded track can be marked a favourite.
  bool favorites(List<BrowseItem> loaded) {
    if (loaded.length != _favoritesForLength) {
      _favoritesForLength = loaded.length;
      _favorites = RowColumnsListing.anyFavorites(loaded, keepingFavorites);
    }
    return _favorites;
  }

  List<int> _albumNumbers = const [];
  int _albumForLength = -1;
  bool _multiDisc = false;

  /// Grown in place as more items arrive, so a row kept from before queues
  /// them too.
  List<String> of(List<BrowseItem> loaded) {
    if (loaded.length < _forLength) {
      _ids = [];
      _forLength = 0;
    }
    if (loaded.length != _forLength) {
      _ids.addAll([
        for (final i in loaded.skip(_forLength))
          if (i.track != null) i.id,
      ]);
      _forLength = loaded.length;
    }
    return _ids;
  }

  List<BrowseItem>? _run;
  List<String> _runIds = const [];

  /// The same of a [run] loaded further down, which is replaced as it grows.
  List<String> ofRun(List<BrowseItem> run) {
    if (!identical(run, _run)) {
      _run = run;
      _runIds = [
        for (final item in run)
          if (item.track != null) item.id,
      ];
    }
    return _runIds;
  }

  /// Album positions and whether more than one disc is loaded; album pages only.
  void _album(List<BrowseItem> loaded) {
    if (loaded.length == _albumForLength) return;
    _albumForLength = loaded.length;
    var position = 0;
    int? previousDisc;
    int? firstDisc;
    _multiDisc = false;
    _albumNumbers = [];
    for (final item in loaded) {
      final track = item.track;
      final disc = track?.discNumber;
      if (disc != null) {
        firstDisc ??= disc;
        if (disc != firstDisc) _multiDisc = true;
      }
      if (disc != previousDisc) position = 0;
      previousDisc = disc;
      final tagged = track?.trackNumber;
      position = tagged != null && tagged > 0 ? tagged : position + 1;
      _albumNumbers.add(position);
    }
  }

  int albumNumberAt(int index, List<BrowseItem> loaded) {
    _album(loaded);
    return _albumNumbers[index];
  }

  bool multiDisc(List<BrowseItem> loaded) {
    _album(loaded);
    return _multiDisc;
  }

  int _folders = 0;
  int _foldersForLength = -1;

  /// How many folders are listed ahead of the tracks, going by those [loaded]
  /// of [total]; null while there may be more.
  int? foldersIn(List<BrowseItem> loaded, int total) {
    if (loaded.length != _foldersForLength) {
      _foldersForLength = loaded.length;
      _folders = loaded.takeWhile(_isFolder).length;
    }
    return _folders < loaded.length || loaded.length == total ? _folders : null;
  }

  List<BrowseItem>? _apartRun;
  late _TrackIdsMemo _apart;

  /// The same of a [run] loaded further down.
  _TrackIdsMemo apart(List<BrowseItem> run) {
    if (!identical(run, _apartRun)) {
      _apartRun = run;
      _apart = _TrackIdsMemo(keepingFavorites);
    }
    return _apart;
  }

  bool _tagged = true;
  int _taggedForLength = -1;
  int _lastTag = 0;
  bool _runTagged = true;
  List<BrowseItem>? _taggedRun;

  /// Whether a folder shows its tracks' own numbers: only when every loaded
  /// track has one and they rise in listing order. Anything else numbers the
  /// whole folder by position, so the two are never mixed. [run] is where the
  /// track asked for is, whether among those [loaded] from the top or not.
  bool folderTagged(List<BrowseItem> loaded, List<BrowseItem> run) {
    int? lastTag(List<BrowseItem> items, int previous) {
      for (final item in items) {
        final track = item.track;
        if (track == null) continue;
        final tag = track.trackNumber;
        if (tag == null || tag <= previous) return null;
        previous = tag;
      }
      return previous;
    }

    if (loaded.length != _taggedForLength) {
      _taggedForLength = loaded.length;
      _taggedRun = null;
      final last = lastTag(loaded, 0);
      _tagged = last != null;
      _lastTag = last ?? 0;
    }
    if (!_tagged || identical(run, loaded)) return _tagged;
    if (!identical(run, _taggedRun)) {
      _taggedRun = run;
      _runTagged = lastTag(run, _lastTag) != null;
    }
    return _runTagged;
  }
}

/// Height of the blurred-art zone below the title bar. Sizes the backdrop
/// only: the title block is content-sized and much shorter, so the art runs on
/// behind the first rows and fades out among them. Tying the two together
/// meant a wash big enough to see forced dead space above the title.
double _artZoneHeight(double width) => (120 + width * 0.12).clamp(150.0, 230.0);

/// The blurred catalog art as a full-bleed backdrop for the page — painted at
/// the surface Stack level (like the Discover-root bloom) so it runs from the
/// very top of the screen, behind the status inset and title bar, and fades
/// into the page canvas before the first rows. The scrolling content passes
/// over it; at 0.45 opacity under a bake-time blur it reads as a colour wash.
class CatalogArtBackdrop extends ConsumerWidget {
  final String artPath;

  /// The art is a square cover rather than a card's wide art, so it is laid
  /// on the right and fades in from the left the way card art does, leaving
  /// the text column dark.
  final bool fromCover;

  /// Where card art starts to clear from black, and where it is fully clear
  /// (the server's card renderer, `_LEFT_DARK_HOLD` and `_LEFT_DARK_END`).
  static const _coverStart = 0.38;
  static const _coverClear = 0.60;

  const CatalogArtBackdrop({
    super.key,
    required this.artPath,
    this.fromCover = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (artPath.isEmpty) return const SizedBox.shrink();
    final url = ref.watch(urlResolverProvider).abs(artPath);
    final topInset = MediaQuery.paddingOf(context).top;

    return LayoutBuilder(
      builder: (context, constraints) {
        // Chrome above + the banner zone (matching _CatalogBanner's height
        // curve), so the fade lands right where the rows begin.
        final height =
            topInset +
            kKalinkaTopBarHeight +
            _artZoneHeight(constraints.maxWidth);
        return SizedBox(
          height: height,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Opacity(
                opacity: 0.45,
                child: fromCover
                    ? _onTheRight(_BakedBlurImage(url: url))
                    : _BakedBlurImage(url: url),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  // Full strength across the title bar and the title, then
                  // clear before the rows get far — the text block no longer
                  // fills the zone, so the fade has to do that job itself.
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.30, 0.90],
                    colors: [Color(0x00080808), KalinkaColors.background],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

Widget _onTheRight(Widget art) => FractionallySizedBox(
  alignment: Alignment.centerRight,
  widthFactor: 1 - CatalogArtBackdrop._coverStart,
  child: ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (bounds) => const LinearGradient(
      stops: [
        0,
        (CatalogArtBackdrop._coverClear - CatalogArtBackdrop._coverStart) /
            (1 - CatalogArtBackdrop._coverStart),
      ],
      colors: [Colors.transparent, Colors.white],
    ).createShader(bounds),
    child: art,
  ),
);

/// The scrolling page banner: the Playfair title + attribution over the
/// left half of [CatalogArtBackdrop]'s art zone (the art itself is fixed at
/// the surface level and does not scroll with this header).
class _CatalogBanner extends ConsumerWidget {
  final CatalogPage page;
  final bool showLibraryRescan;

  const _CatalogBanner({required this.page, this.showLibraryRescan = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // One attribution line, not two: the provider name and the description
    // said much the same thing ("Local Library" over "Recently added
    // tracks"). The badge keeps the attribution; the description carries the
    // words, and only stands in for itself when there is none.
    final description = page.description?.trim() ?? '';
    final subtitle = description.isNotEmpty
        ? description
        : (page.provider ?? '');

    final rescanSupported =
        showLibraryRescan &&
        ref.watch(
          indexerStatusProvider.select((s) => s.scan?.rescanSupported == true),
        );
    final banner = PageBanner(
      title: page.title ?? '',
      subtitle: subtitle,
      padding: EdgeInsets.fromLTRB(16, 8, 16, rescanSupported ? 8 : 24),
      subtitleLeading: subtitle.isEmpty
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SourceBadge(entityId: page.id!),
                if (sourceBadgeVisible(ref, page.id!)) const SizedBox(width: 7),
              ],
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [banner, if (showLibraryRescan) const LibraryRescanControl()],
    );
  }
}

/// The banner art blurred ONCE into an offscreen raster when it loads, then
/// drawn as a plain texture. A live ImageFiltered re-ran its Gaussian pass on
/// the raster thread every scrolled frame (120→60fps while visible); a tiny
/// decode upscaled by the sampler was cheap but read pixelated on wide
/// windows. Shows nothing until the bake lands (same as the old load/error
/// behaviour); a url change keeps the previous bake until the new one is in.
class _BakedBlurImage extends StatefulWidget {
  final String url;

  const _BakedBlurImage({required this.url});

  @override
  State<_BakedBlurImage> createState() => _BakedBlurImageState();
}

class _BakedBlurImageState extends State<_BakedBlurImage> {
  // Bake resolution: small enough that the one-shot blur is negligible, big
  // enough that the cover-fit upscale stays smooth. Sigma is in bake pixels,
  // so on-screen softness grows with the window — fine, it's a backdrop.
  static const _bakeWidth = 320;
  static const double _sigma = 14;

  ImageStream? _stream;
  ImageStreamListener? _listener;
  ui.Image? _baked;

  /// Bumped per resolve; a bake finishing under an older generation (url
  /// changed, widget reused) drops its result.
  int _bakeGen = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(_BakedBlurImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _resolve();
  }

  void _resolve() {
    final oldStream = _stream;
    final oldListener = _listener;
    final gen = ++_bakeGen;
    _listener = ImageStreamListener(
      (info, _) => _bake(info, gen),
      onError: (_, _) {}, // No art is a valid banner — keep what's shown.
    );
    final provider = ResizeImage(NetworkImage(widget.url), width: _bakeWidth);
    _stream = provider.resolve(ImageConfiguration.empty);
    _stream!.addListener(_listener!);
    if (oldStream != null && oldListener != null) {
      oldStream.removeListener(oldListener);
    }
  }

  Future<void> _bake(ImageInfo info, int gen) async {
    final src = info.image;
    final outW = _bakeWidth;
    final outH = (outW * src.height / src.width).round().clamp(1, 1024);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final paint = Paint()
      ..imageFilter = ui.ImageFilter.blur(
        sigmaX: _sigma,
        sigmaY: _sigma,
        tileMode: TileMode.clamp,
      );
    canvas.drawImageRect(
      src,
      Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      paint,
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(outW, outH);
    picture.dispose();
    info.dispose();
    if (!mounted || gen != _bakeGen) {
      image.dispose();
      return;
    }
    setState(() {
      _baked?.dispose();
      _baked = image;
    });
  }

  @override
  void dispose() {
    if (_listener != null) _stream?.removeListener(_listener!);
    _baked?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baked = _baked;
    if (baked == null) return const SizedBox.shrink();
    return RawImage(
      image: baked,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
    );
  }
}

/// Inline failure state with a visible way back to Catalogs (MD §13).
class _CatalogError extends StatelessWidget {
  final VoidCallback onReturn;

  const _CatalogError({required this.onReturn});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_rounded,
              size: 40,
              color: KalinkaColors.textSecondary.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 12),
            Text(
              'This catalog is unavailable',
              style: KalinkaTextStyles.cardTitle,
            ),
            const SizedBox(height: 4),
            Text(
              'It may be offline or still indexing.',
              style: KalinkaTextStyles.trackRowSubtitle,
            ),
            const SizedBox(height: 16),
            TextButton.icon(
              onPressed: onReturn,
              icon: const Icon(Icons.chevron_left_rounded, size: 20),
              label: const Text('Return to Catalogs'),
              style: TextButton.styleFrom(
                foregroundColor: KalinkaColors.accentTint,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A catalog that resolved but holds nothing.
class _CatalogEmpty extends StatelessWidget {
  const _CatalogEmpty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.library_music_outlined,
              size: 40,
              color: KalinkaColors.textSecondary.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 12),
            Text('Nothing here yet', style: KalinkaTextStyles.cardTitle),
          ],
        ),
      ),
    );
  }
}
