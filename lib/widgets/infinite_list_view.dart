import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show
        RenderAbstractViewport,
        RenderSliverList,
        SliverMultiBoxAdaptorParentData;
import 'package:flutter/scheduler.dart' show SchedulerBinding;

import 'alphabetical_list.dart';
import 'fast_scroller.dart';
import 'pull_to_refresh.dart';

/// One chunk of a longer list, plus the collection's [total] so the scroller
/// knows when it has reached the end. [total] < 0 means "unknown" — it then
/// keeps loading until a short chunk comes back.
class ItemChunk<T> {
  final List<T> items;
  final int total;

  const ItemChunk({required this.items, this.total = -1});
}

/// Loads the next chunk: up to [limit] items starting at [offset]. This is the
/// only place the backend's chunking shows through — there is no page model
/// above it.
typedef ChunkFetcher<T> = Future<ItemChunk<T>> Function(int offset, int limit);

/// Where a list was left: what it had loaded and how far down it was, to
/// open there again. Items left under another reload key are not the list's.
class ListPlace<T> {
  final List<T> items;
  final int total;
  final bool ended;
  final double offset;
  final Object? reloadKey;
  final Object? refreshKey;

  const ListPlace({
    required this.items,
    required this.total,
    required this.ended,
    required this.offset,
    this.reloadKey,
    this.refreshKey,
  });
}

/// A reusable infinite-scroll list. It loads an initial chunk, then keeps
/// pulling the next one as the viewport nears the end — no page numbers, no
/// "next" control, just one continuous scroll. While a chunk is in flight it
/// trails [loadMorePlaceholder] (typically a shimmer) so the list grows
/// smoothly instead of snapping to a spinner.
///
/// Deliberately data-source agnostic: it knows nothing about the API or item
/// type. Callers supply [fetchChunk] and [itemBuilder], so catalog pages,
/// browse grids, and search sections can all drive it. Give it a distinct
/// [Key] (or change [reloadKey]) to restart from the top for a new source.
class InfiniteListView<T> extends StatefulWidget {
  final ChunkFetcher<T> fetchChunk;

  /// Builds one row. [loaded] is every item scrolled in so far, so builders
  /// that need list context (e.g. "play this whole list from here") can use
  /// it without the list threading state back out.
  final Widget Function(BuildContext context, T item, int index, List<T> loaded)
  itemBuilder;

  /// Divider/gap drawn *before* each item after the first, given the item it
  /// follows — a separator that has to line up with the row above it can only
  /// do that if it knows which row that is. Omit for no gaps.
  final Widget Function(BuildContext context, int index, T above)?
  separatorBuilder;

  /// How many items share a row. Above one, items read left to right and
  /// then down, in equal columns, [rowGap] apart; a row is as tall as its
  /// tallest item and [separatorBuilder] is not used.
  final int columns;

  /// In a grid, break the row before and after each matching item. These
  /// items provide their own insets, like a full-width section header.
  final bool Function(T item)? fullWidth;
  final double columnGap;
  final double rowGap;

  /// Insets the rows of a multi-column listing, which the header does not
  /// share.
  final EdgeInsets rowPadding;

  /// How many items to request per chunk.
  final int chunkSize;

  /// How many to request first, before any row is built to ask for what the
  /// pane shows; [chunkSize] when null. See [firstChunkFor].
  final int? firstChunk;

  /// What to keep of an item once it is scrolled well away from: enough for
  /// builders given the loaded items, and no more. A page or so either side
  /// of what is built stays whole; the rest is fetched again when scrolled
  /// back to, [itemPlaceholder] in its place meanwhile. Null keeps all, as
  /// does an indexed list.
  final T Function(T item)? forget;
  final EdgeInsets padding;

  /// Scrolls above the items (title, attribution, …); beside a [sideHeader],
  /// above the items' own column.
  final Widget? header;

  /// A pinned/collapsible header, preceding [header] in the same viewport.
  /// With this set, [errorBuilder] supplies a non-scrolling body.
  final Widget? sliverHeader;

  /// An alternative header beside the items, sharing their scroll offset.
  /// Supply non-scrolling content here and in [errorBuilder] when used.
  final Widget? sideHeader;
  final double sideHeaderWidth;

  /// Shown while the first chunk loads (typically a shimmer list).
  final Widget? initialPlaceholder;

  /// Appended while the next chunk loads.
  final Widget? loadMorePlaceholder;

  /// Stands in for each item not loaded yet. Given, and the total known, the
  /// list is as long as it will be from its first chunk on, and loads up to
  /// wherever it is scrolled. Best still and as tall as what it stands in
  /// for. A list with [fullWidth] rows goes without.
  final WidgetBuilder? itemPlaceholder;

  final WidgetBuilder? emptyBuilder;
  final Widget Function(BuildContext context, VoidCallback retry)? errorBuilder;

  /// Distance from the bottom (px) at which the next chunk is prefetched, so
  /// it lands before the user hits the end.
  final double prefetchExtent;

  /// Changing this restarts from the top (alternative to re-keying).
  final Object? reloadKey;

  /// Changing this refetches what is loaded and swaps it in place, the rows
  /// staying up, where a restart would drop them to the placeholder.
  final Object? refreshKey;

  /// The rows just accepted by the list, after stale fetches are discarded.
  /// On append only the new rows are supplied. Otherwise these replace the
  /// entire listing. Never called during a build.
  final void Function(List<T> rows, bool appended)? onLoaded;

