import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Use the padding around a label or gear for its dot without shifting it.
class SettingsUpdateBadge extends StatelessWidget {
  final Widget child;
  final Key? dotKey;
  final bool visible;
  static const _size = 7.8;

  const SettingsUpdateBadge({
    super.key,
    required this.child,
    this.dotKey,
    this.visible = true,
  });

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      child,
      if (visible)
        PositionedDirectional(
          top: -5.2,
          end: -_size,
          child: DecoratedBox(
            key: dotKey,
            decoration: const BoxDecoration(
              color: KalinkaColors.statusPending,
              shape: BoxShape.circle,
            ),
            child: const SizedBox.square(dimension: _size),
          ),
        ),
    ],
  );
}
