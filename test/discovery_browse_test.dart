import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/providers/discovery_notifier_io.dart';
import 'package:kalinka/providers/discovery_probe.dart';
import 'package:kalinka/providers/discovery_provider.dart';
import 'package:multicast_dns/multicast_dns.dart';

const _type = '_kalinkaplayer._tcp.local';

int _fast(String _) => 5;

/// The servers on the network, by instance name, and every client the
/// notifier asked through.
class _Network {
  final hosts = <String, String>{};
  final clients = <_Client>[];

  MDnsClient newClient() {
    final client = _Client(this);
    clients.add(client);
    return client;
  }
}

/// An mDNS client that answers from [_Network]; its PTR lookup stays open
/// for the window it was asked with, as the real one does.
class _Client extends MDnsClient {
  _Client(this.network);

  final _Network network;
  final _announcements = StreamController<PtrResourceRecord>();
  Duration? window;
  bool stopped = false;

  void announce(String instance) => _announcements.add(
    PtrResourceRecord(_type, 0, domainName: '$instance.$_type'),
  );

  @override
  Future<void> start({
    InternetAddress? listenAddress,
    NetworkInterfacesFactory? interfacesFactory,
    int mDnsPort = 5353,
    InternetAddress? mDnsAddress,
    Function? onError,
  }) async {}

  @override
  Stream<T> lookup<T extends ResourceRecord>(
    ResourceRecordQuery query, {
    Duration timeout = const Duration(seconds: 5),
  }) {
    if (stopped) throw StateError('mDNS client must be started');
    final name = query.fullyQualifiedName;
    final instance = name.split('.').first;
    final host = network.hosts[instance];
    final Stream<ResourceRecord> records = switch (query.resourceRecordType) {
      ResourceRecordType.serverPointer => () {
        window = timeout;
        Timer(timeout, _announcements.close);
        return _announcements.stream;
      }(),
      ResourceRecordType.service => _answer(
        SrvResourceRecord(
          name,
          0,
          target: '$instance.local',
          port: 8000,
          priority: 0,
          weight: 0,
        ),
      ),
      ResourceRecordType.addressIPv4 when host != null => _answer(
        IPAddressResourceRecord(name, 0, address: InternetAddress(host)),
      ),
      ResourceRecordType.text => _answer(
        TxtResourceRecord(
          name,
          0,
          text: 'server_id=$instance-id\ndisplay_name=$instance',
        ),
      ),
      _ => _answer(null),
    };
    return records.cast<T>();
  }

  /// [record], if any, then done. Breaking out of it is awaited, so its
  /// cancel must resolve in fake time: a plain controller's resolves in the
  /// root zone.
  Stream<ResourceRecord> _answer(ResourceRecord? record) {
    final controller = StreamController<ResourceRecord>(onCancel: () async {});
    if (record != null) controller.add(record);
    controller.close();
    return controller.stream;
  }

  @override
  void stop() => stopped = true;
}