  /// What, of the loaded items, a row depends on beyond its own. Given, rows
  /// already built are kept while more items only arrive — a chunk landing
  /// rebuilds none of them — until this changes or the list is rebuilt from
  /// outside. Null rebuilds every row whenever the list does.
  final Object? Function(List<T> loaded)? rowsDependOn;

  /// Where this list was left before, to open there at once with what it had
  /// loaded rather than at the top. Read only when the list is first built.
  final ListPlace<T>? place;

  /// Told where the list was left, when it goes out of sight or away.
  final ValueChanged<ListPlace<T>>? onLeave;

  /// Gives a long list a thumb to drag through all of it, where lists have
  /// no scrollbar of their own ([FastScroller.wanted]).
  final bool fastScroll;

  /// Section initial for a listing whose source guarantees alphabetical
  /// order. A null initial keeps a pinned entry above the alphabet, and
  /// [AlphabetSection.tracks] a run after it.
  final String? Function(T)? alphabetLabel;

  /// Heads each letter of an indexed list; false for rows that carry
  /// headings of their own.
  final bool alphabetHeadings;

  /// How many items an index needs, counting only those its letters name.
  final int alphabetMinimum;

  /// What the held thumb says about the item it is at.
  final String? Function(T item)? fastScrollLabel;

  /// Keeps the thumb clear of what [sliverHeader] pins over the list.
  final EdgeInsets fastScrollPadding;

  /// Lets the list be pulled down at its top to load again from there, its
  /// rows staying up meanwhile. An [errorBuilder] body must then scroll even
  /// when short ([AlwaysScrollableScrollPhysics]) to be pulled.
  final bool pullToRefresh;

  /// Keeps the refresh indicator below an overlaid toolbar.
  final double refreshEdgeOffset;

  /// Anything else a pull reloads, alongside the list.
  final Future<void> Function()? onPullToRefresh;

  /// Sizes the list to its rows, for one in a sheet that grows with what it
  /// holds. A list with a [sideHeader] or [sliverHeader] ignores it.
  final bool shrinkWrap;

  const InfiniteListView({
    super.key,
    required this.fetchChunk,
    required this.itemBuilder,
    this.separatorBuilder,
    this.columns = 1,
    this.fullWidth,
    this.columnGap = 16,
    this.rowGap = 16,
    this.rowPadding = EdgeInsets.zero,
    this.chunkSize = 30,
    this.firstChunk,
    this.forget,
    this.padding = EdgeInsets.zero,
    this.header,
    this.sliverHeader,
    this.sideHeader,
    this.sideHeaderWidth = 0,
    this.initialPlaceholder,
    this.loadMorePlaceholder,
    this.itemPlaceholder,
    this.emptyBuilder,
    this.errorBuilder,
    this.prefetchExtent = 600,
    this.reloadKey,
    this.refreshKey,
    this.onLoaded,
    this.rowsDependOn,
    this.place,
    this.onLeave,
    this.fastScroll = false,
    this.fastScrollLabel,
    this.alphabetLabel,
    this.alphabetHeadings = true,
    this.alphabetMinimum = AlphabeticalList.minimumItems,
    this.fastScrollPadding = EdgeInsets.zero,
    this.pullToRefresh = false,
    this.refreshEdgeOffset = 0,
    this.onPullToRefresh,
    this.shrinkWrap = false,
  }) : assert(sideHeader == null || sideHeaderWidth > 0),
       assert(sideHeader == null || sliverHeader == null),
       assert(fullWidth == null || alphabetLabel == null),
       assert(
         forget == null ||
             itemPlaceholder != null && fullWidth == null && onLeave == null,
       );

  /// A [firstChunk] that fills a pane [height] tall with rows of about
  /// [rowExtent], and what is built and asked for past its end, so that the
  /// rows in sight land together. Never less than suits a pane whose rows
  /// are not known yet.
  static int firstChunkFor({
    required double height,
    required double rowExtent,
    required int columns,
  }) {
    const least = 50, most = 200;
    if (!height.isFinite || rowExtent <= 0) return least;
    const cached = RenderAbstractViewport.defaultCacheExtent;
    final rows = ((height + cached) / rowExtent).ceil();
    return (rows * columns + 15).clamp(least, most);
  }

  @override
  State<InfiniteListView<T>> createState() => _InfiniteListViewState<T>();
}

class _InfiniteListViewState<T> extends State<InfiniteListView<T>> {
  /// The most a jump far into the list loads at once.
  static const _largestChunk = 500;

  late final DeferringScrollController _controller;
  final List<T> _items = [];

  final _sections = <AlphabetSection>[];
  final _seenInitials = <String?>{};
  bool _ordered = true;
  static final _latinInitial = RegExp(r'^[A-Z]$');

  void _indexFrom(int start, {List<AlphabetSection>? previousRuns}) {
    if (start == 0) {
      _sections.clear();
      _seenInitials.clear();
      _ordered = true;
    }
    final label = widget.alphabetLabel;
    if (label == null || !_ordered) return;
    for (var i = start; i < _items.length; i++) {
      final initial = label(_items[i]);
      if (_sections.isEmpty || _sections.last.label != initial) {
        // Preserve the delivered order if a server puts these initials in a
        // different sequence. Splitting that listing would give false targets.
        final previous = _sections.lastOrNull?.label;
        if (!_seenInitials.add(initial) ||
            previous == AlphabetSection.tracks ||
            (previous != null &&
                initial != null &&
                _latinInitial.hasMatch(previous) &&
                _latinInitial.hasMatch(initial) &&
                previous.compareTo(initial) > 0)) {
          _ordered = false;
          _sections.clear();
          _indexRequested = false;
          return;
        }
        final run = previousRuns?.elementAtOrNull(_sections.length);
        _sections.add(
          run != null && run.start == i && run.label == initial
              ? run
              : AlphabetSection(i, initial),
        );
      }
    }
  }

