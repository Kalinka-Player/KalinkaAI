import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/browse_filters.dart';
import '../../data_model/data_model.dart' show SearchSuggestion;
import '../browse_filters/browse_filter_form.dart' show FilterSearchField;
import '../browse_filters/presentation_toggle.dart';
import '../../providers/catalog_cards_provider.dart';
import '../../providers/catalog_sources_provider.dart';
import '../../providers/collection_edit_provider.dart';
import '../../providers/connection_state_provider.dart';
import '../../providers/indexer_status_provider.dart';
import '../../providers/listing_presentation_provider.dart' show ListingLayout;
import '../../providers/pinned_catalogs_provider.dart';
import '../../providers/search_session_provider.dart';
import '../../providers/source_modules_provider.dart';
import '../../providers/selection_state_provider.dart';
import '../../providers/settings_updates_provider.dart';
import '../../providers/shell_nav_provider.dart';
import '../../theme/app_theme.dart';
import '../connection_banner.dart';
import '../edge_fading_rail.dart';
import '../kalinka_top_bar.dart';
import '../browse_filters/search_filter_button.dart';
import '../browse_filters/search_filter_overlay.dart';
import '../mini_player.dart';
import '../measure_size.dart';
import '../overlay_card.dart';
import '../kalinka_popover.dart';
import '../kalinka_centered_surface.dart';
import '../kalinka_back_button.dart';
import '../selection_overlay.dart';
import '../server_chip.dart';
import '../settings_updates_button.dart';
import '../source_badge.dart';
import '../tap_highlight.dart'
    show TapHighlight, kalinkaIconButtonStyle, kalinkaOverlay;
import 'album_page_header.dart';
import 'browse_visit_scope.dart';
import 'browse_toolbar_metrics.dart';
import 'catalog_page_view.dart';
import 'catalog_sliver_header.dart';
import '../../utils/compact_pane_layout.dart';
import 'folder_trail.dart';
import 'folder_page_actions.dart';
import '../search_cards/action_pill_button.dart';
import 'library_activity.dart';
import 'page_favorite_button.dart';
import 'collections_edit_bar.dart' show leaveCollectionEditing;
import '../home/home_layout.dart';
import '../home/catalog_pin_button.dart';
import '../home/home_source_list.dart';
import '../cached_gradient.dart';
import 'results_view.dart';
import 'search_composer.dart';
import 'search_zero_state.dart';
import '../../providers/kiosk_provider.dart';
import '../keyboard/app_keyboard_navigation.dart';

/// How far a backdrop fades out before browsing's right edge, where it meets
/// the player's pane, so it does not end in a cut.
const double _kPaneEdgeFade = 165;
const double _kSearchEntryHeight = 54;

/// How far the Discover backdrop reaches below the status inset. The bloom
/// is drawn over all of it and [_kDiscoverFadeOut] dissolves it before the
/// bottom, so this is the bloom's reach and not an edge anything can see.
const double _kDiscoverBackdropHeight = 400;

/// How far the backdrop starts above the status inset's top, so the bloom
/// never meets its top edge, even where an empty Home centres it mid-pane.
const double _kDiscoverBackdropOverhang = 48;

/// Where the bloom centres below the status inset with the question shown.
/// Without the question it centres on the search entry directly. It reaches
/// [_kBloomReach] up and down and across to past the pane's sides, never
/// more than 1.3 times the entry's widest.
const double _kBloomDepth = 170;
const double _kBloomReach = 200;

/// The crimson bloom over the Discover root, around the search entry and
/// its prompts.
RadialGradient _discoverBloom(double topInset, {required bool hasHeading}) =>
    RadialGradient(
      radius: 0.5,
      transform: _AroundSearch(
        topInset,
        hasHeading
            ? _kBloomDepth
            : kKalinkaTopBarHeight + kHomeTopInset + _kSearchEntryHeight / 2,
      ),
      colors: [
        KalinkaColors.accent.withValues(alpha: 0.26),
        KalinkaColors.accent.withValues(alpha: 0),
      ],
    );

/// Moves the bloom's circle behind the search and shapes it to its reach.
class _AroundSearch extends GradientTransform {
  final double topInset;
  final double depth;

  const _AroundSearch(this.topInset, this.depth);

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) {
    final circle = bounds.shortestSide / 2;
    if (circle <= 0) return null;
    final across = math.min(0.62 * bounds.width, 1.3 * kHomeSearchMaxWidth);
    final sx = across / circle;
    final sy = _kBloomReach / circle;
    final from = bounds.center;
    final to = Offset(
      from.dx,
      bounds.top + _kDiscoverBackdropOverhang + topInset + depth,
    );
    return Matrix4.diagonal3Values(sx, sy, 1)
      ..setTranslationRaw(to.dx - sx * from.dx, to.dy - sy * from.dy, 0);
  }

  @override
  bool operator ==(Object other) =>
      other is _AroundSearch &&
      other.topInset == topInset &&
      other.depth == depth;

  @override
  int get hashCode => Object.hash(topInset, depth);
}

/// What ends the bloom: the ground colour brought up over it just under the
/// search entry, in about sixty pixels. The bloom is still tinted where its
/// box stops, so without this it is clipped there and the cut reads as a
/// line across the surface.
final _kDiscoverFadeOut = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [
    KalinkaColors.background.withValues(alpha: 0),
    KalinkaColors.background,
  ],
  stops: const [0.80, 0.98],
);

/// Home: the app's top level. Its root is the Discover scroll — the search
/// invitation, collections and catalogs — under the wordmark bar;
/// a catalog page or the results below it trade that bar for a back arrow
/// and breadcrumb.
///
/// The search entry does not take focus on its own; tapping it lifts the
/// search overlay.
class SearchSessionView extends ConsumerStatefulWidget {
  /// Opens the server sheet — the connection chip's tap target.
  final VoidCallback? onServerTap;

  /// The resting search entry, for the first-run tour to point at.
  final GlobalKey? entryKey;

  /// The connection chip in the top-level bar, for the first-run tour.
  final GlobalKey? connectionKey;

  /// False while a panel opened over Home owns the system back: every
  /// PopScope on a route hears it, so both would unwind.
  final bool handlesBack;

  /// The shell supplies this from its actual layout, not the browsing width.
  final bool navigationVisible;

  /// Height lent to Home by the mini-player while it has slid away.
  final ValueListenable<double>? roomLent;

  const SearchSessionView({
    super.key,
    this.onServerTap,
    this.entryKey,
    this.connectionKey,
    this.handlesBack = true,
    this.navigationVisible = false,
    this.roomLent,
  });

  @override
  SearchSessionViewState createState() => SearchSessionViewState();
}

