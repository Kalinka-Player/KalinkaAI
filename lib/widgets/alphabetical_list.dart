import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'scrub_bubble.dart';
import 'shelf_heading.dart';

/// One contiguous run in server order. The anchors point into the *same*
/// viewport as the catalog header, including its pinned toolbar.
class AlphabetSection {
  AlphabetSection(this.start, this.label);
  final int start;
  final String? label;
  final heading = GlobalKey();
  final firstRow = GlobalKey();
}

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
    this.header,
    this.footer,
  });

  static const minimumItems = 30;

  /// Phones: one hand scrubs a strip at the screen's edge, and the list
  /// needs the width more than the strip does.
  static bool _narrow(BuildContext context) =>
      MediaQuery.sizeOf(context).shortestSide < 600;

  /// Wide enough for the initial a remote enlarges, and on larger screens a
  /// full touch target.
  static double railWidth(BuildContext context) {
    final active = math.max(
      36.0,
      MediaQuery.textScalerOf(context).scale(24) * 1.4,
    );
    return _narrow(context) ? active : math.max(48, active + 8);
  }

  final List<AlphabetSection> sections;
  final int count;
  final int columns;
  final Widget Function(BuildContext, int start, int end, bool sectionStart)
  buildRow;
  final Widget Function(Widget sliver) buildScroll;
  final ScrollController controller;
  final EdgeInsets railPadding;
  final ValueChanged<bool> loadIndex;
  final bool hasMore;
  final Widget? header;
  final Widget? footer;

  @override
  State<AlphabeticalList> createState() => _AlphabeticalListState();
}

class _AlphabeticalListState extends State<AlphabeticalList> {
  final _rail = FocusNode(debugLabel: 'Alphabet index');
  final _current = ValueNotifier(0);
  bool _syncScheduled = false;
  AlphabetSection? _focusedSection;
  bool _pointerScrolling = false;
  bool _waitingForNext = false;

