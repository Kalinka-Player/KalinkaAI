import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, SliverMultiBoxAdaptorParentData;
import 'package:flutter/scheduler.dart' show SchedulerBinding;

import 'alphabetical_list.dart';
import 'fast_scroller.dart';
import 'pull_to_refresh.dart';
import 'rows_sliver.dart';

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

/// Where the letters start in a list of [total] items sorted by name: each
/// run's first item and its label, null for items ahead of the letters.
typedef LetterStarts = ({int total, List<(int, String?)> runs});

/// The first position a placeholder fills. The index can describe the
/// folder/track split and total even before the first items arrive.
typedef ListPlaceholder<T> = ({
  int index,
  bool leading,
  List<T> loaded,
  int total,
  int? tracksFrom,
});

/// Where a list was left: what it had loaded and how far down it was, to
/// open there again. Items left under another reload key are not the list's.
class ListPlace<T> {
  final List<T> items;
  final int total;
  final bool ended;
  final double offset;
  final Object? reloadKey;
  final Object? refreshKey;
  final _SparsePlace<T>? _sparse;

  const ListPlace._({
    required this.items,
    required this.total,
    required this.ended,
    required this.offset,
    required this.reloadKey,
    required this.refreshKey,
    required this._sparse,
  });
}

/// What a list that loads around where it is taken had besides: which of its
/// items were forgotten, those further down, its letters, and where its rows
/// were.
class _SparsePlace<T> {
  final Set<int> forgotten;
  final List<T> ahead;
  final int aheadFrom;
  final LetterStarts? letters;

  /// Whether newer letters had been asked for, and not come.
  final bool lettersStale;
  final _RowSizes sizes;

  const _SparsePlace({
    required this.forgotten,
    required this.ahead,
    required this.aheadFrom,
    required this.letters,
    required this.lettersStale,
    required this.sizes,
  });
}

/// How tall a list's rows turned out, for as long as they are laid out
/// [alike].
class _RowSizes {
  final Object alike;
  final letters = RowExtent();
  final tracks = RowExtent();
  final places = RowPlaces();

  /// How tall a loaded row is, by whether it leads and whether it is one of a
  /// folder's own tracks: its places in a list take that height, so that
  /// nothing moves as the next ones load.
  final loaded = <(bool leading, bool track), double>{};

  _RowSizes(this.alike);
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

  /// Builds one row. [loaded] is every item loaded from the top on, so
  /// builders that need list context (e.g. "play this whole list from here")
  /// can use it without the list threading state back out. An item past them
  /// is in another run: see [runAt].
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
  /// back to, [itemPlaceholder] in its place meanwhile. The list then also
  /// loads around wherever it is taken, not all there is up to it. Null keeps
  /// all and loads in order, as does an indexed list without [fetchLetters].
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
  final Widget Function(ListPlaceholder<T>)? initialPlaceholder;

  /// Appended while the next chunk loads.
  final Widget Function(ListPlaceholder<T>)? loadMorePlaceholder;

  /// Stands in for each item not loaded yet. Given, and the total known, the
  /// list is as long as it will be from its first chunk on, and loads up to
  /// wherever it is scrolled. Best still and as tall as what it stands in
  /// for. A list with [fullWidth] rows goes without.
  final Widget Function(ListPlaceholder<T>)? itemPlaceholder;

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