class SearchSessionViewState extends ConsumerState<SearchSessionView>
    with
        IndexerPollHolder,
        // Two controllers: the search overlay and the filter card.
        TickerProviderStateMixin,
        WidgetsBindingObserver {
  final _composerController = TextEditingController();
  final _composerFocus = FocusNode();
  FocusNode? _searchOpener;

  // The backdrop spans the pinned header and the list, so it is painted at
  // surface level but follows the list's exact offset. Retained while a
  // catalog replaces the root, and the list comes back at it.
  final _discoverOffset = ValueNotifier<double>(0);

  /// How far Home's search sits below its top while centred on an empty
  /// Home; the glow behind it follows.
  final _discoverCentring = ValueNotifier<double>(0);

  // Home's hero and source rail, reused while what they show is unchanged.
  // The view builds again on every navigation, Home hidden or not, and
  // building both rails again each time costs frames. Their watches still
  // run on every build.
  (bool, String, bool, String, bool, List<SearchSuggestion>, Widget)? _homeHero;
  (bool, Widget)? _homeSources;
  final _homeBannerHeight = ValueNotifier<double>(0);
  late final ScrollController _discoverScroll;
  // The album backdrop follows the shown visit's scroll and header; each
  // retained visit keeps its own, so Back lands with them as they were.
  final _albumOffset = ValueNotifier<double>(0);
  final _albumHeaderHeight = ValueNotifier<double>(0);
  final _albumInsets = ValueNotifier<AlbumHeaderInsets?>(null);
  final _albumOffsets = <int, double>{};
  final _albumHeaderHeights = <int, double>{};
  final _albumInsetsOf = <int, AlbumHeaderInsets>{};
  late final _albumBar = Listenable.merge([
    _albumOffset,
    _albumHeaderHeight,
    _albumInsets,
  ]);

  /// Inside the stretch of the album's cover behind its list, where the
  /// list's own scroll notifications are sent on.
  final _albumStretchKey = GlobalKey();

  /// Whether lists here stretch when pulled past an end, as on Android.
  bool _albumStretches = false;

  // Each with the layout it was built for, as a record of what it depends on.
  final _visitPages = <int, (SearchSessionState, Record, Widget)>{};
  final _catalogHeadersCollapsed = <int, bool>{};

  /// Visits whose artist's Grid/List has scrolled under the bar.
  final _artistPresentationsCollapsed = <int, bool>{};
  // Kept with the folder it was reported for: one shown in its place in the
  // same visit starts with its actions in its header.
  final _folderActionsPlaces =
      <int, ({String? listing, FolderActionsPlace place})>{};
  final _catalogSummaries = <int, String?>{};

  // Whether the bar's search has unrolled its field under the bar.
  bool _barSearchOpen = false;
  bool _catalogSearchInBar = false;
  bool _compactPane = false;
  double _paneWidth = 0;
  String? _updates;
  double get _statusControlsWidth =>
      browseToolbarStatusWidth +
      (_updates == null ? 0 : SettingsUpdatesButton.size);
  final _folderActionKeys = <int, GlobalKey>{};

  bool _compactCatalogHeader(SearchSessionState visit) {
    final page = visit.catalogPage;
    if (visit.activeView != FindMusicView.catalogs ||
        !page.isCatalog ||
        page.folderLayout) {
      return false;
    }
    if (_compactPane) return true;
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final width = _paneWidth - MediaQuery.paddingOf(context).horizontal;
    if (width < 600 * scale) return false;
    return width >=
        browseToolbarPadding.horizontal +
            48 +
            browseToolbarTitleGap +
            _catalogIdentityWidth(visit) +
            _catalogTrailingWidth(
              context,
              visit,
              searchWidth: CatalogSliverHeader.searches(page.filterCapabilities)
                  ? 48
                  : 0,
            );
  }

  double _catalogIdentityWidth(SearchSessionState visit) {
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final title = TextPainter(
      text: TextSpan(
        text: visit.shownListing.title ?? '',
        style: KalinkaFonts.display(
          fontSize: 30,
          height: 1.1,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final identity = math.min(title.width + 56, 320 * scale);
    title.dispose();
    return identity;
  }

  /// Space after the identity, excluding its own Pin. Shared with the compact
  /// subtitle so it ends before the toolbar's controls.
  double _catalogTrailingWidth(
    BuildContext context,
    SearchSessionState visit, {
    required double searchWidth,
  }) {
    final caps = visit.catalogPage.filterCapabilities;
    final filters = CatalogSliverHeader.filters(caps);
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final presentation = CatalogPageView.presentationLayoutOf(visit) != null;
    return searchWidth +
        (filters ? 48 : 0) +
        _statusControlsWidth +
        (presentation
            ? (_paneWidth < 600 * scale ? 48 : PresentationToggle.width) +
                  (searchWidth > 0 || filters ? 12 : 0)
            : 0);
  }

  final _catalogSearchFocus = FocusNode();
  // Move the same editable field between the toolbar and its narrow-screen
  // row. Replacing it would discard drafts, selection and the input connection.
  GlobalKey _catalogSearchFieldKey = GlobalKey();

  /// How many of the latest visits stay built under the shown one.
  static const _retainedVisits = 6;

  // Whether the animated search overlay is up. Driven by _openSearch /
  // _closeSearch (not by raw focus), so dismissing the keyboard alone keeps
  // the overlay open, like Material's search view.
  bool _focused = false;

  // Live composer text, mirrored here to filter the suggestion list. This
  // never fires a query — search still runs only on submit.
  String _typed = '';

  // Drives the open/close transition: scrim dim, the card rising from the
  // resting entry and stretching, and the staggered suggestions.
  late final AnimationController _overlayCtrl;

  // Drives the filter card unfolding out of its title-bar pill.
  late final AnimationController _filtersCtrl;

  // Opening a source from Home: the search half folds away, then the
  // source's page opens down into the area under the bar.
  late final AnimationController _heroFold;
  late final CurvedAnimation _fold;
  late final AnimationController _pageReveal;
  int? _revealedVisit;

  // The resting search entry's screen rect, measured on open so the overlay
  // card can rise out of exactly where the entry sat.
  final _ownEntryKey = GlobalKey();
  GlobalKey get _entryKey => widget.entryKey ?? _ownEntryKey;
  Rect? _originRect;
  KalinkaPopupOrigin? _filterPopupOrigin;
  final _searchCardKey = GlobalKey();
  final _filterCardKey = GlobalKey();

  // Tracks the keyboard so its dismissal (e.g. the hardware back that hides it)
  // also closes the overlay — one back drops both.
  bool _keyboardUp = false;

  // Whether the search-and-filters card is unfolded out of its title-bar pill.
  bool _filtersOpen = false;
  final _filterFocus = FocusScopeNode(debugLabel: 'Browse filters');

  // Compare edits with the selection shown when the card opened.
  BrowseFilterQuery _filtersOpenedOn = const BrowseFilterQuery();

  // Rotates the example hint: each mount of the search surface advances one
  // step through the suggestion list.
  static int _hintRotation = 0;
  final int _hintIndex = _hintRotation++;

  // Hit-box height for the back button and connection dot, centred in the bar
  // (whose height is the shared kKalinkaTopBarHeight).
  static const double _kBarMinHeight = 48;

  // The Filters card's largest size, scaled with text size.
  static const double _kFiltersMaxWidth = 480;
  static const double _kFiltersMaxHeight = 640;

  // Read up front: `ref` is off limits in dispose, where it is needed.
  late final SearchEntryModeNotifier _entryMode;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    _overlayCtrl.duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 300);
    _overlayCtrl.reverseDuration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 230);
    _filtersCtrl.duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 240);
    _filtersCtrl.reverseDuration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 180);
  }

  @override
  void initState() {
    super.initState();
    _discoverScroll = _ResumingScrollController(
      _discoverOffset,
      onAttach: (_) {
        // Synchronise after layout, in case the viewport has changed while
        // away and clamped the offset.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _syncDiscoverOffset();
        });
      },
    )..addListener(_syncDiscoverOffset);
    _entryMode = ref.read(searchEntryModeProvider.notifier);
    _overlayCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 230),
    );
    _filtersCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 180),
    );
    _heroFold = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    _fold = CurvedAnimation(parent: _heroFold, curve: Curves.easeInOutCubic);
    _pageReveal = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      value: 1,
    );
    _composerController.addListener(_onTextChange);
    WidgetsBinding.instance.addObserver(this);
    // Mounted while connecting, Home waits for the connection instead.
    if (ref.read(connectionStateProvider) == ConnectionStatus.connected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(searchSessionProvider.notifier).refresh();
      });
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    // Hot reload: Home's kept widgets are built again from the new code.
    _homeHero = null;
    _homeSources = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _discoverScroll.dispose();
    _discoverOffset.dispose();
    _discoverCentring.dispose();
    _homeBannerHeight.dispose();
    _albumOffset.dispose();
    _albumHeaderHeight.dispose();
    _albumInsets.dispose();
    _composerController.removeListener(_onTextChange);
    _overlayCtrl.dispose();
    _filtersCtrl.dispose();
    _filterFocus.dispose();
    _fold.dispose();
    _heroFold.dispose();
    _pageReveal.dispose();
    _composerController.dispose();
    _composerFocus.dispose();
    _catalogSearchFocus.dispose();
    // Torn down with the overlay still up (the server went away) would
    // otherwise leave the shared flag stuck true and the mini-player hidden.
    // Clear it after this frame — a synchronous write could land mid-build of
    // whatever removed this surface.
    if (_focused) {
      final notifier = _entryMode;
      WidgetsBinding.instance.addPostFrameCallback((_) => notifier.set(false));
    }
    super.dispose();
  }

  void _syncDiscoverOffset() {
    if (_discoverScroll.hasClients) {
      _discoverOffset.value = _discoverScroll.offset;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        ref.read(connectionStateProvider) == ConnectionStatus.connected) {
      ref.read(searchSessionProvider.notifier).refreshIfStale();
    }
  }

  @override
  void didChangeMetrics() {
    // While the overlay is up, the hardware back first dismisses the keyboard
    // (Android consumes it before our PopScope). Treat that dismissal as the
    // close gesture so a single back drops both the keyboard and the overlay.
    if (!_focused) {
      _keyboardUp = false;
      return;
    }
    final view = View.maybeOf(context);
    if (view == null) return;
    final up = view.viewInsets.bottom > 100;
    if (_keyboardUp && !up) _closeSearch();
    _keyboardUp = up;
  }

  void _onTextChange() {
    final text = _composerController.text;
    if (text != _typed && mounted) setState(() => _typed = text);
  }

  /// Lift the search overlay out of the resting entry: measure where the entry
  /// sits, fade the scrim in, and forward the transition while the field takes
  /// focus.
  /// The smart search, risen from Home's entry, or from [from] holding
  /// [prefill] — the query shown, to be edited into the next.
  void _openSearch({BuildContext? from, String prefill = ''}) {
    if (_focused) return;
    if (ref.read(localDisplayKioskProvider)) {
      _searchOpener = FocusManager.instance.primaryFocus;
    }
    // Measure the entry in THIS surface's local space (not global): on tablet
    // the search surface is only the browsing pane, and the overlay positions
    // itself within it, so the origin must be panel-relative.
    final selfBox = context.findRenderObject() as RenderBox?;
    final entryBox =
        (from ?? _entryKey.currentContext)?.findRenderObject() as RenderBox?;
    _composerController.value = TextEditingValue(
      text: prefill,
      selection: TextSelection.collapsed(offset: prefill.length),
    );
    _originRect =
        (selfBox != null &&
            selfBox.attached &&
            entryBox != null &&
            entryBox.hasSize)
        ? selfBox.globalToLocal(entryBox.localToGlobal(Offset.zero)) &
              entryBox.size
        : null;
    _keyboardUp = false;
    ref.read(searchSessionProvider.notifier).refreshSuggestionsIfStale();
    // Flips searchEntryModeProvider → the mini-player starts sliding down.
    ref.read(searchEntryModeProvider.notifier).set(true);
    setState(() => _focused = true);
    _overlayCtrl.forward(from: 0);
    // Hold the keyboard until the mini-player has cleared: raising focus is
    // what triggers the IME, so defer it by the bar's slide-down duration.
    Future.delayed(kMiniPlayerHideDuration, () {
      if (mounted && _focused) _composerFocus.requestFocus();
    });
  }

  /// Reverse the overlay away. [animate] false when a query is being submitted
  /// (the screen swaps to results, so there is nothing to animate back to).
  void _closeSearch({bool animate = true}) {
    // Re-entrant: the back arrow / scrim tap unfocuses, which fires
    // didChangeMetrics → here again. Ignore once a close is already running.
    if (!_focused || _overlayCtrl.status == AnimationStatus.reverse) return;
    final opener = _searchOpener;
    _searchOpener = null;
    _composerFocus.unfocus();
    _composerController.clear();
    if (!animate) {
      _overlayCtrl.value = 0;
      ref.read(searchEntryModeProvider.notifier).set(false);
      if (mounted) setState(() => _focused = false);
      return;
    }
    _overlayCtrl.reverse().whenComplete(() {
      if (!mounted) return;
      ref.read(searchEntryModeProvider.notifier).set(false);
      setState(() => _focused = false);
      if (opener != null &&
          opener.context?.mounted == true &&
          opener.canRequestFocus) {
        opener.requestFocus();
      }
    });
  }

  void _submit(String text) {
    ref.read(searchSessionProvider.notifier).submit(text);
    // Submitting swaps to the results screen, so drop the overlay without a
    // reverse animation.
    if (_focused) _closeSearch(animate: false);
  }

  /// Submit from a zero-state tile (history / suggestion run arrow).
  void _submitFromTile(String text) {
    ref.read(searchSessionProvider.notifier).submit(text);
    if (_focused) _closeSearch(animate: false);
  }

  /// Insert a suggestion into the composer for editing (does not send).
  void _insert(String text) {
    _composerController.text = text;
    _composerController.selection = TextSelection.collapsed(
      offset: text.length,
    );
    _composerFocus.requestFocus();
  }

  /// Open a catalog page directly from a card tap — deterministic browse, never
  /// the AI router, and never recorded in search history.
  void _openCatalog(CatalogCardPlan plan, String provider) =>
      ref.read(searchSessionProvider.notifier).openCatalogPlan(plan, provider);

  /// Folds Home's search half away, then opens [source] in the room it left.
  Future<void> _openSourceFromHome(CatalogSource source) async {
    if (_heroFold.isAnimating) return;
    final browsing = ref.read(searchSessionProvider.notifier);
    // Without the rail there is no way back to where it was left, so it
    // starts at its own page.
    void open() => browsing.openSource(source, restore: false);
    if (MediaQuery.disableAnimationsOf(context)) {
      open();
      return;
    }
    final visit = ref.read(searchSessionProvider).visitId;
    await _heroFold.forward(from: 0);
    if (!mounted) return;
    // Somewhere else was opened meanwhile.
    if (ref.read(searchSessionProvider).visitId == visit) {
      open();
      _revealedVisit = ref.read(searchSessionProvider).visitId;
      _pageReveal.forward(from: 0);
    }
    // Home is hidden now; it is whole again for Back.
    _heroFold.value = 0;
  }

  void _openFilters({BuildContext? from}) {
    if (_filtersOpen) return;
    _filterPopupOrigin = KalinkaPopupOrigin.capture(from ?? context);
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _barSearchOpen = false;
      _filtersOpen = true;
      _filtersOpenedOn = _appliedFilter(ref.read(searchSessionProvider));
    });
    final opening = _filtersCtrl.forward(from: 0);
    if (ref.read(localDisplayKioskProvider)) {
      opening.then((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_filtersOpen || _filterFocus.focusedChild != null) {
            return;
          }
          final targets = _filterFocus.traversalDescendants
              .where((node) => node is! FocusScopeNode)
              .toList();
          if (targets.isNotEmpty) {
            ReadingOrderTraversalPolicy()
                .sortDescendants(targets, _filterFocus)
                .first
                .requestFocus();
          }
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      });
    }
  }

  void _closeFilters({bool applied = false}) {
    // Re-entrant: the scrim tap and the Cancel button can both land.
    if (!_filtersOpen || _filtersCtrl.status == AnimationStatus.reverse) return;
    _filtersCtrl.reverse().whenComplete(() {
      if (!mounted) return;
      setState(() => _filtersOpen = false);
      AppKeyboardNavigation.focusAfterBuild(
        context,
        applied ? AppKeyboardArea.content : AppKeyboardArea.toolbar,
      );
    });
  }

  /// Commit the staged selection and fold the card away. A catalog page
  /// reloads only if the part of the filter the backend honours actually
  /// changed; results narrow in hand.
  void _applyFilters(BrowseFilterQuery filter, {required bool reset}) {
    final notifier = ref.read(searchSessionProvider.notifier);
    final session = ref.read(searchSessionProvider);
    if (session.activeView == FindMusicView.results) {
      // This popup edits only Genre and Source. Reset keeps the submitted
      // query and the type tab, as clearing the overview's chips does.
      notifier.setResultsFilter(
        session.resultsFilter.copyWith(
          selections: filter.selections,
          sources: filter.sources,
        ),
        shown: session.resultsFilter.copyWith(
          selections: _filtersOpenedOn.selections,
          sources: _filtersOpenedOn.sources,
        ),
        reset: reset,
      );
    } else {
      // The inline field can finish its debounce after this card opens.
      // Applying facets must preserve that text unless Reset was explicit.
      final next = CatalogSliverHeader.appliesTo(session.catalogPage) && !reset
          ? filter.copyWith(text: session.catalogFilter.text)
          : filter;
      notifier.setCatalogFilter(next, reset: reset);
    }
    _closeFilters(applied: true);
  }

  /// What the filter card narrows: the open catalog page, or the results.
  BrowseFilterCapabilities _filterCapabilities(SearchSessionState session) {
    if (session.activeView != FindMusicView.results) {
      return session.catalogPage.filterCapabilities;
    }
    final capabilities = session.resultsFilterCapabilities;
    return BrowseFilterCapabilities(
      choices: [
        for (final facet in capabilities.choices)
          facet.support == FacetSupport.hidden
              ? facet.withSupport(FacetSupport.unsupported)
              : facet,
      ],
      source: capabilities.source,
      sources: capabilities.sources,
    );
  }

  BrowseFilterQuery _appliedFilter(SearchSessionState session) =>
      session.activeView == FindMusicView.results
      ? BrowseFilterQuery(
          selections: session.resultsFilter.selections,
          sources: session.resultsFilter.sources,
        )
      : session.catalogFilter;

  bool _hasBackLayer({
    required bool selecting,
    required bool editingCollection,
  }) =>
      _focused ||
      _barSearchOpen ||
      _filtersOpen ||
      selecting ||
      editingCollection;

  /// Home has an implicit first visit. Each rail source and Results instead
  /// owns an independent stack whose first visit is the destination itself.
  bool get atRailRoot {
    if (!widget.handlesBack ||
        !widget.navigationVisible ||
        _hasBackLayer(
          selecting: ref.read(selectionStateProvider).isActive,
          editingCollection: ref.read(collectionEditProvider).active,
        )) {
      return false;
    }
    final session = ref.read(searchSessionProvider);
    if (session.destination == BrowseDestination.home) return session.atHome;
    return session.previousVisits.isEmpty &&
        !(session.activeView == FindMusicView.catalogs &&
            session.catalogPage.folderLayout &&
            session.folderPath.isNotEmpty);
  }

  /// One back press unwinds one layer: the search overlay, the filter card,
  /// a selection or a collection edit, then the enclosing folder or the
  /// previous visit. Shared by the title-bar arrow and the system back
  /// gesture; at Home the back leaves the app.
  void _handleBack() {
    if (_focused) {
      _closeSearch();
      return;
    }
    if (_barSearchOpen) {
      setState(() => _barSearchOpen = false);
      return;
    }
    if (_filtersOpen) {
      // Back is Cancel: the staged edits go with the card.
      _closeFilters();
      return;
    }
    final selection = ref.read(selectionStateProvider.notifier);
    if (ref.read(selectionStateProvider).isActive) {
      selection.exitSelectionMode();
      return;
    }
    if (ref.read(collectionEditProvider).active) {
      // Asks first when anything is staged; the page stays either way.
      leaveCollectionEditing(context, ref);
      return;
    }
    ref.read(searchSessionProvider.notifier).goBack();
    AppKeyboardNavigation.focusAfterBuild(context, AppKeyboardArea.content);
  }

  /// Global navigation must honour editing guards and discard only transient
  /// overlays, leaving the current visit available to Back.
  Future<bool> prepareToNavigate() async {
    if (ref.read(collectionEditProvider).active &&
        !await leaveCollectionEditing(context, ref)) {
      return false;
    }
    if (!mounted) return false;
    ref.read(selectionStateProvider.notifier).exitSelectionMode();
    _composerFocus.unfocus();
    _composerController.clear();
    _overlayCtrl.value = 0;
    _filtersCtrl.value = 0;
    _entryMode.set(false);
    setState(() {
      _focused = false;
      _filtersOpen = false;
    });
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(searchSessionProvider);
    _updates = ref.watch(settingsUpdateDescriptionProvider);
    final albumPage =
        session.activeView == FindMusicView.catalogs &&
        session.catalogPage.isAlbum;
    ref.listen(searchSessionProvider.select((s) => s.visitId), (_, visit) {
      AppKeyboardNavigation.focusAfterBuild(
        context,
        AppKeyboardArea.content,
        browsingVisit: true,
      );
      _barSearchOpen = false;
      _catalogSearchFocus.unfocus();
      // Drafts belong to one visit; resizing keeps this key, navigation doesn't.
      _catalogSearchFieldKey = GlobalKey();
      _albumOffset.value = _albumOffsets[visit] ?? 0;
      _albumHeaderHeight.value = _albumHeaderHeights[visit] ?? 0;
      _albumInsets.value = _albumInsetsOf[visit];
      final kept = {
        for (final each in ref.read(searchSessionProvider).allVisits)
          each.visitId,
      };
      _albumOffsets.removeWhere((id, _) => !kept.contains(id));
      _albumHeaderHeights.removeWhere((id, _) => !kept.contains(id));
      _albumInsetsOf.removeWhere((id, _) => !kept.contains(id));
    });

    // ...and drop the flag too, so back does not spend a press closing a card
    // that is no longer on screen.
    if (_filtersOpen && _filterCapabilities(session).isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _closeFilters();
      });
    }

    // A selection belongs to the listing it was gathered from: leaving that
    // listing — for another catalog, the root or the results — ends it
    // rather than keeping a batch bar over rows nothing on screen still shows.
    ref.listen(
      searchSessionProvider.select((s) => s.visitId),
      (_, _) => ref.read(selectionStateProvider.notifier).exitSelectionMode(),
    );

    ref.listen(connectionStateProvider, (previous, next) {
      if (next == ConnectionStatus.connected &&
          previous != ConnectionStatus.connected) {
        ref.read(searchSessionProvider.notifier).refresh();
      }
    });

    ref.listen(homeSearchRequestProvider, (_, _) => _openSearch());

    // The shared tiles long-press into multi-select; surface the same batch
    // bar the old search feed used so the selection can be acted on.
    final selectionActive = ref.watch(
      selectionStateProvider.select((s) => s.isActive),
    );

    // Home owns its back handling: the route must not pop while any
    // in-screen layer can still unwind (the parent screen's PopScope leaves it
    // alone).
    return PopScope(
      canPop:
          !widget.handlesBack ||
          (session.atHome &&
              !_hasBackLayer(
                selecting: selectionActive,
                editingCollection: ref.watch(
                  collectionEditProvider.select((s) => s.active),
                ),
              )),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.handlesBack) _handleBack();
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          _paneWidth = constraints.maxWidth;
          _compactPane = compactPaneLayout(
            constraints.maxWidth,
            MediaQuery.textScalerOf(context),
          );
          final searchInBar = _searchFitsInToolbar(
            context,
            session,
            constraints.maxWidth - MediaQuery.paddingOf(context).horizontal,
          );
          if (_catalogSearchInBar &&
              !searchInBar &&
              _catalogSearchFocus.hasFocus) {
            // Carry an active toolbar edit into the unrolled row in this same
            // frame, before the field's old parent is removed.
            _barSearchOpen = true;
          }
          _catalogSearchInBar = searchInBar;
          final barFloats = MultiSelectBottomBar.floatsIn(constraints.maxWidth);
          // A wide album sets its cover beside the tracks, not behind them.
          final onAlbum =
              albumPage && constraints.maxWidth < kAlbumSideLayoutWidth;
          final wideAlbum = albumPage && !onAlbum;
          final catalogBehindBar =
              session.activeView == FindMusicView.catalogs &&
              !session.catalogPage.isRoot &&
              !albumPage;
          final chromeHeight =
              MediaQuery.paddingOf(context).top + kKalinkaTopBarHeight;
          _albumStretches =
              ScrollConfiguration.of(context).buildOverscrollIndicator(
                context,
                const SizedBox.shrink(),
                const ScrollableDetails.vertical(),
              ) is StretchingOverscrollIndicator;
          // Beside the player's pane, backdrops fade out before meeting it.
          final besidePlayer = kalinkaSplitLayout(
            kalinkaShellWidthWithin(context),
            textScaler: MediaQuery.textScalerOf(context),
          );
          return ColoredBox(
            color: KalinkaColors.background,
            child: Stack(
              children: [
                // Behind the bar only; the rest of the cover is drawn behind
                // the list, so it stretches with it.
                if (onAlbum)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: chromeHeight,
                    // Each copy repaints alone as the page scrolls.
                    child: RepaintBoundary(
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          maxHeight: double.infinity,
                          child: AlbumPageBackdrop(
                            page: session.catalogPage,
                            headerHeight: _albumHeaderHeight,
                            scrollOffset: _albumOffset,
                            artworkKey: const ValueKey('album-backdrop-top'),
                          ),
                        ),
                      ),
                    ),
                  ),
                // The backdrop behind the Discover root, full surface width and
                // rising behind the bar and the status-bar inset so the two read
                // as one surface. It moves one-for-one with the introduction,
                // including overscroll, without rebuilding the content below.
                if (session.atHome)
                  Positioned(
                    top: -_kDiscoverBackdropOverhang,
                    left: 0,
                    right: 0,
                    height:
                        _kDiscoverBackdropOverhang +
                        MediaQuery.paddingOf(context).top +
                        _kDiscoverBackdropHeight,
                    child: IgnorePointer(
                      child: AnimatedBuilder(
                        animation: Listenable.merge([
                          _discoverOffset,
                          _discoverCentring,
                        ]),
                        builder: (context, child) => Transform.translate(
                          offset: Offset(
                            0,
                            _discoverCentring.value - _discoverOffset.value,
                          ),
                          child: child,
                        ),
                        child: RepaintBoundary(
                          key: const ValueKey('discover-backdrop'),
                          child: FadeTransition(
                            opacity: ReverseAnimation(_heroFold),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                DecoratedBox(
                                  decoration: CachedRadialGradientDecoration(
                                    gradient: _discoverBloom(
                                      MediaQuery.paddingOf(context).top,
                                      hasHeading: !ref.watch(
                                        homeHasPreviewsProvider,
                                      ),
                                    ),
                                  ),
                                ),
                                DecoratedBox(
                                  decoration: CachedVerticalGradientDecoration(
                                    gradient: _kDiscoverFadeOut,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                // On a catalog page the card's blurred art backs the whole top of
                // the screen — status inset and title bar included — fading into
                // the canvas before the rows (same layer as the bloom above).
                if (session.activeView == FindMusicView.catalogs &&
                    !session.catalogPage.isRoot &&
                    !onAlbum &&
                    session.shownListing.artPath != null)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: FadeTransition(
                        opacity: _pageReveal,
                        child: _PaneEdgeFade(
                          enabled: besidePlayer,
                          child: CatalogArtBackdrop(
                            artPath: session.shownListing.artPath!,
                            // A folder uses cover art; albums carry their own
                            // crisp backdrop inside the scrolling header.
                            fromCover: session.folderPath.isNotEmpty,
                          ),
                        ),
                      ),
                    ),
                  ),
                Column(
                  // The phone artwork backdrop is inserted before this
                  // child; keep mounted visits when crossing that breakpoint.
                  key: const ValueKey('search-session-content'),
                  children: [
                    if (onAlbum)
                      AnnotatedRegion<SystemUiOverlayStyle>(
                        value: const SystemUiOverlayStyle(
                          statusBarColor: Colors.transparent,
                          statusBarIconBrightness: Brightness.light,
                          statusBarBrightness: Brightness.dark,
                          systemStatusBarContrastEnforced: false,
                        ),
                        child: ListenableBuilder(
                          listenable: _albumBar,
                          builder: (context, child) => ColoredBox(
                            key: const ValueKey('album-header-surface'),
                            color: KalinkaColors.background.withValues(
                              alpha: _albumBarFill,
                            ),
                            child: child,
                          ),
                          child: _buildHeader(session, overAlbum: true),
                        ),
                      )
                    else if (!session.atHome && !wideAlbum && !catalogBehindBar)
                      _buildHeader(session)
                    else
                      const SizedBox.shrink(),
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (onAlbum) _albumBehindList(session, chromeHeight),
                          KeyedSubtree(
                            key: const ValueKey('visits'),
                            child: _buildVisits(session),
                          ),
                        ],
                      ),
                    ),
                    // On a narrow pane under the pages, not over them: their
                    // ends stay reachable above it.
                    if (selectionActive && !barFloats)
                      const MultiSelectBottomBar(),
                  ],
                ),
                if (catalogBehindBar)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: AnnotatedRegion<SystemUiOverlayStyle>(
                      value: const SystemUiOverlayStyle(
                        statusBarColor: Colors.transparent,
                        statusBarIconBrightness: Brightness.light,
                        statusBarBrightness: Brightness.dark,
                        systemStatusBarContrastEnforced: false,
                      ),
                      child: _buildHeader(session),
                    ),
                  ),
                // On a wide one a card over the pages' bottom right.
                if (selectionActive && barFloats)
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: MultiSelectBottomBar(),
                  ),
                if (_barSearchOpen &&
                    !_catalogSearchInBar &&
                    _barSearchOf(session) != null)
                  _buildUnrolledSearch(session),
                // Only while there is something to narrow: a reconnect can reset
                // the session under an open card.
                if (_filtersOpen && !_filterCapabilities(session).isEmpty)
                  _buildFiltersOverlay(session),
                // The animated search overlay floats above the header too, so its
                // dim scrim covers the top bar — the in-field arrow is the
                // only back affordance while it is up.
                if (_focused) _buildSearchOverlay(session),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Home, with the latest visits built over it and only the shown one on
  /// screen. A visit Back returns to keeps its loaded rows, filters and
  /// scroll; older ones are built again when reached.
  Widget _buildVisits(SearchSessionState session) {
    final visits = [
      for (final visit in [...session.previousVisits, session])
        if (!visit.atHome) visit,
    ];
    final retained = [
      // What each other destination shows, so going back to it is instant
      // and finds it scrolled as it was left.
      for (final top in session.parked.values)
        if (!top.atHome) top,
      ...visits.length > _retainedVisits
          ? visits.sublist(visits.length - _retainedVisits)
          : visits,
    ];
    final kept = {for (final visit in retained) visit.visitId};
    _visitPages.removeWhere((id, _) => !kept.contains(id));
    _folderActionKeys.removeWhere((id, _) => !kept.contains(id));
    _catalogHeadersCollapsed.removeWhere((id, _) => !kept.contains(id));
    _artistPresentationsCollapsed.removeWhere((id, _) => !kept.contains(id));
    _folderActionsPlaces.removeWhere((id, _) => !kept.contains(id));
    _catalogSummaries.removeWhere((id, _) => !kept.contains(id));
    return Stack(
      fit: StackFit.expand,
      children: [
        _shownIf(session.atHome, _buildCatalogsRoot(session)),
        for (final visit in retained)
          KeyedSubtree(
            key: ValueKey(visit.visitId),
            child: _shownIf(
              visit.visitId == session.visitId,
              _OpenDown(
                reveal: visit.visitId == _revealedVisit
                    ? _pageReveal
                    : kAlwaysCompleteAnimation,
                child: _visitPage(
                  visit,
                  shown: visit.visitId == session.visitId,
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// A visit's page, reused while its visit and header mode are unchanged.
  /// Crossing the width/text-size breakpoint updates the cached widget, but
  /// retains its keyed element, listing state and scroll position.
  ///
  /// A hidden page is also kept for a copy of its visit that shows the same
  /// page, such as the one that parks it as it is left: building it again
  /// would only rebuild what no one sees, and what it writes back is keyed
  /// by the visit's id. A retitled page is built again. A visit is a new
  /// copy each time it is shown again, and its page is built for it then.
  Widget _visitPage(SearchSessionState visit, {required bool shown}) {
    final cached = _visitPages[visit.visitId];
    final migrating = _migratingFolderActions(visit);
    final layout = (
      compactHeader: _compactCatalogHeader(visit),
      searchInBar: _searchFitsInToolbar(
        context,
        visit,
        _paneWidth - MediaQuery.paddingOf(context).horizontal,
      ),
      toolsBelow: _toolsBelow(context, visit),
      folderInline: _folderActionsInline(context, visit),
      folderFitsBar: migrating && _folderActionsFitBar(context, visit),
      folderPlace: migrating ? _folderActionsPlace(visit) : null,
    );
    if (cached != null &&
        (identical(cached.$1, visit) ||
            (!shown && identical(cached.$1.catalogPage, visit.catalogPage))) &&
        cached.$2 == layout) {
      return cached.$3;
    }
    final page = BrowseVisitScope(visit: visit, child: _buildVisit(visit));
    _visitPages[visit.visitId] = (visit, layout, page);
    return page;
  }

  // ExcludeFocus, as IndexedStack does: keys must not reach a hidden visit.
  static Widget _shownIf(bool shown, Widget child) => Offstage(
    offstage: !shown,
    child: TickerMode(
      enabled: shown,
      child: ExcludeFocus(
        excluding: !shown,
        // Own layer each: one page repainting does not re-record the others.
        child: RepaintBoundary(child: child),
      ),
    ),
  );

  /// The unrolled search goes with the first scroll the user makes, not
  /// with the list moving as its results come in.
  void _closeSearchOnScroll(int visitId, UserScrollNotification notification) {
    if (_barSearchOpen &&
        _isShown(visitId) &&
        notification.depth == 0 &&
        notification.direction != ScrollDirection.idle) {
      setState(() => _barSearchOpen = false);
    }
  }

  bool _isShown(int visitId) =>
      ref.read(searchSessionProvider).visitId == visitId;

  /// Scroll notifications can arrive mid-layout, as a list restarts its
  /// fling when its extent changes; whatever listens is rebuilt only once
  /// that layout is done, and with what was stored last by then.
  void _afterLayout(VoidCallback write) {
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      write();
      return;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) write();
    });
  }

  /// The album's cover from the bar's foot down, behind the list and the
  /// same size as it, stretched by the list's own notifications so that the
  /// two stretch as one.
  Widget _albumBehindList(SearchSessionState session, double chrome) =>
      Positioned.fill(
        key: const ValueKey('album-behind-list'),
        child: RepaintBoundary(
          child: ClipRect(
            child: NotificationListener<ScrollNotification>(
              // Sent on from the list, which has already told everyone else.
              onNotification: (_) => true,
              child: StretchingOverscrollIndicator(
                axisDirection: AxisDirection.down,
                clipBehavior: Clip.none,
                // Clipped to the list's own box before it is stretched: the
                // stretch works on what its child paints, so the cover running
                // up under the bar would stretch from a taller box than the
                // list's, and the two would part.
                child: ClipRect(
                  child: Stack(
                    key: _albumStretchKey,
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        top: -chrome,
                        left: 0,
                        right: 0,
                        child: AlbumPageBackdrop(
                          page: session.catalogPage,
                          headerHeight: _albumHeaderHeight,
                          scrollOffset: _albumOffset,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  void _forwardAlbumStretch(int id, ScrollNotification notification) {
    if (!_albumStretches) return;
    _afterLayout(() {
      final target = _albumStretchKey.currentContext;
      if (target != null && _isShown(id)) notification.dispatch(target);
    });
  }

  Widget _buildVisit(SearchSessionState visit) {
    if (visit.activeView == FindMusicView.results) {
      return visit.resultsAvailable
          ? NotificationListener<UserScrollNotification>(
              onNotification: (notification) {
                _closeSearchOnScroll(visit.visitId, notification);
                return false;
              },
              child: const ResultsView(),
            )
          : const SizedBox.shrink();
    }
    final page = visit.catalogPage;
    final id = visit.visitId;
    // Metrics notifications also cover a list replaced by its loading,
    // empty or error state, which starts at the top without scrolling.
    return NotificationListener<Notification>(
      onNotification: (notification) {
        final (depth, metrics) = switch (notification) {
          ScrollNotification n => (n.depth, n.metrics),
          ScrollMetricsNotification n => (n.depth, n.metrics),
          _ => (-1, null),
        };
        if (page.isAlbum &&
            depth == 0 &&
            metrics != null &&
            metrics.axis == Axis.vertical) {
          // Overscroll at the top keeps the cover in place.
          _albumOffsets[id] = math.max(0.0, metrics.pixels);
          _afterLayout(() {
            if (_isShown(id)) _albumOffset.value = _albumOffsets[id] ?? 0;
          });
          if (notification is ScrollNotification) {
            _forwardAlbumStretch(id, notification);
          }
        }
        if (notification is UserScrollNotification) {
          _closeSearchOnScroll(id, notification);
        }
        return false;
      },
      child: Builder(
        builder: (context) => CatalogPageView(
          page: page,
          titleInBar: _compactCatalogHeader(visit),
          searchInBar: _searchFitsInToolbar(
            context,
            visit,
            _paneWidth - MediaQuery.paddingOf(context).horizontal,
          ),
          folderActionsInHeader: page.folderLayout,
          folderHeaderActions: _migratingFolderActions(visit)
              ? _folderActionsPlace(visit) != FolderActionsPlace.header
                    ? const SizedBox.shrink()
                    : _folderActions(visit)
              : null,
          folderActionsUnderBar: _folderActionsUnderBar(visit),
          folderActionsFitBar: _folderActionsFitBar(context, visit),
          topBarInset: page.isAlbum || page.isRoot
              ? 0
              : MediaQuery.paddingOf(context).top + _barHeight(context, visit),
          onAlbumBack: _handleBack,
          onServerTap: widget.onServerTap,
          onCatalogSummary: page.isCatalog && !page.folderLayout
              ? (summary) {
                  if (_catalogSummaries[id] == summary) return;
                  _catalogSummaries[id] = summary;
                  if (mounted && _isShown(id)) setState(() {});
                }
              : null,
          onHeaderCollapsed: (collapsed) {
            if (_catalogHeadersCollapsed[id] == collapsed) return;
            _catalogHeadersCollapsed[id] = collapsed;
            if (mounted && _isShown(id)) setState(() {});
          },
          onPresentationCollapsed: (collapsed) {
            if (_artistPresentationsCollapsed[id] == collapsed) return;
            _artistPresentationsCollapsed[id] = collapsed;
            if (mounted && _isShown(id)) setState(() {});
          },
          onFolderActionsPlace: (place) {
            if (_folderActionsPlace(visit) == place) return;
            _folderActionsPlaces[id] = (
              listing: visit.shownListing.id,
              place: place,
            );
            if (mounted && _isShown(id)) setState(() {});
          },
          onAlbumHeaderHeight: page.isAlbum
              ? (height) {
                  _albumHeaderHeights[id] = height;
                  if (_isShown(id)) _albumHeaderHeight.value = height;
                }
              : null,
          onAlbumInsets: page.isAlbum
              ? (insets) {
                  _albumInsetsOf[id] = insets;
                  if (_isShown(id)) _albumInsets.value = insets;
                }
              : null,
          onBackToCatalogs: () =>
              ref.read(searchSessionProvider.notifier).backToCatalogsRoot(),
        ),
      ),
    );
  }

  /// The top level's bar is the app's own: wordmark and connection chip.
  /// Catalog Search, Filters and Grid/List stay in the bar; title, Pin and
  /// the page's heart join Back on collapse. Results retain their
  /// search-and-filters control.
  double _barRowHeight(BuildContext context, SearchSessionState session) =>
      session.activeView == FindMusicView.catalogs &&
          _compactCatalogHeader(session)
      ? browseToolbarHeight(context, compactTitle: true)
      : session.activeView == FindMusicView.results ||
            (session.activeView == FindMusicView.catalogs &&
                CatalogSliverHeader.appliesTo(session.catalogPage))
      ? browseToolbarHeight(context, compactTitle: false)
      : kKalinkaTopBarHeight;

  bool _hasFolderActions(SearchSessionState session) =>
      session.activeView == FindMusicView.catalogs &&
      session.catalogPage.folderLayout &&
      FolderPageActions.anyFor(session.catalogPage, session.shownListing);

  // Searchable folders start their controls beside the expanded identity.
  // Drives keep the existing fixed toolbar treatment.
  bool _migratingFolderActions(SearchSessionState session) =>
      _hasFolderActions(session) &&
      (CatalogSliverHeader.searches(session.catalogPage.filterCapabilities) ||
          CatalogSliverHeader.filters(session.catalogPage.filterCapabilities));

  FolderActionsPlace _folderActionsPlace(SearchSessionState session) {
    final kept = _folderActionsPlaces[session.visitId];
    return kept != null && kept.listing == session.shownListing.id
        ? kept.place
        : FolderActionsPlace.header;
  }

  bool _folderActionsInToolbar(SearchSessionState session) =>
      _hasFolderActions(session) &&
      (!_migratingFolderActions(session) ||
          _folderActionsPlace(session) != FolderActionsPlace.header);

  /// Actions laid out under a folder's title keep that layout under the bar:
  /// a row of their own at full size, Up one folder at its far end, rather
  /// than folded into the bar. Those taken into a bar that has since lost the
  /// room for them, as on resize, are held there too until the header says
  /// where they now belong.
  bool _folderActionsUnderBar(SearchSessionState session) =>
      _migratingFolderActions(session) &&
      switch (_folderActionsPlace(session)) {
        FolderActionsPlace.underBar => true,
        FolderActionsPlace.bar => !_folderActionsFitBar(context, session),
        FolderActionsPlace.header => false,
      };

  double _catalogBarSearchWidth(
    BuildContext context,
    SearchSessionState session,
    double width,
  ) {
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    return math.min(
      (_compactCatalogHeader(session)
              ? 260.0
              : CatalogSliverHeader.searchMaxWidth) *
          scale,
      width * .4,
    );
  }

  /// With [actionsInBar], as it will be once a folder's actions are in the
  /// bar's row, rather than as they are now.
  bool _searchFitsInToolbar(
    BuildContext context,
    SearchSessionState session,
    double width, {
    bool? actionsInBar,
  }) {
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    if (_compactCatalogHeader(session)) {
      return width >=
          browseToolbarPadding.horizontal +
              48 +
              browseToolbarTitleGap +
              _catalogIdentityWidth(session) +
              _catalogTrailingWidth(
                context,
                session,
                searchWidth:
                    _catalogBarSearchWidth(context, session, width) + 12,
              );
    }
    if (!CatalogSliverHeader.searchInBar(width, scale)) return false;
    if (!session.catalogPage.folderLayout) return true;
    // The field can use spare room while the actions are beside the page
    // title. On collapse it yields to those actions and a readable breadcrumb.
    final needed =
        browseToolbarPadding.horizontal +
        48 +
        browseToolbarTitleGap +
        browseFolderTrailMinWidth * scale +
        48 +
        _statusControlsWidth +
        12 +
        _catalogBarSearchWidth(context, session, width) +
        (CatalogSliverHeader.filters(session.catalogPage.filterCapabilities)
            ? kKalinkaPillTarget
            : 0) +
        (actionsInBar ??
                (_folderActionsInToolbar(session) &&
                    !_folderActionsUnderBar(session))
            ? 8 +
                  FolderPageActions.widthFor(
                    context,
                    session.catalogPage,
                    session.shownListing,
                  )
            : 0);
    return width >= needed;
  }

  /// The room left for a folder's actions in the bar's row, beside the search
  /// as [searchInBar] says it will be.
  double _folderToolbarAvailable(
    BuildContext context,
    SearchSessionState session, {
    required bool searchInBar,
  }) {
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final width = _paneWidth - MediaQuery.paddingOf(context).horizontal;
    final caps = session.catalogPage.filterCapabilities;
    final search = !CatalogSliverHeader.searches(caps)
        ? 0.0
        : searchInBar
        ? _catalogBarSearchWidth(context, session, width) + 12
        : kKalinkaPillTarget;
    // The breadcrumb can fold to its current folder, but retains a readable
    // label. Keep space for Pin so the controls do not shift on handover.
    return width -
        browseToolbarPadding.horizontal -
        48 -
        browseToolbarTitleGap -
        browseFolderTrailMinWidth * scale -
        48 -
        8 -
        _statusControlsWidth -
        search -
        (CatalogSliverHeader.filters(caps) ? kKalinkaPillTarget : 0);
  }

  /// Whether the bar's own row has room for a searchable folder's actions,
  /// labelled as they are beside its title, with the search as it will be
  /// once they arrive. Otherwise they are held under the bar as they are,
  /// never shrunk to icons on the way.
  bool _folderActionsFitBar(BuildContext context, SearchSessionState session) {
    final width = _paneWidth - MediaQuery.paddingOf(context).horizontal;
    final available = _folderToolbarAvailable(
      context,
      session,
      searchInBar: _searchFitsInToolbar(
        context,
        session,
        width,
        actionsInBar: true,
      ),
    );
    // The breadcrumb target can yield one spacing step before another row
    // is necessary, while all controls keep their full interaction targets.
    return ActionPillButton.heightOf(context) <=
            _barRowHeight(context, session) - browseToolbarPadding.vertical &&
        available + browseToolbarTitleGap >=
            FolderPageActions.widthFor(
              context,
              session.catalogPage,
              session.shownListing,
            );
  }

  bool _folderActionsInline(BuildContext context, SearchSessionState session) {
    if (!_folderActionsInToolbar(session)) return false;
    if (_folderActionsUnderBar(session)) return false;
    if (_migratingFolderActions(session)) {
      return _folderActionsFitBar(context, session);
    }
    final page = session.catalogPage;
    if (CatalogSliverHeader.searches(page.filterCapabilities) ||
        CatalogSliverHeader.filters(page.filterCapabilities)) {
      return false;
    }
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    // Leave a readable trail, Back, status and room for Pin after collapse.
    final chrome =
        browseToolbarPadding.horizontal +
        48 +
        browseToolbarTitleGap +
        160 * scale +
        48 +
        8 +
        _statusControlsWidth;
    return _paneWidth - MediaQuery.paddingOf(context).horizontal >=
        chrome +
            FolderPageActions.widthFor(context, page, session.shownListing);
  }

  /// Keep the title, Pin and heart reachable when the update shortcut joins
  /// a narrow toolbar. Catalog tools keep the same row as the title scrolls.
  bool _toolsBelow(BuildContext context, SearchSessionState visit) {
    if (_updates == null || visit.activeView != FindMusicView.catalogs) {
      return false;
    }
    final page = visit.catalogPage;
    final double tools;
    if (CatalogSliverHeader.appliesTo(page)) {
      tools =
          _catalogTrailingWidth(
            context,
            visit,
            searchWidth: CatalogSliverHeader.searches(page.filterCapabilities)
                ? 48
                : 0,
          ) -
          _statusControlsWidth;
    } else if (page.isArtist &&
        _artistPresentationsCollapsed[visit.visitId] == true) {
      tools = 48 + (_filterCapabilities(visit).isEmpty ? 0 : 48);
    } else {
      return false;
    }
    final title = MediaQuery.textScalerOf(context).scale(64);
    final available =
        _paneWidth -
        MediaQuery.paddingOf(context).horizontal -
        browseToolbarPadding.horizontal;
    // Back, Pin and the optional heart each keep their full target.
    return tools > 0 &&
        available <
            3 * 48 +
                browseToolbarTitleGap +
                title +
                tools +
                _statusControlsWidth;
  }

  double _firstBarRowHeight(BuildContext context, SearchSessionState visit) {
    final row = _barRowHeight(context, visit);
    return _folderActionsInline(context, visit)
        ? math.max(
            row,
            ActionPillButton.heightOf(context) + browseToolbarPadding.vertical,
          )
        : row;
  }

  double _barHeight(BuildContext context, SearchSessionState session) {
    final row =
        _firstBarRowHeight(context, session) +
        (_toolsBelow(context, session) ? _kBarMinHeight : 0);
    if (_compactCatalogHeader(session)) {
      return row + _catalogSubtitleHeight(context);
    }
    if (_folderActionsInToolbar(session) &&
        !_folderActionsInline(context, session)) {
      return row + ActionPillButton.heightOf(context) + 16;
    }
    return row;
  }

  double _catalogSubtitleHeight(BuildContext context) =>
      math.max(18.0, MediaQuery.textScalerOf(context).scale(13) * 1.2) + 4;

  Widget _catalogSubtitle(SearchSessionState session) {
    final page = session.shownListing;
    final description = page.description?.trim();
    final subtitle = [
      if (description?.isNotEmpty == true)
        description!
      else if (page.provider?.trim().isNotEmpty == true)
        page.provider!.trim(),
      ?_catalogSummaries[session.visitId],
    ].join(' · ');
    final width = _paneWidth - MediaQuery.paddingOf(context).horizontal;
    final searchWidth = !CatalogSliverHeader.searches(page.filterCapabilities)
        ? 0.0
        : _catalogSearchInBar
        ? _catalogBarSearchWidth(context, session, width) + 12
        : 48.0;
    return Padding(
      key: const ValueKey('catalog-toolbar-subtitle'),
      padding: EdgeInsets.only(
        left: browseToolbarPadding.left + 48 + browseToolbarTitleGap,
        right:
            browseToolbarPadding.right +
            _catalogTrailingWidth(context, session, searchWidth: searchWidth),
        bottom: 4,
      ),
      child: SizedBox(
        height: _catalogSubtitleHeight(context) - 4,
        child: Row(
          children: [
            SourceBadge(entityId: page.id!, size: SourceBadgeSize.small),
            if (sourceBadgeVisible(ref, page.id!)) const SizedBox(width: 7),
            Expanded(
              child: Tooltip(
                message: subtitle,
                child: Text(
                  subtitle,
                  style: KalinkaTextStyles.trackRowSubtitle.copyWith(
                    fontSize: 13,
                    height: 1.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _folderActions(SearchSessionState session, {bool toolbar = false}) =>
      KeyedSubtree(
        key: _folderActionKeys.putIfAbsent(session.visitId, GlobalKey.new),
        child: FolderPageActions(
          key: ValueKey(('folder-toolbar-actions', session.shownListing.id)),
          page: session.catalogPage,
          listing: session.shownListing,
          narrowed: !session.catalogFilter.isEmpty,
          // In the header they fill the width they are given, beside the
          // title or under it; folded into the bar, they keep to its end.
          alignRight:
              toolbar &&
              _migratingFolderActions(session) &&
              !_folderActionsUnderBar(session),
        ),
      );

  /// How far the album's title has gone under the bar, over the last
  /// stretch before it is out of sight.
  double get _albumTitleGone {
    final height = _albumHeaderHeight.value;
    final insets = _albumInsets.value;
    if (height <= 0 || insets == null) return 0;
    final titleGone = height - insets.title;
    return ((_albumOffset.value - titleGone) / kKalinkaTopBarHeight + 1).clamp(
      0.0,
      1.0,
    );
  }

  /// How far the bar over an album's cover has filled in: as dark as the
  /// header's shade where the two meet, so there is no step between them,
  /// and solid by the time the title has gone under it.
  double get _albumBarFill {
    final height = _albumHeaderHeight.value;
    final insets = _albumInsets.value;
    if (height <= 0 || insets == null) return 0;
    return math.max(
      _albumTitleGone,
      AlbumPageHeader.shadeAt(height - _albumOffset.value, insets),
    );
  }

  /// [button] on a grey disc of its own while it stands over an album's
  /// cover, so it shows on the palest art, and gone as the bar fills in.
  Widget _onDisc(bool overAlbum, Widget button) {
    // Album Back has a separate design, including wide albums whose cover is
    // beside the tracks. Keep its caller and artwork treatment unchanged.
    final session = ref.read(searchSessionProvider);
    final album =
        session.activeView == FindMusicView.catalogs &&
        session.catalogPage.isAlbum;
    if (!album) return KalinkaBackButton(onPressed: _handleBack);
    if (!overAlbum) return button;
    return ListenableBuilder(
      listenable: _albumBar,
      builder: (context, child) => Stack(
        alignment: Alignment.center,
        children: [
          DecoratedBox(
            key: const ValueKey('album-back-disc'),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: KalinkaColors.surfaceOverlay.withValues(
                alpha: 0.85 * (1 - _albumBarFill),
              ),
            ),
            child: const SizedBox.square(dimension: kKalinkaPillHeight),
          ),
          child!,
        ],
      ),
      child: button,
    );
  }

  Widget _buildHeader(SearchSessionState session, {bool overAlbum = false}) =>
      AppKeyboardRegion(
        area: AppKeyboardArea.toolbar,
        child: _buildHeaderContent(session, overAlbum: overAlbum),
      );

  Widget _buildHeaderContent(
    SearchSessionState session, {
    bool overAlbum = false,
  }) {
    final onResults = session.activeView == FindMusicView.results;
    final catalogChrome =
        !onResults && CatalogSliverHeader.appliesTo(session.catalogPage);
    if (session.atHome) {
      final hasPins = ref.watch(homeHasPreviewsProvider);
      final smart = ref.watch(smartSearchAvailableProvider) ?? true;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<double>(
            valueListenable: _discoverOffset,
            // Only the scrolling content fades; the bloom and controls keep
            // their own colours, with no painted surface over either.
            builder: (context, offset, child) => KalinkaTopBar(
              transparent: true,
              onServerChipTap: widget.onServerTap,
              onResultsTap:
                  session.resultsAvailable && !widget.navigationVisible
                  ? () async {
                      if (!await prepareToNavigate() || !mounted) return;
                      ref
                          .read(searchSessionProvider.notifier)
                          .showResults(restore: false);
                    }
                  : null,
              connectionKey: widget.connectionKey,
              searchFallback: session.resultsAvailable
                  ? null
                  : Builder(
                      builder: (context) => IconButton(
                        key: const ValueKey('home-header-search-button'),
                        tooltip: 'Search',
                        style: kalinkaIconButtonStyle,
                        onPressed: () => _openSearch(from: context),
                        icon: const Icon(Icons.search_rounded, size: 24),
                      ),
                    ),
              searchEntry:
                  hasPins && offset >= kHomeTopInset + _kSearchEntryHeight
                  ? Builder(
                      builder: (context) => _SearchEntryButton(
                        key: const ValueKey('home-header-search'),
                        hint: _hintText(session, smart: smart),
                        smart: smart,
                        compact: true,
                        onTap: () => _openSearch(from: context),
                      ),
                    )
                  : null,
            ),
          ),
          MeasureSize(
            onChange: (size) => _homeBannerHeight.value = size.height,
            child: const ConnectionBanner(),
          ),
        ],
      );
    }

    // No opaque fill and no bottom rule — the bar and the content below it
    // read as one surface. Catalog content fades underneath while its art
    // and these controls retain their own colours.
    final width = _paneWidth - MediaQuery.paddingOf(context).horizontal;
    final toolsBelow = _toolsBelow(context, session);
    final artistPresentation = _barArtistPresentation(session, width: width);
    final tools = <Widget>[
      ?_barSearch(session, width: width),
      ?_barFilters(session),
      if (catalogChrome)
        if (_barPresentation(session, width: width)
            case final presentation?) ...[
          // Set apart from what narrows the listing: it only
          // changes how it is shown.
          if (_barSearchOf(session) != null || _barFilters(session) != null)
            const SizedBox(width: 12),
          presentation,
        ],
      // Only where there is something to narrow: the Catalogs root
      // has no listing of its own.
      if (!catalogChrome && !onResults && !_filterCapabilities(session).isEmpty)
        Builder(
          builder: (buttonContext) => SearchFilterButton(
            activeCount: _appliedFilter(session).activeCount,
            open: _filtersOpen,
            onTap: () => _openFilters(from: buttonContext),
          ),
        ),
    ];
    final folderActions = _folderActionsInToolbar(session);
    final inline = _folderActionsInline(context, session);
    // A row held under the bar keeps the gutters it had in the page's
    // header, which ignores the side insets, so the handover cannot shift it.
    final rowInsets = _folderActionsUnderBar(session)
        ? EdgeInsets.zero
        : MediaQuery.paddingOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SafeArea(
          bottom: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: _firstBarRowHeight(context, session),
                child: Padding(
                  padding: browseToolbarPadding,
                  child: Row(
                    children: [
                      _onDisc(
                        overAlbum,
                        IconButton(
                          tooltip: 'Back',
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          onPressed: _handleBack,
                          icon: const Icon(
                            Icons.arrow_back,
                            size: 22,
                            color: KalinkaColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: browseToolbarTitleGap),
                      Expanded(
                        child: _buildTitle(session, overAlbum: overAlbum),
                      ),
                      // An artist's Grid/List comes in left of Pin and the
                      // heart, so neither moves when it does.
                      if (!toolsBelow && artistPresentation != null) ...[
                        artistPresentation,
                        const SizedBox(width: 12),
                      ],
                      // What joins the bar on scroll comes in before what is always
                      // there, so Search and Grid/List never move under a finger.
                      if ((catalogChrome ||
                              (!onResults && session.catalogPage.isArtist)) &&
                          _catalogHeadersCollapsed[session.visitId] == true &&
                          !_compactCatalogHeader(session)) ...[
                        CatalogPinButton(
                          page: session.shownListing,
                          // As the artist header's Pin saves it.
                          filter: session.catalogPage.isArtist
                              ? const BrowseFilterQuery()
                              : session.catalogFilter.copyWith(
                                  type: session.expandedShelf,
                                ),
                        ),
                        if (session.shownListing.id case final id?)
                          PageFavoriteButton(id: id),
                      ],
                      if (inline) ...[
                        const SizedBox(width: 8),
                        SizedBox(
                          width: FolderPageActions.widthFor(
                            context,
                            session.catalogPage,
                            session.shownListing,
                          ),
                          child: _folderActions(session, toolbar: true),
                        ),
                      ],
                      if (!toolsBelow) ...tools,
                      if (_updates case final updates?)
                        SettingsUpdatesButton(description: updates),
                      SizedBox(
                        height: _kBarMinHeight,
                        width: browseToolbarStatusWidth,
                        child: Center(
                          child: ServerChip(
                            compact: true,
                            onTap: widget.onServerTap,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (toolsBelow)
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: browseToolbarPadding.left,
                  ),
                  child: SizedBox(
                    height: _kBarMinHeight,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [?artistPresentation, ...tools],
                    ),
                  ),
                ),
              if (catalogChrome && _compactCatalogHeader(session))
                _catalogSubtitle(session),
            ],
          ),
        ),
        if (folderActions && !inline)
          Padding(
            key: const ValueKey('folder-toolbar-second-row'),
            padding: EdgeInsets.fromLTRB(
              16 + rowInsets.left,
              8,
              16 + rowInsets.right,
              8,
            ),
            child: SizedBox(
              height: ActionPillButton.heightOf(context),
              child: _folderActions(session, toolbar: true),
            ),
          ),
      ],
    );
  }

  /// Puts [text] in as the shown catalog's search, unless another visit has
  /// been shown meanwhile.
  void _searchCatalog(int visitId, String text) {
    final now = ref.read(searchSessionProvider);
    if (now.visitId != visitId) return;
    ref
        .read(searchSessionProvider.notifier)
        .setCatalogFilter(now.catalogFilter.copyWith(text: text));
  }

  /// What the bar's search reads and writes: a catalog's text filter. Null
  /// where the page has no search. Results have none: their query is a
  /// search of its own, edited where it was made.
  ({
    String value,
    String hint,
    bool enabled,
    bool applied,
    ValueChanged<String> onSearch,
  })?
  _barSearchOf(SearchSessionState session) {
    final visitId = session.visitId;
    final page = session.catalogPage;
    if (session.activeView != FindMusicView.catalogs ||
        !CatalogSliverHeader.appliesTo(page) ||
        !CatalogSliverHeader.searches(page.filterCapabilities)) {
      return null;
    }
    return (
      value: session.catalogFilter.text,
      // A folder page searches the folder shown.
      hint: 'Search ${session.shownListing.title ?? 'catalog'}',
      enabled: page.filterCapabilities.text == FacetSupport.supported,
      applied: session.catalogFilter.text.isNotEmpty,
      onSearch: (text) => _searchCatalog(visitId, text),
    );
  }

  /// A catalog's search, the bar's own however far the page has scrolled,
  /// so the list reloading under it never moves it: the field itself where
  /// the bar has room, else a button that unrolls it under the bar. It
  /// searches on Enter.
  Widget? _barSearch(SearchSessionState session, {required double width}) {
    final search = _barSearchOf(session);
    if (search == null) return null;
    if (!_catalogSearchInBar) {
      return CatalogSearchButton(
        key: const ValueKey('catalog-bar-search'),
        active: search.applied,
        open: _barSearchOpen,
        rowHeight: _kBarMinHeight,
        onTap: () => setState(() => _barSearchOpen = !_barSearchOpen),
      );
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 8, end: 4),
      child: SizedBox(
        width: _catalogBarSearchWidth(context, session, width),
        child: KeyedSubtree(
          key: const ValueKey('catalog-bar-field'),
          child: FilterSearchField(
            key: _catalogSearchFieldKey,
            focusNode: _catalogSearchFocus,
            enabled: search.enabled,
            value: search.value,
            hint: search.hint,
            neutral: true,
            submitOnly: true,
            onChanged: search.onSearch,
          ),
        ),
      ),
    );
  }

  /// Filters, the bar's own on a catalog and on results alike, wherever the
  /// page has scrolled. Null where there is nothing to narrow.
  Widget? _barFilters(SearchSessionState session) {
    final BrowseFilterQuery filter;
    if (session.activeView == FindMusicView.results) {
      if (session.results == null ||
          session.expandedBlock != null ||
          _filterCapabilities(session).isEmpty) {
        return null;
      }
      filter = _appliedFilter(session);
    } else {
      final page = session.catalogPage;
      if (!CatalogSliverHeader.appliesTo(page) ||
          !CatalogSliverHeader.filters(page.filterCapabilities)) {
        return null;
      }
      filter = session.catalogFilter.copyWith(type: session.expandedShelf);
    }
    return Builder(
      builder: (buttonContext) => CatalogFiltersButton(
        key: const ValueKey('bar-filters'),
        count: filter.copyWith(text: '').activeCount,
        labelled: false,
        rowHeight: _kBarMinHeight,
        onTap: () => _openFilters(from: buttonContext),
      ),
    );
  }

  /// A catalog's Grid/List, the bar's own however far the page has
  /// scrolled: one button where the pane is narrow.
  Widget? _barPresentation(
    SearchSessionState session, {
    required double width,
  }) => switch (CatalogPageView.presentationLayoutOf(session)) {
    final layout? => _presentationToggle(
      layout,
      width: width,
      key: const ValueKey('catalog-bar-presentation'),
    ),
    null => null,
  };

  /// An artist's Grid/List, once it has scrolled under the bar.
  Widget? _barArtistPresentation(
    SearchSessionState session, {
    required double width,
  }) {
    if (session.activeView == FindMusicView.results ||
        _artistPresentationsCollapsed[session.visitId] != true) {
      return null;
    }
    return switch (CatalogPageView.artistPresentationOf(ref, session)) {
      final layout? => _presentationToggle(
        layout,
        width: width,
        key: const ValueKey('artist-bar-presentation'),
      ),
      null => null,
    };
  }

  Widget _presentationToggle(
    ListingLayout layout, {
    required double width,
    required Key key,
  }) => PresentationToggle(
    key: key,
    layout: layout,
    compact: width < 600 * MediaQuery.textScalerOf(context).scale(16) / 16,
  );

  /// The bar's search opens below it, bounded to the inline field's maximum
  /// width. The same field and focus survive moves between the two positions.
  Widget _buildUnrolledSearch(SearchSessionState session) {
    final search = _barSearchOf(session)!;
    return Positioned(
      top: MediaQuery.paddingOf(context).top + _barHeight(context, session),
      left: 16,
      right: 16,
      child: _Unroll(
        child: Align(
          alignment: Alignment.topRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: CatalogSliverHeader.searchMaxWidth,
            ),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: KeyedSubtree(
                key: const ValueKey('catalog-unrolled-search'),
                child: AppKeyboardRegion(
                  area: AppKeyboardArea.toolbar,
                  child: FilterSearchField(
                    key: _catalogSearchFieldKey,
                    focusNode: _catalogSearchFocus,
                    enabled: search.enabled,
                    value: search.value,
                    hint: search.hint,
                    neutral: true,
                    autofocus: true,
                    submitOnly: true,
                    onChanged: search.onSearch,
                    onSubmitted: (_) => setState(() => _barSearchOpen = false),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// What the shown visit is, and nothing about how it was reached: Back
  /// returns along the way it came, which a fixed path would misstate. Over
  /// an album's cover it comes in as the album's own title scrolls away.
  Widget _buildTitle(SearchSessionState session, {bool overAlbum = false}) {
    final catalogChrome =
        session.activeView == FindMusicView.catalogs &&
        CatalogSliverHeader.appliesTo(session.catalogPage);
    final String title;
    if (session.activeView == FindMusicView.catalogs &&
        session.catalogPage.folderLayout) {
      return const FolderTrail();
    }
    if (catalogChrome && _compactCatalogHeader(session)) {
      final page = session.shownListing;
      return Row(
        children: [
          Flexible(
            child: Tooltip(
              message: page.title ?? '',
              child: Semantics(
                header: true,
                child: Text(
                  page.title ?? '',
                  key: const ValueKey('catalog-compact-title'),
                  style: KalinkaFonts.display(
                    fontSize: 30,
                    height: 1.1,
                    fontWeight: FontWeight.w600,
                    color: KalinkaColors.frost,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          CatalogPinButton(
            page: page,
            filter: session.catalogFilter.copyWith(type: session.expandedShelf),
          ),
        ],
      );
    }
    if (catalogChrome) {
      if (_catalogHeadersCollapsed[session.visitId] != true) {
        return const SizedBox.shrink();
      }
      title = session.shownListing.title ?? '';
    } else if (session.activeView == FindMusicView.results) {
      if (session.expandedBlock != null) {
        return Semantics(
          header: true,
          child: Tooltip(
            message: session.searchQuery,
            child: Text(
              session.searchQuery,
              key: const ValueKey('results-query-title'),
              style: KalinkaTextStyles.trayTitle.copyWith(
                color: KalinkaColors.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      }
      return Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kHomeSearchMaxWidth),
          child: Builder(
            builder: (entryContext) => _SearchEntryButton(
              key: const ValueKey('results-search-entry'),
              hint: session.searchQuery,
              smart: ref.watch(smartSearchAvailableProvider) ?? true,
              compact: true,
              onTap: () =>
                  _openSearch(from: entryContext, prefill: session.searchQuery),
              onClear: () => _openSearch(from: entryContext),
            ),
          ),
        ),
      );
    } else {
      title = session.catalogPage.title ?? '';
    }
    final heading = Semantics(
      header: true,
      child: Text(
        title.toUpperCase(),
        key: catalogChrome ? const ValueKey('catalog-collapsed-title') : null,
        style: KalinkaTextStyles.trayTitle.copyWith(
          color: KalinkaColors.textPrimary,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    if (!overAlbum) return heading;
    return ListenableBuilder(
      listenable: _albumBar,
      builder: (context, child) => Opacity(
        key: const ValueKey('album-bar-title'),
        opacity: const Interval(0.5, 1).transform(_albumTitleGone),
        child: child,
      ),
      child: heading,
    );
  }

  /// The Catalogs root: one scroll holding the Playfair question, its
  /// description, the resting search entry, your collections, source tiles,
  /// then pinned previews. Tapping the entry lifts the overlay.
  Widget _buildCatalogsRoot(SearchSessionState session) {
    final smart = ref.watch(smartSearchAvailableProvider) ?? true;
    // A resize, such as turning the phone, can move the list without telling
    // its controller; its new metrics bring the backdrop along.
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        if (notification.depth == 0) _afterLayout(_syncDiscoverOffset);
        return false;
      },
      child: ValueListenableBuilder<double>(
        valueListenable: _homeBannerHeight,
        builder: (context, bannerHeight, child) => _buildZeroState(
          session,
          smart,
          headerExtent:
              MediaQuery.paddingOf(context).top +
              kKalinkaTopBarHeight +
              bannerHeight,
        ),
      ),
    );
  }

  Widget _buildZeroState(
    SearchSessionState session,
    bool smart, {
    required double headerExtent,
  }) {
    final showHeading = !ref.watch(homeHasPreviewsProvider);
    final hint = _hintText(session, smart: smart);
    final smartSources = smart ? ref.watch(smartSearchSourcesProvider) : '';
    final curated = ref.watch(smartSearchAvailableProvider) == true;
    final hero = _homeHero;
    final Widget leading;
    if (hero != null &&
        hero.$1 == showHeading &&
        hero.$2 == hint &&
        hero.$3 == smart &&
        hero.$4 == smartSources &&
        hero.$5 == curated &&
        identical(hero.$6, session.aiSuggestions)) {
      leading = hero.$7;
    } else {
      leading = _buildHomeHero(
        showHeading: showHeading,
        hint: hint,
        smart: smart,
        smartSources: smartSources,
        // The server's curated prompts, not the static stand-ins or the
        // unvalidated pick, and only once smart search is known to answer.
        suggestions: curated
            ? [
                for (final s in session.aiSuggestions)
                  if (!s.experimental) s,
              ]
            : const [],
      );
      _homeHero = (
        showHeading,
        hint,
        smart,
        smartSources,
        curated,
        session.aiSuggestions,
        leading,
      );
    }
    final showConnect = !widget.navigationVisible;
    final sources = _homeSources;
    final Widget sourceList;
    if (sources != null && sources.$1 == showConnect) {
      sourceList = sources.$2;
    } else {
      sourceList = HomeSourceList(
        onOpen: _openSourceFromHome,
        showConnect: showConnect,
      );
      _homeSources = (showConnect, sourceList);
    }
    return SearchZeroState(
      controller: _discoverScroll,
      headerExtent: headerExtent,
      header: session.atHome
          ? AnnotatedRegion<SystemUiOverlayStyle>(
              value: const SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: Brightness.light,
                statusBarBrightness: Brightness.dark,
                systemStatusBarContrastEnforced: false,
              ),
              child: _buildHeader(session),
            )
          : SizedBox(height: headerExtent),
      onOpenCatalog: _openCatalog,
      // The rail carries sources and collections where it shows; the
      // sources stay on Home while it holds nothing else, the way in.
      showCollections: !widget.navigationVisible,
      showSources: !widget.navigationVisible,
      sources: sourceList,
      activity: const LibraryActivityLine(),
      onCentringShift: (shift) => _discoverCentring.value = shift,
      roomLent: widget.roomLent,
      leading: [leading],
    );
  }

  Widget _buildHomeHero({
    required bool showHeading,
    required String hint,
    required bool smart,
    required String smartSources,
    required List<SearchSuggestion> suggestions,
  }) =>
      // Folds up under the bar as a source opens, the sources rising with it.
      // Clipped above and below only: the prompts run out to the pane's
      // edges.
      AnimatedBuilder(
        animation: _fold,
        builder: (context, child) => ClipRect(
          clipper: const _VerticalClip(),
          child: Align(
            alignment: const Alignment(-1, 1),
            heightFactor: (1 - _fold.value).clamp(0.0, 1.0),
            child: child,
          ),
        ),
        child: FadeTransition(
          opacity: ReverseAnimation(_fold),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _DiscoverHero(
                entryKey: _entryKey,
                showHeading: showHeading,
                hint: hint,
                smartSearch: smart,
                smartSources: smartSources,
                suggestions: suggestions,
                onSuggestion: _submitFromTile,
                onOpenSearch: _openSearch,
              ),
              // The rest of the gap is Home's: less where the sources follow.
              const SizedBox(height: 12),
            ],
          ),
        ),
      );

  /// Rotating example hint — a different real suggestion each time the surface
  /// mounts, teaching the query language.
  String _hintText(SearchSessionState session, {required bool smart}) {
    if (!smart) return _plainHint;
    final suggestions = session.suggestions;
    if (suggestions.isEmpty) return 'Ask for music…';
    return 'Try “${suggestions[_hintIndex % suggestions.length].query}”';
  }

  static const _plainHint = 'Artist, album or track…';

  /// The unfolded search-and-filters card, resting under the title bar so the
  /// pill it came from stays visible above it. Its dismiss layer is transparent
  /// so the listing stays visible while choosing filters.
  Widget _buildFiltersOverlay(SearchSessionState session) {
    final page = session.catalogPage;
    final onResults = session.activeView == FindMusicView.results;
    final topInset = MediaQuery.paddingOf(context).top;
    final targetTop = topInset + _barHeight(context, session);

    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _closeFilters,
      },
      child: FocusScope(
        node: _filterFocus,
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // On a large pane it stays a card under the pill, not a page.
            final width = math.min(
              constraints.maxWidth - 32,
              _kFiltersMaxWidth * scale,
            );
            Widget buildCard() => SearchFilterOverlay(
              key: _filterCardKey,
              capabilities: _filterCapabilities(session),
              applied: _filtersOpenedOn,
              // Search is the bar's on results and catalogs.
              showSearch: !onResults && !CatalogSliverHeader.appliesTo(page),
              title: onResults || CatalogSliverHeader.appliesTo(page)
                  ? 'FILTERS'
                  : 'SEARCH & FILTERS',
              searchHint: page.title == null || page.title!.isEmpty
                  ? 'Search'
                  : 'Search ${page.title}',
              // Clamped: a window short enough to make this
              // negative would assert on the card's constraints.
              maxHeight: math.max(
                math.min(
                  constraints.maxHeight - targetTop - 24,
                  _kFiltersMaxHeight * scale,
                ),
                120.0,
              ),
              onApply: _applyFilters,
              onCancel: _closeFilters,
            );
            return AnimatedBuilder(
              animation: _filtersCtrl,
              builder: (context, _) {
                final t = Curves.easeOutCubic.transform(_filtersCtrl.value);
                return Stack(
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        onTap: _closeFilters,
                        behavior: HitTestBehavior.opaque,
                        child: const SizedBox.expand(),
                      ),
                    ),
                    if (kalinkaUsesPopovers(context) &&
                        _filterPopupOrigin != null)
                      Positioned.fill(
                        child: Opacity(
                          opacity: t,
                          child: KalinkaAnchoredSurface(
                            origin: _filterPopupOrigin!,
                            maxWidth: math.min(
                              kKalinkaPopupMaxWidth,
                              _kFiltersMaxWidth * scale,
                            ),
                            child: buildCard(),
                          ),
                        ),
                      )
                    else
                      Positioned(
                        top: targetTop,
                        right: 16,
                        width: width,
                        child: Opacity(
                          opacity: t,
                          child: Transform.scale(
                            scale: lerpDouble(0.92, 1, t)!,
                            // Unfolds out of the pill it replaced, top-right.
                            alignment: Alignment.topRight,
                            child: buildCard(),
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  /// The focused search view: a dim scrim over the search surface (top bar
  /// included) and a card that rises out of the resting entry, stretches, and
  /// reveals the staggered suggestions. Back arrow / hardware back reverse it.
  ///
  /// All geometry is in this surface's own coordinate space (see the local
  /// origin measured in [_openSearch]) — on tablet the surface is only the
  /// right half, so the overlay stays inside it and unrolls exactly as on
  /// phone rather than sweeping across the whole screen.
  Widget _buildSearchOverlay(SearchSessionState session) => FocusScope(
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _closeSearch();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: _buildSearchOverlayContent(session),
  );

  Widget _buildSearchOverlayContent(SearchSessionState session) {
    final smart = ref.watch(smartSearchAvailableProvider) ?? true;
    final topInset = MediaQuery.paddingOf(context).top;
    // Rest the card at the title-bar bottom rather than the screen top, so it
    // never overlaps the "Find Music" bar.
    final targetTop = topInset + kKalinkaTopBarHeight;

    return LayoutBuilder(
      builder: (context, constraints) {
        final surfaceWidth = constraints.maxWidth;
        // Remeasure the width on resize, including while the composer is open.
        final width = (surfaceWidth - 32).clamp(0.0, kHomeSearchMaxWidth);
        final origin = Rect.fromLTWH(
          (surfaceWidth - width) / 2,
          _originRect?.top ?? targetTop + 120,
          width,
          _originRect?.height ?? 56,
        );
        return AnimatedBuilder(
          animation: _overlayCtrl,
          builder: (context, _) {
            final t = Curves.easeOutCubic.transform(_overlayCtrl.value);
            // The card slides up from the entry, as wide as the entry.
            final top = lerpDouble(origin.top, targetTop, t)!;
            final left = origin.left;
            final right = surfaceWidth - origin.right;
            // The panel unfurls (height grows) so the card stretches as it
            // opens.
            final panelReveal = Curves.easeOutCubic.transform(
              ((_overlayCtrl.value - 0.15) / 0.85).clamp(0.0, 1.0),
            );
            // Cap the suggestion list to the room left between the card top and
            // the keyboard (the surface itself is not resized by the IME), so
            // it scrolls internally instead of running off-screen. ~160 leaves
            // the header, the field and the card margins above it.
            final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
            final listMaxHeight =
                (constraints.maxHeight - targetTop - keyboardInset - 160).clamp(
                  80.0,
                  double.infinity,
                );

            Widget buildCard() => KalinkaOverlayCard(
              key: _searchCardKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // The card names itself and carries its own dismiss,
                  // like every other surface that opens over the title
                  // bar; the field below is then only a field.
                  OverlayCardHeader(
                    icon: smart ? Icons.auto_awesome : Icons.search_rounded,
                    title: smart ? 'SMART SEARCH' : 'SEARCH',
                    onClose: _closeSearch,
                    closeLabel: 'Close search',
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: DecoratedBox(
                      // The field is drawn as a field: the composer is
                      // chromeless, so the outline belongs here.
                      decoration: BoxDecoration(
                        color: KalinkaColors.surfaceInput,
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(
                          color: smart
                              ? KalinkaColors.accentBorder
                              : KalinkaColors.borderDefault,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: SearchComposer(
                          controller: _composerController,
                          focusNode: _composerFocus,
                          onSubmit: _submit,
                          hint: smart
                              ? 'Search music, or describe a mood'
                              : _plainHint,
                        ),
                      ),
                    ),
                  ),
                  // The suggestion panel grows top-down; rows fade/slide
                  // in staggered inside it.
                  Flexible(
                    child: ClipRect(
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: panelReveal,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: listMaxHeight),
                          child: SearchSuggestionsList(
                            query: _typed,
                            onInsert: _insert,
                            onSubmit: _submitFromTile,
                            reveal: _overlayCtrl,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
            return Stack(
              children: [
                // Dim scrim — almost opaque at rest — over the whole screen. Tap to
                // dismiss.
                Positioned.fill(
                  child: GestureDetector(
                    onTap: _closeSearch,
                    behavior: HitTestBehavior.opaque,
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.92 * t),
                    ),
                  ),
                ),
                if (kalinkaUsesPopovers(context))
                  Positioned.fill(
                    child: Opacity(
                      opacity: t,
                      child: KalinkaCenteredSurface(
                        maxWidth: kHomeSearchMaxWidth,
                        child: buildCard(),
                      ),
                    ),
                  )
                else
                  Positioned(
                    top: top,
                    left: left,
                    right: right,
                    child: buildCard(),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Fades [child] out over its last [_kPaneEdgeFade] at the right while
/// [enabled].
class _PaneEdgeFade extends StatelessWidget {
  final bool enabled;
  final Widget child;

  const _PaneEdgeFade({required this.enabled, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => LinearGradient(
        colors: const [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
        stops: [
          bounds.width > 0
              ? (1 - _kPaneEdgeFade / bounds.width).clamp(0.0, 1.0)
              : 0.0,
          1,
        ],
      ).createShader(bounds),
      child: child,
    );
  }
}

/// The Discover hero: the Playfair question, the resting search entry and
/// its prompts, centred. The crimson bloom behind them is painted once at
/// the surface level, not here.
class _DiscoverHero extends StatelessWidget {
  final Key entryKey;
  final bool showHeading;
  final String hint;

  /// Whether a source answers smart search; controls the search entry icon.
  final bool smartSearch;

  /// Which sources answer smart search; empty hides the note.
  final String smartSources;

  /// Prompts that each run as a search as they stand.
  final List<SearchSuggestion> suggestions;
  final ValueChanged<String> onSuggestion;
  final VoidCallback onOpenSearch;

  const _DiscoverHero({
    required this.entryKey,
    required this.showHeading,
    required this.hint,
    required this.smartSearch,
    required this.smartSources,
    required this.suggestions,
    required this.onSuggestion,
    required this.onOpenSearch,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        children: [
          if (showHeading) ...[
            Text(
              'What shall we play?',
              textAlign: TextAlign.center,
              style: KalinkaFonts.display(
                fontSize: KalinkaTypography.baseSize + 17,
                fontWeight: FontWeight.w600,
                color: KalinkaColors.textPrimary,
              ),
            ),
            const SizedBox(height: 16),
          ],
          // The overlay it lifts into keeps its width.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kHomeSearchMaxWidth),
            child: SizedBox(
              width: double.infinity,
              child: _SearchEntryButton(
                key: entryKey,
                hint: hint,
                smart: smartSearch,
                onTap: onOpenSearch,
              ),
            ),
          ),
          if (smartSources.isNotEmpty) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kHomeSearchMaxWidth),
              child: Text(
                'Smart search · $smartSources',
                textAlign: TextAlign.center,
                style: KalinkaTextStyles.trackRowSubtitle.copyWith(
                  fontSize: KalinkaTypography.baseSize,
                  color: KalinkaColors.textMuted,
                ),
              ),
            ),
          ],
          if (suggestions.isNotEmpty) ...[
            const SizedBox(height: 16),
            // One line across the pane, scrolled and faded at its edges.
            EdgeFadingRail(
              storageId: 'discover-suggestions',
              gutter: kHomeSideInset,
              children: [
                for (final suggestion in suggestions)
                  _SuggestionChip(
                    suggestion: suggestion,
                    onTap: () => onSuggestion(suggestion.query),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Clips above and below only, leaving the sides to what runs past them.
class _VerticalClip extends CustomClipper<Rect> {
  const _VerticalClip();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-size.width, 0, 2 * size.width, size.height);

  @override
  bool shouldReclip(_VerticalClip oldClipper) => false;
}

/// A curated prompt under the search entry, as wide as its words, that runs
/// as a search when tapped. Its mark comes from what it asks for, else the
/// time of day it was offered for.
class _SuggestionChip extends StatelessWidget {
  final SearchSuggestion suggestion;
  final VoidCallback onTap;

  const _SuggestionChip({required this.suggestion, required this.onTap});

  /// First match wins: the activity is the more telling word. Each set of
  /// words is one pattern, compiled once.
  static final _marks = [
    for (final (words, icon) in _markWords)
      (RegExp('\\b(?:${words.join('|')})\\b'), icon),
  ];

  static const _markWords = <(List<String>, IconData)>[
    (['focus', 'study', 'studying', 'work', 'read'], Icons.menu_book_outlined),
    (['drive'], Icons.directions_car_outlined),
    (['dinner'], Icons.restaurant_outlined),
    (['coffee'], Icons.coffee_outlined),
    (['run', 'workout'], Icons.directions_run_rounded),
    (['sleep', 'asleep', 'wind down', 'quiet'], Icons.bedtime_outlined),
    (
      ['party', 'dance', 'celebrate', 'upbeat', 'energetic', 'anthems'],
      Icons.equalizer_rounded,
    ),
    (['christmas', 'winter', 'festive', 'carols'], Icons.ac_unit_rounded),
  ];

  static const _dayparts = <String, IconData>{
    'morning': Icons.wb_sunny_outlined,
    'afternoon': Icons.light_mode_outlined,
    'evening': Icons.bedtime_outlined,
    'night': Icons.nights_stay_outlined,
  };

  IconData get _mark {
    final words = suggestion.query.toLowerCase();
    for (final (pattern, icon) in _marks) {
      if (pattern.hasMatch(words)) return icon;
    }
    if (suggestion.context.startsWith('holiday:')) {
      return Icons.celebration_outlined;
    }
    return _dayparts[suggestion.context] ?? Icons.auto_awesome;
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Search for ${suggestion.query}',
      excludeSemantics: true,
      child: Material(
        color: KalinkaColors.surfaceRaised,
        // A pill on one line; a prompt that wraps keeps the same corners.
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kKalinkaPillRadius),
          side: const BorderSide(color: KalinkaColors.borderDefault),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          onTap: onTap,
          overlayColor: kalinkaOverlay,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kKalinkaPillHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(_mark, size: 18, color: KalinkaColors.accentTint),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      suggestion.query,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KalinkaTextStyles.trackRowSubtitle.copyWith(
                        fontSize: KalinkaTypography.baseSize + 1,
                        color: KalinkaColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The resting search entry in the Discover scroll: looks like the field
/// (sparkle + hint) but is a button — tapping it lifts the animated overlay.
/// Its screen rect is measured on open so the overlay card rises from here.
class _SearchEntryButton extends StatelessWidget {
  final String hint;

  /// Smart search gets the crimson invitation; a name search is a plain field.
  final bool smart;
  final VoidCallback onTap;
  final bool compact;
  final VoidCallback? onClear;

  const _SearchEntryButton({
    super.key,
    required this.hint,
    required this.smart,
    required this.onTap,
    this.compact = false,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final inset = compact ? (kKalinkaPillTarget - kKalinkaPillHeight) / 2 : 0.0;
    final radius = BorderRadius.circular(compact ? kKalinkaPillRadius : 22);
    return Semantics(
      label: 'Search',
      hint: smart
          ? 'Ask for music in plain language'
          : 'Search by artist, album or track',
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: TapHighlight(
          focusable: true,
          borderRadius: radius,
          onTap: onTap,
          child: SizedBox(
            height: compact ? kKalinkaPillTarget : _kSearchEntryHeight,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: inset,
                  bottom: inset,
                  child: Ink(
                    key: const ValueKey('search-entry-surface'),
                    decoration: BoxDecoration(
                      color: smart
                          ? Color.alphaBlend(
                              KalinkaColors.accentSubtle,
                              KalinkaColors.surfaceInput,
                            )
                          : KalinkaColors.surfaceInput,
                      borderRadius: radius,
                      border: Border.all(
                        color: smart
                            ? KalinkaColors.accentBorder
                            : KalinkaColors.borderDefault,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 26,
                        child: smart
                            ? const Icon(
                                Icons.auto_awesome,
                                size: 16,
                                color: KalinkaColors.gold,
                              )
                            : const Icon(
                                Icons.search_rounded,
                                size: 18,
                                color: KalinkaColors.textMuted,
                              ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          hint,
                          style: KalinkaTextStyles.searchPlaceholder,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (onClear != null)
                        IconButton(
                          tooltip: 'Clear search',
                          style: kalinkaIconButtonStyle,
                          onPressed: onClear,
                          icon: const Icon(Icons.close_rounded, size: 18),
                        )
                      else
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 18,
                          color: smart
                              ? KalinkaColors.accentTint
                              : KalinkaColors.textMuted,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Reattaches at the last offset the list was seen at. PageStorage keeps only
/// where a scroll last came to rest, which is stale when the root is left
/// mid-fling: coming back would land further down than it was left.
class _ResumingScrollController extends ScrollController {
  final ValueNotifier<double> resumeAt;

  _ResumingScrollController(this.resumeAt, {super.onAttach})
    : super(keepScrollOffset: false);

  @override
  double get initialScrollOffset => resumeAt.value;
}

/// Opens a page down from the bar into the area under it.
class _OpenDown extends StatelessWidget {
  final Animation<double> reveal;
  final Widget child;

  const _OpenDown({required this.reveal, required this.child});

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: reveal,
    child: ClipRect(
      clipper: _TopPart(reveal),
      // A retained layer: each reveal frame re-clips it, not re-records it.
      child: RepaintBoundary(child: child),
    ),
  );
}

class _TopPart extends CustomClipper<Rect> {
  final Animation<double> reveal;

  _TopPart(this.reveal) : super(reclip: reveal);

  @override
  Rect getClip(Size size) => Rect.fromLTWH(
    0,
    0,
    size.width,
    size.height * Curves.easeOutCubic.transform(reveal.value),
  );

  @override
  bool shouldReclip(_TopPart oldClipper) => oldClipper.reveal != reveal;
}

/// Unrolls its child down from its top edge as it appears.
class _Unroll extends StatefulWidget {
  final Widget child;

  const _Unroll({required this.child});

  @override
  State<_Unroll> createState() => _UnrollState();
}

class _UnrollState extends State<_Unroll> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );
  late final _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller.isDismissed) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = 1;
      } else {
        _controller.forward();
      }
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizeTransition(
    sizeFactor: _curve,
    alignment: Alignment.topCenter,
    child: widget.child,
  );
}
