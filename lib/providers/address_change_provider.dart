import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data_model/box_network.dart';
import 'box_addressing_api.dart';
import 'box_control_provider.dart';
import 'connection_settings_provider.dart';
import 'server_endpoints.dart';
import 'supervisor_api.dart';
import 'toast_provider.dart';

/// The connected server's box's interfaces; null when it cannot change its
/// addresses, or does not answer. Read again each time it is shown.
final boxNetworkProvider = FutureProvider.autoDispose<BoxNetwork?>((ref) async {
  final control = await ref.watch(boxControlProvider.future);
  final api = ref.watch(boxAddressingProvider);
  if (control == null || api == null || !control.info.setsAddresses) {
    return null;
  }
  return api.network();
});

/// How long a change waits: for the box to take a new address before it is
/// looked for there, between tries, and past the box's own deadline for an
/// automatic address before the box is taken to have moved.
typedef AddressChangeTiming = ({
  Duration settle,
  Duration poll,
  Duration grace,
});

final addressChangeTimingProvider = Provider<AddressChangeTiming>(
  (_) => (
    settle: const Duration(seconds: 4),
    poll: const Duration(seconds: 2),
    grace: const Duration(seconds: 30),
  ),
);

/// Whether a fixed address is confirmed by opening the box's own page there:
/// a browser may ask the box only at the address this page came from.
final confirmsInBrowserProvider = Provider<bool Function(String address)>(
  (_) =>
      (address) => kIsWeb && Uri.base.host != address,
);

/// Opens a page in place of this one.
final openPageProvider = Provider<Future<void> Function(Uri)>(
  (_) =>
      (page) => launchUrl(page, webOnlyWindowName: '_self'),
);

/// A change being carried out on [interface].
typedef AddressChangeProgress = ({String interface, Ipv4Settings settings});

/// Changes the addresses of the connected server's box. The state is the
/// change being carried out, null while none is.
class AddressChange extends Notifier<AddressChangeProgress?> {
  @override
  AddressChangeProgress? build() => null;

  /// Puts [settings] on [iface]. Returns why the box refused them, or null
  /// once it has taken them; a change on trial then carries on, and its
  /// outcome is reported in a toast.
  Future<String?> apply(
    BoxInterface iface,
    Ipv4Settings settings, {
    bool inPanel = false,
  }) async {
    final control = ref.read(boxControlProvider).value;
    final api = ref.read(boxAddressingProvider);
    if (state != null || control == null || api == null) {
      return boxRefusal('busy');
    }
    final identity = BoxIdentity(serverId: control.serverId);
    final AddressChangeReply reply;
    try {
      reply = await api.setIpv4(iface.name, settings, identity);
    } on BoxActionException catch (e) {
      return e.message;
    }
    switch (reply) {
      case AddressSaved():
        ref.invalidate(boxNetworkProvider);
        ref
            .read(toastProvider.notifier)
            .show(
              iface.cable
                  ? 'Saved. The streamer uses these settings now.'
                  : 'Saved. The streamer uses these settings once a cable is '
                        'connected.',
              inPanel: inPanel,
            );
      case final AddressTrial trial:
        state = (interface: iface.name, settings: settings);
        unawaited(_follow(iface, trial, identity, inPanel));
    }
    return null;
  }

  Future<void> _follow(
    BoxInterface iface,
    AddressTrial trial,
    BoxIdentity identity,
    bool inPanel,
  ) async {
    final toast = ref.read(toastProvider.notifier);
    final (bool, String)? outcome;
    try {
      outcome = switch (trial.address) {
        final address? => await _confirmAt(
          address,
          iface,
          trial.token,
          identity,
          deadline: DateTime.now().add(trial.confirmWithin),
          settle: ref.read(addressChangeTimingProvider).settle,
        ),
        null => await _awaitLease(iface, trial, identity),
      };
    } finally {
      if (ref.mounted) state = null;
    }
    if (!ref.mounted || outcome == null) return;
    ref.invalidate(boxNetworkProvider);
    final (kept, message) = outcome;
    toast.show(message, isError: !kept, inPanel: inPanel);
  }