  /// The run after the letters has begun, so later pages add none.
  bool get _alphabetEnded =>
      _sections.lastOrNull?.label == AlphabetSection.tracks;

  bool get _indexed {
    final letters = _alphabetEnded ? _sections.length - 1 : _sections.length;
    // Only what the letters name counts, not the run after them.
    final named = _alphabetEnded
        ? _sections.last.start
        : math.max(_total, _items.length);
    return letters > 0 &&
        _sections[letters - 1].label != null &&
        named >= widget.alphabetMinimum;
  }

  /// A boundary request waits behind a refresh and loads one chunk.
  bool get _indexLoading => _indexRequested && !_alphabetEnded;

  /// How far down the list is, kept as it scrolls: by the time the list
  /// goes, its scrollable has let go of the controller.
  double _offset = 0;

  /// How many items the fast scroller has asked for.
  int _wanted = 0;
  bool _indexRequested = false;

  /// Whether the list is in sight: one hidden under a newer page was left
  /// then, and is not left again when it goes for good.
  bool _shown = true;

  /// Heard rather than depended on: a dependency would build the whole list
  /// again each time a page over it opens or closes.
  ValueListenable<TickerModeData>? _tickerMode;

  int _total = -1;
  bool _initialLoading = true;
  bool _loadingMore = false;
  bool _refreshing = false;
  bool _loadMoreFailed = false;
  Object? _initialError;
  int _generation = 0;
  bool _reachedShortChunk = false;

  /// How many items were loaded when the last row among them was last built.
  int _builtTo = -1;

  /// How many items were loaded when a chunk came back empty, whatever the
  /// total says: only scrolling asks again from there.
  int _dryAt = -1;

  /// Whether a chunk has landed since the list was last built.
  bool _landed = false;

  /// How many items the rows built this frame want loaded.
  int _needed = 0;

  /// The items kept only as [InfiniteListView.forget] leaves them.
  final _forgotten = <int>{};

  /// What the last pass kept whole, and of how many items: it goes over
  /// every one, too many to do again each frame of a scroll.
  ({int from, int to, int count})? _keptWhole;

  /// The rows now built.
  final _built = <_BuiltRowState>{};
  bool _tending = false;

  /// The [_generation] some forgotten items are being fetched again for.
  int? _recalling;

  /// When a fetch that brought none back was made. A scroll asks again, but
  /// not every frame of it.
  Duration? _recallFailed;
  static const _recallPause = Duration(seconds: 1);

