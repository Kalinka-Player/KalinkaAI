import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/settings_destination.dart';
import 'box_control_provider.dart';
import 'renderer_provider.dart';
import 'server_info_provider.dart';
import 'settings_provider.dart';
import 'supervisor_api.dart';

/// Whether the connected server has anything on a settings page. Queue is
/// known only once the settings have been read.
final settingsPageAvailableProvider = Provider.autoDispose
    .family<bool, SettingsDestination>(
      (ref, page) => switch (page) {
        SettingsDestination.queue =>
          ref.watch(configurationSectionsProvider).queue.isNotEmpty,
        SettingsDestination.output => ref.watch(
          rendererListProvider.select((s) => s.supported),
        ),
        SettingsDestination.network =>
          ref.watch(supervisorApiProvider) != null &&
              ref.watch(boxControlProvider).value != null,
        SettingsDestination.drives =>
          ref.watch(configurationSectionsProvider).storage.isNotEmpty ||
              ref.watch(storageDevicesSupportedProvider),
        _ => true,
      },
    );
