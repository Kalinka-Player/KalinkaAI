import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/data_model.dart' show ModuleInfo;
import '../../providers/catalog_sources_provider.dart';
import '../../providers/connection_state_provider.dart';
import '../../providers/receiver_provider.dart';
import '../../providers/shell_nav_provider.dart';
import '../../providers/plugin_issues_provider.dart';
import '../../theme/app_theme.dart';
import '../../utils/schema_icons.dart';
import '../edge_fading_rail.dart';
import '../module_artwork.dart';
import '../receiver_panel.dart';
import '../search/search_zero_state.dart' show kHomeSideInset;
import '../settings_update_badge.dart';
import 'source_button_style.dart';

/// Home's music sources and Settings, centred while they fit and scrollable
/// when they don't. Keep the gear in reach on phones even with many sources.
class HomeSourceList extends ConsumerWidget {
  final ValueChanged<CatalogSource> onOpen;
  final bool showConnect;

  const HomeSourceList({
    super.key,
    required this.onOpen,
    this.showConnect = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(connectionStateProvider, (prev, next) {
      if (next == ConnectionStatus.connected && prev != next) {
        ref.invalidate(catalogSourcesProvider);
      }
    });
    final configurable = ref.watch(configurationAvailableProvider);
    final notice = ref.watch(settingsNoticeProvider);
    final settingsHint = notice == null
        ? 'Open settings'
        : 'Settings, ${notice.description}';
    final receivers = showConnect ? ref.watch(enabledReceiversProvider) : [];
    final sources = ref.watch(catalogSourcesProvider);
    if (sources.isLoading && receivers.isEmpty) {
      return const SizedBox(height: 48);
    }
    if ((sources.value?.isEmpty ?? true) &&
        !configurable &&
        receivers.isEmpty &&
        !sources.hasError) {
      return const SizedBox.shrink();
    }
    const gear = Icon(Icons.settings_outlined, size: 20);
    final settings = !configurable
        ? null
        : Tooltip(
            message: settingsHint,
            excludeFromSemantics: notice != null,
            child: TextButton.icon(
              key: const ValueKey('music-sources-settings-button'),
              style: homeSourceButtonStyle,
              icon: notice == null
                  ? gear
                  : SettingsUpdateBadge.icon(
                      background: KalinkaColors.background,
                      issue: notice.issue,
                      child: gear,
                    ),
              label: Text(
                'Settings',
                semanticsLabel: notice == null ? null : settingsHint,
              ),
              onPressed: () =>
                  ref.read(settingsOverviewRequestProvider.notifier).open(),
            ),
          );
    return EdgeFadingRail(
      storageId: 'home-sources',
      gutter: kHomeSideInset,
      spacing: 4,
      children: [
        if (showConnect) ?settings,
        if (receivers.isNotEmpty) const ConnectSourceButton(),
        for (final source in sources.value ?? <CatalogSource>[])
          _SourceName(
            key: ValueKey('home-source-${source.module.name}'),
            module: source.module,
            onTap: () => onOpen(source),
          ),
        if (sources.hasError)
          TextButton.icon(
            onPressed: () => ref.invalidate(catalogSourcesProvider),
            icon: const Icon(Icons.refresh),
            label: const Text('Could not load sources. Retry'),
          ),
        if (!showConnect) ?settings,
      ],
    );
  }
}

/// A source's icon and name, lit under the pointer or focus.
class _SourceName extends StatelessWidget {
  final ModuleInfo module;
  final VoidCallback onTap;

  const _SourceName({super.key, required this.module, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onTap,
      style: homeSourceButtonStyle,
      icon: ModuleArtwork(
        icons: module.icons,
        inheritIconColor: true,
        small: true,
        size: MediaQuery.textScalerOf(context).scale(20),
        fallback: Icon(
          iconNamed(module.icon) ?? Icons.library_music_outlined,
          size: 20,
          applyTextScaling: true,
        ),
      ),
      label: Text(module.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}