  /// Forgets the items well away from the rows built, and fetches again
  /// those forgotten that are near them, once this frame has laid out.
  void _tend() {
    if (_tending || widget.forget == null) return;
    _tending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tending = false;
      if (!mounted || _refreshing || _initialLoading) return;
      var first = _items.length, end = 0;
      // Rows off the list but held for their state, as one with the focus.
      final held = <int>{};
      for (final row in _built) {
        final _BuiltRow(first: from, end: to) = row.widget;
        if (row.keptAlive) {
          held.addAll([for (var i = from; i < to; i++) i]);
        } else {
          first = math.min(first, from);
          end = math.max(end, to);
        }
      }
      if (end == 0) return;
      final page = math.max(_firstChunk, end - first);
      final from = first - page, to = end + page;
      final last = _keptWhole;
      if (!_indexed &&
          (last == null ||
              last.count != _items.length ||
              (last.from - from).abs() > page ~/ 4 ||
              (last.to - to).abs() > page ~/ 4)) {
        _keptWhole = (from: from, to: to, count: _items.length);
        _forgetOutside(from, to, held);
      }
      _recall(first, end, page);
    });
  }

  void _forgetOutside(int from, int to, Set<int> held) {
    for (var i = 0; i < _items.length; i++) {
      if (i >= from && i < to) {
        // On past those staying.
        i = to - 1;
      } else if (!held.contains(i) && _forgotten.add(i)) {
        _items[i] = widget.forget!(_items[i]);
      }
    }
    _kept.removeWhere(
      (row, _) => (row < from || row >= to) && !held.contains(row),
    );
  }

  Future<void> _recall(int first, int end, int page) async {
    if (_recalling == _generation || _forgotten.isEmpty) return;
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    final failed = _recallFailed;
    if (failed != null && now - failed < _recallPause) return;
    // Asked for before they are in sight, and then most of a page at once.
    bool missing(int margin) {
      for (
        var i = math.max(0, first - margin);
        i < math.min(_items.length, end + margin);
        i++
      ) {
        if (_forgotten.contains(i)) return true;
      }
      return false;
    }

    if (!missing(page ~/ 4)) return;
    var from = math.max(0, first - page * 3 ~/ 4);
    var to = math.min(_items.length, end + page * 3 ~/ 4);
    while (!_forgotten.contains(from)) {
      from++;
    }
    while (!_forgotten.contains(to - 1)) {
      to--;
    }
    final gen = _recalling = _generation;
    try {
      final chunk = await widget.fetchChunk(
        from,
        math.max(to - from, widget.chunkSize),
      );
      if (!mounted || gen != _generation) return;
      _recalling = null;
      // Nothing there any more, or a failure: a later scroll asks again.
      _recallFailed = chunk.items.isEmpty ? now : null;
      if (chunk.items.isEmpty) return;
      setState(() {
        for (final (k, item) in chunk.items.indexed) {
          if (_forgotten.remove(from + k)) _items[from + k] = item;
        }
      });
      // It may have scrolled on meanwhile.
      _tend();
    } catch (_) {
      if (gen != _generation) return;
      _recalling = null;
      _recallFailed = now;
    }
  }

  void _forgetNothing() {
    _forgotten.clear();
    _keptWhole = null;
    _recallFailed = null;
  }

  /// Whether the items still to load have placeholders. After a failure the
  /// list ends at what has loaded, where its retry is.
  bool get _holdsPlaces =>
      widget.itemPlaceholder != null &&
      widget.fullWidth == null &&
      !_loadMoreFailed &&
      _dryAt != _items.length &&
      _total > _items.length;

  /// Rows kept for [InfiniteListView.rowsDependOn], by row, with the items
  /// they were built from.
  final _kept = <int, ({List<T> items, Widget row})>{};
  Object? _keptFor;

  int get _firstChunk => widget.firstChunk ?? widget.chunkSize;

  bool get _hasMore =>
      _total < 0 ? !_reachedShortChunk : _items.length < _total;

  @override
  void initState() {
    super.initState();
    final place = widget.place;
    final restored =
        place != null &&
        place.items.isNotEmpty &&
        place.reloadKey == widget.reloadKey;
    _controller = DeferringScrollController(
      initialScrollOffset: restored ? place.offset : 0,
    )..addListener(_onScroll);
    if (!restored) {
      _loadInitial();
      return;
    }
    _items.addAll(place.items);
    _indexFrom(0);
    _total = place.total;
    _reachedShortChunk = place.ended;
    _initialLoading = false;
    _offset = place.offset;
    // Opening far down lays out every row above it on the way, only to drop
    // them: none should ask for its image.
    _controller.deferLoading = place.offset > 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _controller.deferLoading = false;
      if (mounted) widget.onLoaded?.call(_items, false);
    });
    if (place.refreshKey != widget.refreshKey) _refresh();
    _maybeFillViewport();
  }

  @override
  void didUpdateWidget(covariant InfiniteListView<T> old) {
    super.didUpdateWidget(old);
    // Its builders may read anything that changed.
    _kept.clear();
    if (old.alphabetLabel != widget.alphabetLabel) {
      // An inline callback may have been rebuilt with identical labels.
      _indexFrom(0, previousRuns: List.of(_sections));
      if (!_indexed) _indexRequested = false;
    }
    if (old.reloadKey != widget.reloadKey) {
      _restart();
    } else if (old.refreshKey != widget.refreshKey ||
        // Laid out now in a way that needs every item whole.
        widget.forget == null && _forgotten.isNotEmpty && !_refreshing) {
      _refresh();
    } else {
      // A larger window or more columns may have uncovered the end.
      _maybeFillViewport();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hearTickerMode();
  }

  @override
  void activate() {
    super.activate();
    // It may have a new TickerMode ancestor.
    _hearTickerMode();
  }

  void _hearTickerMode() {
    final notifier = TickerMode.getValuesNotifier(context);
    if (identical(notifier, _tickerMode)) return;
    _tickerMode?.removeListener(_onTickerMode);
    _tickerMode = notifier..addListener(_onTickerMode);
    _onTickerMode();
  }

  void _onTickerMode() {
    final shown = _tickerMode!.value.enabled;
    if (_shown && !shown) _leave();
    _shown = shown;
    if (!shown) _indexRequested = false;
  }

  void _leave() {
    if (_initialLoading || _items.isEmpty) return;
    widget.onLeave?.call(
      ListPlace(
        items: List.of(_items),
        total: _total,
        ended: _reachedShortChunk,
        offset: _offset,
        reloadKey: widget.reloadKey,
        refreshKey: widget.refreshKey,
      ),
    );
  }

  @override
  void dispose() {
    _tickerMode?.removeListener(_onTickerMode);
    if (_shown) _leave();
    _controller.removeListener(_onScroll);
    _controller.dispose();
    super.dispose();
  }

  /// Takes the list to its top, for another to start there.
  void _toTop() {
    _offset = 0;
    if (!_controller.hasClients) return;
    // Told to nobody, as this may be during a build.
    _controller.position.correctPixels(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      final position = _controller.position;
      // A fling would carry on into the new list.
      if (position.pixels != 0 || position.isScrollingNotifier.value) {
        position.jumpTo(0);
      }
    });
  }

  void _restart() {
    _toTop();
    setState(() {
      _items.clear();
      _forgetNothing();
      _sections.clear();
      _kept.clear();
      _total = -1;
      _wanted = 0;
      _indexRequested = false;
      _reachedShortChunk = false;
      _builtTo = _dryAt = -1;
      _initialLoading = true;
      _refreshing = false;
      _loadingMore = false;
      _loadMoreFailed = false;
      _initialError = null;
    });
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    final gen = ++_generation;
    try {
      final chunk = await widget.fetchChunk(0, _firstChunk);
      if (!mounted || gen != _generation) return;
      _takeFirst(chunk);
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _initialError = e;
        _initialLoading = false;
      });
      // A listing that failed holds nothing, whatever it held before.
      widget.onLoaded?.call(_items, false);
    }
  }

  /// Refetches the loaded range and swaps it in whole. A failed chunk leaves
  /// what was there: a refresh has no error state of its own.
  Future<void> _refresh() async {
    if (_initialLoading || _initialError != null) {
      _restart();
      return;
    }
    final gen = ++_generation;
    _refreshing = true;
    final loaded = _items.isEmpty ? 1 : _items.length;
    final fresh = <T>[];
    var total = _total;
    var short = false;
    try {
      while (fresh.length < loaded && !short) {
        // A list taken far down by the fast scroller refetches in big steps.
        final limit = math.max(
          widget.chunkSize,
          math.min(loaded - fresh.length, _largestChunk),
        );
        final chunk = await widget.fetchChunk(fresh.length, limit);
        if (!mounted || gen != _generation) return;
        fresh.addAll(chunk.items);
        total = chunk.total;
        // Some sources cap a request below [limit]: only a chunk short of
        // the usual size ends the list.
        short = chunk.items.length < widget.chunkSize;
      }
    } catch (_) {
      // This refresh invalidated any in-flight page. Release its loading
      // state so a subsequent index request or scroll can fetch it again.
      if (mounted && gen == _generation) {
        setState(() {
          _refreshing = false;
          _loadingMore = false;
        });
        if (_indexLoading || _items.length < _wanted) _loadMore();
        // Items on their way back were dropped with the rest.
        _tend();
      }
      return;
    }
    setState(() {
      _kept.clear();
      _items
        ..clear()
        ..addAll(fresh);
      _forgetNothing();
      _indexFrom(0);
      _total = total;
      if (!_indexed) _indexRequested = false;
      _refreshing = false;
      _reachedShortChunk = short;
      _builtTo = _dryAt = -1;
      _loadingMore = false;
      _loadMoreFailed = false;
    });
    widget.onLoaded?.call(_items, false);
    if (_indexLoading || _items.length < _wanted) _loadMore();
    _maybeFillViewport();
    _tend();
  }

  /// Loads the list again from its top, where it was pulled, keeping what
  /// it shows until the first chunk lands; the rest follows as it scrolls.
  /// A failure leaves it as it was, and throws.
  Future<void> _reload() async {
    final gen = _generation;
    final chunk = await widget.fetchChunk(0, _firstChunk);
    if (!mounted || gen != _generation) return;
    // A chunk still on its way would land past rows that are gone.
    _generation++;
    _takeFirst(chunk);
  }

  /// Shows [chunk] as the whole list, from its top.
  void _takeFirst(ItemChunk<T> chunk) {
    setState(() {
      _kept.clear();
      _items
        ..clear()
        ..addAll(chunk.items);
      _forgetNothing();
      _indexFrom(0);
      _refreshing = false;
      _total = chunk.total;
      _wanted = 0;
      if (!_indexed) _indexRequested = false;
      _reachedShortChunk = chunk.items.length < widget.chunkSize;
      _builtTo = _dryAt = -1;
      _initialLoading = false;
      _initialError = null;
      _loadingMore = false;
      _loadMoreFailed = false;
    });
    widget.onLoaded?.call(_items, false);
    if (_indexLoading) _loadMore();
    _maybeFillViewport();
  }

  Future<void> _pulled() async {
    await Future.wait([_reload(), ?widget.onPullToRefresh?.call()]);
  }

  /// Loads the next chunk, and on to [reach] items where that is further.
  Future<void> _loadMore([int reach = 0]) async {
    if (_refreshing || _loadingMore || _loadMoreFailed || !_hasMore) return;
    _indexRequested = false;
    setState(() => _loadingMore = true);
    final gen = _generation;
    final limit = math.max(
      widget.chunkSize,
      math.min(math.max(_wanted, reach) - _items.length, _largestChunk),
    );
    try {
      final chunk = await widget.fetchChunk(_items.length, limit);
      if (!mounted || gen != _generation) return;
      setState(() {
        final start = _items.length;
        _items.addAll(chunk.items);
        _indexFrom(start);
        _landed = true;
        if (chunk.total >= 0) _total = chunk.total;
        if (chunk.items.isEmpty) _dryAt = _items.length;
        if (chunk.items.isEmpty && _indexed) _total = _items.length;
        if (chunk.items.length < widget.chunkSize) _reachedShortChunk = true;
        _loadingMore = false;
      });
      widget.onLoaded?.call(chunk.items, true);
      _tend();
      // An empty chunk ends the chase, even where the total says otherwise.
      if (chunk.items.isNotEmpty && _items.length < _wanted) {
        _loadMore();
      } else {
        _maybeFillViewport();
      }
    } catch (_) {
      if (!mounted || gen != _generation) return;
      // Stop auto-retrying on error; a tap on the retry footer resumes.
      setState(() {
        _loadingMore = false;
        _loadMoreFailed = true;
      });
    }
  }

  /// A row up to item [end] was built: has it loaded, and some way past it.
  /// Rows still in sight ask again as each chunk lands, those scrolled away
  /// do not.
  void _need(int end) {
    final count = math.min(end + widget.chunkSize ~/ 2, _total);
    if (count <= _items.length) return;
    if (_needed == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final needed = _needed;
        _needed = 0;
        if (mounted && needed > _items.length) _loadMore(needed);
      });
    }
    _needed = math.max(_needed, count);
  }

  /// An indexed list lays out all of a chunk to place what follows it, only
  /// to drop the rows out of sight: none should ask for its image.
  void _deferImagesThisFrame() {
    if (_controller.deferLoading) return;
    _controller.deferLoading = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _controller.deferLoading = false;
    });
  }

  void _retryLoadMore() {
    setState(() => _loadMoreFailed = false);
    _loadMore();
  }

  /// Loads the first [count] items, the fast scroller having been taken
  /// past those loaded.
  void _reach(int count) {
    // Where the thumb is now: taken back up, it no longer wants the rest.
    _wanted = count;
    if (count > _items.length) _loadMore();
  }

  void _onScroll() {
    if (_forgotten.isNotEmpty) _tend();
    if (_controller.hasClients) _offset = math.max(0.0, _controller.offset);
    _loadMoreIfNearEnd();
  }

  void _loadMoreIfNearEnd() {
    // The places themselves ask, as they are built.
    if (_holdsPlaces) return;
    if (_initialLoading || _initialError != null || !_controller.hasClients) {
      return;
    }
    final pos = _controller.position;
    if (pos.pixels >= pos.maxScrollExtent - widget.prefetchExtent) {
      _loadMore();
    }
  }

  /// Loads on until the last loaded row lies past what the viewport builds,
  /// its cache extent included: no scroll says so for a list not yet moved,
  /// and a last row in sight, often part-filled, looks like the listing's end.
  ///
  /// Neither sign is enough alone. The scroll metrics stay as they were when
  /// a chunk lands wholly beyond the built rows, and an indexed list builds a
  /// row of every letter however far down.
  void _maybeFillViewport() {
    if (!_hasMore) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _builtTo != _items.length || _dryAt == _items.length) {
        return;
      }
      _loadMoreIfNearEnd();
    });
  }

  /// Both columns are slivers in one viewport, so the track list remains
  /// lazy and pagination follows scrolling over either column.
  bool get _customLayout =>
      widget.sideHeader != null || widget.sliverHeader != null;

  /// A list that can be pulled can be when it is short.
  ScrollPhysics? get _physics =>
      widget.pullToRefresh ? const AlwaysScrollableScrollPhysics() : null;

  Widget _customScroll(Widget items) => CustomScrollView(
    controller: _controller,
    physics: _physics,
    slivers: [
      ?widget.sliverHeader,
      SliverPadding(
        padding: widget.padding,
        sliver: widget.sideHeader == null
            ? items
            : SliverCrossAxisGroup(
                slivers: [
                  SliverConstrainedCrossAxis(
                    maxExtent: widget.sideHeaderWidth,
                    sliver: SliverToBoxAdapter(child: widget.sideHeader!),
                  ),
                  items,
                ],
              ),
      ),
    ],
  );

  Widget _stateSliver(Widget body) =>
      SliverList.list(children: [?widget.header, body]);

  /// An indexed list keeps these beneath its index.
  Widget _withScrollbar(Widget list) {
    if (widget.fastScroll && FastScroller.wanted(context)) {
      final label = widget.fastScrollLabel;
      return FastScroller(
        controller: _controller,
        // Places held are laid out as the items will be.
        loaded: _holdsPlaces ? _total : _items.length,
        total: _total,
        onReach: _reach,
        labelAt: label == null
            ? null
            : (index) => index < _items.length ? label(_items[index]) : null,
        padding: widget.fastScrollPadding,
        child: list,
      );
    }
    return list;
  }

  /// The run after the letters is long enough to want a thumb of its own.
  bool get _longTail =>
      _alphabetEnded &&
      (_total >= 0 ? _total : _items.length) - _sections.last.start >=
          AlphabeticalList.minimumItems;

  /// Desktop lists have the platform's own scrollbar; Android's the thumb.
  bool get _hasScrollbar =>
      (widget.fastScroll && FastScroller.wanted(context)) ||
      switch (Theme.of(context).platform) {
        TargetPlatform.linux ||
        TargetPlatform.macOS ||
        TargetPlatform.windows => true,
        _ => false,
      };

  @override
  Widget build(BuildContext context) {
    var list = _buildList(context);
    if (!_indexed) list = _withScrollbar(list);
    if (!widget.pullToRefresh) return list;
    return PullToRefresh(
      onRefresh: _pulled,
      edgeOffset: widget.refreshEdgeOffset,
      child: list,
    );
  }

  Widget _buildList(BuildContext context) {
    if (_initialLoading) {
      if (_customLayout) {
        return _customScroll(
          _stateSliver(widget.initialPlaceholder ?? const SizedBox.shrink()),
        );
      }
      final waiting = [?widget.header, ?widget.initialPlaceholder];
      return _RowsView(
        leaps: false,
        // Restarted, it stays on the position [_toTop] put at the top, rather
        // than have the list open again where the last one was.
        controller: _controller.hasClients ? _controller : null,
        physics: _physics,
        shrinkWrap: widget.shrinkWrap,
        padding: widget.padding,
        itemCount: waiting.length,
        itemBuilder: (_, index) => waiting[index],
      );
    }

    if (_initialError != null && _items.isEmpty) {
      final err = widget.errorBuilder;
      final body = err != null
          ? err(context, _restart)
          : const SizedBox.shrink();
      return _customLayout ? _customScroll(_stateSliver(body)) : body;
    }

    if (_items.isEmpty) {
      final empty =
          widget.emptyBuilder?.call(context) ?? const SizedBox.shrink();
      if (_customLayout) {
        return _customScroll(_stateSliver(empty));
      }
      // Keep a short empty state centred in the remaining viewport, but let
      // a tall header scroll on small screens and with enlarged system text.
      if (widget.header == null && !widget.pullToRefresh) return empty;
      return CustomScrollView(
        physics: _physics,
        slivers: [
          if (widget.header != null) SliverToBoxAdapter(child: widget.header!),
          // Avoid intrinsic sizing: some empty states use LayoutBuilder to
          // adapt their card, which cannot answer intrinsic-height queries.
          SliverLayoutBuilder(
            builder: (context, constraints) => SliverToBoxAdapter(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight:
                      (constraints.viewportMainAxisExtent -
                              constraints.precedingScrollExtent)
                          .clamp(0.0, double.infinity),
                ),
                child: empty,
              ),
            ),
          ),
        ],
      );
    }

    final hasHeader = widget.header != null;
    final headerCount = hasHeader ? 1 : 0;
    final holdsPlaces = _holdsPlaces;
    final footerCount =
        (_loadingMore && !holdsPlaces && widget.loadMorePlaceholder != null) ||
            _loadMoreFailed
        ? 1
        : 0;
    final columns = widget.columns.clamp(1, 12);
    final dependsOn = widget.rowsDependOn;
    // A row built for the index carries its hooks, a plain row doesn't.
    final depends = (dependsOn?.call(_items), _indexed);
    if (dependsOn == null || depends != _keptFor) {
      _kept.clear();
      _keptFor = depends;
    }

    /// Row [key] as built before from the items [from] to [to], while they
    /// are the same items; otherwise [build]'s, kept for next time.
    Widget kept(int key, int from, int to, Widget Function() build) {
      if (dependsOn == null) return build();
      final entry = _kept[key];
      if (entry != null && entry.items.length == to - from) {
        var same = true;
        for (var k = from; k < to && same; k++) {
          same = identical(entry.items[k - from], _items[k]);
        }
        if (same) return entry.row;
      }
      final row = build();
      _kept[key] = (items: _items.sublist(from, to), row: row);
      return row;
    }

    /// The row of places from item [first] on, not loaded or forgotten.
    Widget placeRow(BuildContext context, int first, {bool leading = false}) =>
        columns == 1
        ? widget.itemPlaceholder!(context)
        : Padding(
            padding: widget.rowPadding.copyWith(
              top: widget.rowPadding.top + (leading ? 0 : widget.rowGap),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < columns; c++) ...[
                  if (c > 0) SizedBox(width: widget.columnGap),
                  Expanded(
                    child: first + c < _total
                        ? widget.itemPlaceholder!(context)
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          );

    Widget buildRow(
      BuildContext context,
      int first,
      int end,
      bool leading,
      Widget Function(int index, Widget child) item,
    ) {
      if (end == _items.length) _builtTo = end;
      if (_forgotten.isNotEmpty && widget.itemPlaceholder != null) {
        for (var i = first; i < end; i++) {
          if (_forgotten.contains(i)) {
            return placeRow(context, first, leading: leading);
          }
        }
      }
      if (columns > 1 && widget.fullWidth?.call(_items[first]) != true) {
        Widget line() => Padding(
          padding: widget.rowPadding.copyWith(
            top: widget.rowPadding.top + (leading ? 0 : widget.rowGap),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < columns; c++) ...[
                if (c > 0) SizedBox(width: widget.columnGap),
                Expanded(
                  child: first + c < end
                      ? item(
                          first + c,
                          widget.itemBuilder(
                            context,
                            _items[first + c],
                            first + c,
                            _items,
                          ),
                        )
                      : holdsPlaces && first + c < _total
                      ? widget.itemPlaceholder!(context)
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        );
        return end - first == columns ? kept(first, first, end, line) : line();
      }

      Widget row() {
        final built = item(
          first,
          widget.itemBuilder(context, _items[first], first, _items),
        );
        if (columns == 1 && !leading && widget.separatorBuilder != null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              widget.separatorBuilder!(context, first - 1, _items[first - 1]),
              built,
            ],
          );
        }
        return built;
      }

      return kept(first, leading ? first : first - 1, end, row);
    }

    Widget footer() {
      // Footer: retry link on failure, otherwise the load-more placeholder.
      if (_loadMoreFailed) {
        return _RetryFooter(onRetry: _retryLoadMore);
      }
      return widget.loadMorePlaceholder!;
    }

    final landed = _landed;
    _landed = false;
    if (_indexed) {
      if (landed) _deferImagesThisFrame();
      final loadedRows = (_items.length / columns).ceil();
      return AlphabeticalList(
        sections: List.of(_sections),
        count: _items.length,
        columns: columns,
        buildRow: buildRow,
        buildScroll: _customScroll,
        controller: _controller,
        header: widget.header,
        footer: footerCount == 0 ? null : footer(),
        railPadding: widget.fastScrollPadding,
        loadIndex: (request) {
          _indexRequested = request && _shown && (!_loadingMore || _refreshing);
          if (!_indexLoading) return;
          if (_loadMoreFailed) {
            _retryLoadMore();
          } else {
            _loadMore();
          }
        },
        hasMore: _hasMore && !_alphabetEnded,
        loading: _loadingMore || _refreshing,
        loadFailed: _loadMoreFailed,
        headings: widget.alphabetHeadings,
        scrollbar: _hasScrollbar ? _withScrollbar : null,
        longTail: _longTail,
        places: holdsPlaces ? (_total / columns).ceil() - loadedRows : 0,
        buildPlace: (context, row) {
          final first = (loadedRows + row) * columns;
          // The first is built wherever it is, and says nothing.
          if (row > 0) _need(first + columns);
          return placeRow(context, first);
        },
        placesNear: widget.prefetchExtent,
        onPlacesNear: () => _loadMore(math.max(_needed, _items.length + 1)),
      );
    }

    // Only mixed grids need a map from visual rows to source indices.
    // A partial row can fill out when the next chunk arrives.
    final fullWidth = widget.fullWidth;
    final starts = <int>[];
    if (columns > 1 && fullWidth != null) {
      var column = 0;
      for (var i = 0; i < _items.length; i++) {
        final spansRow = fullWidth(_items[i]);
        if (column == 0 || spansRow) starts.add(i);
        column = spansRow ? 0 : (column + 1) % columns;
      }
      starts.add(_items.length);
    }
    final rows = starts.isEmpty
        ? ((holdsPlaces ? _total : _items.length) / columns).ceil()
        : starts.length - 1;

    Widget buildItem(BuildContext context, int index) {
      if (hasHeader && index == 0) return widget.header!;
      final row = index - headerCount;
      if (row >= rows) return footer();
      final first = starts.isEmpty ? row * columns : starts[row];
      if (holdsPlaces) {
        _need(first + columns);
        if (first >= _items.length) return placeRow(context, first);
      }
      final end = starts.isEmpty
          ? math.min(first + columns, _items.length)
          : starts[row + 1];
      final built = buildRow(
        context,
        first,
        end,
        first == 0,
        (_, child) => child,
      );
      return widget.forget == null
          ? built
          : _BuiltRow(list: this, first: first, end: end, child: built);
    }

    final itemCount = headerCount + rows + footerCount;
    final leaps = widget.itemPlaceholder != null && widget.fullWidth == null;
    if (_customLayout) {
      return _customScroll(
        _RowsSliver(
          delegate: SliverChildBuilderDelegate(
            buildItem,
            childCount: itemCount,
          ),
          leaps: leaps,
        ),
      );
    }
    return _RowsView(
      leaps: leaps,
      controller: _controller,
      physics: _physics,
      shrinkWrap: widget.shrinkWrap,
      padding: widget.padding,
      itemCount: itemCount,
      itemBuilder: buildItem,
    );
  }
}

