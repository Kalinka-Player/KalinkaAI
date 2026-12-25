import 'package:material_ui/material_ui.dart';

import '../data_model/storage.dart';
import '../theme/app_theme.dart';
import 'settings_controls/module_status_badge.dart';

/// The same device name, status and description in Settings and browsing.
class StorageDeviceLabel extends StatelessWidget {
  final StorageDevice device;
  final bool mounting;
  final bool busy;

  const StorageDeviceLabel({
    super.key,
    required this.device,
    this.mounting = false,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final badge = _badge(
      device,
      mounting: mounting,
      busy: busy ? (device.canEject ? 'EJECTING…' : 'UNMOUNTING…') : null,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(device.label, style: KalinkaTextStyles.trayRowLabel),
            ?badge,
          ],
        ),
        if (device.summary.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(device.summary, style: KalinkaTextStyles.trayRowSublabel),
        ],
      ],
    );
  }
}

/// Where a device stands, beside its name: null where its button says it.
ModuleStatusBadge? _badge(
  StorageDevice device, {
  required bool mounting,
  String? busy,
}) {
  ModuleStatusBadge badge(String label, Color color, IconData icon) =>
      ModuleStatusBadge(
        key: ValueKey('status-${device.id}'),
        inline: true,
        label: label,
        color: color,
        icon: icon,
      );
  final working = busy ?? (mounting ? 'MOUNTING…' : null);
  if (working != null) {
    return badge(working, KalinkaColors.statusPending, Icons.sync);
  }
  // A share found has a state only once a mount of it was asked for.
  if (device.medium == StorageMedium.internal ||
      device.isFoundShare && device.state == VolumeState.unmounted) {
    return null;
  }
  const mountedIcon = Icons.check_circle_outline;
  if (device.bySystem) {
    return badge('SYSTEM MOUNTED', KalinkaColors.statusOnline, mountedIcon);
  }
  if (!device.connected) {
    return badge('NOT CONNECTED', KalinkaColors.textMuted, Icons.link_off);
  }
  return switch (device.state) {
    VolumeState.mounted => badge(
      'MOUNTED',
      KalinkaColors.statusOnline,
      mountedIcon,
    ),
    VolumeState.mounting => badge(
      'MOUNTING…',
      KalinkaColors.statusPending,
      Icons.sync,
    ),
    VolumeState.failed => badge(
      'FAILED',
      KalinkaColors.statusError,
      Icons.error_outline,
    ),
    VolumeState.unmounted =>
      device.canMount
          ? null
          : badge(
              'NOT MOUNTED',
              KalinkaColors.textMuted,
              Icons.radio_button_unchecked,
            ),
  };
}
