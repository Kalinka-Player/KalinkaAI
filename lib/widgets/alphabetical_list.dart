import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'scroll_reveal.dart';
import 'scrub_bubble.dart';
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

  /// How the index names [label] to a screen reader.
  static String spoken(String? label) => switch (label) {
    tracks => 'Tracks',
    null => '#',
    final String text => text,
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
    this.headings = true,
    this.tailScrollbar,
    this.header,
    this.footer,
  });

  static const minimumItems = 30;

  /// A folder lists one row per line: about two screens of them on a TV.
  static const folderMinimumItems = 15;

  /// Phones: one hand scrubs a strip at the screen's edge, and the list
  /// needs the width more than the strip does.
  static bool _narrow(BuildContext context) =>
      MediaQuery.sizeOf(context).shortestSide < 600;

  /// What the index takes from the list's width: nothing on a phone, where
  /// it lies over the list's edge, shown while the list moves or it is in
  /// use.
  static double reservedWidth(BuildContext context) =>
      _narrow(context) ? 0 : _railWidth(context);

  /// Wide enough for the initial a remote enlarges, and on larger screens a
  /// full touch target.
  static double _railWidth(BuildContext context) {
    final active = math.max(
      36.0,
      MediaQuery.textScalerOf(context).scale(24) * 1.4,
    );
    return _narrow(context) ? active : math.max(48, active + 8);
  }

  final List<AlphabetSection> sections;
  final int count;
  final int columns;
  final AlphabetRowBuilder buildRow;
  final Widget Function(Widget sliver) buildScroll;
  final ScrollController controller;
  final EdgeInsets railPadding;
  final ValueChanged<bool> loadIndex;
  final bool hasMore;

  /// Whether a list heads each letter; false runs on through them, under
  /// headings the rows carry themselves.
  final bool headings;

  /// Wraps the list in the thumb or scrollbar that serves a long run after
  /// the letters, [active] while the list is in that run.
  final Widget Function(Widget list, bool active)? tailScrollbar;
  final Widget? header;
  final Widget? footer;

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
  bool _waitingForNext = false;

  /// Where a finger scrubbing the index is, in this widget; null otherwise.
  final _touchAt = ValueNotifier<double?>(null);
  bool _touching = false;
  bool _scrubbing = false;

  /// On a phone, as of the last build: the index lies over the list, and
  /// [_reveal] says whether it shows.
  bool _overlaid = false;
  late final _reveal = ScrollReveal(vsync: this);

  /// The list is in the run after the letters, which [AlphabeticalList.tailScrollbar]
  /// then serves; kept across its wrapper coming and going.
  final _inTail = ValueNotifier(false);
  final _scrollKey = GlobalKey();

  /// Pointers down on the list, its thumb or scrollbar included.
  final _pressed = <int>{};

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
    FocusManager.instance.addHighlightModeListener(_highlightModeChanged);
    _current.addListener(_syncTail);
    _scheduleSync();
  }

  void _highlightModeChanged(FocusHighlightMode _) {
    if (!mounted || !_rail.hasFocus) return;
    setState(() {});
    _showWhileDriven();
    _syncTail();
  }

  void _onScroll() {
    _scheduleSync();
    if (_overlaid && !_inTail.value) {
      _reveal.show();
      _restSoon();
    }
  }

  /// On a phone, where the thumb would lie over the index, the index steps
  /// aside for it unless in use. A hand on the list keeps either until let
  /// go, so neither is pulled from under it.
  void _syncTail() {
    final sections = widget.sections;
    final inRun =
        sections.isNotEmpty &&
        sections.last.label == AlphabetSection.tracks &&
        _current.value >= sections.length - 1;
    final was = _inTail.value;
    final tail =
        widget.tailScrollbar != null &&
        (inRun || (was && _pressed.isNotEmpty)) &&
        !(_overlaid && (_driven || _scrubbing));
    _inTail.value = tail;
    if (!_overlaid) return;
    if (tail) {
      _reveal.hide();
    } else if (was) {
      _reveal.show();
      _restSoon();
    }
  }

  void _letGo(PointerEvent event) {
    _pressed.remove(event.pointer);
    if (_pressed.isEmpty) _syncTail();
  }

  void _restSoon() => _reveal.restSoon(() => _scrubbing || _driven);

  /// On a phone the index stays up while a remote or keyboard is on it.
  void _showWhileDriven() {
    if (!_overlaid) return;
    if (_driven) {
      _reveal.show();
    } else {
      _restSoon();
    }
  }

  /// A remote, keyboard or mouse is moving through the index, which then
  /// enlarges the selected initial. A finger covers it, so touch never does.
  bool get _driven =>
      _rail.hasFocus &&
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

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
    }
    _scheduleSync();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    FocusManager.instance.removeHighlightModeListener(_highlightModeChanged);
    _rail.dispose();
    _current.dispose();
    _inTail.dispose();
    _touchAt.dispose();
    _reveal.dispose();
    super.dispose();
  }

  // Use measured section offsets, including variable-height rows, grid
  // wrapping and the collapsed header. There is no average row height.
  double? _offset(AlphabetSection section) {
    final render = section.anchor.currentContext?.findRenderObject();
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
      if (_rail.hasFocus && !_pointerScrolling) {
        if (_waitingForNext && _selected + 1 < widget.sections.length) {
          _jump(_selected + 1);
        } else if (!widget.hasMore) {
          _waitingForNext = false;
        }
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

  void _jump(int i) {
    _pointerScrolling = false;
    _waitingForNext = false;
    final section = widget.sections[i];
    _current.value = i;
    void align() {
      if (!widget.controller.hasClients) return;
      final offset = _offset(section);
      if (offset == null) return;
      final pos = widget.controller.position;
      final target = offset.clamp(pos.minScrollExtent, pos.maxScrollExtent);
      if ((pos.pixels - target).abs() > .5) pos.jumpTo(target);
    }

    align();
    // A distant lazy sliver refines its extent when it enters the viewport.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _rail.hasFocus &&
          i < widget.sections.length &&
          identical(widget.sections[_selected], section)) {
        align();
      }
    });
  }

  void _enterSection() {
    final section = widget.sections[_selected];
    _jump(_selected);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_rail.hasFocus) return;
      final context = section.firstItem.currentContext;
      if (context == null) return;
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

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_selected + 1 < widget.sections.length) {
        _jump(_selected + 1);
      } else {
        _waitingForNext = widget.hasMore;
      }
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _jump(math.max(_first, _selected - 1));
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _enterSection();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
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
    _overlaid = AlphabeticalList._narrow(context);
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
    for (var i = 0; i < sections.length; i++) {
      final section = sections[i];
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
        SliverList.builder(
          itemCount: to - from,
          itemBuilder: (context, row) {
            final first = (from + row) * columns;
            return widget.buildRow(
              context,
              first,
              math.min(widget.count, first + columns),
              heading != null ? row == 0 : from + row == 0,
              _item,
            );
          },
        ),
      );
    }
    if (widget.footer != null) {
      slivers.add(SliverToBoxAdapter(child: widget.footer));
    }
    // Outside the tail's thumb, so holding it counts as a hand on the list.
    final scroll = Listener(
      onPointerDown: (event) {
        _pointerScrolling = true;
        _pressed.add(event.pointer);
      },
      onPointerUp: _letGo,
      onPointerCancel: _letGo,
      onPointerSignal: (_) => _pointerScrolling = true,
      child: ValueListenableBuilder<bool>(
        valueListenable: _inTail,
        child: KeyedSubtree(
          key: _scrollKey,
          child: widget.buildScroll(SliverMainAxisGroup(slivers: slivers)),
        ),
        builder: (context, active, list) =>
            widget.tailScrollbar?.call(list!, active) ?? list!,
      ),
    );
    final rail = Focus(
      focusNode: _rail,
      onKeyEvent: _handleKey,
      onFocusChange: (focused) {
        _pointerScrolling = false;
        _waitingForNext = false;
        widget.loadIndex(focused);
        if (!mounted) return;
        setState(() {});
        _showWhileDriven();
        _syncTail();
      },
      child: ValueListenableBuilder<int>(
        valueListenable: _current,
        builder: (context, _, _) => _buildRail(context),
      ),
    );
    final list = _overlaid
        ? Stack(
            fit: StackFit.expand,
            children: [
              Actions(
                actions: {DirectionalFocusIntent: _rightToIndex},
                child: scroll,
              ),
              Positioned(
                top: widget.railPadding.top,
                bottom: widget.railPadding.bottom,
                right: widget.railPadding.right,
                child: ListenableBuilder(
                  listenable: _reveal.opacity,
                  child: rail,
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
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: scroll),
              Padding(padding: widget.railPadding, child: rail),
            ],
          );
    return LayoutBuilder(
      builder: (context, bounds) => Stack(
        fit: StackFit.expand,
        children: [
          list,
          ListenableBuilder(
            listenable: Listenable.merge([_touchAt, _current]),
            builder: (context, _) => _bubble(context, bounds.maxHeight),
          ),
        ],
      ),
    );
  }

  Widget _bubble(BuildContext context, double height) {
    final y = _touchAt.value;
    if (y == null || widget.sections.isEmpty) return const SizedBox.shrink();
    return Positioned(
      right:
          widget.railPadding.right + AlphabeticalList._railWidth(context) + 8,
      top: (y - ScrubBubble.size / 2).clamp(
        0.0,
        math.max(0.0, height - ScrubBubble.size),
      ),
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: switch (widget.sections[_selected].label) {
            AlphabetSection.tracks => const ScrubBubble.icon(_tracksIcon),
            final label => ScrubBubble(label ?? '#'),
          },
        ),
      ),
    );
  }

  void _selectLetter(int index) {
    _rail.requestFocus();
    _jump(index);
  }

  Widget _buildRail(BuildContext context) {
    final selected = _selected;
    final scaler = MediaQuery.textScalerOf(context);
    final narrow = AlphabeticalList._narrow(context);
    final restSize = narrow ? 12.0 : 14.0;
    final slot = math.max(22.0, scaler.scale(restSize) * 1.4);
    final activeSlot = math.max(36.0, scaler.scale(24) * 1.4);
    final driven = _driven;
    return Semantics(
      label: 'Alphabet index',
      value: AlphabetSection.spoken(widget.sections[selected].label),
      onIncrease: selected + 1 < widget.sections.length
          ? () => _selectLetter(selected + 1)
          : null,
      increasedValue: selected + 1 < widget.sections.length
          ? AlphabetSection.spoken(widget.sections[selected + 1].label)
          : null,
      onDecrease: selected > _first ? () => _selectLetter(selected - 1) : null,
      decreasedValue: selected > _first
          ? AlphabetSection.spoken(widget.sections[selected - 1].label)
          : null,
      child: SizedBox(
        width: AlphabeticalList._railWidth(context),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final more =
                widget.hasMore && bounds.maxHeight >= activeSlot + slot;
            final height = bounds.maxHeight - (more ? slot : 0);
            final first = _first;
            final count = widget.sections.length - first;
            final compact = narrow || count * slot + activeSlot - slot > height;
            double fontSize(int i) => switch ((i - selected).abs()) {
              _ when !driven => restSize,
              0 => 24,
              1 when compact => 20,
              2 when compact => 17,
              _ => restSize,
            };

            // Reserve room for the magnified neighborhood. On short screens
            // the distant letters share the rest of the track. Both ends stay
            // reachable in one continuous stroke, even at large text scales.
            final sizes = [
              for (var i = first; i < widget.sections.length; i++) fontSize(i),
            ];
            final natural = [
              for (final size in sizes)
                size == 24
                    ? activeSlot
                    : math.max(slot, scaler.scale(size) * 1.4),
            ];
            var magnifiedHeight = 0.0;
            var otherCount = 0;
            for (var i = 0; i < count; i++) {
              if (sizes[i] == restSize) {
                otherCount++;
              } else {
                magnifiedHeight += natural[i];
              }
            }
            final otherExtent = otherCount == 0
                ? 0.0
                : ((height - magnifiedHeight) / otherCount).clamp(
                    math.min(slot, height / (count * 2)),
                    slot,
                  );
            final magnifiedScale =
                ((height - otherCount * otherExtent) / magnifiedHeight).clamp(
                  0.0,
                  1.0,
                );
            // When distant initials get too close to read, label a run with
            // one representative. Its immediate neighbors expand into
            // individual targets as soon as the pointer reaches it.
            final stride = otherExtent > 0
                ? (scaler.scale(restSize) * 1.15 / otherExtent).ceil()
                : 1;
            final stops = <({int label, double height, double end})>[];
            var extent = 0.0;
            // Where the list is stays named even when no initial is enlarged.
            bool runs(int i) => sizes[i] == restSize && i != selected - first;
            for (var n = 0; n < count;) {
              var last = n;
              while (last + 1 < count &&
                  last - n + 1 < stride &&
                  runs(n) &&
                  runs(last + 1)) {
                last++;
              }
              final label = n == 0
                  ? n
                  : last == count - 1
                  ? last
                  : (n + last) ~/ 2;
              final cellHeight =
                  (sizes[n] == restSize
                          ? otherExtent * (last - n + 1)
                          : natural[n] * magnifiedScale)
                      .toDouble();
              extent += cellHeight;
              stops.add((label: label, height: cellHeight, end: extent));
              n = last + 1;
            }
            final top = (height - extent) / 2;

            void scrub(double y, {bool starting = false}) {
              if (widget.sections.isEmpty) return;
              _rail.requestFocus();
              final local = y - top;
              if (starting &&
                  more &&
                  local >= extent &&
                  local < extent + slot) {
                return;
              }
              final target = stops.firstWhere(
                (stop) => local < stop.end,
                orElse: () => stops.last,
              );
              final i = (first + target.label).clamp(
                _first,
                widget.sections.length - 1,
              );
              if (starting || i != _selected) _jump(i);
              if (_touching) {
                // Off either end, stay beside the initial the finger reached.
                _touchAt.value =
                    widget.railPadding.top +
                    y.clamp(
                      top + stops.first.height / 2,
                      top + extent - stops.last.height / 2,
                    );
              }
            }

            void lift() {
              _touchAt.value = null;
              _scrubbing = false;
              if (narrow) _restSoon();
              _syncTail();
            }

            final letters = Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final stop in stops)
                  SizedBox(
                    height: stop.height,
                    width: double.infinity,
                    child: _railLetter(first + stop.label, sizes[stop.label]),
                  ),
                if (more)
                  Semantics(
                    button: true,
                    onTap: _rail.requestFocus,
                    child: SizedBox(
                      height: slot,
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '…',
                          semanticsLabel: 'More letters',
                          style: TextStyle(color: KalinkaColors.textSecondary),
                        ),
                      ),
                    ),
                  ),
              ],
            );

            // Inside the detector, so it learns the kind before onDown.
            Widget kindOf(Widget child) => Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (event) => _touching = switch (event.kind) {
                PointerDeviceKind.touch ||
                PointerDeviceKind.stylus ||
                PointerDeviceKind.invertedStylus => true,
                _ => false,
              },
              child: child,
            );

            // Keep the detector fixed on the whole gutter. Loading another
            // page can move or expand the strip during the same gesture.
            return GestureDetector(
              // Over a phone's list only the band holding the letters takes
              // a touch: the rows above and below it keep theirs.
              behavior: narrow
                  ? HitTestBehavior.deferToChild
                  : HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onVerticalDragDown: (d) {
                _scrubbing = true;
                _syncTail();
                if (narrow) _reveal.show();
                scrub(d.localPosition.dy, starting: true);
              },
              onVerticalDragStart: (d) => scrub(d.localPosition.dy),
              onVerticalDragUpdate: (d) => scrub(d.localPosition.dy),
              onVerticalDragEnd: (_) => lift(),
              onVerticalDragCancel: lift,
              child: narrow
                  ? Align(
                      alignment: Alignment.centerRight,
                      child: kindOf(
                        SizedBox(
                          width: double.infinity,
                          child: Align(
                            alignment: Alignment.centerRight,
                            heightFactor: 1,
                            // Over the list, a backing keeps them readable.
                            child: Container(
                              width: driven
                                  ? null
                                  : math.max(24.0, scaler.scale(restSize) * 2),
                              margin: EdgeInsets.only(right: driven ? 0 : 4),
                              decoration: BoxDecoration(
                                color: KalinkaColors.surfaceElevated.withValues(
                                  alpha: 0.9,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: letters,
                            ),
                          ),
                        ),
                      ),
                    )
                  : kindOf(
                      Align(alignment: Alignment.centerRight, child: letters),
                    ),
            );
          },
        ),
      ),
    );
  }

  Widget _railLetter(int index, double fontSize) {
    final active = index == _selected;
    final label = widget.sections[index].label ?? '#';
    final color = active
        ? KalinkaColors.textPrimary
        : KalinkaColors.textSecondary;
    // Tracking only pushes a lone initial off the centre of its slot.
    final style = KalinkaTextStyles.sectionLabel.copyWith(
      letterSpacing: 0,
      color: color,
    );
    return Semantics(
      button: true,
      selected: active,
      label: AlphabetSection.spoken(label),
      excludeSemantics: true,
      onTap: () => _selectLetter(index),
      child: Container(
        alignment: Alignment.center,
        decoration: active && _driven
            ? BoxDecoration(
                color: KalinkaColors.surfaceOverlay,
                border: Border.all(color: KalinkaColors.textPrimary, width: 2),
                borderRadius: BorderRadius.circular(8),
              )
            : null,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: TweenAnimationBuilder<double>(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 90),
            tween: Tween(end: fontSize),
            builder: (_, size, _) => label == AlphabetSection.tracks
                ? Icon(_tracksIcon, size: size, color: color)
                : Text(label, style: style.copyWith(fontSize: size)),
          ),
        ),
      ),
    );
  }
}

const _tracksIcon = Icons.music_note_rounded;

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