  /// Keeps the change [token] names by reaching the box at its new
  /// [address], and moves this app's connection along when it went to the
  /// address the interface left. Null when this page gave way to the box's
  /// own, which confirms it and comes back to the player.
  Future<(bool, String)?> _confirmAt(
    String address,
    BoxInterface iface,
    String token,
    BoxIdentity identity, {
    required DateTime deadline,
    Duration settle = Duration.zero,
  }) async {
    await Future<void>.delayed(settle);
    if (ref.read(confirmsInBrowserProvider)(address)) {
      final page = Uri(
        scheme: 'http',
        host: address,
        port: supervisorPort,
        path: '/',
        fragment: 'confirm_ipv4=$token&then=player',
      );
      await ref.read(openPageProvider)(page);
      return null;
    }
    final timing = ref.read(addressChangeTimingProvider);
    final there = ref.read(boxAddressingAtProvider(address));
    while (true) {
      try {
        await there.confirm(token, identity);
        break;
      } on BoxActionException catch (e) {
        if (e.code != 'unreachable') return (false, e.message);
        if (DateTime.now().isAfter(deadline)) {
          return (
            false,
            'This device could not reach the streamer at $address, so it '
                'went back to its previous address.',
          );
        }
      }
      await Future<void>.delayed(timing.poll);
    }
    await _followTo(address, identity, from: iface.connection?.current.address);
    return (true, 'The streamer now uses $address.');
  }

  Future<void> _followTo(
    String address,
    BoxIdentity identity, {
    required String? from,
  }) async {
    final settings = ref.read(connectionSettingsProvider);
    final serverId = identity.serverId;
    if (from == null ||
        from == address ||
        settings.host != from ||
        serverId == null) {
      return;
    }
    ref.read(serverEndpointStoreProvider).confirmedAt(serverId, (
      scheme: settings.scheme,
      host: address,
      port: settings.port,
    ));
    await ref
        .read(connectionSettingsProvider.notifier)
        .moveTo(address, settings.port);
  }

  /// Follows an automatic change to the address DHCP gives the box, and
  /// keeps it there. The box keeps its old address until then, so it still
  /// answers here; one that stops has most likely been moved on by another
  /// client, and the app's reconnection finds it.
  Future<(bool, String)?> _awaitLease(
    BoxInterface iface,
    AddressTrial trial,
    BoxIdentity identity,
  ) async {
    final timing = ref.read(addressChangeTimingProvider);
    final deadline = DateTime.now().add(trial.confirmWithin + timing.grace);
    while (true) {
      await Future<void>.delayed(timing.poll);
      final network = await ref.read(boxAddressingProvider)?.network();
      switch (network) {
        case BoxNetwork(
          changeState: 'confirming',
          changeAddress: final address?,
          :final changeRemaining,
        ):
          return _confirmAt(
            address,
            iface,
            trial.token,
            identity,
            deadline: DateTime.now().add(changeRemaining ?? Duration.zero),
          );
        case BoxNetwork(changeState: 'kept'):
          return (true, 'The router assigns the streamer its address now.');
        case BoxNetwork(changeState: 'reverted', :final changeReason):
          return (
            false,
            'The streamer kept its fixed address: '
                '${_revertedBecause(changeReason)}.',
          );
        case _:
      }
      if (DateTime.now().isAfter(deadline)) {
        return network == null
            ? (
                true,
                'The streamer took a new address from the router. Kalinka '
                    'looks for it there.',
              )
            : (
                false,
                'The streamer has not finished changing its address. Look '
                    'again in a moment.',
              );
      }
    }
  }
}

String _revertedBecause(String? reason) => switch (reason) {
  'no_address' => 'the router gave it no address',
  'not_confirmed' => 'nothing reached it at its new address',
  'not_applied' => 'its network service refused the change',
  'not_saved' => 'the new settings could not be saved',
  _ => 'the change did not take',
};

final addressChangeProvider =
    NotifierProvider<AddressChange, AddressChangeProgress?>(AddressChange.new);
