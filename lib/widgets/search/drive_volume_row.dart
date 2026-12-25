import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/data_model.dart';
import '../../data_model/storage.dart';
import '../../providers/storage_devices_provider.dart';
import '../../theme/app_theme.dart';
import '../search_cards/search_folder_row.dart';
import '../settings_controls/settings_card.dart';
import '../storage_device_label.dart';
import '../storage_disconnect.dart';

/// A heading above a group of volumes or discovered shares.
class DriveSectionHeading extends StatelessWidget {
  final String title;
  final Widget? action;

  const DriveSectionHeading({super.key, required this.title, this.action});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: action == null ? 12 : 2),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, style: KalinkaTextStyles.settingsHeading),
          ),
        ),
        ?action,
      ],
    ),
  );
}

/// Opening a volume and disconnecting it are separate tap and focus targets.
class DriveVolumeRow extends ConsumerWidget {
  final BrowseItem item;
  final bool first;
  final bool last;

  const DriveVolumeRow({
    super.key,
    required this.item,
    required this.first,
    required this.last,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = driveVolumeId(item.id);
    final device = id == null ? null : ref.watch(mountedDeviceProvider(id));
    final busy = ref.watch(
      disconnectingProvider.select((ids) => ids.contains(id)),
    );
    final label = device == null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.name ?? '', style: KalinkaTextStyles.trayRowLabel),
              if (item.subname case final subtitle?)
                Text(subtitle, style: KalinkaTextStyles.trayRowSublabel),
            ],
          )
        : StorageDeviceLabel(device: device, busy: busy);
    return SettingsCard(
      first: first,
      last: last,
      gutter: 0,
      children: [
        SearchFolderRow(
          item: item,
          volumeLabel: label,
          volumeAction: device != null && device.canDisconnect
              ? disconnectIcon(
                  context,
                  ref,
                  device,
                  busy: busy,
                  key: ValueKey('disconnect-${device.id}'),
                )
              : null,
        ),
      ],
    );
  }
}
