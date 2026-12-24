import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data_model/settings_destination.dart';
import 'settings_controls/settings_jump_target.dart';

/// A search selection can arrive before a page has its schema. Wait for the
/// matching row to be laid out and scroll once, without activating a control or
/// reparenting text fields that hold edits.
class SettingsSearchScope extends StatefulWidget {
  const SettingsSearchScope({
    super.key,
    required this.result,
    required this.child,
  });
  final SettingsSearchResult? result;
  final Widget child;

  @override
  State<SettingsSearchScope> createState() => _SettingsSearchScopeState();
}

class _SettingsSearchScopeState extends State<SettingsSearchScope> {
  SettingsSearchResult? _revealed;
  BuildContext? _highlighted;
  Timer? _clear;

  @override
  void didUpdateWidget(SettingsSearchScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.result != widget.result) {
      _clear?.cancel();
      _revealed = null;
      _highlighted = null;
    }
  }

  @override
  void dispose() {
    _clear?.cancel();
    super.dispose();
  }

  void reveal(BuildContext target) {
    final result = widget.result;
    if (result == null || result == _revealed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !target.mounted ||
          widget.result != result ||
          _revealed == result) {
        return;
      }
      _revealed = result;
      // Scroll just the owning pane. With a card taller than the viewport,
      // keep its heading visible instead of cutting off the top.
      final scroll = Scrollable.maybeOf(target, axis: Axis.vertical);
      if (scroll != null) {
        final box = target.findRenderObject()! as RenderBox;
        scroll.position.ensureVisible(
          box,
          alignment: box.size.height >= scroll.position.viewportDimension
              ? 0
              : .12,
        );
      }
      setState(() => _highlighted = target);
      _clear = Timer(SettingsHighlight.duration, () {
        setState(() => _highlighted = null);
      });
    });
  }

  @override
  Widget build(BuildContext context) => _Target(
    state: this,
    result: widget.result,
    highlighted: _highlighted,
    child: widget.child,
  );
}

class _Target extends InheritedModel<String> {
  const _Target({
    required this.state,
    required this.highlighted,
    required this.result,
    required super.child,
  });
  final _SettingsSearchScopeState state;
  final BuildContext? highlighted;
  final SettingsSearchResult? result;

  @override
  bool updateShouldNotify(_Target oldWidget) =>
      result != oldWidget.result || highlighted != oldWidget.highlighted;

  // Only the previous and next results need to repaint when the outline
  // appears or clears. All other rows, including text editors, stay put.
  @override
  bool updateShouldNotifyDependent(_Target oldWidget, Set<String> ids) =>
      ids.contains(oldWidget.result?.anchor) || ids.contains(result?.anchor);
}

class SettingsSearchAnchor extends StatelessWidget {
  const SettingsSearchAnchor(
    this.id, {
    super.key,
    required this.child,
    this.ready = true,
    this.radius = 8,
  }) : outset = EdgeInsets.zero;

  /// Standalone headings have no row padding of their own. Use the existing
  /// gutter around the text without moving the heading or the content below.
  const SettingsSearchAnchor.heading(
    this.id, {
    super.key,
    required this.child,
    this.outset = const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
  }) : ready = true,
       radius = 8;

  final EdgeInsets outset;
  final String id;
  final Widget child;
  final bool ready;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_Target>(
      aspect: id,
    );
    if (scope == null) return child;
    if (ready && scope.result?.anchor == id) scope.state.reveal(context);
    return SettingsHighlight(
      active: scope.highlighted == context,
      radius: radius,
      outset: outset,
      child: child,
    );
  }
}
