import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'kalinka_bottom_sheet.dart' show kSheetGutter;
import 'keyboard/ink_focus_outline.dart';
import 'tap_highlight.dart';

/// The surface of a [MenuAnchor]'s menu, [width] wide.
MenuStyle kalinkaMenuStyle(
  BuildContext context,
  double width, {
  AlignmentGeometry alignment = AlignmentDirectional.bottomStart,
}) => MenuStyle(
  alignment: alignment,
  minimumSize: WidgetStatePropertyAll(Size(width, 0)),
  maximumSize: WidgetStatePropertyAll(
    Size(width, MediaQuery.sizeOf(context).height * .8),
  ),
  elevation: const WidgetStatePropertyAll(8),
  shadowColor: WidgetStatePropertyAll(Colors.black.withValues(alpha: 0.5)),
  backgroundColor: const WidgetStatePropertyAll(KalinkaColors.surfaceDialog),
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 8)),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: KalinkaColors.borderDefault),
    ),
  ),
);

/// Rows of such a menu.
final kalinkaMenuItemStyle = ButtonStyle(
  minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
  padding: const WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: kSheetGutter),
  ),
  textStyle: WidgetStatePropertyAll(KalinkaTextStyles.trayRowLabel),
  foregroundColor: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.disabled)
        ? KalinkaColors.textMuted
        : KalinkaColors.textPrimary,
  ),
  iconColor: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.disabled)
        ? KalinkaColors.textMuted
        : KalinkaColors.textSecondary,
  ),
  iconSize: const WidgetStatePropertyAll(28),
  overlayColor: WidgetStateProperty.resolveWith(
    (states) => kalinkaOverlay.resolve(states) ?? Colors.transparent,
  ),
  shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
  backgroundBuilder: (_, _, child) =>
      InkFocusOutline(shape: const RoundedRectangleBorder(), child: child!),
);
