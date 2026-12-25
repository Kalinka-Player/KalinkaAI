import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/storage.dart';
import '../providers/kalinka_player_api_provider.dart';
import '../providers/storage_devices_provider.dart';
import 'demo_read_only_dialog.dart';
import 'kalinka_button.dart';
import 'kalinka_dialog.dart';
import 'search_cards/action_pill_button.dart';

KalinkaButton disconnectButton(
  BuildContext context,
  WidgetRef ref,
  StorageDevice device, {
  required bool busy,
}) => KalinkaButton(
  key: ValueKey('${device.canEject ? 'eject' : 'unmount'}-${device.id}'),
  label: device.disconnectLabel,
  size: KalinkaButtonSize.compact,
  variant: KalinkaButtonVariant.neutral,
  enabled: !busy,
  onTap: () => disconnectStorageDevice(context, ref, device),
);

Widget disconnectIcon(
  BuildContext context,
  WidgetRef ref,
  StorageDevice device, {
  required bool busy,
  Key? key,
}) {
  final label = '${device.disconnectLabel} ${device.label}';
  return Tooltip(
    message: label,
    child: ActionPillButton(
      key: key,
      icon: Icons.eject_rounded,
      circular: true,
      semanticsLabel: label,
      enabled: !busy,
      onTap: () => disconnectStorageDevice(context, ref, device),
    ),
  );
}

/// A confirmation applies only to the streamer the user was looking at.
Future<void> disconnectStorageDevice(
  BuildContext context,
  WidgetRef ref,
  StorageDevice device,
) async {
  final api = ref.read(kalinkaProxyProvider);
  if (!device.canDisconnect ||
      await refusedAsDemo(context, ref) ||
      !context.mounted) {
    return;
  }
  if (!device.canEject) {
    final confirmed = await showKalinkaDialog<bool>(
      context: context,
      builder: (_) => _UnmountDialog(device: device),
    );
    if (confirmed != true || !context.mounted) return;
  }
  if (api != ref.read(kalinkaProxyProvider)) return;
  await ref.read(disconnectingProvider.notifier).disconnect(device);
}

/// Asks before a drive or share is unmounted, saying what stays and whether
/// it comes back.
class _UnmountDialog extends StatelessWidget {
  final StorageDevice device;

  const _UnmountDialog({required this.device});

  @override
  Widget build(BuildContext context) {
    final share = device.medium == StorageMedium.network;
    return KalinkaDialog(
      side: KalinkaDialogSide.browsing,
      centered: true,
      icon: Icons.eject_outlined,
      title: 'Unmount “${device.label}”?',
      message: device.isTemporaryShare
          ? [
              if (device.summary.isNotEmpty) device.summary,
              device.nfs == null
                  ? 'This ends the browsing session. Tracks queued from Drives & shares will be unavailable. My Library keeps its own access.'
                  : 'This disconnects the temporary NFS mount. Open the share again to reconnect.',
            ].join('\n\n')
          : [
              'Music from this ${share ? 'share' : 'drive'} will be unavailable.',
              share
                  ? 'Your files and saved connection will be kept.'
                  : 'Your files will be kept.',
              if (device.atStart == true)
                'It will mount again after the streamer restarts.',
            ].join(' '),
      actions: [
        KalinkaButton(
          label: 'Cancel',
          variant: KalinkaButtonVariant.neutral,
          fullWidth: true,
          onTap: () => Navigator.pop(context, false),
        ),
        KalinkaButton(
          key: const ValueKey('confirm-unmount'),
          label: 'Unmount',
          fullWidth: true,
          onTap: () => Navigator.pop(context, true),
        ),
      ],
    );
  }
}
