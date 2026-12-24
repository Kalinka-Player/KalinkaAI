import 'package:material_ui/material_ui.dart';

import '../providers/plugin_issues_provider.dart';
import '../theme/app_theme.dart';
import 'plugin_issue_mark.dart';

/// Overlay a dot, or a plugin's issue on the gear, without changing the size
/// of the gear or Settings destination.
class SettingsUpdateBadge extends StatelessWidget {
  final Widget child;
  final Key? dotKey;
  final bool visible;
  final PluginIssue? issue;
  final Color? _iconBackground;
  static const _size = 8.0;
  static const _issueSize = 14.0;

  const SettingsUpdateBadge({
    super.key,
    required this.child,
    this.dotKey,
    this.visible = true,
  }) : issue = null,
       _iconBackground = null;

  const SettingsUpdateBadge.icon({
    super.key,
    required this.child,
    required Color background,
    this.issue,
  }) : _iconBackground = background,
       visible = true,
       dotKey = const ValueKey('settings-gear-dot');

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      child,
      if (issue case final issue?)
        PositionedDirectional(
          top: -4,
          end: -5,
          child: PluginIssueMark.filled(
            issue,
            key: const ValueKey('settings-gear-issue'),
            size: _issueSize,
            outline: _iconBackground!,
          ),
        )
      else if (visible)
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
