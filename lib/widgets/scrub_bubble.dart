import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Names where a finger scrubbing a long list has reached, beside the finger
/// rather than under it.
class ScrubBubble extends StatelessWidget {
  static const size = 56.0;

  final String label;

  const ScrubBubble(this.label, {super.key});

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
      child: Text(
        label,
        maxLines: 1,
        style: KalinkaFonts.sans(
          fontSize: 24,
          fontWeight: FontWeight.w600,
          color: KalinkaColors.textPrimary,
        ),
      ),
    );
  }
}