  /// Where a finger scrubbing the index is, in this widget; null otherwise.
  final _touchAt = ValueNotifier<double?>(null);
  bool _touching = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scheduleSync);
    FocusManager.instance.addHighlightModeListener(_highlightModeChanged);
    _scheduleSync();
  }

  void _highlightModeChanged(FocusHighlightMode _) {
    if (mounted && _rail.hasFocus) setState(() {});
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
      old.controller.removeListener(_scheduleSync);
      widget.controller.addListener(_scheduleSync);
    }
    _scheduleSync();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scheduleSync);
    FocusManager.instance.removeHighlightModeListener(_highlightModeChanged);
    _rail.dispose();
    _current.dispose();
    _touchAt.dispose();
    super.dispose();
  }

  // Use measured section offsets, including variable-height rows, grid
  // wrapping and the collapsed header. There is no average row height.
  double? _offset(AlphabetSection section) {
    final render = section.heading.currentContext?.findRenderObject();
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

  void _scheduleSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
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
      if (!_pointerScrolling && _focusedSection != null) {
        final focused = widget.sections.indexOf(_focusedSection!);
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
      final context = section.firstRow.currentContext;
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

  @override
  Widget build(BuildContext context) {
    final sections = widget.sections;
    final slivers = <Widget>[
      if (widget.header != null) SliverToBoxAdapter(child: widget.header),
    ];
    for (var i = 0; i < sections.length; i++) {
      final section = sections[i];
      final end = i + 1 < sections.length
          ? sections[i + 1].start
          : widget.count;
      if (section.label case final label?) {
        slivers.add(
          SliverToBoxAdapter(
            child: Padding(
              key: section.heading,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Semantics(
                header: true,
                child: ShelfHeading(title: label, showDivider: false),
              ),
            ),
          ),
        );
      }
      final sectionIndex = i;
      slivers.add(
        Focus(
          canRequestFocus: false,
          includeSemantics: false,
          onFocusChange: (focused) {
            if (focused && mounted) {
              _focusedSection = section;
              _pointerScrolling = false;
              _current.value = sectionIndex;
            } else if (_focusedSection == section) {
              _focusedSection = null;
            }
          },
          child: SliverList.builder(
            itemCount: ((end - section.start) / widget.columns).ceil(),
            itemBuilder: (context, row) {
              final first = section.start + row * widget.columns;
              final child = widget.buildRow(
                context,
                first,
                math.min(end, first + widget.columns),
                row == 0,
              );
              if (row != 0) return child;
              return Focus(
                canRequestFocus: false,
                child: Builder(key: section.firstRow, builder: (_) => child),
              );
            },
          ),
        ),
      );
    }
    if (widget.footer != null) {
      slivers.add(SliverToBoxAdapter(child: widget.footer));
    }
    final list = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Listener(
            onPointerDown: (_) => _pointerScrolling = true,
            onPointerSignal: (_) => _pointerScrolling = true,
            child: widget.buildScroll(SliverMainAxisGroup(slivers: slivers)),
          ),
        ),
        Padding(
          padding: widget.railPadding,
          child: Focus(
            focusNode: _rail,
            onKeyEvent: _handleKey,
            onFocusChange: (focused) {
              _pointerScrolling = false;
              _waitingForNext = false;
              widget.loadIndex(focused);
              if (mounted) setState(() {});
            },
            child: ValueListenableBuilder<int>(
              valueListenable: _current,
              builder: (context, _, _) => _buildRail(context),
            ),
          ),
        ),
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
      right: widget.railPadding.right + AlphabeticalList.railWidth(context) + 8,
      top: (y - ScrubBubble.size / 2).clamp(
        0.0,
        math.max(0.0, height - ScrubBubble.size),
      ),
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: ScrubBubble(widget.sections[_selected].label ?? '#'),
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
      value: widget.sections[selected].label,
      onIncrease: selected + 1 < widget.sections.length
          ? () => _selectLetter(selected + 1)
          : null,
      increasedValue: selected + 1 < widget.sections.length
          ? widget.sections[selected + 1].label
          : null,
      onDecrease: selected > _first ? () => _selectLetter(selected - 1) : null,
      decreasedValue: selected > _first
          ? widget.sections[selected - 1].label
          : null,
      child: SizedBox(
        width: AlphabeticalList.railWidth(context),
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

            void lift() => _touchAt.value = null;

            // Keep the detector fixed on the whole gutter. Loading another
            // page can move or expand the strip during the same gesture.
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onVerticalDragDown: (d) =>
                  scrub(d.localPosition.dy, starting: true),
              onVerticalDragStart: (d) => scrub(d.localPosition.dy),
              onVerticalDragUpdate: (d) => scrub(d.localPosition.dy),
              onVerticalDragEnd: (_) => lift(),
              onVerticalDragCancel: lift,
              // Inside the detector, so it learns the kind before onDown.
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (event) => _touching = switch (event.kind) {
                  PointerDeviceKind.touch ||
                  PointerDeviceKind.stylus ||
                  PointerDeviceKind.invertedStylus => true,
                  _ => false,
                },
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final stop in stops)
                      SizedBox(
                        height: stop.height,
                        width: double.infinity,
                        child: _railLetter(
                          first + stop.label,
                          sizes[stop.label],
                        ),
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
                              style: TextStyle(
                                color: KalinkaColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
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
    // Tracking only pushes a lone initial off the centre of its slot.
    final style = KalinkaTextStyles.sectionLabel.copyWith(
      letterSpacing: 0,
      color: active ? KalinkaColors.textPrimary : KalinkaColors.textSecondary,
    );
    return Semantics(
      button: true,
      selected: active,
      label: label,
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
            builder: (_, size, _) =>
                Text(label, style: style.copyWith(fontSize: size)),
          ),
        ),
      ),
    );
  }
}
