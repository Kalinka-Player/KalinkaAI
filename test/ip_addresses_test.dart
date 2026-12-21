import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/box_network.dart';
import 'package:kalinka/providers/address_change_provider.dart';
import 'package:kalinka/providers/box_control_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/supervisor_api.dart';
import 'package:kalinka/providers/toast_provider.dart';
import 'package:kalinka/widgets/network/ipv4_fields.dart';

import 'support/addressing_fakes.dart';

Future<ProviderContainer> _container({
  required FakeAddressing here,
  Map<String, FakeAddressing> there = const {},
  String host = '192.168.50.104',
  bool browser = false,
  List<Uri>? opened,
}) async {
  final container = ProviderContainer(
    overrides: await addressingOverrides(
      here: here,
      there: there,
      host: host,
      browser: browser,
      opened: opened,
    ),
  );
  addTearDown(container.dispose);
  await container.read(boxControlProvider.future);
  return container;
}

Future<BoxInterface> _wifi(ProviderContainer container) async =>
    (await container.read(boxNetworkProvider.future))!.interfaces[1];

/// Waits for the change the app follows to settle.
Future<void> _settled(ProviderContainer container) async {
  for (
    var i = 0;
    i < 500 && container.read(addressChangeProvider) != null;
    i++
  ) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  expect(container.read(addressChangeProvider), isNull);
}

const _fixed = Ipv4Settings.fixed(
  Ipv4Config(
    address: '192.168.50.60',
    prefix: 24,
    gateway: '192.168.50.1',
    dns: ['192.168.50.1'],
  ),
);

