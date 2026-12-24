import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/box_network.dart';
import '../../providers/address_change_provider.dart';
import '../../utils/click_cursor.dart';
import '../network/address_actions.dart';

/// The interfaces setup shows: those up on a network of their own, and
/// Ethernet whose cable is in but has no address yet.
List<BoxInterface> setupConnections(BoxNetwork? network) => [
  for (final iface in network?.interfaces ?? const <BoxInterface>[])
    if (iface.connected ? iface.connection != null : iface.cable) iface,
];

/// Each of [connections] on the connected streamer with its address, how it
/// gets it, and a way to change that.
class SetupConnections extends ConsumerWidget {
  final List<BoxInterface> connections;
  final TextStyle titleStyle;
  final TextStyle subtitleStyle;

  /// Held while something else changes the network.
  final bool enabled;

  const SetupConnections({
    super.key,
    required this.connections,
    required this.titleStyle,
    required this.subtitleStyle,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(addressChangeProvider);
    final changing =
        progress != null ||
        (ref.watch(boxNetworkProvider).value?.changing ?? false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final iface in connections)
          ListTile(
            key: ValueKey('setup-${iface.addressAnchor}'),
            contentPadding: EdgeInsets.zero,
            titleTextStyle: titleStyle,
            subtitleTextStyle: subtitleStyle,
            leading: Icon(
              iface.kind == BoxInterfaceKind.wired
                  ? Icons.settings_ethernet
                  : Icons.wifi,
            ),
            title: Text(
              [
                interfaceLabel(iface, connections),
                ?iface.connection?.ssid,
              ].join(' · '),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  iface.connected
                      ? iface.connection?.current.address ?? 'No IPv4 address'
                      : 'Cable connected, waiting for an address',
                ),
                Text(describeAddress(iface, progress)),
              ],
            ),
            trailing: TextButton(
              style: TextButton.styleFrom(
                enabledMouseCursor: clickCursor(interactive: true),
              ),
              onPressed: enabled && !changing
                  ? () => showAddressEditor(context, ref, iface, connections)
                  : null,
              child: const Text('IP settings'),
            ),
          ),
      ],
    );
  }
}
