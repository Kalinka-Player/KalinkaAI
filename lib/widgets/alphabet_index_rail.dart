import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'alphabet_index_layout.dart';
import 'scrub_bubble.dart';

enum AlphabetIndexMode { automatic, touch, mouse, focus }

/// One addressable group. [id] survives appends and need not be a string.
/// The same glyph can stand for different groups in different scripts.
@immutable
class AlphabetIndexEntry {
  const AlphabetIndexEntry({
    required this.id,
    required this.semanticLabel,
    this.label,
    this.icon,
    this.locale,
  }) : assert((label == null) != (icon == null));

  final Object id;
  final String semanticLabel;
  final String? label;
  final IconData? icon;
  final Locale? locale;
}

/// A vertical index for an ordered, non-empty snapshot of loaded groups.
/// Indices passed to callbacks refer to the latest [entries]. The caller
/// owns the scroll position, focus transfer into content, paging and when
/// the strip shows.
class AlphabetIndexRail extends StatefulWidget {
  const AlphabetIndexRail({
    super.key,
    required this.entries,
    required this.activeIndex,
    required this.onSelect,
    required this.onActivate,
    this.focusNode,
    this.onInteractionChanged,
    this.onLoadMore,
    this.onCancelStep,
    this.onScroll,
    this.hasMore = false,
    this.loading = false,
    this.loadFailed = false,
    this.insets = EdgeInsets.zero,
    this.mode = AlphabetIndexMode.automatic,
  });

  final List<AlphabetIndexEntry> entries;
  final int activeIndex;
  final ValueChanged<int> onSelect;
  final ValueChanged<int> onActivate;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onInteractionChanged;

  /// True for a forward step beyond the last group, false for the more tile.
  final ValueChanged<bool>? onLoadMore;

  /// An Up at the first group can supersede a pending Down even when
  /// there is only one loaded group.
  final VoidCallback? onCancelStep;

  /// A wheel or trackpad over the strip, which scrolls the list beneath.
  final ValueChanged<double>? onScroll;
  final bool hasMore;
  final bool loading;
  final bool loadFailed;
  final EdgeInsets insets;
  final AlphabetIndexMode mode;

  /// The narrow face, inside a strip wide enough for a finger.
  static double faceWidth(TextScaler scaler) =>
      math.max(32, scaler.scale(18) + 6);
  static double width(TextScaler scaler) => faceWidth(scaler) + 4 + lane;

  /// Left clear at the outer edge, where the list's own thumb or scrollbar
  /// stays in reach beside the face.
  static const lane = 14.0;

  /// How long the selected group and its neighbours stay enlarged after use.
  static const magnifyHold = Duration(seconds: 2);

  /// Label sizes by distance from the selected group while magnified.
  static const magnifiedSizes = [22.0, 17.0, 15.0];
  static const restingSize = 13.0;

  @override
  State<AlphabetIndexRail> createState() => _AlphabetIndexRailState();
}

class _Scrub {
  _Scrub(this.pointer, this.entries, this.layout, this.origin, this.initial)
    : index = initial;

  final int pointer;
  final List<AlphabetIndexEntry> entries;
  final AlphabetIndexLayout layout;
  final Offset origin;
  final int initial;
  int index;
  double? fineY;

  int target(Offset point) {
    // In a very dense index even adjacent pixels can skip groups. Pull
    // left and each three pixels of travel now advance just one group.
    if (layout.count > layout.step * layout.indices.length && point.dx < -72) {
      fineY ??= point.dy;
      final delta = (point.dy - fineY!) ~/ 3;
      fineY = fineY! + delta * 3;
      return (index + delta).clamp(0, entries.length - 1);
    }
    fineY = null;
    if ((point.dy - origin.dy).abs() < 3 && index == initial) return index;
    return layout.at(point.dy);
  }
}

