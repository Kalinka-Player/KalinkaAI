import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/data_model.dart' show ModuleInfo;
import '../../providers/catalog_sources_provider.dart';
import '../../providers/connection_state_provider.dart';
import '../../providers/receiver_provider.dart';
import '../../providers/shell_nav_provider.dart';
import '../../providers/settings_updates_provider.dart';
import '../../utils/schema_icons.dart';
import '../edge_fading_rail.dart';
import '../module_artwork.dart';
import '../receiver_panel.dart';
import '../search/search_zero_state.dart' show kHomeSideInset;
import '../settings_update_badge.dart';
import 'source_button_style.dart';

/// Home's music sources as icons and names, ending with the gear that
/// configures them: centred while it fits, else scrolled and faded at its
/// edges as the search prompts are. A name opens its source — for a new
/// listener, the way into the music.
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
    final updates = ref.watch(settingsUpdateDescriptionProvider);
    final settingsHint = updates == null
        ? 'Music source settings'
        : 'Settings, $updates';
    final receivers = showConnect ? ref.watch(enabledReceiversProvider) : [];
    final sources = ref.watch(catalogSourcesProvider);
    if (sources.isLoading && receivers.isEmpty && updates == null) {
      return const SizedBox(height: 48);
    }
    if ((sources.value?.isEmpty ?? true) &&
        !configurable &&
        receivers.isEmpty &&
        !sources.hasError) {
      return const SizedBox.shrink();
    }
    // On a phone a long source strip scrolls. Put the badged entry within
    // reach before it scrolls out of view behind the sources.
    final settingsFirst = updates != null && showConnect;
    final settings = !configurable
        ? null
        : Tooltip(
            message: settingsHint,
            excludeFromSemantics: updates != null,
            child: TextButton.icon(
              key: const ValueKey('music-sources-settings-button'),
              style: homeSourceButtonStyle,
              icon: const Icon(Icons.settings_outlined, size: 20),
              label: updates == null
                  ? const Text('Settings')
                  : SettingsUpdateBadge(
                      child: Text('Settings', semanticsLabel: settingsHint),
                    ),
              onPressed: () =>
                  ref.read(musicSourcesSettingsRequestProvider.notifier).open(),
            ),
          );
    return EdgeFadingRail(
      storageId: 'home-sources',
      gutter: kHomeSideInset,
      spacing: 4,
      children: [
        if (settingsFirst) ?settings,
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
        if (!settingsFirst) ?settings,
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
