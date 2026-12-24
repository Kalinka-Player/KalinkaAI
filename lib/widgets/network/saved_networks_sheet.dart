import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/box_network.dart';
import '../../providers/box_control_provider.dart';
import '../../providers/saved_networks_provider.dart';
import '../../providers/supervisor_api.dart';
import '../../theme/app_theme.dart';
import '../kalinka_bottom_sheet.dart';
import '../kalinka_button.dart';
import '../kalinka_dialog.dart';

/// The Wi-Fi networks the streamer has saved, each but the one it is on with
/// Forget.
class SavedNetworksSheet extends ConsumerStatefulWidget {
  const SavedNetworksSheet({super.key});

  @override
  ConsumerState<SavedNetworksSheet> createState() => _SavedNetworksSheetState();
}

class _SavedNetworksSheetState extends ConsumerState<SavedNetworksSheet> {
  String? _forgetting;
  String? _error;

  Future<void> _forget(String ssid) async {
    final confirmed = await showKalinkaDialog<bool>(
      context: context,
      builder: (context) => KalinkaDialog(
        side: KalinkaDialogSide.browsing,
        icon: Icons.delete_outline,
        iconColor: KalinkaColors.actionDelete,
        title: 'Forget “$ssid”?',
        message:
            'The streamer stops joining it by itself, and needs its password '
            'to join it again.',
        actions: [
          KalinkaButton(
            label: 'Cancel',
            variant: KalinkaButtonVariant.neutral,
            fullWidth: true,
            onTap: () => Navigator.pop(context, false),
          ),
          KalinkaButton(
            key: const ValueKey('forget-confirm'),
            label: 'Forget',
            fullWidth: true,
            onTap: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final api = ref.read(savedNetworksApiProvider);
    final control = ref.read(boxControlProvider).value;
    if (api == null || control == null) return;
    setState(() {
      _forgetting = ssid;
      _error = null;
    });
    try {
      await api.forget(ssid, BoxIdentity(serverId: control.serverId));
      ref.invalidate(savedNetworksProvider);
    } on BoxActionException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _forgetting = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(savedNetworksProvider);
    final networks = saved.value;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetHeader(
          title: 'SAVED NETWORKS',
          summary: 'The streamer joins these by itself when they are in range.',
        ),
        const SheetDivider(),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              kSheetGutter,
              12,
              kSheetGutter,
              0,
            ),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: KalinkaTextStyles.trayRowSublabel.copyWith(
                  color: KalinkaColors.statusError,
                ),
              ),
            ),
          ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              if (networks == null)
                Padding(
                  padding: const EdgeInsets.all(kSheetGutter),
                  child: Text(
                    saved.isLoading
                        ? 'Reading the saved networks…'
                        : 'The streamer did not answer. Close this and try '
                              'again.',
                    style: KalinkaTextStyles.trayRowSublabel,
                  ),
                )
              else if (networks.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(kSheetGutter),
                  child: Text(
                    'The streamer has no Wi-Fi networks saved.',
                    style: KalinkaTextStyles.trayRowSublabel,
                  ),
                ),
              for (final network in networks ?? const <SavedWifiNetwork>[])
                _SavedRow(
                  network: network,
                  forgetting: _forgetting == network.ssid,
                  onForget: _forgetting == null && !network.inUse
                      ? () => _forget(network.ssid)
                      : null,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SavedRow extends StatelessWidget {
  final SavedWifiNetwork network;
  final bool forgetting;
  final VoidCallback? onForget;

  const _SavedRow({
    required this.network,
    required this.forgetting,
    required this.onForget,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: kSheetGutter, vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                network.ssid,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KalinkaTextStyles.trayRowLabel,
              ),
              if (network.inUse) ...[
                const SizedBox(height: 2),
                Text('Connected', style: KalinkaTextStyles.trayRowSublabel),
              ],
            ],
          ),
        ),
        if (!network.inUse)
          KalinkaButton(
            key: ValueKey('forget-${network.ssid}'),
            label: forgetting ? 'Forgetting…' : 'Forget',
            variant: KalinkaButtonVariant.neutral,
            enabled: onForget != null,
            onTap: onForget,
          ),
      ],
    ),
  );
}
