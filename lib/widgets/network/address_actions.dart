import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/box_network.dart';
import '../../providers/address_change_provider.dart';
import '../../theme/app_theme.dart' show kKalinkaContentMaxWidth;
import '../kalinka_bottom_sheet.dart';
import 'address_editor.dart';

/// How [iface] gets its address, or what [progress] is doing to it.
String describeAddress(BoxInterface iface, AddressChangeProgress? progress) {
  if (progress?.interface == iface.name) {
    return switch (progress!.settings) {
      Ipv4Settings(method: Ipv4Method.fixed, :final config) =>
        'Moving to ${config.address}…',
      _ => 'Asking the router for an address…',
    };
  }
  return switch (iface) {
    BoxInterface(connected: true, connection: null) =>
      'Set by the streamer’s setup',
    BoxInterface(kind: BoxInterfaceKind.wifi, connected: false) =>
      'Join a network first',
    BoxInterface(
      connection: BoxConnection(
        saved: Ipv4Settings(method: Ipv4Method.fixed, :final config),
      ),
    ) =>
      'Fixed · ${config.address}',
    _ => 'Automatic',
  };
}

/// Opens the editor of [iface]'s address, one of [all] the streamer has.
Future<void> showAddressEditor(
  BuildContext context,
  WidgetRef ref,
  BoxInterface iface,
  List<BoxInterface> all, {
  bool inPanel = false,
}) {
  // The sheet can outlive the row that opened it, and with it [ref].
  final change = ref.read(addressChangeProvider.notifier);
  return showKalinkaBottomSheet<void>(
    context: context,
    dialogMaxWidth: kKalinkaContentMaxWidth,
    mayFillScreen: true,
    contentBuilder: (_) => AddressEditor(
      iface: iface,
      label: interfaceLabel(iface, all),
      onApply: (settings) => change.apply(iface, settings, inPanel: inPanel),
    ),
  );
}
