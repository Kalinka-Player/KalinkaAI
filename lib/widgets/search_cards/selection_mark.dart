import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

/// Lies over the cover of everything a tap would select or deselect while
/// items are being picked: an empty circle until it is taken, then a check.
/// Fills its parent [Stack].
class SelectionMark extends StatelessWidget {
  final bool selected;

  /// Taken, though some of what it holds has since been dropped.
  final bool partial;

  /// The cover's own corner radius.
  final double radius;
  final double size;

  const SelectionMark({
    super.key,
    required this.selected,
    this.partial = false,
    this.radius = 10,
    this.size = 24,
  });

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: (selected ? KalinkaColors.accent : Colors.black).withValues(
          alpha: 0.4,
        ),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(
        !selected
            ? Icons.circle_outlined
            : partial
            ? Icons.remove
            : Icons.check,
        color: Colors.white,
        size: size,
      ),
    ),
  );
}
