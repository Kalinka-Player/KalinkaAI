import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/providers/box_control_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/discovery_types.dart';
import 'package:kalinka/providers/pinned_server.dart';
import 'package:kalinka/providers/saved_servers.dart';
import 'package:kalinka/providers/server_address.dart';
import 'package:kalinka/providers/server_endpoints.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/server_answer.dart';

const _living = (scheme: 'http', host: '10.0.0.5', port: 8000);
const _old = (scheme: 'http', host: '10.0.0.9', port: 8000);

SavedServer _saved(
  String name,
  ServerAddress address, {
  String? id,
  int usedAt = 0,
}) => SavedServer(
  serverId: id,
  name: name,
  address: address,
  lastUsed: DateTime.fromMillisecondsSinceEpoch(usedAt),
);

String _stored(List<SavedServer> servers) =>
    jsonEncode([for (final s in servers) s.toJson()]);

Future<ProviderContainer> _container({
  Map<String, Object> stored = const {},
  List overrides = const [],
  DateTime Function()? now,
}) async {
  SharedPreferences.setMockInitialValues(stored);
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      savedServersProvider.overrideWith(() => SavedServersNotifier(now: now)),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

DiscoveredServer _found(String name, String host, {String? id}) =>
    DiscoveredServer(
      name: name,
      host: host,
      port: 8000,
      latencyMs: 12,
      serverId: id,
      endpoints: [ServerEndpoint(host: host, port: 8000, latencyMs: 12)],
    );

void main() {
  group('saved servers', () {
    test('keep the name, address and last use, most recent first', () async {
      var clock = DateTime.fromMillisecondsSinceEpoch(1000);
      final container = await _container(now: () => clock);
      final saved = container.read(savedServersProvider.notifier);

      saved.used(serverId: 'box-1', name: 'Living room', address: _living);
      clock = DateTime.fromMillisecondsSinceEpoch(2000);
      saved.used(
        serverId: 'box-2',
        name: 'Away',
        address: (scheme: 'https', host: 'music.example.org', port: 443),
      );

      final prefs = container.read(sharedPrefsProvider);
      final again = ProviderContainer(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(again.dispose);
      final servers = again.read(savedServersProvider);
      expect(servers.map((s) => s.name), ['Away', 'Living room']);
      expect(servers.first.address, (
        scheme: 'https',
        host: 'music.example.org',
        port: 443,
      ));
      expect(servers.last.serverId, 'box-1');
      expect(servers.last.lastUsed.millisecondsSinceEpoch, 1000);
    });

    test('keep one entry per server id, at its latest address', () async {
      final container = await _container(
        stored: {
          SavedServersNotifier.key: _stored([
            _saved('Living room', _living, id: 'box-1', usedAt: 2),
            _saved('Study', _old, id: 'box-2', usedAt: 1),
          ]),
        },
      );
      container
          .read(savedServersProvider.notifier)
          .used(
            serverId: 'box-2',
            name: 'Study',
            address: (scheme: 'http', host: '10.0.0.44', port: 8000),
          );

      final servers = container.read(savedServersProvider);
      expect(servers.map((s) => (s.serverId, s.address.host)), [
        ('box-2', '10.0.0.44'),
        ('box-1', '10.0.0.5'),
      ]);
    });

    test(
      'a server that reports an id takes over the entry it had at its '
      'address without one; one without an id leaves an id\'s entry',
      () async {
        final container = await _container(
          stored: {
            SavedServersNotifier.key: _stored([
              _saved('Old box', _old),
              _saved('Living room', _living, id: 'box-1'),
            ]),
          },
        );
        final saved = container.read(savedServersProvider.notifier);

        saved.used(serverId: 'box-9', name: 'Updated box', address: _old);
        saved.used(name: 'Older box', address: _living);

        expect(
          container
              .read(savedServersProvider)
              .map((s) => (s.name, s.serverId, s.address.host)),
          [
            ('Older box', null, '10.0.0.5'),
            ('Updated box', 'box-9', '10.0.0.9'),
            ('Living room', 'box-1', '10.0.0.5'),
          ],
        );
      },
    );

    test(
      'forgetting one takes what the app keeps for it, and only that',
      () async {
        final one = ServerStorageKey.ofServer('box-1');
        final two = ServerStorageKey.ofServer('box-2');
        final old = ServerStorageKey.ofAddress(
          Uri.parse('http://10.0.0.9:8000'),
        );
        final container = await _container(
          stored: {
            SavedServersNotifier.key: _stored([
              _saved('Living room', _living, id: 'box-1'),
              _saved('Study', (
                scheme: 'http',
                host: '10.0.0.6',
                port: 8000,
              ), id: 'box-2'),
              _saved('Old box', _old),
            ]),
            one.pinnedCatalogs: '[]',
            one.catalogFilters: '{}',
            one.wifiCountry: 'GB',
            two.pinnedCatalogs: '[]',
            old.pinnedCatalogs: '[]',
            ServerStorageKey.folderPaths: jsonEncode({
              one.folderPath('folders'): [],
              two.folderPath('folders'): [],
            }),
            ServerEndpointStore.keyOf('box-1'): jsonEncode([
              {'host': '10.0.0.5', 'port': 8000, 'last_seen': 1},
            ]),
            serverIdAtKey('10.0.0.5', 8000): 'box-1',
            serverIdAtKey('10.0.0.6', 8000): 'box-2',
          },
        );
        final prefs = container.read(sharedPrefsProvider);
        final saved = container.read(savedServersProvider.notifier);

        saved.forget(container.read(savedServersProvider).first);

        expect(container.read(savedServersProvider).map((s) => s.name), [
          'Study',
          'Old box',
        ]);
        for (final key in [
          one.pinnedCatalogs,
          one.catalogFilters,
          one.wifiCountry,
          ServerEndpointStore.keyOf('box-1'),
          serverIdAtKey('10.0.0.5', 8000),
        ]) {
          expect(prefs.containsKey(key), isFalse, reason: key);
        }
        expect(prefs.getString(two.pinnedCatalogs), '[]');
        expect(prefs.getString(serverIdAtKey('10.0.0.6', 8000)), 'box-2');
        expect(
          (jsonDecode(
            prefs.getString(ServerStorageKey.folderPaths)!,
          ) as Map).keys,
          [two.folderPath('folders')],
        );

        saved.forget(container.read(savedServersProvider).last);
        expect(prefs.containsKey(old.pinnedCatalogs), isFalse);
        expect(container.read(savedServersProvider).single.name, 'Study');
      },
    );

    test(
      'forgetting a server keeps one without an id at its address',
      () async {
        final container = await _container(
          stored: {
            SavedServersNotifier.key: _stored([
              _saved('Older box', _living, usedAt: 2),
              _saved('Living room', _living, id: 'box-1', usedAt: 1),
            ]),
          },
        );

        container
            .read(savedServersProvider.notifier)
            .forget(container.read(savedServersProvider).last);

        expect(container.read(savedServersProvider).single.name, 'Older box');
      },
    );
  });

  group('rememberUsedServerProvider', () {
    Future<ProviderContainer> connected(
      String host, {
      int port = 8000,
      String scheme = 'http',
      String? id = 'box-1',
      bool canSelect = true,
    }) async {
      final container = await _container(
        stored: {
          ConnectionSettingsNotifier.sharedPrefName: 'Kalinka Server',
          ConnectionSettingsNotifier.sharedPrefHost: host,
          ConnectionSettingsNotifier.sharedPrefPort: port,
          ConnectionSettingsNotifier.sharedPrefScheme: scheme,
        },
        overrides: [
          serverAnswering(id),
          canSelectServerProvider.overrideWithValue(canSelect),
        ],
      );
      container.read(rememberUsedServerProvider);
      await container.read(serverAnswerProvider.future);
      await Future<void>.delayed(Duration.zero);
      return container;
    }

    test('saves the server that answered, and the name it is given '
        'since', () async {
      final container = await connected('10.0.0.5');
      expect(
        container
            .read(savedServersProvider)
            .map((s) => (s.name, s.serverId, s.address)),
        [('Kalinka Server', 'box-1', _living)],
      );

      await container
          .read(connectionSettingsProvider.notifier)
          .updateName('Living room');
      expect(container.read(savedServersProvider).single.name, 'Living room');
    });

    test('saves a server too old to report an id by its address', () async {
      final container = await connected('10.0.0.9', id: null);
      final server = container.read(savedServersProvider).single;
      expect(server.serverId, isNull);
      expect(server.address, _old);
    });

    test('leaves out the demo, and clients tied to one server', () async {
      final demo = await connected(
        'demo.kalinkaplayer.com',
        port: 443,
        scheme: 'https',
      );
      expect(demo.read(savedServersProvider), isEmpty);

      final display = await connected('10.0.0.5', canSelect: false);
      expect(display.read(savedServersProvider), isEmpty);
    });
  });

  test('the connection carries the id last confirmed at its address, and '
      'none once a server without one has answered there', () async {
    final container = await _container(
      stored: {
        ConnectionSettingsNotifier.sharedPrefName: 'Living room',
        ConnectionSettingsNotifier.sharedPrefHost: '10.0.0.5',
        ConnectionSettingsNotifier.sharedPrefPort: 8000,
        ConnectionSettingsNotifier.sharedPrefScheme: 'http',
        serverIdAtKey('10.0.0.5', 8000): 'box-1',
      },
    );
    Future<String?> listedId() async {
      final page = container.listen(connectionAsSavedProvider, (_, _) {});
      final id = page.read()?.serverId;
      page.close();
      await Future<void>.delayed(Duration.zero);
      return id;
    }

    expect(await listedId(), 'box-1');
    container.read(serverEndpointStoreProvider).unidentifiedAt(_living);
    expect(await listedId(), isNull);
  });

  group('listServers', () {
    final living = _saved('Living room', _living, id: 'box-1', usedAt: 3);
    final study = _saved(
      'Study',
      (scheme: 'http', host: '10.0.0.6', port: 8000),
      id: 'box-2',
      usedAt: 2,
    );
    final old = _saved('Old box', _old, usedAt: 1);

    test('lists the saved servers before anything is announced, the '
        'current one first', () {
      final listing = listServers(
        saved: [living, study, old],
        found: const [],
        current: _saved('Study', study.address, id: 'box-2'),
      );
      expect(listing.yours.map((r) => (r.saved.name, r.current)), [
        ('Study', true),
        ('Living room', false),
        ('Old box', false),
      ]);
      expect(listing.fresh, isEmpty);
    });

    test('merges an announcement into its saved server by id, wherever it '
        'is announced', () {
      final moved = _found('Study', '10.0.0.77', id: 'box-2');
      final kitchen = _found('Kitchen', '10.0.0.8', id: 'box-3');
      final listing = listServers(
        saved: [living, study],
        found: [moved, kitchen],
      );
      expect(listing.yours.map((r) => r.announced), [null, moved]);
      expect(listing.fresh, [kitchen]);
    });

    test('a server without an id is known by its address; another server '
        'at a saved server\'s address is new', () {
      final oldAgain = _found('Old box', '10.0.0.9');
      final stranger = _found('Stranger', '10.0.0.5', id: 'box-7');
      final listing = listServers(
        saved: [living, old],
        found: [stranger, oldAgain],
      );
      expect(listing.yours.map((r) => r.announced), [null, oldAgain]);
      expect(listing.fresh, [stranger]);
    });

    test('the connection is listed once: under its saved entry when it '
        'has moved, and on its own before it is saved', () {
      final moved = listServers(
        saved: [living, study],
        found: const [],
        current: _saved('Study', (
          scheme: 'http',
          host: '10.0.0.77',
          port: 8000,
        ), id: 'box-2'),
      );
      expect(moved.yours.map((r) => (r.saved.name, r.current)), [
        ('Study', true),
        ('Living room', false),
      ]);

      final unsaved = listServers(
        saved: [living],
        found: [_found('New box', '10.0.0.20')],
        current: _saved('New box', (
          scheme: 'http',
          host: '10.0.0.20',
          port: 8000,
        )),
      );
      expect(unsaved.yours.map((r) => (r.saved.name, r.current)), [
        ('New box', true),
        ('Living room', false),
      ]);
      expect(unsaved.yours.first.announced?.host, '10.0.0.20');
      expect(unsaved.fresh, isEmpty);
    });

    test('a server saved at the connection\'s address with another id is '
        'not taken for it', () {
      final listing = listServers(
        saved: [living, study],
        found: const [],
        current: _saved('Kalinka Server', _living, id: 'box-8'),
      );
      expect(listing.yours.map((r) => (r.saved.serverId, r.current)), [
        ('box-8', true),
        ('box-1', false),
        ('box-2', false),
      ]);
    });
  });
}
