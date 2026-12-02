import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'plugin_catalog_provider.dart';
import 'plugin_state.dart';
import 'server_info_provider.dart';
import 'server_update_provider.dart';
import 'shell_nav_provider.dart';

typedef SettingsUpdates = ({int sources, int devices, bool system});

/// A shortcut is actionable only while Settings can open for this server.
final settingsUpdateDescriptionProvider = Provider.autoDispose<String?>(
  (ref) => ref.watch(configurationAvailableProvider)
      ? ref.watch(settingsUpdatesProvider).description
      : null,
);

/// One snapshot for the Settings entry points and the three tabs they open.
final settingsUpdatesProvider = Provider.autoDispose<SettingsUpdates>((ref) {
  final system = ref.watch(
    serverUpdateProvider.select((status) {
      final info = status.asData?.value;
      return info != null && info.updateAvailable && info.upgradeSupported;
    }),
  );
  final none = (sources: 0, devices: 0, system: system);
  if (!ref.watch(pluginUpdateChecksProvider)) return none;
  // Home normally only needs the small update list. Fetch catalog and live
  // plugin details when there is actually an update to confirm.
  final reported = ref.watch(pluginUpdatesProvider).asData?.value;
  if (reported == null || reported.isEmpty) return none;
  final catalog = ref.watch(pluginCatalogProvider).asData?.value;
  if (catalog == null) return none;
  var sources = 0;
  var devices = 0;
  for (final plugin in catalog.plugins) {
    if (!reported.containsKey(plugin.id)) continue;
    final available = ref.watch(
      pluginStateProvider(plugin).select((state) => state.update != null),
    );
    if (!available) continue;
    if (plugin.isDevice) {
      devices++;
    } else {
      sources++;
    }
  }
  return (sources: sources, devices: devices, system: system);
});

extension SettingsUpdateSummary on SettingsUpdates {
  String? get description {
    final plugins = sources + devices;
    if (system && plugins > 0) return 'Streamer and plugin updates available';
    if (system) return 'Streamer update available';
    if (plugins > 0) {
      return plugins == 1
          ? 'Plugin update available'
          : 'Plugin updates available';
    }
    return null;
  }
}
