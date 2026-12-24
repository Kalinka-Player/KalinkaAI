import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../configuration_appearance.dart';

/// Card container for groups of setting rows.
///
/// Background: surfaceRaised (#151513), border-radius 11dp, auto-inserts dividers between children.
class SettingsCard extends StatelessWidget {
  final List<Widget> children;

  /// Space either side; the page's own by default.
  final double? gutter;

  const SettingsCard({super.key, required this.children, this.gutter});

  @override
  Widget build(BuildContext context) {
    final gutter =
        this.gutter ??
        (ConfigurationAppearance.active(context)
            ? ConfigurationAppearance.gutter(context)
            : 16.0);
    return Container(
      margin: EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
      decoration: BoxDecoration(
        color: KalinkaColors.surfaceRaised,
        borderRadius: BorderRadius.circular(11),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _buildWithDividers(),
      ),
    );
  }

  List<Widget> _buildWithDividers() {
    final result = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      result.add(children[i]);
      if (i < children.length - 1) {
        result.add(
          const Divider(
            height: 1,
            thickness: 1,
            indent: 16,
            endIndent: 16,
            color: KalinkaColors.borderSubtle,
          ),
        );
      }
    }
    return result;
  }
}