class _AlphabetIndexRailState extends State<AlphabetIndexRail>
    with SingleTickerProviderStateMixin {
  final _ownFocus = FocusNode(debugLabel: 'Alphabet index');
  FocusNode get _node => widget.focusNode ?? _ownFocus;

  // Labels grow where they rest, so what is under the pointer stays there.
  late final _magnify = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 155),
  );
  bool _magnified = false;
  Timer? _magnifyTimer;
  Timer? _afterTouch;
  bool _pointerFocus = false;
  bool _interacting = false;
  bool _enabled = true;
  int? _hover;
  _Scrub? _scrub;
  late int _cursor = widget.activeIndex;
  late AlphabetIndexMode _mode = widget.mode == AlphabetIndexMode.automatic
      ? AlphabetIndexMode.touch
      : widget.mode;
  bool get _touch => _mode == AlphabetIndexMode.touch;
  bool get _focus => _mode == AlphabetIndexMode.focus;
  bool get _mouse => _mode == AlphabetIndexMode.mouse;
  bool get _reduce => MediaQuery.disableAnimationsOf(context);

  @override
  void didUpdateWidget(AlphabetIndexRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    _cursor = widget.activeIndex;
    if (widget.entries != oldWidget.entries) {
      if (_hover case final i?) {
        _hover = _resolve(oldWidget.entries, i);
      }
      final scrub = _scrub;
      if (scrub != null && _resolve(scrub.entries, scrub.index) == null) {
        _scrub = null;
        _shrink(animate: false);
      }
      if (_interacting) _syncInteractionAfterBuild();
    }
    if (_scrub == null && oldWidget.mode != widget.mode) {
      _switchTo(widget.mode);
    }
  }

  // The common append case is O(1), including while a gesture is in flight.
  int? _resolve(List<AlphabetIndexEntry> snapshot, int index) {
    final id = snapshot[index].id;
    if (index < widget.entries.length && widget.entries[index].id == id) {
      return index;
    }
    final next = widget.entries.indexWhere((entry) => entry.id == id);
    return next < 0 ? null : next;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled = TickerMode.valuesOf(context).enabled;
    if (!_enabled) {
      _scrub = null;
      _shrink(animate: false);
    }
    _syncInteractionAfterBuild();
  }

  @override
  void dispose() {
    _magnifyTimer?.cancel();
    _afterTouch?.cancel();
    _magnify.dispose();
    _ownFocus.dispose();
    super.dispose();
  }

  // Keeps input ownership, keyboard focus and the selection.
  void _shrink({bool animate = true}) {
    _magnifyTimer?.cancel();
    _magnified = false;
    if (animate && !_reduce) {
      _magnify.reverse();
    } else {
      _magnify.value = 0;
    }
  }

  void _switchTo(AlphabetIndexMode mode) {
    if (_scrub != null) return;
    final next = widget.mode == AlphabetIndexMode.automatic
        ? mode
        : widget.mode;
    if (_mode == next || next == AlphabetIndexMode.automatic) return;
    _mode = next;
    _hover = null;
  }

  /// A press, drag or key magnifies. Hovering doesn't.
  void _use(AlphabetIndexMode mode) {
    _switchTo(mode);
    _magnified = true;
    if (_reduce) {
      _magnify.value = 1;
    } else {
      _magnify.forward();
    }
    _holdMagnifier();
  }

  void _holdMagnifier() {
    _magnifyTimer?.cancel();
    _magnifyTimer = Timer(AlphabetIndexRail.magnifyHold, () {
      if (!mounted || _scrub != null) return;
      setState(_shrink);
      _notifyInteraction();
    });
  }

  /// In use while pressed, magnified or keyboard focused. A resting mouse
  /// over the strip doesn't count, so it never holds the strip over the
  /// content.
  void _notifyInteraction() {
    final active =
        _enabled &&
        (_scrub != null || _magnified || (_focus && _node.hasFocus));
    if (_interacting == active) return;
    _interacting = active;
    widget.onInteractionChanged?.call(active);
  }

  void _syncInteractionAfterBuild() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _notifyInteraction();
    });
  }

  void _requestFocus() {
    if (_node.hasFocus) return;
    _pointerFocus = true;
    _node.requestFocus();
  }

  void _focusChanged(bool focused) {
    if (!mounted) return;
    setState(() {
      if (focused && !_pointerFocus) _use(AlphabetIndexMode.focus);
      _pointerFocus = false;
    });
    _notifyInteraction();
  }

  void _select(int index) {
    _cursor = index;
    widget.onSelect(index);
  }

  void _step(int delta) {
    final next = _cursor + delta;
    if (next >= widget.entries.length) {
      if (widget.hasMore) widget.onLoadMore?.call(true);
    } else if (next >= 0) {
      _select(next);
    } else {
      widget.onCancelStep?.call();
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final step =
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp;
    final activate =
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.escape;
    if (!step && !activate) return KeyEventResult.ignored;
    if (_scrub != null) return KeyEventResult.handled;
    setState(() => _use(AlphabetIndexMode.focus));
    _notifyInteraction();
    if (step) {
      _step(key == LogicalKeyboardKey.arrowDown ? 1 : -1);
    } else if (event is KeyDownEvent) {
      widget.onActivate(_cursor);
    }
    return KeyEventResult.handled;
  }

  /// A press elsewhere ends the use, and a finger there sets the mode.
  void _outside(PointerDownEvent event) {
    if (_scrub != null || !_enabled) return;
    final touch = event.kind != PointerDeviceKind.mouse;
    if (!_magnified && (!touch || _touch)) return;
    setState(() {
      _shrink();
      if (touch) _switchTo(AlphabetIndexMode.touch);
    });
    _notifyInteraction();
  }

  void _down(
    PointerDownEvent event,
    AlphabetIndexLayout layout,
    List<int> shown,
  ) {
    if (_scrub != null ||
        event.synthesized ||
        event.buttons != kPrimaryButton) {
      return;
    }
    final y = event.localPosition.dy;
    _requestFocus();
    if (layout.more > 0 && y >= layout.bottom) {
      widget.onLoadMore?.call(false);
      return;
    }
    var index = layout.at(y);
    // A press on a painted label wins over interpolation, including the
    // label temporarily substituted under a hovering mouse.
    final slot = ((y - layout.top) / layout.step).floor().clamp(
      0,
      shown.length - 1,
    );
    if ((layout.center(slot) - y).abs() < 6) index = shown[slot];
    setState(() {
      _use(
        event.kind == PointerDeviceKind.mouse
            ? AlphabetIndexMode.mouse
            : AlphabetIndexMode.touch,
      );
      _scrub = _Scrub(
        event.pointer,
        widget.entries,
        layout,
        event.localPosition,
        index,
      );
      _hover = _mouse ? index : null;
    });
    _notifyInteraction();
    _select(index);
  }

  void _move(PointerMoveEvent event) {
    final scrub = _scrub;
    if (scrub == null || scrub.pointer != event.pointer) return;
    final next = scrub.target(event.localPosition);
    if (next == scrub.index) return;
    final latest = _resolve(scrub.entries, next);
    if (latest == null) return;
    setState(() {
      scrub.index = next;
      _hover = _mouse ? latest : null;
    });
    _select(latest);
  }

  void _release(PointerEvent event) {
    final scrub = _scrub;
    if (scrub == null || event.pointer != scrub.pointer) return;
    setState(() {
      _scrub = null;
      _hover = null;
      if (_touch) {
        _afterTouch?.cancel();
        _afterTouch = Timer(
          const Duration(milliseconds: 400),
          () => _afterTouch = null,
        );
      }
      _switchTo(widget.mode);
      if (event is PointerCancelEvent) {
        _shrink();
      } else if (_magnified) {
        _holdMagnifier();
      }
    });
    final latest = _resolve(scrub.entries, scrub.index);
    if (event is PointerUpEvent && latest != null && latest != _cursor) {
      _select(latest);
    }
    _notifyInteraction();
  }

  void _hoverAt(PointerHoverEvent event, AlphabetIndexLayout layout) {
    if (_scrub != null ||
        event.kind != PointerDeviceKind.mouse ||
        event.synthesized ||
        _afterTouch != null ||
        (_focus && _node.hasFocus && event.delta.distance < 3)) {
      return;
    }
    final y = event.localPosition.dy;
    final wasMouse = _mouse;
    _switchTo(AlphabetIndexMode.mouse);
    if (!_mouse) return;
    final next = y < layout.top || y >= layout.bottom ? null : layout.at(y);
    if (wasMouse && next == _hover) return;
    setState(() => _hover = next);
    _notifyInteraction();
  }

  void _exit(PointerExitEvent event) {
    if (_scrub != null || _hover == null) return;
    setState(() => _hover = null);
    _notifyInteraction();
  }

  void _signal(PointerSignalEvent signal) {
    final scroll = widget.onScroll;
    if (scroll == null ||
        signal is! PointerScrollEvent ||
        signal.scrollDelta.dy == 0) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(signal, (_) {
      scroll(signal.scrollDelta.dy);
    });
  }

  AlphabetIndexLayout _layout(double height, int active) {
    final size = MediaQuery.textScalerOf(context)
        .scale(AlphabetIndexRail.restingSize);
    return AlphabetIndexLayout(
      count: widget.entries.length,
      height: height,
      slotHeight: math.max(21, size * 1.5),
      active: active,
      hasMore: widget.hasMore,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final width = AlphabetIndexRail.width(scaler);
    final scrub = _scrub;
    final entries = scrub?.entries ?? widget.entries;
    final current = scrub?.index ?? _cursor;
    final more = current + 1 < entries.length;
    return Padding(
      padding: widget.insets,
      child: Focus(
        focusNode: _node,
        onFocusChange: _focusChanged,
        onKeyEvent: _handleKey,
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          label: 'Alphabet index',
          value: entries[current].semanticLabel,
          increasedValue: more
              ? entries[current + 1].semanticLabel
              : widget.hasMore
              ? 'More letters'
              : null,
          decreasedValue: current > 0
              ? entries[current - 1].semanticLabel
              : null,
          onIncrease: more || widget.hasMore ? () => _step(1) : null,
          onDecrease: current > 0 ? () => _step(-1) : null,
          onTap: () {
            _requestFocus();
            widget.onActivate(_cursor);
          },
          child: SizedBox(
            width: width,
            child: LayoutBuilder(
              builder: (context, bounds) {
                final layout =
                    scrub?.layout ?? _layout(bounds.maxHeight, current);
                if (layout.step <= 0) return const SizedBox.shrink();
                final shown = layout.visible(
                  current,
                  scrub == null ? _hover : null,
                );
                return TapRegion(
                  onTapOutside: _outside,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    hitTestBehavior: HitTestBehavior.deferToChild,
                    onHover: (event) => _hoverAt(event, layout),
                    onExit: _exit,
                    child: Listener(
                      onPointerDown: (event) => _down(event, layout, shown),
                      onPointerMove: _move,
                      onPointerUp: _release,
                      onPointerCancel: _release,
                      onPointerSignal: _signal,
                      onPointerPanZoomUpdate: (event) =>
                          widget.onScroll?.call(-event.panDelta.dy),
                      child: RepaintBoundary(
                        child: AnimatedBuilder(
                          animation: _magnify,
                          builder: (context, _) => _paintRail(
                            layout,
                            entries,
                            current,
                            shown,
                            width,
                            scaler,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _paintRail(
    AlphabetIndexLayout layout,
    List<AlphabetIndexEntry> entries,
    int current,
    List<int> shown,
    double width,
    TextScaler scaler,
  ) {
    const sizes = AlphabetIndexRail.magnifiedSizes;
    const resting = AlphabetIndexRail.restingSize;
    final magnify = Curves.easeOutCubic.transform(_magnify.value);
    final face = AlphabetIndexRail.faceWidth(scaler);
    // Touch targets run from the inner edge to the lane.
    final reach = width - AlphabetIndexRail.lane;
    final inset = reach - face;
    final selectedSlot = shown.indexOf(current);
    final scrub = _scrub;

    Widget glyph(int slot, int index) {
      final active = index == current;
      final distance = selectedSlot < 0
          ? sizes.length
          : (slot - selectedSlot).abs();
      final size = lerpDouble(
        resting,
        distance < sizes.length ? sizes[distance] : resting,
        magnify,
      )!;
      final entry = entries[index];
      final hovered = _mouse && _hover == index;
      final focused = _focus && _node.hasFocus && active;
      final pressed = _mouse && scrub != null && active;
      final color = active || hovered
          ? KalinkaColors.textPrimary
          : KalinkaColors.textSectionLabel;
      final scaled = scaler.scale(size);
      final boxWidth = math.max(face - 4, scaled * 1.2);
      final boxHeight = math.max(layout.step * .94, scaled * 1.2);
      final decoration = BoxDecoration(
        borderRadius: BorderRadius.circular(lerpDouble(7, 10, magnify)!),
        color: pressed
            ? KalinkaColors.borderDefault
            : active
            ? KalinkaColors.surfaceOverlay
            : hovered
            ? KalinkaColors.surfaceElevated
            : null,
        border: focused
            ? Border.all(color: KalinkaColors.textPrimary, width: 2)
            : null,
      );
      final symbol = entry.icon != null
          ? Icon(entry.icon, size: scaled, color: color)
          : Text(
              entry.label!,
              locale: entry.locale,
              maxLines: 1,
              style: KalinkaTextStyles.showMoreLabel.copyWith(
                fontSize: size,
                height: 1.1,
                letterSpacing: 0,
                color: color,
                fontFamilyFallback: ScrubBubble.fontFallback,
              ),
            );

      // The label grows where it rests, kept inside the strip at its ends.
      // Its slot, semantics and hit target keep their size, leaving the
      // content beside the strip interactive.
      final center = layout.center(slot);
      final nudge =
          center.clamp(
            boxHeight / 2,
            math.max(boxHeight / 2, layout.height - boxHeight / 2),
          ) -
          center;
      return Positioned(
        key: ValueKey(entry.id),
        top: center - layout.step / 2,
        height: layout.step,
        left: 0,
        width: reach,
        child: Semantics(
          button: true,
          selected: active,
          label: entry.semanticLabel,
          excludeSemantics: true,
          onTap: () {
            _requestFocus();
            _select(index);
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            child: IgnorePointer(
              child: Transform.translate(
                offset: Offset(inset / 2, nudge),
                child: OverflowBox(
                  minWidth: boxWidth,
                  maxWidth: boxWidth,
                  minHeight: boxHeight,
                  maxHeight: boxHeight,
                  child: DecoratedBox(
                    decoration: decoration,
                    child: Center(
                      child: FittedBox(fit: BoxFit.scaleDown, child: symbol),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // A thumb covers what it presses and what is level with it, so the group
    // shows above and beside it.
    Widget? bubble;
    if (scrub != null && _touch) {
      final entry = entries[current];
      bubble = Positioned(
        key: const ValueKey('alphabet-bubble'),
        right: width + 20,
        top: (scrub.layout.yFor(current) - ScrubBubble.size - 12).clamp(
          0.0,
          math.max(0.0, layout.height - ScrubBubble.size),
        ),
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: entry.icon != null
                ? ScrubBubble.icon(entry.icon!)
                : ScrubBubble(entry.label!, locale: entry.locale),
          ),
        ),
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        Positioned(
          top: layout.top,
          height: layout.bottom + layout.more - layout.top,
          left: inset,
          width: face,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: KalinkaColors.surfaceRaised.withValues(alpha: .94),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        // The selected group paints over the neighbours it outgrows.
        for (final (slot, index) in shown.indexed)
          if (index != current) glyph(slot, index),
        if (selectedSlot >= 0) glyph(selectedSlot, current),
        if (layout.more > 0)
          Positioned(
            top: layout.bottom,
            left: inset,
            width: face,
            height: layout.more,
            child: Semantics(
              button: true,
              label: widget.loadFailed
                  ? 'Retry'
                  : widget.loading
                  ? 'Loading'
                  : 'More letters',
              excludeSemantics: true,
              onTap: () => widget.onLoadMore?.call(false),
              child: Listener(
                behavior: HitTestBehavior.opaque,
                child: Center(
                  child: Icon(
                    widget.loadFailed
                        ? Icons.refresh_rounded
                        : Icons.more_horiz_rounded,
                    size: 16,
                    color: KalinkaColors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ?bubble,
      ],
    );
  }
}
