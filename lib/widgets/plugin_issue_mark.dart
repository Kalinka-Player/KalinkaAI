import 'package:material_ui/material_ui.dart';

import '../providers/plugin_issues_provider.dart';
import '../theme/app_theme.dart';

/// The icon and colour of the status on a plugin's page, beside a name that
/// leads there. The control around it says the issue to screen readers.
class PluginIssueMark extends StatelessWidget {
  const PluginIssueMark(this.issue, {super.key, this.size = 16})
    : outline = null;

  /// Solid, with an [outline] in the colour behind it, to stay legible at the
  /// corner of another icon.
  const PluginIssueMark.filled(
    this.issue, {
    super.key,
    required this.size,
    required Color this.outline,
  });

  final PluginIssue issue;
  final double size;
  final Color? outline;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Icon(
      switch (issue) {
        PluginIssue.warning =>
          outline != null ? Icons.warning_rounded : Icons.warning_amber_rounded,
        PluginIssue.error =>
          outline != null ? Icons.error : Icons.error_outline,
      },
      size: size,
      // Follow the glyph: a disc behind it stands out over Home's glow.
      shadows: outline == null
          ? null
          : [
              for (final offset in const [
                Offset(-1, -1),
                Offset(0, -1),
                Offset(1, -1),
                Offset(-1, 0),
                Offset(1, 0),
                Offset(-1, 1),
                Offset(0, 1),
                Offset(1, 1),
              ])
                Shadow(color: outline!, offset: offset),
            ],
      color: switch (issue) {
        PluginIssue.warning => KalinkaColors.statusPendingLight,
        PluginIssue.error => KalinkaColors.statusError,
      },
    ),
  );
}
