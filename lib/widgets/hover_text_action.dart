import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'keyboard/keyboard_activation.dart';

/// A textual action: mono caps, no fill, its colour lifting under the pointer.
///
/// The shape the app uses where an action belongs to a heading or a row rather
/// than standing on its own — RESET, RESET ALL, or (in sans) View All. Its
/// palette is the caller's, because what it must not compete with differs by
/// surface.
class HoverTextAction extends StatefulWidget {
  final String label;
  final VoidCallback onTap;

  /// What the button announces, where the label alone would not read as an
  /// instruction ('Reset all filters' for RESET ALL).
  final String? semanticsLabel;

  final Color color;
  final Color hoverColor;
  final double fontSize;
  final EdgeInsetsGeometry padding;

  /// A glyph after the label (the chevron on View All), coloured with it.
  final IconData? trailingIcon;

  /// Mono caps; off for a quieter link in sentence-style words.
  final bool mono;

  const HoverTextAction({
    super.key,
    required this.label,
    required this.onTap,
    required this.color,
    required this.hoverColor,
    this.semanticsLabel,
    this.fontSize = KalinkaTypography.baseSize,
    this.padding = EdgeInsets.zero,
    this.trailingIcon,
    this.mono = true,
  });

  @override
  State<HoverTextAction> createState() => _HoverTextActionState();
}

class _HoverTextActionState extends State<HoverTextAction> {
  bool _hovering = false;

  void _setHovering(bool value) {
    if (value == _hovering) return;
    setState(() => _hovering = value);
  }

  @override
  Widget build(BuildContext context) {
    final target = _hovering ? widget.hoverColor : widget.color;
    return Semantics(
      container: true,
      child: KeyboardActivation(
        onActivate: widget.onTap,
        borderRadius: BorderRadius.circular(4),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => _setHovering(true),
          onExit: (_) => _setHovering(false),
          child: GestureDetector(
            onTap: widget.onTap,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: widget.padding,
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(begin: target, end: target),
                duration: const Duration(milliseconds: 130),
                curve: Curves.easeOut,
                builder: (context, colour, _) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.label,
                      semanticsLabel: widget.semanticsLabel,
                      style: widget.mono
                          ? KalinkaFonts.mono(
                              fontSize: widget.fontSize,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1.4,
                              color: colour,
                            )
                          : KalinkaFonts.sans(
                              fontSize: widget.fontSize,
                              fontWeight: FontWeight.w500,
                              color: colour,
                            ),
                    ),
                    if (widget.trailingIcon != null) ...[
                      const SizedBox(width: 2),
                      Icon(
                        widget.trailingIcon,
                        size: widget.fontSize + 2,
                        color: colour,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
