import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_update_provider.dart';
import 'kiosk_provider.dart';
import 'plugin_catalog_provider.dart';
import 'plugin_state.dart';
import 'server_info_provider.dart';
import 'server_update_provider.dart';
import 'shell_nav_provider.dart';

typedef SettingsUpdates = ({int sources, int devices, bool system, bool app});

/// The Home gear only signals updates when Settings is available.
final settingsUpdateDescriptionProvider = Provider.autoDispose<String?>(
  (ref) =>
      ref.watch(configurationAvailableProvider) &&
          !ref.watch(kioskActiveProvider)
      ? ref.watch(settingsUpdatesProvider).description
      : null,
);

/// Shared by the Home gear, Settings overview and navigation.
final settingsUpdatesProvider = Provider.autoDispose<SettingsUpdates>((ref) {
  final app = ref.watch(
    appUpdateProvider.select((status) => status.value != null),
  );
  final system = ref.watch(
    serverUpdateProvider.select((status) {
      final info = status.asData?.value;
      return info != null && info.updateAvailable && info.upgradeSupported;
    }),
  );
  final software = (sources: 0, devices: 0, system: system, app: app);
  if (!ref.watch(pluginUpdateChecksProvider)) return software;
  // Home normally only needs the small update list. Fetch catalog and live
  // plugin details when there is actually an update to confirm.
  final reported = ref.watch(pluginUpdatesProvider).asData?.value;
  if (reported == null || reported.isEmpty) return software;
  final catalog = ref.watch(pluginCatalogProvider).asData?.value;
  if (catalog == null) return software;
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
  return (sources: sources, devices: devices, system: system, app: app);
});

extension SettingsUpdateSummary on SettingsUpdates {
  String? get description {
    final plugins = sources + devices;
    if (app && (system || plugins > 0)) return 'Updates available';
    if (app) return 'App update available';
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
