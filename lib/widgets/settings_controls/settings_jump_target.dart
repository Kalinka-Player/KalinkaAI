import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import 'settings_help_button.dart';

/// A setting reached from elsewhere in the page. Reveal the editor without
/// activating it, including when the setting was already in the viewport.
class SettingsJumpTarget extends StatefulWidget {
  const SettingsJumpTarget({super.key, required this.child});
  final Widget child;

  @override
  State<SettingsJumpTarget> createState() => SettingsJumpTargetState();
}

class SettingsJumpTargetState extends State<SettingsJumpTarget> {
  final _focus = FocusNode(skipTraversal: true);
  Timer? _highlight;

  void reveal() {
    final control = _focus.traversalDescendants
        .where(
          (node) =>
              node.context
                  ?.findAncestorWidgetOfExactType<SettingsHelpButton>() ==
              null,
        )
        .firstOrNull;
    (control ?? _focus).requestFocus();
    Scrollable.ensureVisible(
      context,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    Scrollable.ensureVisible(
      context,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
    _highlight?.cancel();
    setState(() {
      _highlight = Timer(SettingsHighlight.duration, () {
        setState(() => _highlight = null);
      });
    });
  }

  @override
  void dispose() {
    _highlight?.cancel();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    skipTraversal: true,
    includeSemantics: false,
    child: SettingsHighlight(active: _highlight != null, child: widget.child),
  );
}

/// A temporary outline shared by signal path shortcuts and Settings search.
/// Keep the decoration in the tree so changing it never moves a control or
/// replaces an editor with an unsaved draft.
class SettingsHighlight extends StatelessWidget {
  const SettingsHighlight({
    super.key,
    required this.active,
    required this.child,
    this.radius = 8,
    this.outset = EdgeInsets.zero,
  });
  static const duration = Duration(milliseconds: 1500);
  final bool active;
  final double radius;
  final EdgeInsets outset;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final outline = active
        ? BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: KalinkaColors.textPrimary, width: 2),
          )
        : const BoxDecoration();
    if (outset == EdgeInsets.zero) {
      return DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: outline,
        child: child,
      );
    }
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        child,
        if (active)
          Positioned(
            left: -outset.left,
            right: -outset.right,
            top: -outset.top,
            bottom: -outset.bottom,
            child: IgnorePointer(child: DecoratedBox(decoration: outline)),
          ),
      ],
    );
  }
}
