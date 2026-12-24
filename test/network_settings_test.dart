import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/box_network.dart';
import 'package:kalinka/providers/address_change_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/saved_networks_provider.dart';
import 'package:kalinka/providers/supervisor_api.dart';
import 'package:kalinka/providers/toast_provider.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/network/network_settings.dart';
import 'package:kalinka/widgets/network/wifi_picker_sheet.dart';
import 'package:kalinka/widgets/onboarding/step_network.dart';

import 'support/addressing_fakes.dart';
import 'support/device_wording.dart';
import 'support/setup_api_fake.dart';
import 'support/soundcard_fakes.dart';

/// What `/v1/setup` says of a streamer on [kind], with nearby networks found
/// by an earlier scan.
Map<String, dynamic> _status({
  String kind = 'wifi',
  bool wifiCanDisable = false,
  bool hotspot = false,
}) => {
  'available': true,
  'server_id': 'box-1',
  'wifi_country': 'GB',
  'wifi_enabled': true,
  'wifi_can_disable': wifiCanDisable,
  'hotspot': hotspot,
  'host_name': 'kalinka',
  'host_name_editable': true,
  'server_name': 'Living Room',
  'network': {
    'connected': true,
    'kind': kind,
    'address': kind == 'wifi' ? '192.168.50.104' : '192.168.50.20',
    'ssid': ?(kind == 'wifi' ? 'Home' : null),
  },
  'setup': {
    'state': 0,
    'scan_state': 'idle',
    'networks': [
      {'ssid': 'Library', 'signal': -85, 'security': 'wpa2'},
      {'ssid': 'Open', 'signal': -50, 'security': 'open'},
      {'ssid': 'Home', 'signal': -70, 'security': 'wpa2'},
      {'ssid': 'Cafe', 'signal': -55, 'security': 'wpa2'},
      {'ssid': 'Cafe', 'signal': -90, 'security': 'wpa2'},
      {'ssid': 'Office', 'signal': -60, 'security': 'wpa2'},
    ],
  },
};

/// Both interfaces up: Ethernet beside the Wi-Fi of [piNetwork].
final _bothUp = {
  ...piNetwork,
  'interfaces': [
    {
      'interface': 'end0',
      'kind': 'wired',
      'connected': true,
      'connection': {
        'name': 'Wired connection 1',
        'ipv4': {'method': 'auto', 'dns': []},
        'current': {
          'address': '192.168.50.20',
          'prefix': 24,
          'gateway': '192.168.50.1',
          'dns': ['192.168.50.1'],
        },
      },
    },
    (piNetwork['interfaces'] as List)[1],
  ],
};

final _info = supervisorInfo(
  actions: const {'reboot', 'poweroff', setIpv4Action, forgetNetworkAction},
);

class _FakeSaved implements SavedNetworksApi {
  final networks = [
    const SavedWifiNetwork(ssid: 'Home', inUse: true),
    const SavedWifiNetwork(ssid: 'Office'),
  ];
  final forgotten = <(String, BoxIdentity)>[];

  @override
  Future<List<SavedWifiNetwork>?> list() async => [...networks];

  @override
  Future<void> forget(String ssid, BoxIdentity identity) async {
    forgotten.add((ssid, identity));
    networks.removeWhere((n) => n.ssid == ssid);
  }
}

typedef _Page = ({
  ProviderContainer container,
  FakeSetupApi setup,
  FakeAddressing here,
  _FakeSaved saved,
});

Future<_Page> _pump(
  WidgetTester tester, {
  Map<String, dynamic>? status,
  SupervisorInfo? info,
  Map<String, FakeAddressing> there = const {},
  double width = 900,
  Object? addresses = piNetwork,
}) async {
  final setup = FakeSetupApi(status ?? _status());
  final here = FakeAddressing(network: addresses);
  final saved = _FakeSaved();
  final container = ProviderContainer(
    overrides: [
      ...await addressingOverrides(
        here: here,
        there: there,
        info: info ?? _info,
      ),
      savedNetworksApiProvider.overrideWithValue(saved),
    ],
  );
  addTearDown(container.dispose);
  tester.platformDispatcher.localesTestValue = const [Locale('en', 'GB')];
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  tester.view
    ..physicalSize = Size(width, 2400)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_tree(container, setup));
  await tester.pumpAndSettle();
  return (container: container, setup: setup, here: here, saved: saved);
}

