import 'package:material_ui/material_ui.dart';

import '../data_model/plugin_catalog.dart';
import '../widgets/overlay_card.dart';
import '../widgets/plugin_catalog_entry.dart';
import '../widgets/plugin_page.dart';
import '../widgets/settings_navigation.dart';
import '../widgets/slide_in_panel.dart';

/// Everything the catalog says about one plugin, opened from its row or from
/// its configuration page: what it does, who made it, what it needs, with
/// Install or Uninstall at the top right and Update at the foot.
class PluginAboutScreen extends StatelessWidget {
  final CatalogPlugin plugin;
  final PluginEntryActions actions;

  const PluginAboutScreen({
    super.key,
    required this.plugin,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) => PluginPage(
    plugin: plugin,
    title: 'About ${plugin.name}',
    description: plugin.description,
    id: 'about',
    headerAction: SettingsNavigation.maybeOf(context)?.wide == true
        ? OverlayCloseButton(
            key: const ValueKey('plugin-about-close'),
            label: 'Close plugin information',
            onTap: () => SlideInPanel.closeOf(context),
          )
        : null,
    trailing: (state) => pluginAboutAction(plugin, state, actions),
    builder: (state, gutter) => [
      Padding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        child: PluginAbout(
          key: ValueKey('plugin-details-${plugin.id}'),
          plugin: plugin,
          state: state,
          actions: actions,
        ),
      ),
    ],
  );
}