void main() {
  group('the supervisor’s answers', () {
    test('read the interfaces and the change', () {
      final leased = BoxNetwork.fromJson({
        ...piNetwork,
        'change': {
          'state': 'confirming',
          'method': 'auto',
          'address': '192.168.50.77',
          'remaining_seconds': 97,
        },
      })!;
      expect(leased.changeAddress, '192.168.50.77');
      expect(leased.changeRemaining, const Duration(seconds: 97));
      expect(leased.changing, isTrue);
      final network = BoxNetwork.fromJson({
        ...piNetwork,
        'change': {'state': 'reverted', 'reason': 'not_confirmed'},
      })!;
      expect(network.changeAddress, isNull);
      expect(network.changeRemaining, isNull);
      expect(network.interfaces.map((i) => (i.name, i.kind)), [
        ('end0', BoxInterfaceKind.wired),
        ('wlan0', BoxInterfaceKind.wifi),
      ]);
      expect(network.interfaces[0].connection, isNull);
      final wifi = network.interfaces[1].connection!;
      expect(wifi.ssid, 'Home');
      expect(wifi.saved.method, Ipv4Method.automatic);
      expect(wifi.current.address, '192.168.50.104');
      expect(wifi.current.dns, ['192.168.50.1']);
      expect(network.changeReason, 'not_confirmed');
      expect(network.changing, isFalse);
      expect(BoxNetwork.fromJson({'interfaces': 'none'}), isNull);
    });

    test('ask for settings as set_ipv4 takes them', () {
      expect(const Ipv4Settings.automatic().toJson(), {'method': 'auto'});
      expect(_fixed.toJson(), {
        'method': 'manual',
        'address': '192.168.50.60',
        'prefix': 24,
        'gateway': '192.168.50.1',
        'dns': ['192.168.50.1'],
      });
      expect(
        const Ipv4Settings.fixed(Ipv4Config(address: '10.0.0.5', prefix: 8))
            .toJson(),
        {'method': 'manual', 'address': '10.0.0.5', 'prefix': 8, 'dns': []},
      );
    });

    test('say which interfaces are up, and which can change', () {
      final network = BoxNetwork.fromJson({
        'interfaces': [
          {
            'interface': 'end0',
            'kind': 'wired',
            'connected': false,
            'connection': {
              'name': 'Wired connection 1',
              'ipv4': {'method': 'manual', 'address': '192.168.50.20'},
              'current': {'address': null},
            },
          },
          {'interface': 'end1', 'kind': 'wired', 'connection': null},
          {'interface': 'wlan0', 'kind': 'wifi', 'connected': false},
          {'interface': 'wlan1', 'kind': 'wifi', 'connected': true},
        ],
      })!;
      final [end0, end1, wlan0, wlan1] = network.interfaces;
      expect(end0.connected, isFalse);
      expect(end0.connection!.saved.config.address, '192.168.50.20');
      expect(end0.changeable, isTrue);
      expect(
        (end1.connected, end1.changeable),
        (false, true),
        reason: 'an older supervisor lists a connection only while it is up',
      );
      expect(wlan0.changeable, isFalse);
      expect(wlan1.changeable, isFalse, reason: 'the hotspot sets its own');
    });

    test('tell a change on trial from settings saved at once', () {
      expect(
        AddressChangeReply.fromJson({
          'state': 'kept',
          'token': null,
          'confirm_within': 0,
        }),
        isA<AddressSaved>(),
      );
      expect(
        AddressChangeReply.fromJson({
          'state': 'applying',
          'token': 't',
          'address': '192.168.50.60',
          'confirm_within': 120,
        }),
        isA<AddressTrial>()
            .having((t) => t.token, 'token', 't')
            .having((t) => t.confirmWithin.inSeconds, 'within', 120),
      );
      expect(AddressChangeReply.fromJson({'state': 'applying'}), isNull);
    });

    test('refuse the fixed addresses the app refuses first', () {
      String? problem(
        String address, {
        int prefix = 24,
        String? gateway,
        List<String> dns = const [],
      }) => fixedAddressProblem(
        Ipv4Config(
          address: address,
          prefix: prefix,
          gateway: gateway,
          dns: dns,
        ),
      );
      expect(problem('192.168.1.50'), isNull);
      expect(problem('10.255.255.254', prefix: 8), isNull);
      expect(
        problem('192.168.1.50', gateway: '192.168.1.1', dns: ['1.1.1.1']),
        isNull,
      );
      for (final address in [
        '192.168.1.0',
        '192.168.1.255',
        '192.168.1',
        '192.168.1.256',
        '192.168.01.5',
        '127.0.0.1',
        '169.254.1.5',
        '224.0.0.5',
        'streamer',
      ]) {
        expect(problem(address), 'invalid_address', reason: address);
      }
      expect(problem('192.168.1.50', prefix: 31), 'invalid_address');
      for (final gateway in ['192.168.1.50', '192.168.2.1', '192.168.1.255']) {
        expect(
          problem('192.168.1.50', gateway: gateway),
          'invalid_gateway',
          reason: gateway,
        );
      }
      expect(problem('192.168.1.50', dns: ['router']), 'invalid_dns');
      expect(
        problem('192.168.1.50', dns: ['1.1.1.1', '1.1.1.1']),
        'invalid_dns',
      );
    });

    test('offer a typed address only once it can be sent', () {
      final draft = Ipv4Draft(method: Ipv4Method.fixed);
      addTearDown(draft.dispose);
      for (final text in ['', '192.168.1', '192.168.1.50:8000', 'http://[']) {
        draft.address.text = text;
        expect(draft.readyAddress, isNull, reason: text);
      }
      draft.address.text = ' 192.168.1.50 ';
      expect(draft.readyAddress, '192.168.1.50');
      draft.method = Ipv4Method.automatic;
      expect(draft.readyAddress, isNull);
    });

    test('list the saved networks', () {
      final saved = SavedWifiNetwork.listFromJson({
        'networks': [
          {'ssid': 'Home', 'in_use': true},
          {'ssid': 'Cafe', 'in_use': false},
          {'in_use': false},
        ],
      })!;
      expect(saved.map((n) => (n.ssid, n.inUse)), [
        ('Home', true),
        ('Cafe', false),
      ]);
      expect(SavedWifiNetwork.listFromJson({'networks': null}), isNull);
    });

    test('name masks and interfaces', () {
      expect(subnetMask(24), '255.255.255.0');
      expect(subnetMask(8), '255.0.0.0');
      expect(subnetMask(30), '255.255.255.252');
      const a = BoxInterface(name: 'end0', kind: BoxInterfaceKind.wired);
      const b = BoxInterface(name: 'end1', kind: BoxInterfaceKind.wired);
      const w = BoxInterface(name: 'wlan0', kind: BoxInterfaceKind.wifi);
      expect(interfaceLabel(a, const [a, w]), 'Ethernet');
      expect(interfaceLabel(b, const [a, b, w]), 'Ethernet (end1)');
      expect(interfaceLabel(w, const [a, b, w]), 'Wi-Fi');
    });
  });

  test('Ethernet with nothing up keeps settings saved at once', () async {
    final here = FakeAddressing()..trial = const AddressSaved();
    final container = await _container(here: here);
    final end0 = (await container.read(boxNetworkProvider.future))!
        .interfaces[0];
    final refused = await container
        .read(addressChangeProvider.notifier)
        .apply(end0, _fixed);
    expect(refused, isNull);
    expect(here.set.single.$1, 'end0');
    expect(container.read(addressChangeProvider), isNull);
    expect(here.confirmed, isEmpty);
    expect(
      container.read(toastProvider).single.message,
      contains('once a cable is connected'),
    );
  });

  group('a fixed address', () {
    test('is confirmed at the new address, and the app moves there', () async {
      final there = FakeAddressing()..confirmations.insert(0, unreachable);
      final here = FakeAddressing();
      final container = await _container(
        here: here,
        there: {'192.168.50.60': there},
      );

      final refused = await container
          .read(addressChangeProvider.notifier)
          .apply(await _wifi(container), _fixed);
      expect(refused, isNull);
      expect(container.read(addressChangeProvider)?.interface, 'wlan0');
      await _settled(container);

      expect(here.set.single.$1, 'wlan0');
      expect(here.set.single.$3, const BoxIdentity(serverId: 'box-1'));
      expect(there.confirmed, [
        ('token-1', const BoxIdentity(serverId: 'box-1')),
        ('token-1', const BoxIdentity(serverId: 'box-1')),
      ]);
      expect(here.confirmed, isEmpty);
      expect(container.read(connectionSettingsProvider).host, '192.168.50.60');
      expect(
        container.read(toastProvider).single.message,
        'The streamer now uses 192.168.50.60.',
      );
    });

    test('leaves a connection by name where it is', () async {
      final container = await _container(
        here: FakeAddressing(),
        there: {'192.168.50.60': FakeAddressing()},
        host: 'kalinka.local',
      );
      await container
          .read(addressChangeProvider.notifier)
          .apply(await _wifi(container), _fixed);
      await _settled(container);
      expect(container.read(connectionSettingsProvider).host, 'kalinka.local');
    });

    test('this device cannot reach is left to revert', () async {
      final here = FakeAddressing()
        ..trial = const AddressTrial(
          token: 'token-1',
          address: '192.168.50.60',
          confirmWithin: Duration.zero,
        );
      final there = FakeAddressing()..confirmations[0] = unreachable;
      final container = await _container(
        here: here,
        there: {'192.168.50.60': there},
      );
      await container
          .read(addressChangeProvider.notifier)
          .apply(await _wifi(container), _fixed);
      await _settled(container);

      final toast = container.read(toastProvider).single;
      expect(toast.isError, isTrue);
      expect(
        toast.message,
        contains('could not reach the streamer at 192.168.50.60'),
      );
      expect(container.read(connectionSettingsProvider).host, '192.168.50.104');
    });

    test('in a browser opens the streamer’s page there to confirm', () async {
      final opened = <Uri>[];
      final container = await _container(
        here: FakeAddressing(),
        browser: true,
        opened: opened,
      );
      await container
          .read(addressChangeProvider.notifier)
          .apply(await _wifi(container), _fixed);
      await _settled(container);
      expect(opened, [
        Uri.parse(
          'http://192.168.50.60:8001/#confirm_ipv4=token-1&then=player',
        ),
      ]);
      expect(container.read(toastProvider), isEmpty);
    });

    test('the box refuses is never begun', () async {
      final here = FakeAddressing()
        ..refusal = BoxActionException(
          'invalid_gateway',
          boxRefusal('invalid_gateway'),
        );
      final container = await _container(here: here);
      final refused = await container
          .read(addressChangeProvider.notifier)
          .apply(await _wifi(container), _fixed);
      expect(refused, boxRefusal('invalid_gateway'));
      expect(container.read(addressChangeProvider), isNull);
    });
  });

  group('an automatic address', () {
    const automatic = Ipv4Settings.automatic();
    AddressTrial trial({int within = 60}) => AddressTrial.fromJson({
      'action': 'set_ipv4',
      'token': 'token-2',
      'address': null,
      'confirm_within': within,
    })!;

    /// A box that has no address from DHCP yet, then [leased].
    FakeAddressing leasing(String leased) => FakeAddressing()
      ..trial = trial()
      ..reports.insertAll(0, [
        piNetwork,
        {
          ...piNetwork,
          'change': {'state': 'confirming', 'address': null},
        },
        {
          ...piNetwork,
          'change': {
            'state': 'confirming',
            'address': leased,
            'remaining_seconds': 120,
          },
        },
      ]);

    test(
      'is confirmed where DHCP put the box, and the app moves there',
      () async {
        final here = leasing('192.168.50.77');
        final there = FakeAddressing()..confirmations.insert(0, unreachable);
        final container = await _container(
          here: here,
          there: {'192.168.50.77': there},
        );
        await container
            .read(addressChangeProvider.notifier)
            .apply(await _wifi(container), automatic);
        await _settled(container);
        expect(here.set.single.$2, {'method': 'auto'});
        expect(there.confirmed.map((c) => c.$1), ['token-2', 'token-2']);
        expect(here.confirmed, isEmpty);
        expect(
          container.read(connectionSettingsProvider).host,
          '192.168.50.77',
        );
        expect(
          container.read(toastProvider).single.message,
          'The streamer now uses 192.168.50.77.',
        );
      },
    );

    test('in a browser opens the streamer’s page where DHCP put it', () async {
      final opened = <Uri>[];
      final container = await _container(
        here: leasing('192.168.50.77'),
        browser: true,
        opened: opened,
      );
      await container
          .read(addressChangeProvider.notifier)
          .apply(await _wifi(container), automatic);
      await _settled(container);
      expect(opened, [
        Uri.parse(
          'http://192.168.50.77:8001/#confirm_ipv4=token-2&then=player',
        ),
      ]);
    });

    test('kept by another client is reported', () async {
      final here = FakeAddressing()
        ..trial = trial()
        ..reports.insertAll(0, [
          piNetwork,
          {
            ...piNetwork,
            'change': {'state': 'kept', 'address': '192.168.50.104'},
          },
        ]);
      final container = await _container(here: here);
      await container
          .read(addressChangeProvider.notifier)
          .apply(await _wifi(container), automatic);
      await _settled(container);
      expect(
        container.read(toastProvider).single.message,
        'The router assigns the streamer its address now.',
      );
    });

    test('that DHCP never gives leaves the fixed one', () async {
      final here = FakeAddressing()
        ..trial = trial()
        ..reports.insertAll(0, [
          piNetwork,
          {
            ...piNetwork,
            'change': {'state': 'reverted', 'reason': 'no_address'},
          },
        ]);
      final container = await _container(here: here);
      await container
          .read(addressChangeProvider.notifier)
          .apply(await _wifi(container), automatic);
      await _settled(container);
      final toast = container.read(toastProvider).single;
      expect(toast.isError, isTrue);
      expect(
        toast.message,
        'The streamer kept its fixed address: the router gave it no address.',
      );
    });

    test('from a box that stops answering means it moved', () async {
      final here = FakeAddressing(network: null)
        ..trial = trial(within: 0)
        ..reports.insert(0, piNetwork);
      final container = await _container(here: here);
      await container
          .read(addressChangeProvider.notifier)
          .apply(await _wifi(container), automatic);
      await _settled(container);
      expect(
        container.read(toastProvider).single.message,
        startsWith('The streamer took a new address from the router.'),
      );
    });

    test('still under way once the wait is over is reported so', () async {
      final here =
          FakeAddressing(
              network: {
                ...piNetwork,
                'change': {'state': 'reverting'},
              },
            )
            ..trial = trial(within: 0)
            ..reports.insert(0, piNetwork);
      final container = await _container(here: here);
      await container
          .read(addressChangeProvider.notifier)
          .apply(await _wifi(container), automatic);
      await _settled(container);
      final toast = container.read(toastProvider).single;
      expect(toast.isError, isTrue);
      expect(toast.message, startsWith('The streamer has not finished'));
    });
  });
}