/// A [ListView] of a [_RowsSliver].
class _RowsView extends ListView {
  final bool leaps;

  _RowsView({
    required this.leaps,
    super.controller,
    super.physics,
    super.shrinkWrap,
    super.padding,
    required int super.itemCount,
    required super.itemBuilder,
  }) : super.builder();

  @override
  Widget buildChildLayout(BuildContext context) =>
      _RowsSliver(delegate: childrenDelegate, leaps: leaps);
}

/// A [SliverList] that, where it [leaps], goes straight to somewhere far off.
/// The plain one builds and lays out every row on the way, which over places
/// for thousands of items takes seconds.
class _RowsSliver extends SliverList {
  final bool leaps;

  const _RowsSliver({required super.delegate, required this.leaps});

  @override
  RenderSliverList createRenderObject(BuildContext context) =>
      _RenderRows(childManager: context as SliverMultiBoxAdaptorElement)
        ..leaps = leaps;

  @override
  void updateRenderObject(BuildContext context, _RenderRows renderObject) {
    super.updateRenderObject(context, renderObject);
    renderObject.leaps = leaps;
  }
}

class _RenderRows extends RenderSliverList {
  _RenderRows({required super.childManager});

  /// Read only as it is laid out, and what is laid out does not depend on it.
  bool leaps = false;