void main() {
  /// Runs [body] against IO discovery on [network], inside fake time, each
  /// address answering a probe in [latencyMs].
  void withDiscovery(
    _Network network,
    void Function(FakeAsync async, ProviderContainer container) body, {
    int Function(String host) latencyMs = _fast,
  }) {
    fakeAsync((async) {
      final container = ProviderContainer(
        overrides: [
          discoveryProvider.overrideWith(
            () => IoDiscoveryNotifier(
              newClient: network.newClient,
              probe: (host, _) async => latencyMs(host),
            ),
          ),
        ],
      );
      body(async, container);
      container.dispose();
    });
  }

  test('a browse lists each server as it resolves', () {
    final network = _Network()
      ..hosts['kitchen'] = '192.0.2.10'
      ..hosts['study'] = '192.0.2.11';
    withDiscovery(network, (async, container) {
      container.read(discoveryProvider.notifier).browse();
      async.flushMicrotasks();
      network.clients.single.announce('kitchen');
      async.flushMicrotasks();

      final state = container.read(discoveryProvider);
      expect(state.isScanning, isTrue);
      expect(state.servers.single.name, 'kitchen');
      expect(state.servers.single.serverId, 'kitchen-id');
      expect(state.servers.single.host, '192.0.2.10');

      network.clients.single.announce('study');
      async.flushMicrotasks();
      expect(container.read(discoveryProvider).servers.map((s) => s.name), [
        'kitchen',
        'study',
      ]);
    });
  });

  test('a browse asks again on a fresh client, listening longer each '
      'time', () {
    final network = _Network()
      ..hosts['kitchen'] = '192.0.2.10'
      ..hosts['study'] = '192.0.2.11';
    withDiscovery(network, (async, container) {
      container.read(discoveryProvider.notifier).browse();
      async.flushMicrotasks();
      network.clients.single.announce('kitchen');
      async.elapse(const Duration(seconds: 4));

      expect(network.clients, hasLength(2));
      expect(network.clients.first.stopped, isTrue);
      // Announced only to the second question.
      network.clients.last.announce('study');
      async.flushMicrotasks();
      expect(container.read(discoveryProvider).servers.map((s) => s.name), [
        'kitchen',
        'study',
      ]);

      async.elapse(const Duration(seconds: 8 + 16 + 30));
      expect(
        [for (final client in network.clients) client.window!.inSeconds],
        [4, 8, 16, 30, 30],
      );
      expect(container.read(discoveryProvider).isScanning, isTrue);
    });
  });

  test('an instance whose address does not resolve is asked about again in '
      'the next round', () {
    final network = _Network();
    withDiscovery(network, (async, container) {
      container.read(discoveryProvider.notifier).browse();
      async.flushMicrotasks();
      network.clients.single.announce('kitchen');
      async.elapse(const Duration(seconds: 4));
      expect(container.read(discoveryProvider).servers, isEmpty);

      network.hosts['kitchen'] = '192.0.2.10';
      network.clients.last.announce('kitchen');
      async.flushMicrotasks();
      expect(container.read(discoveryProvider).servers.single.name, 'kitchen');
    });
  });

  test('a server that did not answer, or moved, is listed as it is by the '
      'next round', () {
    final network = _Network()
      ..hosts['kitchen'] = '192.0.2.10'
      ..hosts['study'] = '192.0.2.11';
    var kitchenUp = false;
    withDiscovery(
      network,
      latencyMs: (host) => switch (host) {
        '192.0.2.10' => kitchenUp ? 5 : unreachableLatencyMs,
        _ => 7,
      },
      (async, container) {
        container.read(discoveryProvider.notifier).browse();
        async.flushMicrotasks();
        network.clients.single
          ..announce('kitchen')
          ..announce('study');
        async.elapse(const Duration(seconds: 4));
        List<(String, String, int)> listed() => [
          for (final s in container.read(discoveryProvider).servers)
            (s.name, s.host, s.latencyMs),
        ];
        expect(listed(), [
          ('study', '192.0.2.11', 7),
          ('kitchen', '192.0.2.10', unreachableLatencyMs),
        ]);

        kitchenUp = true;
        network.hosts['study'] = '192.0.2.12';
        network.clients.last
          ..announce('kitchen')
          ..announce('study');
        async.flushMicrotasks();
        expect(listed(), [
          ('kitchen', '192.0.2.10', 5),
          ('study', '192.0.2.12', 7),
        ]);
      },
    );
  });

  test('a new latency alone leaves a listed server as it was', () {
    final network = _Network()
      ..hosts['kitchen'] = '192.0.2.10'
      ..hosts['study'] = '192.0.2.11';
    var round = 0;
    withDiscovery(
      network,
      latencyMs: (host) => switch ((host, round)) {
        ('192.0.2.10', 0) => 3,
        ('192.0.2.11', 0) => 4,
        ('192.0.2.10', _) => 6,
        _ => 2,
      },
      (async, container) {
        container.read(discoveryProvider.notifier).browse();
        async.flushMicrotasks();
        network.clients.single
          ..announce('kitchen')
          ..announce('study');
        async.elapse(const Duration(seconds: 4));

        round = 1;
        network.clients.last
          ..announce('kitchen')
          ..announce('study');
        async.flushMicrotasks();
        expect(
          [
            for (final s in container.read(discoveryProvider).servers)
              (s.name, s.latencyMs),
          ],
          [('kitchen', 3), ('study', 4)],
        );
      },
    );
  });

  test('stopping a browse stops its client, keeps what it found and asks '
      'no more', () {
    final network = _Network()..hosts['kitchen'] = '192.0.2.10';
    withDiscovery(network, (async, container) {
      final discovery = container.read(discoveryProvider.notifier);
      discovery.browse();
      async.flushMicrotasks();
      network.clients.single.announce('kitchen');
      async.flushMicrotasks();

      discovery.stopScan();
      async.flushMicrotasks();
      final state = container.read(discoveryProvider);
      expect(state.isScanning, isFalse);
      expect(state.servers.single.name, 'kitchen');
      expect(network.clients.single.stopped, isTrue);

      async.elapse(const Duration(minutes: 2));
      expect(network.clients, hasLength(1));
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('a scan lists servers as they resolve and ends after its window', () {
    final network = _Network()..hosts['kitchen'] = '192.0.2.10';
    withDiscovery(network, (async, container) {
      container.read(discoveryProvider.notifier).startScan();
      async.flushMicrotasks();
      network.clients.single.announce('kitchen');
      async.flushMicrotasks();
      expect(container.read(discoveryProvider).isScanning, isTrue);
      expect(container.read(discoveryProvider).servers.single.name, 'kitchen');

      async.elapse(const Duration(seconds: 4));
      final state = container.read(discoveryProvider);
      expect(state.isScanning, isFalse);
      expect(state.servers.single.name, 'kitchen');
      expect(network.clients, hasLength(1));
      expect(network.clients.single.stopped, isTrue);
      expect(async.pendingTimers, isEmpty);
    });
  });
}
