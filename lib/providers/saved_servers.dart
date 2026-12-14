/// The servers this app has connected to, listed under Your servers when
/// choosing another, whether or not this network announces them.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'box_control_provider.dart';
import 'connection_settings_provider.dart';
import 'demo_mode.dart';
import 'discovery_types.dart';
import 'pinned_server.dart';
import 'server_address.dart';
import 'server_endpoints.dart';
import 'server_failover.dart';

/// A server this app has connected to.
class SavedServer {
  /// The id it reports; null for a server too old to report one, which is
  /// told apart by its address alone.
  final String? serverId;
  final String name;

  /// Where it last answered.
  final ServerAddress address;
  final DateTime lastUsed;

  const SavedServer({
    this.serverId,
    required this.name,
    required this.address,
    required this.lastUsed,
  });

  /// Where the app keeps what belongs to this server.
  ServerStorageKey get storageKey {
    final id = serverId;
    return id == null
        ? ServerStorageKey.ofAddress(
            Uri(scheme: address.scheme, host: address.host, port: address.port),
          )
        : ServerStorageKey.ofServer(id);
  }

  /// Whether [other] is this server: by id, or for a server without one, by
  /// its address. A server that has an id now may be one that had none at
  /// this address before an update.
  bool isSameAs(SavedServer other) {
    final id = serverId;
    return id != null ? id == other.serverId : address == other.address;
  }

  /// Whether [server] is this one announcing itself, by the same rule.
  bool isAnnouncedBy(DiscoveredServer server) {
    final id = serverId;
    if (id != null) return id == server.serverId;
    return address.scheme == 'http' &&
        server.announcesAt(address.host, address.port);
  }

  Map<String, Object> toJson() => {
    'server_id': ?serverId,
    'name': name,
    'scheme': address.scheme,
    'host': address.host,
    'port': address.port,
    'last_used': lastUsed.millisecondsSinceEpoch,
  };

  static SavedServer? fromJson(Object? json) => switch (json) {
    {
      'name': final String name,
      'scheme': final String scheme,
      'host': final String host,
      'port': final int port,
      'last_used': final int lastUsed,
    } =>
      SavedServer(
        serverId: switch (json['server_id']) {
          final String id when id.isNotEmpty => id,
          _ => null,
        },
        name: name,
        address: (scheme: scheme, host: host, port: port),
        lastUsed: DateTime.fromMillisecondsSinceEpoch(lastUsed),
      ),
    _ => null,
  };

  @override
  String toString() =>
      'SavedServer($name, ${serverId ?? 'no id'}, '
      '${address.scheme}://${address.host}:${address.port})';
}

