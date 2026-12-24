import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Names where a finger scrubbing a long list has reached, beside the finger
/// rather than under it.
class ScrubBubble extends StatelessWidget {
  static const size = 56.0;

  /// Covers the scripts a library's initials come in.
  static final fontFallback = [
    'Noto Sans',
    ...KalinkaFonts.sans().fontFamilyFallback ?? const ['Noto Sans CJK SC'],
    'PingFang SC',
    'Microsoft YaHei',
  ];

  final String label;
  final IconData? icon;
  final Locale? locale;

  const ScrubBubble(this.label, {super.key, this.locale}) : icon = null;

  const ScrubBubble.icon(IconData this.icon, {super.key})
    : label = '',
      locale = null;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: KalinkaColors.surfaceOverlay,
        shape: BoxShape.circle,
        border: Border.all(color: KalinkaColors.borderDefault),
      ),
      child: icon != null
          ? Icon(icon, size: 24, color: KalinkaColors.textPrimary)
          : Text(
              label,
              locale: locale,
              maxLines: 1,
              style: KalinkaFonts.sans(
                fontSize: 24,
                fontWeight: FontWeight.w600,
                color: KalinkaColors.textPrimary,
              ).copyWith(fontFamilyFallback: fontFallback),
            ),
    );
  }
}
