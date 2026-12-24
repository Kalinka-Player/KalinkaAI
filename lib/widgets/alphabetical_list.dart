import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import 'alphabet_index_rail.dart';
import 'fast_scroller.dart' show DeferringScrollController;
import 'rows_sliver.dart';
import 'scroll_reveal.dart';
import 'shelf_heading.dart';

/// One contiguous run in server order. The anchors point into the *same*
/// viewport as the catalog header, including its pinned toolbar.
class AlphabetSection {
  AlphabetSection(this.start, this.label);
  final int start;
  final String? label;

  /// Labels the run after the letters: a folder's own tracks, which follow
  /// its subfolders by file name. The index ends with a note for it.
  static const tracks = '\u266A';

  // The run, including its keys, survives pages extending it. A refresh
  // creates new runs even when the new list reuses some of the same labels.
  static final _cyrillic = RegExp(r'\p{Script=Cyrillic}', unicode: true);
  static final _han = RegExp(r'\p{Script=Han}', unicode: true);

  late final entry = switch (label) {
    tracks => AlphabetIndexEntry(
      id: Object(),
      icon: Icons.music_note_rounded,
      semanticLabel: 'Tracks',
    ),
    final String text when _cyrillic.hasMatch(text) => AlphabetIndexEntry(
      id: Object(),
      label: text,
      semanticLabel: 'Cyrillic $text',
      locale: const Locale('ru'),
    ),
    final String text when _han.hasMatch(text) => AlphabetIndexEntry(
      id: Object(),
      label: text,
      semanticLabel: 'Chinese $text',
      locale: const Locale('zh'),
    ),
    _ => AlphabetIndexEntry(
      id: Object(),
      label: label ?? '#',
      semanticLabel: label ?? '#',
    ),
  };

  /// Where the section begins: its heading in a list, the top of the row
  /// holding its first item in a grid.
  final anchor = GlobalKey();
  final firstItem = GlobalKey();
}

/// Builds the row of items [start] to [end], passing each item's widget
/// through [item]. [leading] when nothing above it is to be kept apart from:
/// the list's first row, or a section's first under its heading.
typedef AlphabetRowBuilder = Widget Function(
  BuildContext context,
  int start,
  int end,
  bool leading,
  Widget Function(int index, Widget child) item,
);

class AlphabeticalList extends StatefulWidget {
  const AlphabeticalList({
    super.key,
    required this.sections,
    required this.count,
    required this.columns,
    required this.buildRow,
    required this.buildScroll,
    required this.controller,
    required this.railPadding,
    required this.loadIndex,
    required this.hasMore,
    this.loading = false,
    this.loadFailed = false,
    this.headings = true,
    this.scrollbar,
    this.longTail = false,
    this.header,
    this.footer,
    this.places = 0,
    this.buildPlace,
    this.placesNear = 0,
    this.onPlacesNear,
    this.rowExtent,
    this.tracksExtent,
    this.rowPlaces,
  });

  static const minimumItems = 30;

  /// A folder lists one row per line: about two screens of them on a TV.
  static const folderMinimumItems = 15;

  final List<AlphabetSection> sections;
  final int count;
  final int columns;
  final AlphabetRowBuilder buildRow;
  final Widget Function(Widget sliver) buildScroll;
  final ScrollController controller;
  final EdgeInsets railPadding;

  /// Request one page, or cancel a request queued behind a refresh.
  final ValueChanged<bool> loadIndex;
  final bool hasMore;
  final bool loading;
  final bool loadFailed;

  /// Whether a list heads each letter; false runs on through them, under
  /// headings the rows carry themselves.
  final bool headings;

  /// Wraps the list in its usual thumb or scrollbar, which the index lies
  /// over while it shows. Null where lists have neither.
  final Widget Function(Widget list)? scrollbar;

  /// The run after the letters is long enough for [scrollbar] alone to
  /// serve it.
  final bool longTail;
  final Widget? header;
  final Widget? footer;

  /// Rows held after the sections for items still to load, under letters not
  /// known yet: among them the index stays on the last it knows.
  final int places;
  final IndexedWidgetBuilder? buildPlace;

  /// Told, after a layout, that the first of [places] lies less than
  /// [placesNear] below the viewport, or above that. That a place was built
  /// does not say so: a sliver builds its first row wherever it is.
  final double placesNear;
  final VoidCallback? onPlacesNear;

  /// Given where rows are much of a height: sections out of sight are then
  /// measured by it rather than laid out. Null lays out each row up to where
  /// the list is, whatever its height.
  final RowExtent? rowExtent;