/// Every server this app has connected to, the most recently used first.
class SavedServersNotifier extends Notifier<List<SavedServer>> {
  SavedServersNotifier({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const key = 'Kalinka.savedServers.v1';

  final DateTime Function() _now;
  late SharedPreferences _prefs;

  @override
  List<SavedServer> build() {
    _prefs = ref.watch(sharedPrefsProvider);
    final json = _prefs.getString(key);
    if (json == null) return const [];
    try {
      return [
        for (final entry in jsonDecode(json) as List)
          ?SavedServer.fromJson(entry),
      ]..sort((a, b) => b.lastUsed.compareTo(a.lastUsed));
    } catch (_) {
      return const [];
    }
  }

  /// The server at [address] answered as [serverId], so that is its address
  /// now, and it was used now.
  void used({
    String? serverId,
    required String name,
    required ServerAddress address,
  }) {
    final server = SavedServer(
      serverId: serverId,
      name: name,
      address: address,
      lastUsed: _now(),
    );
    _save([
      server,
      for (final saved in state)
        if (!saved.isSameAs(server)) saved,
    ]);
  }

  /// Takes [server] off the list, with everything the app keeps for it.
  void forget(SavedServer server) {
    // Both ways: an id-less server saved at the same address is another one.
    _save([
      for (final saved in state)
        if (!saved.isSameAs(server) || !server.isSameAs(saved)) saved,
    ]);
    forgetServerState(_prefs, server.storageKey);
    final id = server.serverId;
    if (id != null) ref.read(serverEndpointStoreProvider).forget(id);
  }

  void _save(List<SavedServer> servers) {
    state = servers;
    _prefs
        .setString(key, jsonEncode([for (final s in servers) s.toJson()]))
        .ignore();
  }
}

final savedServersProvider =
    NotifierProvider<SavedServersNotifier, List<SavedServer>>(
      SavedServersNotifier.new,
    );

/// Saves each server the app connects to, under the name it goes by. Watched
/// from the app root, as the record of its identity is.
final rememberUsedServerProvider = Provider<void>((ref) {
  void record() {
    if (!ref.read(canSelectServerProvider)) return;
    final settings = ref.read(connectionSettingsProvider);
    final answer = ref.read(serverAnswerProvider).value;
    // The demo has its own way in.
    if (answer == null ||
        answer.server != settings.baseUrl ||
        settings.address == demoServer()) {
      return;
    }
    ref
        .read(savedServersProvider.notifier)
        .used(
          serverId: answer.id,
          name: settings.name,
          address: settings.address,
        );
  }

  ref.listen(serverAnswerProvider, (_, next) {
    if (next is AsyncData) record();
  });
  ref.listen(connectionSettingsProvider.select((s) => s.name), (_, _) {
    record();
  });
});

/// The connection as Your servers lists it, with the id of the server to
/// follow from its address: it may not have answered yet, or not since it was
/// saved. Read afresh each time the page opens, as an answer moves the record.
final connectionAsSavedProvider = Provider.autoDispose<SavedServer?>((ref) {
  final settings = ref.watch(connectionSettingsProvider);
  if (!settings.isSet) return null;
  return SavedServer(
    serverId: ref
        .watch(serverEndpointStoreProvider)
        .serverIdAt(settings.address),
    name: settings.name,
    address: settings.address,
    lastUsed: DateTime.fromMillisecondsSinceEpoch(0),
  );
});

/// How long a saved server has to say which it is before its row says it
/// does not answer: an address leased to something else since must not hold
/// the row at Checking.
const savedServerProbeTimeout = Duration(seconds: 2);

final savedServerProbeProvider = Provider<ServerIdProbe>(
  (ref) => serverIdProbe(timeout: savedServerProbeTimeout),
);

/// A row of Your servers.
class ListedServer {
  final SavedServer saved;

  /// What this network announces for it, if anything.
  final DiscoveredServer? announced;

  /// Whether it is the server the app is set to.
  final bool current;

  const ListedServer(this.saved, {this.announced, this.current = false});
}

/// Your servers, the [current] one first and listed even before it has been
/// saved, each with what [found] announces for it; and the rest of [found],
/// which none of them is.
({List<ListedServer> yours, List<DiscoveredServer> fresh}) listServers({
  required List<SavedServer> saved,
  required List<DiscoveredServer> found,
  SavedServer? current,
}) {
  final servers = [...saved];
  if (current != null) {
    final id = current.serverId;
    // A server saved at this address with another id has left it.
    var index = servers.indexWhere(
      (s) =>
          s.address == current.address &&
          (id == null || s.serverId == null || s.serverId == id),
    );
    if (index < 0 && id != null) {
      index = servers.indexWhere((s) => s.serverId == id);
    }
    servers.insert(0, index < 0 ? current : servers.removeAt(index));
  }
  final fresh = [...found];
  final yours = [
    for (final (i, server) in servers.indexed)
      ListedServer(
        server,
        announced: switch (fresh.indexWhere(server.isAnnouncedBy)) {
          -1 => null,
          final at => fresh.removeAt(at),
        },
        current: current != null && i == 0,
      ),
  ];
  return (yours: yours, fresh: fresh);
}
