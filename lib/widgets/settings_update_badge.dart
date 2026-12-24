import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Overlay a dot without changing the size of the gear or Settings destination.
class SettingsUpdateBadge extends StatelessWidget {
  final Widget child;
  final Key? dotKey;
  final bool visible;
  final Color? _iconBackground;
  static const _size = 8.0;

  const SettingsUpdateBadge({
    super.key,
    required this.child,
    this.dotKey,
    this.visible = true,
  }) : _iconBackground = null;

  const SettingsUpdateBadge.icon({
    super.key,
    required this.child,
    required Color background,
  }) : _iconBackground = background,
       visible = true,
       dotKey = const ValueKey('settings-gear-dot');

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      child,
      if (visible)
        PositionedDirectional(
          top: _iconBackground == null ? -5.2 : -2,
          end: _iconBackground == null ? -_size : -2,
          child: DecoratedBox(
            key: dotKey,
            decoration: BoxDecoration(
              color: KalinkaColors.statusPending,
              shape: BoxShape.circle,
              border: _iconBackground == null
                  ? null
                  : Border.all(color: _iconBackground),
            ),
            child: const SizedBox.square(dimension: _size),
          ),
        ),
    ],
  );
}
