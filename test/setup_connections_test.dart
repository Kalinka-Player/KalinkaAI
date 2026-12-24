import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/supervisor_api.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/onboarding/step_network.dart';

import 'support/addressing_fakes.dart';
import 'support/setup_api_fake.dart';
import 'support/soundcard_fakes.dart';

Map<String, Object?> _wired({
  bool connected = true,
  bool cable = true,
  String method = 'auto',
}) => {
  'interface': 'end0',
  'kind': 'wired',
  'connected': connected,
  if (cable) 'cable': true,
  'connection': {
    'name': 'Wired connection 1',
    'ipv4': {
      'method': method,
      if (method == 'manual') 'address': '192.168.50.20',
      'dns': [],
    },
    'current': {'address': connected ? '192.168.50.20' : null, 'dns': []},
  },
};

final Object? _wifi = (piNetwork['interfaces'] as List)[1];

Future<(ProviderContainer, FakeAddressing)> _pump(
  WidgetTester tester,
  List<Object?> interfaces, {
  bool hotspot = false,
  SupervisorInfo? info,
}) async {
  final there = FakeAddressing();
  final here = FakeAddressing(network: {'interfaces': interfaces});
  final container = ProviderContainer(
    overrides: await addressingOverrides(
      here: here,
      there: {'192.168.50.60': there},
      info: info,
    ),
  );
  addTearDown(container.dispose);
  tester.view
    ..physicalSize = const Size(400, 1800)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final setup = FakeSetupApi({
    'available': true,
    'hotspot': hotspot,
    'network': {
      'connected': true,
      'kind': 'wifi',
      'address': '192.168.50.104',
      'ssid': 'Home',
    },
    'setup': {'state': 0, 'scan_state': 'idle', 'networks': []},
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: NetworkSetupPanel(
              endpoint: setup.base,
              api: setup,
              editsAddresses: true,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 2));
  await tester.pump();
  return (container, here);
}

Finder _in(String iface, String text) => find.descendant(
  of: find.byKey(ValueKey('setup-ip-address-$iface')),
  matching: find.text(text),
);

void main() {
  testWidgets('both connections show their own address and method', (
    tester,
  ) async {
    await _pump(tester, [_wired(method: 'manual'), _wifi]);
    expect(_in('end0', 'Ethernet'), findsOne);
    expect(_in('end0', '192.168.50.20'), findsOne);
    expect(_in('end0', 'Fixed · 192.168.50.20'), findsOne);
    expect(_in('wlan0', 'Wi-Fi · Home'), findsOne);
    expect(_in('wlan0', '192.168.50.104'), findsOne);
    expect(_in('wlan0', 'Automatic'), findsOne);
    expect(find.text('Connected by Wi-Fi'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a fixed address goes to its own interface, and is followed', (
    tester,
  ) async {
    final (container, here) = await _pump(tester, [_wired(), _wifi]);
    await tester.tap(_in('wlan0', 'IP settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fixed address'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('ip-address')),
      '192.168.50.60',
    );
    await tester.tap(find.byKey(const ValueKey('ip-apply')));
    await tester.pumpAndSettle();
    expect(here.set.single.$1, 'wlan0');
    expect(container.read(connectionSettingsProvider).host, '192.168.50.60');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the editor still applies once its row is gone', (tester) async {
    final (_, here) = await _pump(tester, [_wired(), _wifi]);
    await tester.tap(_in('wlan0', 'IP settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fixed address'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('ip-address')),
      '192.168.50.60',
    );
    here.reports
      ..clear()
      ..add({'interfaces': []});
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(_in('wlan0', 'IP settings'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('ip-apply')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(here.set.single.$1, 'wlan0');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a read that fails keeps the connections shown', (tester) async {
    final (_, here) = await _pump(tester, [_wired(), _wifi]);
    here.reports
      ..clear()
      ..add(null);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(_in('wlan0', '192.168.50.104'), findsOne);
  });

  testWidgets('Ethernet waiting for DHCP says so and takes an address', (
    tester,
  ) async {
    await _pump(tester, [_wired(connected: false), _wifi]);
    expect(_in('end0', 'Cable connected, waiting for an address'), findsOne);
    await tester.tap(_in('end0', 'IP settings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('right away'), findsOne);
  });

  testWidgets('Ethernet without a cable is left out', (tester) async {
    await _pump(tester, [_wired(connected: false, cable: false), _wifi]);
    expect(find.text('Ethernet'), findsNothing);
    expect(_in('wlan0', 'IP settings'), findsOne);
  });

  testWidgets('the setup hotspot offers no IP settings', (tester) async {
    await _pump(tester, [_wired(), _wifi], hotspot: true);
    expect(find.text('IP settings'), findsNothing);
    expect(find.text('Connected by Wi-Fi'), findsOne);
  });

  testWidgets('a streamer that cannot change addresses keeps the summary', (
    tester,
  ) async {
    await _pump(tester, [_wired(), _wifi], info: supervisorInfo());
    expect(find.text('IP settings'), findsNothing);
    expect(find.text('Connected by Wi-Fi'), findsOne);
  });
}
