import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/plugin_catalog.dart';
import '../providers/settings_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/plugin_catalog_entry.dart';
import '../widgets/plugin_page.dart';
import '../widgets/settings_controls/settings_binding.dart';
import '../widgets/settings_navigation.dart';
import '../widgets/settings_renderer.dart';

/// One installed plugin's configuration, opened from its row: its switch and
/// upkeep at the top, About at the top right, then its settings in labelled
/// cards.
class PluginSettingsScreen extends ConsumerWidget {
  final CatalogPlugin plugin;
  final PluginEntryActions actions;
  final FocusNode? aboutFocus;

  const PluginSettingsScreen({
    super.key,
    required this.plugin,
    required this.actions,
    this.aboutFocus,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    return PluginPage(
      plugin: plugin,
      title: SettingsNavigation.maybeOf(context)?.wide == false
          ? plugin.name
          : '${plugin.name} settings',
      description: plugin.description,
      id: 'settings',
      headerAction: !plugin.listed
          ? null
          : IconButton(
              key: ValueKey('plugin-about-${plugin.id}'),
              focusNode: aboutFocus,
              tooltip: 'About ${plugin.name}',
              onPressed: actions.onOpenAbout,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              color: KalinkaColors.textSecondary,
              icon: const Icon(Icons.info_outline, size: 22),
            ),
      builder: (state, gutter) => [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: PluginControls(plugin: plugin, state: state, actions: actions),
        ),
        const SizedBox(height: 18),
        if (state.module case final module? when state.hasSettings)
          SettingsScope(
            binding: ServerSettingsBinding(settings, notifier),
            child: SchemaModuleGroups(module: module, gutter: gutter),
          )
        else
          Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: Text(
              'The server lists no other settings for this plugin.',
              style: KalinkaTextStyles.trayRowSublabel,
            ),
          ),
      ],
    );
  }
}