  @override
  void performLayout() {
    if (leaps) _leap();
    super.performLayout();
  }

  /// Starts again from about the row the list was taken to, when that is
  /// screens away from those built. Where rows are is an estimate from then
  /// on, as how long the list is always was; [RenderSliverList] puts it right
  /// if it finds it wrong at the list's top.
  void _leap() {
    final first = firstChild, last = lastChild;
    if (first == null || last == null || !last.hasSize) return;
    final start = childScrollOffset(first), lastStart = childScrollOffset(last);
    if (start == null || lastStart == null) return;
    final end = lastStart + paintExtentOf(last);
    final firstIndex = indexOf(first), lastIndex = indexOf(last);
    final target = constraints.scrollOffset + constraints.cacheOrigin;
    final far = 2 * constraints.viewportMainAxisExtent;

    final int index;
    final double offset;
    if (target > end + far) {
      // The header, at the top, is no measure of a row.
      final row = firstIndex == 0 ? childAfter(first) : first;
      final rowStart = row == null ? null : childScrollOffset(row);
      if (rowStart == null || end <= rowStart) return;
      final extent = (end - rowStart) / (lastIndex - indexOf(row!) + 1);
      index = math.min(
        lastIndex + 1 + ((target - end) / extent).floor(),
        childManager.childCount - 1,
      );
      if (index <= lastIndex) return;
      offset = end + (index - lastIndex - 1) * extent;
    } else if (target + constraints.remainingCacheExtent < start - far) {
      index = target < far ? 0 : (firstIndex * target / start).floor();
      offset = index == 0 ? 0 : start * index / firstIndex;
    } else {
      return;
    }
    collectGarbage(childCount, 0);
    addInitialChild(index: index, layoutOffset: offset);
  }
}

/// Tells its list which rows are built.
class _BuiltRow extends StatefulWidget {
  final _InfiniteListViewState<Object?> list;
  final int first;
  final int end;
  final Widget child;

  const _BuiltRow({
    required this.list,
    required this.first,
    required this.end,
    required this.child,
  });

  @override
  State<_BuiltRow> createState() => _BuiltRowState();
}

class _BuiltRowState extends State<_BuiltRow> {
  /// Whether it is off the list, held only for the state it has.
  bool get keptAlive {
    for (
      RenderObject? box = context.findRenderObject();
      box != null;
      box = box.parent
    ) {
      if (box.parentData case final SliverMultiBoxAdaptorParentData data) {
        return data.keptAlive;
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    widget.list._built.add(this);
    widget.list._tend();
  }

  @override
  void dispose() {
    widget.list._built.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _RetryFooter extends StatelessWidget {
  final VoidCallback onRetry;

  const _RetryFooter({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: TextButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('Retry'),
        ),
      ),
    );
  }
}