Widget _tree(ProviderContainer container, FakeSetupApi setup) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: NetworkSettings(endpoint: setup.base, api: setup),
          ),
        ),
      ),
    );

Finder _row(String key) => find.byKey(ValueKey(key));

/// Opens the picker, and waits for the scan it starts to report.
Future<void> _openPicker(WidgetTester tester) async {
  await tester.tap(_row('wifi-network'));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();
}

/// Lets the toasts shown go, as they do by themselves.
Future<void> _toastsGone(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 10));

/// The texts of [labels] from top to bottom.
List<String> _topToBottom(WidgetTester tester, List<String> labels) =>
    [...labels]..sort(
      (a, b) => tester
          .getTopLeft(find.text(a).first)
          .dy
          .compareTo(tester.getTopLeft(find.text(b).first).dy),
    );

void main() {
  testWidgets('shows the connection, then Ethernet and Wi-Fi, no scan', (
    tester,
  ) async {
    final page = await _pump(tester);
    expect(find.text('Home'), findsWidgets);
    expect(find.text('Connected'), findsOne);
    expect(find.text('Wi-Fi · 192.168.50.104'), findsOne);
    expect(find.text('kalinka.local'), findsOne);
    expect(_topToBottom(tester, ['Local address', 'Ethernet', 'Wi-Fi']), [
      'Local address',
      'Ethernet',
      'Wi-Fi',
    ]);
    expect(find.text('Not connected'), findsOne);
    expect(find.text('2 networks'), findsOne);
    expect(find.textContaining('Wi-Fi channels'), findsOne);
    expect(find.text('Cafe'), findsNothing);
    expect(page.setup.commands, isEmpty);
    expect(callingItBoxOrPi(shownText(tester)), isEmpty);
  });

  testWidgets('fits a narrow phone', (tester) async {
    await _pump(tester, width: 320, addresses: _bothUp);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lists every connection that is up, Ethernet first', (
    tester,
  ) async {
    await _pump(tester, addresses: _bothUp);
    expect(find.text('Connected'), findsNWidgets(3));
    expect(
      _topToBottom(tester, [
        'Wi-Fi · 192.168.50.104',
        'Ethernet · 192.168.50.20',
      ]),
      ['Ethernet · 192.168.50.20', 'Wi-Fi · 192.168.50.104'],
    );
  });

  testWidgets('names the one connection an older streamer reports', (
    tester,
  ) async {
    await _pump(
      tester,
      status: _status(kind: 'wired'),
      info: supervisorInfo(),
    );
    expect(find.text('Ethernet · 192.168.50.20'), findsOne);
    expect(find.text('Connected'), findsNWidgets(2));
    expect(find.text('Wi-Fi · 192.168.50.104'), findsNothing);
  });

  testWidgets('follows the streamer to the address it moved to', (
    tester,
  ) async {
    final page = await _pump(tester);
    var oldReads = 0;
    page.setup.readStatus = () async {
      oldReads++;
      return page.setup.response;
    };
    final moved = FakeSetupApi({..._status(), 'host_name': 'kalinka-2'});
    await tester.pumpWidget(_tree(page.container, moved));
    await tester.pumpAndSettle();
    expect(find.text('kalinka-2.local'), findsOne);
    final before = oldReads;
    await tester.pump(const Duration(seconds: 6));
    expect(oldReads, before);
  });

  testWidgets('copies the address and the local address', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final page = await _pump(tester);
    await tester.tap(find.byTooltip('Copy the Wi-Fi address'));
    await tester.pump();
    await tester.tap(find.byTooltip('Copy the local address'));
    await tester.pump();
    expect(copied, ['192.168.50.104', 'kalinka.local']);
    expect(
      page.container.read(toastProvider).last.message,
      'Copied kalinka.local',
    );
    await _toastsGone(tester);
  });

  group('the picker', () {
    testWidgets('lists the network in use, saved ones, then by signal', (
      tester,
    ) async {
      final page = await _pump(tester);
      await _openPicker(tester);
      expect(page.setup.commands, ['open', 'scan']);
      expect(page.setup.payloads.last, {'country': 'GB'});
      expect(find.text('CHOOSE A WI-FI NETWORK'), findsOne);
      Finder inSheet(String name) => find.descendant(
        of: find.byType(WifiPickerSheet),
        matching: find.text(name),
      );
      final names = ['Home', 'Office', 'Cafe', 'Library', 'Open'];
      final tops = {for (final n in names) n: tester.getTopLeft(inSheet(n)).dy};
      expect([...names]..sort((a, b) => tops[a]!.compareTo(tops[b]!)), names);
      expect(inSheet('Cafe'), findsOne, reason: 'each network once');
      expect(find.text('Saved'), findsOne);
      expect(find.text('This network type is not supported'), findsOne);
      expect(find.byIcon(Icons.lock_outline), findsNWidgets(4));
      expect(find.byIcon(Icons.check), findsOne);
      expect(callingItBoxOrPi(shownText(tester)), isEmpty);
    });

    testWidgets('joins a network chosen in it', (tester) async {
      final page = await _pump(tester);
      await _openPicker(tester);
      await tester.tap(find.text('Cafe'));
      await tester.pumpAndSettle();
      expect(find.text('JOIN A WI-FI NETWORK'), findsOne);
      expect(find.text('Cafe'), findsOne);
      expect(find.byKey(const ValueKey('network-ssid')), findsNothing);
      expect(find.textContaining('goes back to Home'), findsOne);

      await tester.tap(_row('wifi-join'));
      await tester.pump();
      expect(
        find.text('Use 8–63 letters, numbers, spaces or symbols.'),
        findsOne,
      );
      await tester.enterText(
        find.byKey(const ValueKey('network-password')),
        'test-password',
      );
      await tester.tap(_row('wifi-join'));
      await tester.pump();
      expect(page.setup.commands.sublist(2), ['open', 'join']);
      expect(page.setup.payloads.last, {
        'ssid': 'Cafe',
        'password': 'test-password',
        'country': 'GB',
      });
      expect(find.text('Connecting to Cafe…'), findsOne);

      page.setup.response['setup'] = {
        ...page.setup.response['setup'] as Map,
        'state': 2,
      };
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(
        find.text('Your streamer is connected and ready to use.'),
        findsOne,
      );
      await tester.tap(_row('wifi-done'));
      await tester.pumpAndSettle();
      expect(find.text('JOINING A WI-FI NETWORK'), findsNothing);
      expect(page.setup.commands.last, 'complete');

      await _openPicker(tester);
      expect(page.setup.commands.sublist(page.setup.commands.length - 2), [
        'open',
        'scan',
      ]);
      expect(
        find.text('Your streamer is connected and ready to use.'),
        findsNothing,
      );
      expect(find.text('CHOOSE A WI-FI NETWORK'), findsOne);
    });

    testWidgets('goes back to the password when a join fails', (tester) async {
      final page = await _pump(tester);
      await _openPicker(tester);
      await tester.tap(find.text('Cafe'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('network-password')),
        'wrong-password',
      );
      await tester.tap(_row('wifi-join'));
      await tester.pump();
      expect(find.text('Connecting to Cafe…'), findsOne);

      page.setup.response['setup'] = {
        ...page.setup.response['setup'] as Map,
        'state': 3,
        'reason': 2,
      };
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Connecting to Cafe…'), findsNothing);
      expect(find.text('JOIN A WI-FI NETWORK'), findsOne);
      expect(
        find.text('The Wi-Fi password was not accepted. Try again.'),
        findsOne,
      );
      expect(_row('wifi-join'), findsOne);
    });

    testWidgets('keeps what it found open to choose while it looks again', (
      tester,
    ) async {
      final page = await _pump(tester);
      var looking = true;
      page.setup.readStatus = () async => looking
          ? {
              ...page.setup.response,
              'setup': {
                ...page.setup.response['setup'] as Map,
                'scan_state': 'scanning',
                'networks': [],
              },
            }
          : page.setup.response;
      Future<void> frames() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.tap(_row('wifi-network'));
      await frames();
      await tester.pump(const Duration(seconds: 2));
      await frames();
      expect(find.byType(LinearProgressIndicator), findsOne);
      expect(find.text('Cafe'), findsOne);
      await tester.tap(find.text('Cafe'));
      await frames();
      expect(find.text('JOIN A WI-FI NETWORK'), findsOne);
      expect(find.text('Please wait…'), findsOne);

      looking = false;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Connect'), findsOne);
      await tester.tap(find.byTooltip('Back to networks'));
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Library'), findsOne);
    });

    testWidgets('joins a network by its name', (tester) async {
      final page = await _pump(tester);
      await _openPicker(tester);
      await tester.tap(_row('wifi-join-another'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('network-ssid')),
        'Hidden',
      );
      await tester.enterText(
        find.byKey(const ValueKey('network-password')),
        'test-password',
      );
      await tester.tap(_row('wifi-join'));
      await tester.pump();
      expect(page.setup.payloads.last['ssid'], 'Hidden');
    });
  });

  group('Wi-Fi off', () {
    testWidgets('is not offered to a device on the streamer’s Wi-Fi', (
      tester,
    ) async {
      final page = await _pump(tester);
      expect(
        find.text('To switch it off, reach the streamer over Ethernet.'),
        findsOne,
      );
      await tester.tap(_row('wifi-switch'));
      await tester.pumpAndSettle();
      expect(find.text('Switch Wi-Fi off?'), findsNothing);
      expect(page.setup.commands, isEmpty);
    });

    testWidgets('over Ethernet asks first, then names the server', (
      tester,
    ) async {
      final page = await _pump(
        tester,
        status: _status(kind: 'wired', wifiCanDisable: true),
        addresses: _bothUp,
      );
      await tester.tap(_row('wifi-switch'));
      await tester.pumpAndSettle();
      expect(find.text('Switch Wi-Fi off?'), findsOne);
      expect(callingItBoxOrPi(shownText(tester)), isEmpty);
      await tester.tap(_row('wifi-off-confirm'));
      await tester.pumpAndSettle();
      expect(page.setup.commands, ['disable_wifi']);
      expect(page.setup.payloads.single, {'server_id': 'box-1'});
      expect(_row('wifi-network'), findsNothing);
      expect(_row('wifi-saved'), findsNothing);

      await tester.tap(_row('wifi-switch'));
      await tester.pumpAndSettle();
      expect(page.setup.commands.last, 'enable_wifi');
      expect(page.setup.payloads.last, isEmpty);
      expect(_row('wifi-network'), findsOne);
    });
  });

  testWidgets('forgets a saved network, never the one in use', (tester) async {
    final page = await _pump(tester);
    await tester.tap(_row('wifi-saved'));
    await tester.pumpAndSettle();
    expect(find.text('SAVED NETWORKS'), findsOne);
    expect(_row('forget-Home'), findsNothing);
    await tester.tap(_row('forget-Office'));
    await tester.pumpAndSettle();
    expect(find.text('Forget “Office”?'), findsOne);
    expect(callingItBoxOrPi(shownText(tester)), isEmpty);
    await tester.tap(_row('forget-confirm'));
    await tester.pumpAndSettle();
    expect(page.saved.forgotten.single.$1, 'Office');
    expect(page.saved.forgotten.single.$2.serverId, 'box-1');
    expect(_row('forget-Office'), findsNothing);
  });

  group('IP configuration', () {
    testWidgets('of unplugged Ethernet is saved for when a cable goes in', (
      tester,
    ) async {
      final page = await _pump(tester);
      page.here.trial = const AddressSaved();
      await tester.tap(_row('ip-address-end0'));
      await tester.pumpAndSettle();
      expect(find.text('ETHERNET IP CONFIGURATION'), findsOne);
      expect(find.textContaining('uses them when a cable'), findsOne);
      await tester.tap(find.text('Fixed address'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('ip-address')),
        '192.168.50.20',
      );
      await tester.enterText(
        find.byKey(const ValueKey('ip-gateway')),
        '192.168.50.1',
      );
      await tester.enterText(
        find.byKey(const ValueKey('ip-dns-1')),
        '192.168.50.1',
      );
      await tester.pump();
      expect(find.textContaining('uses them when a cable'), findsOne);
      await tester.tap(find.byKey(const ValueKey('ip-apply')));
      await tester.pumpAndSettle();
      expect(page.here.set.single.$1, 'end0');
      expect(find.text('ETHERNET IP CONFIGURATION'), findsNothing);
      expect(page.container.read(addressChangeProvider), isNull);
      expect(
        page.container.read(toastProvider).single.message,
        contains('once a cable is connected'),
      );
      await _toastsGone(tester);
    });

    testWidgets('of Wi-Fi starts from the address it has, and moves', (
      tester,
    ) async {
      final page = await _pump(
        tester,
        there: {'192.168.50.60': FakeAddressing()},
      );
      expect(find.text('Automatic'), findsNWidgets(2));
      await tester.tap(_row('ip-address-wlan0'));
      await tester.pumpAndSettle();
      expect(find.text('WI-FI IP CONFIGURATION'), findsOne);
      await tester.tap(find.text('Fixed address'));
      await tester.pumpAndSettle();
      TextField field(String key) =>
          tester.widget<TextField>(find.byKey(ValueKey(key)));
      expect(field('ip-address').controller!.text, '192.168.50.104');
      expect(field('ip-gateway').controller!.text, '192.168.50.1');
      expect(find.text('255.255.255.0 (/24)'), findsOne);
      expect(callingItBoxOrPi(shownText(tester)), isEmpty);

      await tester.enterText(
        find.byKey(const ValueKey('ip-address')),
        '192.168.50.60',
      );
      await tester.tap(find.byKey(const ValueKey('ip-apply')));
      await tester.pump();
      expect(page.here.set.single.$1, 'wlan0');
      expect(find.text('Moving to 192.168.50.60…'), findsOne);
      await tester.pumpAndSettle();
      expect(
        page.container.read(connectionSettingsProvider).host,
        '192.168.50.60',
      );
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('keeps the editor open with what the streamer refused', (
      tester,
    ) async {
      final page = await _pump(tester);
      page.here.refusal = BoxActionException(
        'invalid_address',
        boxRefusal('invalid_address'),
      );
      await tester.tap(_row('ip-address-wlan0'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fixed address'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('ip-address')),
        '192.168.50.255',
      );
      await tester.tap(find.byKey(const ValueKey('ip-apply')));
      await tester.pumpAndSettle();
      expect(find.text('WI-FI IP CONFIGURATION'), findsOne);
      expect(find.text(boxRefusal('invalid_address')), findsOne);
    });

    testWidgets('is absent where the streamer cannot change it', (
      tester,
    ) async {
      await _pump(tester, info: supervisorInfo());
      expect(find.text('IP configuration'), findsNothing);
      expect(_row('wifi-saved'), findsNothing);
      expect(_row('wifi-network'), findsOne);
    });
  });

  testWidgets('a streamer on its setup hotspot gets the setup panel', (
    tester,
  ) async {
    await _pump(tester, status: _status(hotspot: true));
    expect(find.byType(NetworkSetupPanel), findsOne);
    expect(find.text('Ethernet'), findsNothing);
  });
}