  /// The same of a folder's own tracks, whose rows are of another height.
  final RowExtent? tracksExtent;

  /// Where the rows of each section are, for the list to open there again.
  final RowPlaces? rowPlaces;

  @override
  State<AlphabeticalList> createState() => _AlphabeticalListState();
}

class _AlphabeticalListState extends State<AlphabeticalList>
    with SingleTickerProviderStateMixin {
  final _rail = FocusNode(debugLabel: 'Alphabet index');
  late final _rightToIndex = _RightToIndex(_rail, () => context);
  final _current = ValueNotifier(0);
  bool _syncScheduled = false;
  int? _focusedItem;
  bool _pointerScrolling = false;
  AlphabetSection? _requested;
  bool _aligning = false;
  bool _interacting = false;
  bool _resize = false;
  Size? _size;
  AlphabetSection? _waiting;
  int _remainingPages = 0;

  /// The index takes no space. It lies over the list's edge and its
  /// scrollbar, shown while the list moves, while it is in use and while
  /// keys move focus through the list.
  late final _reveal = ScrollReveal(vsync: this);

  /// Focus is somewhere in the list, the index or the header it scrolls.
  bool _focusInside = false;

  /// Keys move focus: the app shows focus frames only then.
  bool get _keys =>
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
  bool _keyboardShown = false;

  /// In the run after the letters, where the list's own thumb or scrollbar
  /// serves and the index stays out of its way.
  bool _inTail = false;
  final _scrollKey = GlobalKey();
  final _placesAnchor = GlobalKey();
  double _width = 0;

  /// Pointers down on the list, its thumb or scrollbar included.
  final _pressed = <int>{};

  /// Mouse buttons held on the scrollbar, in the lane the index leaves.
  final _onScrollbar = <int>{};

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
    _rail.addListener(_focusChanged);
    _current.addListener(_syncTail);
    FocusManager.instance.addHighlightModeListener(_highlightChanged);
    _scheduleSync();
  }

  void _focusChanged() {
    if (!_rail.hasFocus) _cancelStep();
  }

  void _cancelStep() {
    _waiting = null;
    widget.loadIndex(false);
  }

  /// The thumb or scrollbar moving the list keeps the index off it.
  bool get _scrollbarHeld =>
      _onScrollbar.isNotEmpty ||
      switch (widget.controller) {
        final DeferringScrollController controller => controller.deferLoading,
        _ => false,
      };

  void _onScroll() {
    if (!_aligning) {
      _requested = null;
      _cancelStep();
    }
    _scheduleSync();
    if (_aligning || _inTail) return;
    if (!_scrollbarHeld) {
      _reveal.show();
      _restSoon();
    } else if (!_held) {
      // Taken by its thumb or scrollbar, the list needs no index over it.
      _reveal.hide();
    }
  }

  bool get _held => _interacting || _keyboardShown;

  /// The index steps aside for the list's thumb in the run after the
  /// letters, unless in use. A hand on the list keeps either until let go,
  /// so neither is pulled from under it.
  void _syncTail() {
    final sections = widget.sections;
    final inRun =
        sections.isNotEmpty &&
        sections.last.label == AlphabetSection.tracks &&
        _current.value >= sections.length - 1;
    final was = _inTail;
    _inTail =
        widget.scrollbar != null &&
        widget.longTail &&
        (inRun || (was && _pressed.isNotEmpty)) &&
        !_held;
    if (_inTail) {
      _reveal.hide();
    } else if (was) {
      _reveal.show();
      _restSoon();
    }
  }

  void _letGo(PointerEvent event) {
    _pressed.remove(event.pointer);
    _onScrollbar.remove(event.pointer);
    if (_pressed.isEmpty) _syncTail();
  }

  void _restSoon() => _reveal.restSoon(() => _held);

  void _interactionChanged(bool active) {
    _interacting = active;
    _syncTail();
    if (active) {
      _reveal.show();
    } else {
      _restSoon();
    }
  }

  void _highlightChanged(FocusHighlightMode _) => _syncKeyboard();

  void _syncKeyboard() {
    final shown = _keys && _focusInside;
    if (shown == _keyboardShown) return;
    _keyboardShown = shown;
    _syncTail();
    if (shown) {
      _reveal.show();
    } else {
      _restSoon();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) _waiting = null;
  }

  @override
  void didUpdateWidget(AlphabeticalList old) {
    super.didUpdateWidget(old);
    if (widget.controller != old.controller) {
      old.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
    }
    // Reloaded: the item that had focus has gone with the old items.
    if (widget.sections.firstOrNull != old.sections.firstOrNull) {
      _focusedItem = null;
      _requested = null;
      _waiting = null;
    } else if (_requested != null && _requested != widget.sections[_selected]) {
      _requested = null;
    }
    if (widget.columns != old.columns ||
        widget.railPadding != old.railPadding) {
      _resize = true;
    }
    if (_entering case final section?) _enterOnceBuilt(section);
    _scheduleSync();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    FocusManager.instance.removeHighlightModeListener(_highlightChanged);
    _rail.dispose();
    _current.dispose();
    _reveal.dispose();
    super.dispose();
  }

  // Use measured section offsets, including variable-height rows, grid
  // wrapping and the collapsed header. There is no average row height.
  double? _offset(AlphabetSection section) => _offsetOf(section.anchor);

  double? _offsetOf(GlobalKey anchor) {
    final render = anchor.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.attached || !render.hasSize) {
      return null;
    }
    return RenderAbstractViewport.of(render)
        .getOffsetToReveal(render, 0)
        .offset;
  }

  int get _first =>
      widget.sections.first.label == null && widget.sections.length > 1 ? 1 : 0;
  int get _selected => _current.value.clamp(_first, widget.sections.length - 1);

  /// The section holding the item at [index].
  int _sectionOf(int index) {
    var low = 0;
    var high = widget.sections.length - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (widget.sections[middle].start <= index) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  void _checkPlaces() {
    if (widget.places <= 0) return;
    final start = _offsetOf(_placesAnchor);
    final position = widget.controller.position;
    if (start != null &&
        start <
            position.pixels + position.viewportDimension + widget.placesNear) {
      widget.onPlacesNear?.call();
    }
  }

  void _scheduleSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      // Again whenever [_current] changes below.
      if (mounted) _syncTail();
      if (!mounted ||
          widget.sections.isEmpty ||
          !widget.controller.hasClients) {
        return;
      }
      final resize = _resize;
      _resize = false;
      if (!TickerMode.valuesOf(context).enabled) {
        _waiting = null;
        return;
      }
      if (_waiting != null) {
        if (!identical(_waiting, widget.sections[_selected])) {
          _waiting = null;
        } else if (_selected + 1 < widget.sections.length) {
          _jump(_selected + 1, load: false);
          _checkPlaces();
          return;
        } else if (!widget.hasMore) {
          _waiting = null;
        } else if (!widget.loading &&
            !widget.loadFailed &&
            _remainingPages > 0) {
          _remainingPages--;
          widget.loadIndex(true);
        }
      }
      _checkPlaces();
      if (_requested case final section?) {
        if (resize) _align(section);
        return;
      }
      // At the very bottom several short sections can share a screen. An
      // arrow move still selects the initial of the item that actually has focus.
      if (!_pointerScrolling && _focusedItem != null) {
        final focused = _sectionOf(_focusedItem!);
        if (focused >= _first) {
          _current.value = focused;
          return;
        }
      }
      final pixels = widget.controller.offset;
      var first = _first;
      var last = widget.sections.length - 1;
      while (first < last) {
        final middle = (first + last + 1) ~/ 2;
        final offset = _offset(widget.sections[middle]);
        if (offset != null && offset <= pixels + 1) {
          first = middle;
        } else {
          last = middle - 1;
        }
      }
      // Letters starting in the same grid row share its anchor; the first
      // of them names the row.
      final at = _offset(widget.sections[first]);
      while (at != null && first > _first) {
        final before = _offset(widget.sections[first - 1]);
        if (before == null || (at - before).abs() > 1) break;
        first--;
      }
      _current.value = first;
    });
  }

  void _align(AlphabetSection section) {
    if (!widget.controller.hasClients) return;
    final offset = _offset(section);
    if (offset == null) return;
    final pos = widget.controller.position;
    final target = offset.clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if ((pos.pixels - target).abs() <= .5) return;
    _aligning = true;
    try {
      pos.jumpTo(target);
    } finally {
      _aligning = false;
    }
  }

  void _jump(int i, {bool load = true}) {
    _pointerScrolling = false;
    _cancelStep();
    final section = widget.sections[i];
    final count = widget.count;
    _current.value = i;
    // Several grid initials can share a row, and several last sections can
    // clamp to the same offset. Retain the requested one until real scrolling.
    _requested = section;
    _align(section);
    if (load && i == widget.sections.length - 1 && widget.hasMore) {
      widget.loadIndex(true);
    }
    // Refine a distant lazy sliver once it enters the viewport. If a page
    // already arrived, keep the viewport where the original jump left it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.count == count && identical(_requested, section)) {
        _align(section);
      }
    });
  }

  void _loadMore(bool advance) {
    if (!widget.hasMore) return;
    if (advance) {
      // Coalesce held repeats. Allow two follow-up chunks through a split
      // run. Another Down can continue a particularly long run.
      if (_waiting != null && widget.loading) return;
      _waiting = widget.sections[_selected];
      _remainingPages = 2;
    }
    widget.loadIndex(true);
  }

  void _enterSection(int index) {
    final section = widget.sections[index];
    _jump(index, load: false);
    _enterOnceBuilt(section);
  }

  /// The letter to take focus into once its first item has loaded.
  AlphabetSection? _entering;

  void _enterOnceBuilt(AlphabetSection section) {
    _entering = section;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_entering, section)) return;
      if (!_rail.hasFocus || _requested != section) {
        _entering = null;
        return;
      }
      final context = section.firstItem.currentContext;
      if (context == null) return;
      _entering = null;
      final row = Focus.of(context);
      final nodes = row.traversalDescendants.where((n) => n is! FocusScopeNode);
      if (nodes.isEmpty) return;
      // The row's outer actionable node precedes its secondary controls.
      final first = nodes.firstWhere(
        (n) => !n.ancestors.any(nodes.contains),
        orElse: () => nodes.first,
      );
      first.requestFocus();
      Scrollable.ensureVisible(
        first.context!,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Lets the index follow focus through the list, and find each letter's
  /// first item to take focus into.
  Widget _item(int index, Widget child) {
    final section = widget.sections[_sectionOf(index)];
    return Focus(
      canRequestFocus: false,
      includeSemantics: false,
      onFocusChange: (focused) {
        if (focused) {
          _requested = null;
          _focusedItem = index;
          _pointerScrolling = false;
          if (mounted) _current.value = _sectionOf(index);
        } else if (_focusedItem == index) {
          _focusedItem = null;
        }
      },
      child: section.start == index
          ? Builder(key: section.firstItem, builder: (_) => child)
          : child,
    );
  }

  @override
  Widget build(BuildContext context) {
    _reveal.reduceMotion = MediaQuery.disableAnimationsOf(context);
    // A screen reader finds the index by touch, and acts on it, at rest.
    final assisted = MediaQuery.accessibleNavigationOf(context);
    final sections = widget.sections;
    final columns = widget.columns;
    // A grid runs on through the letters: a heading would leave each
    // letter's last row short.
    final headed = widget.headings && columns == 1;
    final rows = (widget.count / columns).ceil();
    final slivers = <Widget>[
      if (widget.header != null) SliverToBoxAdapter(child: widget.header),
    ];
    final named = <String?, int>{};
    for (var i = 0; i < sections.length; i++) {
      final section = sections[i];
      final nth = named.update(section.label, (n) => n + 1, ifAbsent: () => 0);
      final heading = headed && section.label != AlphabetSection.tracks
          ? section.label
          : null;
      if (heading case final label?) {
        slivers.add(
          SliverToBoxAdapter(
            child: Padding(
              key: section.anchor,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Semantics(
                header: true,
                child: ShelfHeading(title: label, showDivider: false),
              ),
            ),
          ),
        );
      } else if (!headed || section.label != null) {
        slivers.add(
          SliverToBoxAdapter(child: SizedBox.shrink(key: section.anchor)),
        );
      }
      // A row holding where the next letter starts goes with that letter.
      final from = section.start ~/ columns;
      final to = i + 1 < sections.length
          ? sections[i + 1].start ~/ columns
          : rows;
      if (to <= from) continue;
      slivers.add(
        RowsSliver(
          // Its rows and their height go with the letter, as sections come
          // before it and as a refresh finds it starting elsewhere.
          key: widget.rowExtent == null ? null : ValueKey((section.label, nth)),
          leaps: widget.rowExtent != null,
          extent: section.label == AlphabetSection.tracks
              ? widget.tracksExtent ?? widget.rowExtent
              : widget.rowExtent,
          places: widget.rowPlaces,
          remeasured: true,
          delegate: SliverChildBuilderDelegate((context, row) {
            final first = (from + row) * columns;
            return widget.buildRow(
              context,
              first,
              math.min(widget.count, first + columns),
              heading != null ? row == 0 : from + row == 0,
              _item,
            );
          }, childCount: to - from),
        ),
      );
    }
    if (widget.places > 0) {
      // Keyed: sections go in before them as chunks land.
      slivers
        ..add(
          SliverToBoxAdapter(
            key: const ValueKey('places-start'),
            child: SizedBox.shrink(key: _placesAnchor),
          ),
        )
        ..add(
          // All as tall as one another, so those scrolled past need not be
          // laid out to place the rest.
          SliverPrototypeExtentList.builder(
            key: const ValueKey('places'),
            prototypeItem: widget.buildPlace!(context, 0),
            itemCount: widget.places,
            itemBuilder: widget.buildPlace!,
          ),
        );
    }
    if (widget.footer != null) {
      slivers.add(SliverToBoxAdapter(child: widget.footer));
    }
    final list = KeyedSubtree(
      key: _scrollKey,
      child: widget.buildScroll(SliverMainAxisGroup(slivers: slivers)),
    );
    // Outside the thumb, so holding it counts as a hand on the list.
    final scroll = Listener(
      onPointerDown: (event) {
        _pointerScrolling = true;
        _pressed.add(event.pointer);
        if (event.kind == PointerDeviceKind.mouse &&
            event.localPosition.dx >= _width - AlphabetIndexRail.lane) {
          _onScrollbar.add(event.pointer);
        }
      },
      onPointerUp: _letGo,
      onPointerCancel: _letGo,
      onPointerSignal: (_) => _pointerScrolling = true,
      child: widget.scrollbar?.call(list) ?? list,
    );
    final entries = [
      for (final section in sections.skip(_first)) section.entry,
    ];
    final rail = ValueListenableBuilder<int>(
      valueListenable: _current,
      builder: (context, _, _) => AlphabetIndexRail(
        entries: entries,
        activeIndex: _selected - _first,
        focusNode: _rail,
        onSelect: (i) => _jump(i + _first),
        onActivate: (i) => _enterSection(i + _first),
        onInteractionChanged: _interactionChanged,
        onLoadMore: _loadMore,
        onCancelStep: _cancelStep,
        onScroll: _scrollBy,
        hasMore: widget.hasMore,
        loading: widget.loading,
        loadFailed: widget.loadFailed,
        insets: widget.railPadding,
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        _width = bounds.maxWidth;
        if (_size != bounds.biggest) {
          _size = bounds.biggest;
          _resize = true;
          _scheduleSync();
        }
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          onFocusChange: (inside) {
            _focusInside = inside;
            _syncKeyboard();
          },
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              Actions(
                actions: {DirectionalFocusIntent: _rightToIndex},
                child: scroll,
              ),
              Positioned(
                top: 0,
                bottom: 0,
                right: 0,
                child: ListenableBuilder(
                  listenable: _reveal.opacity,
                  // A mouse moving over the index keeps it out a while; a
                  // resting one lets it go.
                  child: MouseRegion(
                    hitTestBehavior: HitTestBehavior.deferToChild,
                    onHover: (_) {
                      _reveal.show();
                      _restSoon();
                    },
                    child: rail,
                  ),
                  builder: (context, rail) {
                    final shown = assisted ? 1.0 : _reveal.opacity.value;
                    return IgnorePointer(
                      ignoring: shown == 0,
                      child: Opacity(
                        opacity: shown,
                        alwaysIncludeSemantics: true,
                        child: rail,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// A wheel or trackpad over the index moves the list beneath it.
  void _scrollBy(double delta) {
    if (widget.controller.hasClients) {
      widget.controller.position.pointerScroll(delta);
    }
  }
}

/// The list's arrows keep the handling around it. Right that leaves focus
/// where it was then reaches the index lying over the list's edge, which is
/// not beside the list for traversal to find.
class _RightToIndex extends Action<DirectionalFocusIntent> {
  _RightToIndex(this.index, this.around);
  final FocusNode index;

  /// A context outside this action, where the list's own handling is found.
  final BuildContext Function() around;

  @override
  void invoke(DirectionalFocusIntent intent) {
    final from = primaryFocus;
    Actions.maybeInvoke(around(), intent);
    if (from == null || intent.direction != TraversalDirection.right) return;
    // A focus request applies in a microtask, queued before this one.
    scheduleMicrotask(() {
      if (from.hasPrimaryFocus) index.requestFocus();
    });
  }
}