  /// Reads where the letters start, for an index of a list whatever of it has
  /// loaded. Null, or answering null, leaves that to [alphabetLabel].
  final Future<LetterStarts?> Function()? fetchLetters;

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
    this.fetchLetters,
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
       assert(forget == null || itemPlaceholder != null && fullWidth == null);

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
    // The quarter of it that the list wants past the rows built, too.
    return (rows * columns * 4 / 3).ceil().clamp(least, most);
  }

  /// The items loaded without a gap around item [index], for a builder of an
  /// item further down than those loaded from the top, which are all it is
  /// given.
  static List<T> runAt<T>(BuildContext context, int index) =>
      context.findAncestorStateOfType<_InfiniteListViewState<T>>()?._runAt(
        index,
      ) ??
      const [];

  /// How many of a folder's items its letters name, its own tracks following
  /// them, as the server says; null until it does.
  static int? namedIn<T>(BuildContext context) {
    final list = context.findAncestorStateOfType<_InfiniteListViewState<T>>();
    return list?._letters == null ? null : list!._named;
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
  bool get _alphabetEnded => _runs.lastOrNull?.label == AlphabetSection.tracks;

  /// How many items the letters name, not counting the run after them.
  int get _named => _tracksFrom ?? math.max(_total, _items.length);

  /// Where the run after the letters starts, if there is one.
  int? get _tracksFrom => _alphabetEnded ? _runs.last.start : null;

  bool get _indexed {
    final runs = _runs;
    final letters = _alphabetEnded ? runs.length - 1 : runs.length;
    return letters > 0 &&
        runs[letters - 1].label != null &&
        _named >= widget.alphabetMinimum;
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

  /// The [_generation] items around those in sight are being fetched for.
  int? _filling;

  /// When a fetch that failed was made. A scroll asks again, but not every
  /// frame of it.
  Duration? _fillFailed;
  static const _fillPause = Duration(seconds: 1);
  int _fillRetries = 0;
  Timer? _fillAgain;

  /// Whether a fetch found nothing where items were: a later scroll asks
  /// again, as after a failure.
  bool _fillDry = false;

  /// The items loaded further down than [_items] go on to: one run of them,
  /// from [_aheadFrom], around where the list was taken.
  List<T> _ahead = [];
  int _aheadFrom = 0;

  /// Those of rows held for their state, once [_ahead] has moved on.
  final _heldAhead = <int, T>{};

  /// Whether loading in place has found less than the total said. The list
  /// then loads in order, which finds where it ends.
  bool _sparseFailed = false;

  /// Whether what is in sight loads wherever it is, rather than everything up
  /// to it. The letters of an indexed list have to come from the server then.
  bool get _sparse =>
      widget.forget != null &&
      !_sparseFailed &&
      !_loadMoreFailed &&
      _total >= 0 &&
      (_letters != null || !_indexed);

  /// How many items the list has rows for, loaded or not.
  int get _length => _sparse ? math.max(_total, _items.length) : _items.length;

  bool _isAhead(int i) => i >= _aheadFrom && i < _aheadFrom + _ahead.length;

  /// Whether item [i] is loaded, if only as [InfiniteListView.forget] left it.
  bool _has(int i) =>
      i >= 0 && (i < _items.length || _isAhead(i) || _heldAhead.containsKey(i));

  bool _whole(int i) => _has(i) && !_forgotten.contains(i);

  T _at(int i) => i < _items.length
      ? _items[i]
      : _isAhead(i)
      ? _ahead[i - _aheadFrom]
      : _heldAhead[i] as T;

  /// The items the rows in sight or just out of it show, and those of rows
  /// off the list but held for their state, as one with the focus.
  ({int first, int end, Set<int> held}) _inView() {
    var first = _length, end = 0;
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
    return (first: first, end: end, held: held);
  }

  /// Forgets the items well away from the rows built, and fetches those near
  /// them that are not there, once this frame has laid out.
  void _tend() {
    if (_tending || widget.forget == null) return;
    _tending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tending = false;
      if (!mounted || _refreshing || _initialLoading) return;
      _measurePlaces();
      final (:first, :end, :held) = _inView();
      if (end == 0) return;
      final page = math.max(_firstChunk, end - first);
      final from = first - page, to = end + page;
      final count = _items.length + _ahead.length;
      final last = _keptWhole;
      if ((_sparse || !_indexed) &&
          (last == null ||
              last.count != count ||
              (last.from - from).abs() > page ~/ 4 ||
              (last.to - to).abs() > page ~/ 4)) {
        _forgetOutside(from, to, held);
        _keptWhole = (from: from, to: to, count: _items.length + _ahead.length);
      }
      _fill(first, end, page);
    });
  }

  bool _isTrack(int i) => switch (_tracksFrom) {
    final from? => i >= from,
    null => false,
  };

  void _measurePlaces() {
    final heights = _sizes?.loaded;
    if (widget.columns > 1 || heights == null || heights.length == 4) return;
    for (final (leading, track) in const [
      (false, false),
      (true, false),
      (false, true),
      (true, true),
    ]) {
      if (heights.containsKey((leading, track))) continue;
      // The usual one: a long title may wrap. The first also holds titles.
      final seen = <double, int>{};
      for (final row in _built) {
        final _BuiltRow(:first, leading: leads) = row.widget;
        final box = row.context.findRenderObject();
        if (leads == leading &&
            first > 0 &&
            // The first track of a folder is under a heading, as its first
            // item is.
            first != _tracksFrom &&
            _isTrack(first) == track &&
            _whole(first) &&
            box is RenderBox &&
            box.hasSize) {
          seen.update(box.size.height, (n) => n + 1, ifAbsent: () => 1);
        }
      }
      if (seen.isEmpty) continue;
      final usual = seen.entries.reduce((a, b) => b.value > a.value ? b : a);
      setState(() => heights[(leading, track)] = usual.key);
    }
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
    _heldAhead.removeWhere((i, _) => !held.contains(i));
    final aheadEnd = _aheadFrom + _ahead.length;
    if (_ahead.isNotEmpty && (from > _aheadFrom || to < aheadEnd)) {
      for (final i in held) {
        if (_isAhead(i)) _heldAhead[i] = _at(i);
      }
      final keepFrom = from.clamp(_aheadFrom, aheadEnd);
      final keepTo = to.clamp(keepFrom, aheadEnd);
      _ahead = _ahead.sublist(keepFrom - _aheadFrom, keepTo - _aheadFrom);
      _aheadFrom = keepFrom;
    }
    _kept.removeWhere(
      (row, _) => (row < from || row >= to) && !held.contains(row),
    );
  }

  /// Fetches what is missing around the items [first] to [end], one request
  /// at a time: the next is for wherever the list is by then.
  Future<void> _fill(int first, int end, int page) async {
    if (_filling == _generation) return;
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    if (_fillDry) {
      _fillDry = false;
      _fillFailed = now;
    }
    final failed = _fillFailed;
    if (failed != null && now - failed < _fillPause) return;
    final length = _length;
    // Asked for before they are in sight, and then most of a page at once.
    var from = math.max(0, first - page ~/ 4);
    var to = math.min(length, end + page ~/ 4);
    while (from < to && _whole(from)) {
      from++;
    }
    if (from >= to) return;
    from = math.max(0, first - page * 3 ~/ 4);
    to = math.min(length, end + page * 3 ~/ 4);
    // Close to where the rest goes on from, it goes on from there.
    if (from > _items.length && from - _items.length <= page) {
      from = _items.length;
    }
    while (_whole(from)) {
      from++;
    }
    while (_whole(to - 1)) {
      to--;
    }
    final gen = _filling = _generation;
    try {
      final chunk = await widget.fetchChunk(
        from,
        math.max(to - from, widget.chunkSize),
      );
      if (!mounted || gen != _generation) return;
      _filling = null;
      _fillFailed = null;
      _fillRetries = 0;
      setState(() => _put(from, chunk));
      if (chunk.items.isNotEmpty) widget.onLoaded?.call(chunk.items, true);
      // It may have scrolled on meanwhile.
      _tend();
    } catch (_) {
      if (!mounted || gen != _generation) return;
      _filling = null;
      _fillFailed = now;
      // A scroll asks again, and so does time, ever less often.
      _fillAgain?.cancel();
      _fillAgain = Timer(
        Duration(seconds: 2 << math.min(_fillRetries++, 4)),
        () {
          if (!mounted) return;
          _fillFailed = null;
          _tend();
          WidgetsBinding.instance.ensureVisualUpdate();
        },
      );
    }
  }

  /// Takes in [chunk], fetched from [from] on.
  void _put(int from, ItemChunk<T> chunk) {
    if (chunk.total >= 0 && chunk.total != _total) {
      _total = chunk.total;
      if (_mappedTotal != _total) _loadLetters();
    } else if (_lettersStale) {
      _loadLetters();
    }
    final items = chunk.items;
    if (items.isEmpty) {
      if (from < _total) {
        if (from < _items.length) {
          // Gone since: nothing there to ask for again until a refresh.
          _fillDry = true;
        } else {
          _sparseFailed = true;
          _ahead = [];
        }
      }
      return;
    }
    final loaded = _items.length;
    for (var i = from; i < loaded && i < from + items.length; i++) {
      if (_forgotten.remove(i)) _items[i] = items[i - from];
    }
    final end = from + items.length;
    if (end <= loaded) return;
    if (from <= loaded) {
      _items.addAll(items.skip(loaded - from));
    } else if (_ahead.isNotEmpty &&
        from <= _aheadFrom + _ahead.length &&
        end >= _aheadFrom) {
      final aheadEnd = _aheadFrom + _ahead.length;
      _ahead = [
        if (from > _aheadFrom) ..._ahead.take(from - _aheadFrom),
        ...items,
        if (end < aheadEnd) ..._ahead.skip(end - _aheadFrom),
      ];
      _aheadFrom = math.min(from, _aheadFrom);
    } else {
      _ahead = List.of(items);
      _aheadFrom = from;
    }
    // The two may have met.
    if (_ahead.isNotEmpty && _aheadFrom <= _items.length) {
      _items.addAll(_ahead.skip(_items.length - _aheadFrom));
      _ahead = [];
    }
    if (_items.length > loaded) _indexFrom(loaded);
  }

  /// The items loaded without a gap around item [index].
  List<T> _runAt(int index) => index < _items.length
      ? _items
      : _isAhead(index)
      ? _ahead
      : [if (_has(index)) _at(index)];

  /// Forgets what it kept of the items there were, for others.
  void _startOver() {
    _forgotten.clear();
    _keptWhole = null;
    _fillFailed = null;
    _fillDry = false;
    _fillRetries = 0;
    _fillAgain?.cancel();
    _ahead = [];
    _heldAhead.clear();
    _sparseFailed = false;
  }

  /// The letters as the server gave them, of a list of [_mappedTotal].
  List<AlphabetSection>? _mapped;
  int _mappedTotal = -1;
  int _letterRequest = 0;

  /// The last request answered, if only that there are none.
  int _letterAnswered = 0;

  /// Whether reading them again failed: the next chunk to land asks once more.
  bool _lettersStale = false;

  /// [_mapped] where the list loads by it. One that loads in order, or that
  /// ends at a retry, has only the letters of its items.
  List<AlphabetSection>? get _letters =>
      widget.forget == null || _sparseFailed || _loadMoreFailed
      ? null
      : _mapped;

  /// Reads where the letters start, again as the list changes. Until they are
  /// here, and where there are none, the index goes by the items loaded. A
  /// failure leaves those it had: without them all up to here would load.
  Future<void> _loadLetters() async {
    final fetch = widget.fetchLetters;
    if (fetch == null || widget.forget == null) return;
    final request = ++_letterRequest;
    _lettersStale = false;
    final LetterStarts? letters;
    try {
      letters = await fetch();
    } catch (_) {
      if (request == _letterRequest) _lettersStale = _mapped != null;
      return;
    }
    if (!mounted || request != _letterRequest) return;
    _letterAnswered = request;
    final before = _mapped ?? _sections;
    setState(() {
      _mappedTotal = letters?.total ?? -1;
      _mapped = letters == null || letters.runs.isEmpty
          ? null
          : [
              for (final (i, (start, label)) in letters.runs.indexed)
                switch (before.elementAtOrNull(i)) {
                  final run? when run.start == start && run.label == label =>
                    run,
                  _ => AlphabetSection(start, label),
                },
            ];
      _indexRequested = false;
    });
    _tend();
  }

  /// The runs the index goes by.
  List<AlphabetSection> get _runs => _letters ?? _sections;

  /// Whether the items still to load have placeholders. After a failure the
  /// list ends at what has loaded, where its retry is.
  bool get _holdsPlaces =>
      widget.itemPlaceholder != null &&
      widget.fullWidth == null &&
      !_loadMoreFailed &&
      _dryAt != _items.length &&
      _total > _items.length;

  /// Null until rows are laid out, and for another listing's.
  _RowSizes? _sizes;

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
    // Opening far down may lay out every row above it on the way, only to
    // drop them: none should ask for its image.
    _controller.deferLoading = place.offset > 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _controller.deferLoading = false;
      if (!mounted) return;
      widget.onLoaded?.call(_items, false);
      if (_ahead.isNotEmpty) widget.onLoaded?.call(_ahead, true);
    });
    if (place._sparse case final sparse? when widget.forget != null) {
      _forgotten.addAll(sparse.forgotten);
      _ahead = sparse.ahead;
      _aheadFrom = sparse.aheadFrom;
      _sizes = sparse.sizes;
      if (sparse.letters case final letters?) {
        _mappedTotal = letters.total;
        _mapped = [
          for (final (start, label) in letters.runs)
            AlphabetSection(start, label),
        ];
      }
    }
    if (place.refreshKey == widget.refreshKey) {
      if (place._sparse?.lettersStale != false ||
          _mapped != null && _mappedTotal != _total) {
        _loadLetters();
      }
    } else if (_sparse) {
      // Around the rows in sight, which are known once they are laid out.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refresh();
      });
    } else {
      _refresh();
    }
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
      if (widget.forget == null) {
        _mapped = null;
        _ahead = [];
        _heldAhead.clear();
      }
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
      ListPlace._(
        items: List.of(_items),
        total: _total,
        ended: _reachedShortChunk,
        offset: _offset,
        reloadKey: widget.reloadKey,
        refreshKey: widget.refreshKey,
        sparse: switch (_sizes) {
          final sizes? when widget.forget != null => _SparsePlace(
            forgotten: Set.of(_forgotten),
            ahead: _ahead,
            aheadFrom: _aheadFrom,
            letters: switch (_mapped) {
              null => null,
              final runs => (
                total: _mappedTotal,
                runs: [for (final run in runs) (run.start, run.label)],
              ),
            },
            lettersStale: _letterAnswered != _letterRequest,
            sizes: sizes,
          ),
          _ => null,
        },
      ),
    );
  }

  @override
  void dispose() {
    _tickerMode?.removeListener(_onTickerMode);
    _fillAgain?.cancel();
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
      _startOver();
      _mapped = null;
      _sections.clear();
      _kept.clear();
      // Another listing's rows may be of another height.
      _sizes = null;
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
    _loadLetters();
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
    if (_sparse) return _refreshInView();
    final gen = ++_generation;
    _refreshing = true;
    _loadLetters();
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
      _startOver();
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

  /// Refetches the top of the list and what is around the rows in sight, and
  /// swaps them in for all there was. A failure leaves that.
  Future<void> _refreshInView() async {
    final gen = ++_generation;
    _refreshing = true;
    _loadLetters();
    final (:first, :end, held: _) = _inView();
    final page = math.max(_firstChunk, end - first);
    final from = math.max(_firstChunk, first - page ~/ 2);
    final to = math.min(_total, end + page ~/ 2);
    try {
      final chunks = await Future.wait([
        widget.fetchChunk(0, _firstChunk),
        if (to > from)
          widget.fetchChunk(from, math.max(to - from, widget.chunkSize)),
      ]);
      if (!mounted || gen != _generation) return;
      // The top as [_reload] has it, but for where the list is.
      _takeFirst(
        chunks.first,
        then: chunks.elementAtOrNull(1),
        at: from,
        held: {
          for (final i in _inView().held)
            if (_whole(i)) i: _at(i),
        },
      );
    } catch (_) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _refreshing = false;
        _loadingMore = false;
      });
      // Items on their way were dropped with the rest.
      _tend();
    }
  }

  /// Loads the list again from its top, where it was pulled, keeping what
  /// it shows until the first chunk lands; the rest follows as it scrolls.
  /// A failure leaves it as it was, and throws.
  Future<void> _reload() async {
    final gen = _generation;
    _loadLetters();
    final chunk = await widget.fetchChunk(0, _firstChunk);
    if (!mounted || gen != _generation) return;
    // A chunk still on its way would land past rows that are gone.
    _generation++;
    _takeFirst(chunk);
  }

  /// Shows [chunk] as the whole list, from its top, but for what [then] has
  /// from item [at] on. Rows [held] past those keep the items they had, and
  /// so the focus.
  void _takeFirst(
    ItemChunk<T> chunk, {
    ItemChunk<T>? then,
    int at = 0,
    Map<int, T> held = const {},
  }) {
    setState(() {
      _kept.clear();
      _items
        ..clear()
        ..addAll(chunk.items);
      _startOver();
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
      if (then != null && then.items.isNotEmpty) {
        // A source may cap a request: what it left out is fetched as a gap.
        _put(at, then);
      }
      for (final MapEntry(key: i, value: item) in held.entries) {
        if (!_has(i) && i < _total) _heldAhead[i] = item;
      }
    });
    widget.onLoaded?.call(_items, false);
    if (_ahead.isNotEmpty) widget.onLoaded?.call(_ahead, true);
    if (_indexLoading) _loadMore();
    // Read as the library was changing.
    if (_mapped != null && _mappedTotal != _total) _loadLetters();
    _maybeFillViewport();
    _tend();
  }

  Future<void> _pulled() async {
    await Future.wait([_reload(), ?widget.onPullToRefresh?.call()]);
  }

  /// Loads the next chunk, and on to [reach] items where that is further.
  Future<void> _loadMore([int reach = 0]) async {
    if (_refreshing || _loadingMore || _loadMoreFailed || !_hasMore) return;
    // What is in sight asks for itself.
    if (_sparse) return;
    _indexRequested = false;
    setState(() => _loadingMore = true);
    final gen = _generation;
    final limit = math.max(
      widget.chunkSize,
      math.min(math.max(_wanted, reach) - _items.length, _largestChunk),
    );
    try {
      final start = _items.length;
      final chunk = await widget.fetchChunk(start, limit);
      if (!mounted || gen != _generation) return;
      if (_sparse) {
        // The letters came meanwhile, and rows now load where they are.
        setState(() {
          _loadingMore = false;
          _put(start, chunk);
        });
        widget.onLoaded?.call(chunk.items, true);
        _tend();
        return;
      }
      setState(() {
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
      // Stop auto-retrying on error; a tap on the retry footer resumes. Where
      // the letters came meanwhile, what is in sight asks for itself.
      final sparse = _sparse;
      setState(() {
        _loadingMore = false;
        _loadMoreFailed = !sparse;
      });
      if (sparse) _tend();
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
    if (_forgotten.isNotEmpty || _sparse) _tend();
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
            : (index) => _has(index) ? label(_at(index)) : null,
        padding: widget.fastScrollPadding,
        child: list,
      );
    }
    return list;
  }

  /// The run after the letters is long enough to want a thumb of its own.
  bool get _longTail =>
      _alphabetEnded &&
      (_total >= 0 ? _total : _items.length) - _runs.last.start >=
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
    ListPlaceholder<T> placeAt(int index, {bool leading = false}) => (
      index: index,
      leading: leading,
      loaded: _items,
      total: _initialLoading && _letters != null ? _mappedTotal : _total,
      tracksFrom: _tracksFrom,
    );

    if (_initialLoading) {
      final placeholder = widget.initialPlaceholder?.call(
        placeAt(0, leading: true),
      );
      if (_customLayout) {
        return _customScroll(
          _stateSliver(placeholder ?? const SizedBox.shrink()),
        );
      }
      final waiting = [?widget.header, ?placeholder];
      return RowsView(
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
    // Rows of places are as tall as those they stand in for.
    final leaps = widget.itemPlaceholder != null && widget.fullWidth == null;
    final alike = (
      columns,
      widget.rowGap,
      widget.rowPadding,
      MediaQuery.textScalerOf(context),
    );
    final sizes = _sizes?.alike == alike ? _sizes! : _sizes = _RowSizes(alike);
    final dependsOn = widget.rowsDependOn;
    // A row built for the index carries its hooks, a plain row doesn't.
    final depends = (
      dependsOn?.call(_items),
      _indexed,
      _letters == null ? null : _named,
    );
    if (dependsOn == null || depends != _keptFor) {
      _kept.clear();
      _keptFor = depends;
    }

    /// Row [key] as built before from the items [from] to [to], while they
    /// are the same items; otherwise [build]'s, kept for next time.
    Widget kept(int key, int from, int to, Widget Function() build) {
      // Those further down know only the run they are in, which moves.
      if (dependsOn == null || to > _items.length) return build();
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
    Widget placeRow(int first, {bool leading = false}) {
      if (columns == 1) {
        final child = widget.itemPlaceholder!(placeAt(first, leading: leading));
        // Group headings are part of the first row. Only ordinary rows
        // should be fitted to the measured height of their neighbours.
        if (first == 0 || first == _tracksFrom) return child;
        final track = _isTrack(first);
        final height =
            sizes.loaded[(leading, track)] ?? sizes.loaded[(false, track)];
        if (height == null) return child;
        return SizedBox(
          height: height,
          child: ClipRect(
            child: OverflowBox(
              minHeight: 0,
              maxHeight: double.infinity,
              alignment: Alignment.bottomCenter,
              child: child,
            ),
          ),
        );
      }
      return Padding(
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
                    ? widget.itemPlaceholder!(placeAt(first + c))
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      );
    }

    Widget buildRow(
      BuildContext context,
      int first,
      int end,
      bool leading,
      Widget Function(int index, Widget child) item,
    ) {
      if (end == _items.length) _builtTo = end;
      if (widget.itemPlaceholder != null) {
        for (var i = first; i < end; i++) {
          if (!_whole(i)) return placeRow(first, leading: leading);
        }
      }
      if (columns > 1 && widget.fullWidth?.call(_at(first)) != true) {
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
                            _at(first + c),
                            first + c,
                            _items,
                          ),
                        )
                      : holdsPlaces && first + c < _total
                      ? widget.itemPlaceholder!(placeAt(first + c))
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
          widget.itemBuilder(context, _at(first), first, _items),
        );
        if (columns == 1 && !leading && widget.separatorBuilder != null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Rows are alike enough that its own stands in for the one above.
              widget.separatorBuilder!(
                context,
                first - 1,
                _at(_has(first - 1) ? first - 1 : first),
              ),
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
      return widget.loadMorePlaceholder!(placeAt(_items.length));
    }

    /// Has [row], of items [first] to [end], tell the list it is built.
    Widget tended(int first, int end, bool leading, Widget row) =>
        widget.forget == null
        ? row
        : _BuiltRow(
            list: this,
            first: first,
            end: end,
            leading: leading,
            child: row,
          );

    final landed = _landed;
    _landed = false;
    if (_letters case final letters? when _indexed && _sparse) {
      return AlphabeticalList(
        sections: [
          for (final run in letters)
            if (run.start < _total) run,
        ],
        count: _total,
        columns: columns,
        buildRow: (context, first, end, leading, item) => tended(
          first,
          end,
          leading,
          buildRow(context, first, end, leading, item),
        ),
        buildScroll: _customScroll,
        controller: _controller,
        header: widget.header,
        railPadding: widget.fastScrollPadding,
        loadIndex: (_) {},
        hasMore: false,
        headings: widget.alphabetHeadings,
        scrollbar: _hasScrollbar ? _withScrollbar : null,
        longTail: _longTail,
        rowExtent: sizes.letters,
        tracksExtent: sizes.tracks,
        rowPlaces: sizes.places,
      );
    }
    if (_indexed) {
      if (landed) _deferImagesThisFrame();
      final loadedRows = (_items.length / columns).ceil();
      return AlphabeticalList(
        sections: List.of(_sections),
        count: _items.length,
        columns: columns,
        buildRow: (context, first, end, leading, item) => tended(
          first,
          end,
          leading,
          buildRow(context, first, end, leading, item),
        ),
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
          return placeRow(first);
        },
        placesNear: widget.prefetchExtent,
        onPlacesNear: () => _loadMore(math.max(_needed, _items.length + 1)),
        rowExtent: leaps ? sizes.letters : null,
        tracksExtent: leaps ? sizes.tracks : null,
        rowPlaces: leaps ? sizes.places : null,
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
      if (holdsPlaces && !_sparse) {
        _need(first + columns);
        if (first >= _items.length) return placeRow(first);
      }
      final end = starts.isEmpty
          ? math.min(first + columns, _length)
          : starts[row + 1];
      final built = buildRow(
        context,
        first,
        end,
        first == 0,
        (_, child) => child,
      );
      return tended(first, end, first == 0, built);
    }

    final itemCount = headerCount + rows + footerCount;
    if (_customLayout) {
      return _customScroll(
        RowsSliver(
          delegate: SliverChildBuilderDelegate(
            buildItem,
            childCount: itemCount,
          ),
          leaps: leaps,
          places: sizes.places,
        ),
      );
    }
    return RowsView(
      leaps: leaps,
      places: sizes.places,
      controller: _controller,
      physics: _physics,
      shrinkWrap: widget.shrinkWrap,
      padding: widget.padding,
      itemCount: itemCount,
      itemBuilder: buildItem,
    );
  }
}

/// Tells its list which rows are built.
class _BuiltRow extends StatefulWidget {
  final _InfiniteListViewState<Object?> list;
  final int first;
  final int end;

  /// Whether nothing above it is to be kept apart from.
  final bool leading;
  final Widget child;

  const _BuiltRow({
    required this.list,
    required this.first,
    required this.end,
    required this.leading,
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
  void didUpdateWidget(_BuiltRow old) {
    super.didUpdateWidget(old);
    if (old.first != widget.first || old.end != widget.end) {
      widget.list._tend();
    }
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
