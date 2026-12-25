import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/providers/box_control_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/discovery_provider.dart';
import 'package:kalinka/providers/discovery_types.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/saved_servers.dart';
import 'package:kalinka/providers/server_address.dart';
import 'package:kalinka/providers/server_endpoints.dart';
import 'package:kalinka/widgets/discovery_screen.dart';
import 'package:kalinka/widgets/server_rows.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/haptic_recorder.dart';
import 'support/receivers.dart';

/// A browse the test announces servers to.
class _Browse extends DiscoveryNotifier {
  int browses = 0;
  int stops = 0;

  @override
  DiscoveryState build() => const DiscoveryState();

  @override
  Future<void> startScan() async {}

  @override
  Future<void> browse() async {
    browses++;
    state = const DiscoveryState(isScanning: true);
  }

  @override
  Future<void> stopScan() async {
    stops++;
    if (ref.mounted) state = state.copyWith(isScanning: false);
  }

  @override
  Future<void> rescan() async {}

  void announce(DiscoveredServer server) =>
      state = state.copyWith(servers: [...state.servers, server]);
}

class _Api implements KalinkaPlayerProxy {
  int modulesListed = 0;

  @override
  Future<ModulesAndDevices> listModules() async {
    modulesListed++;
    return ModulesAndDevices(inputModules: [], devices: []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Connected extends ConnectionStateNotifier {
  @override
  ConnectionStatus build() => ConnectionStatus.connected;
}

const _livingRoom = (scheme: 'http', host: '10.0.0.5', port: 8000);
const _study = (scheme: 'http', host: '10.0.0.6', port: 8000);

SavedServer _saved(String name, ServerAddress address, String id, int usedAt) =>
    SavedServer(
      serverId: id,
      name: name,
      address: address,
      lastUsed: DateTime.fromMillisecondsSinceEpoch(usedAt),
    );

DiscoveredServer _announced(String name, String host, String id) =>
    DiscoveredServer(
      name: name,
      host: host,
      port: 8000,
      latencyMs: 12,
      serverId: id,
      endpoints: [ServerEndpoint(host: host, port: 8000, latencyMs: 12)],
    );

Finder _row(String name) => find.widgetWithText(ServerRow, name);

Finder _inRow(String name, Finder finder) =>
    find.descendant(of: _row(name), matching: finder);

void main() {
  late _Browse browse;
  late _Api api;
  late SharedPreferences prefs;
  late ValueNotifier<bool> showing;
  late List<String> probed;
  late Map<String, Completer<String?>> answers;

  setUp(() {
    browse = _Browse();
    api = _Api();
    probed = [];
    answers = {};
  });

  /// The servers page over saved Living room and Study, set to [current].
  Future<void> pumpPage(
    WidgetTester tester, {
    ServerAddress? current = _livingRoom,
    Map<String, Object> stored = const {},
  }) async {
    showing = ValueNotifier(true);
    SharedPreferences.setMockInitialValues({
      SavedServersNotifier.key: jsonEncode([
        _saved('Living room', _livingRoom, 'box-1', 2).toJson(),
        _saved('Study', _study, 'box-2', 1).toJson(),
      ]),
      if (current != null) ...{
        ConnectionSettingsNotifier.sharedPrefName: 'Living room',
        ConnectionSettingsNotifier.sharedPrefHost: current.host,
        ConnectionSettingsNotifier.sharedPrefPort: current.port,
        ConnectionSettingsNotifier.sharedPrefScheme: current.scheme,
        serverIdAtKey(current.host, current.port): 'box-1',
      },
      ...stored,
    });
    prefs = await SharedPreferences.getInstance();
    await tester.binding.setSurfaceSize(const Size(420, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          noReceivers,
          sharedPrefsProvider.overrideWithValue(prefs),
          kalinkaProxyProvider.overrideWithValue(api),
          connectionStateProvider.overrideWith(_Connected.new),
          discoveryProvider.overrideWith(() => browse),
          savedServerProbeProvider.overrideWithValue((address) {
            probed.add(address.host);
            return answers
                .putIfAbsent(address.host, Completer<String?>.new)
                .future;
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: showing,
              builder: (_, open, _) => open
                  ? DiscoveryScreen(onClose: () => showing.value = false)
                  : const SizedBox(),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
  }

  ConnectionSettings connection(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(Scaffold).first))
          .read(connectionSettingsProvider);

  testWidgets('saved servers are listed in the first frame, before anything '
      'is announced, with the current one marked', (tester) async {
    await pumpPage(tester);

    expect(browse.state.servers, isEmpty);
    expect(find.text('YOUR SERVERS'), findsOneWidget);
    expect(_row('Living room'), findsOneWidget);
    expect(_row('Study'), findsOneWidget);
    expect(
      tester.getTopLeft(_row('Living room')).dy,
      lessThan(tester.getTopLeft(_row('Study')).dy),
    );
    expect(_inRow('Living room', find.text('CURRENT')), findsOneWidget);
    expect(_inRow('Study', find.text('CURRENT')), findsNothing);
    expect(
      _inRow('Living room', find.textContaining('Connected')),
      findsOneWidget,
    );
    expect(_inRow('Study', find.textContaining('Checking…')), findsOneWidget);
    // The server in use is not asked: the connection says whether it answers.
    expect(probed, ['10.0.0.6']);
    expect(browse.browses, 1);
    expect(find.text('NEW ON THIS NETWORK'), findsOneWidget);
  });

  testWidgets('a server that answers only at its saved address connects from '
      'its row', (tester) async {
    await pumpPage(tester);
    answers['10.0.0.6']!.complete('box-2');
    await tester.pump();
    expect(
      _inRow('Study', find.textContaining('10.0.0.6:8000 · ')),
      findsOneWidget,
    );
    expect(_inRow('Study', find.textContaining('Online')), findsOneWidget);

    await tester.tap(_row('Study'));
    await settle(tester);

    expect(api.modulesListed, 1);
    expect(showing.value, isFalse);
    final settings = connection(tester);
    expect(
      (settings.name, settings.host, settings.port),
      ('Study', '10.0.0.6', 8000),
    );
  });

  testWidgets('a saved address that does not answer in time says so, and '
      'the row still connects there', (tester) async {
    await pumpPage(tester);
    await tester.pump(const Duration(milliseconds: 1900));
    expect(_inRow('Study', find.textContaining('Checking…')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      _inRow('Study', find.textContaining('Not answering')),
      findsOneWidget,
    );
    // An answer after giving up changes nothing.
    answers['10.0.0.6']!.complete('box-2');
    await tester.pump();
    expect(
      _inRow('Study', find.textContaining('Not answering')),
      findsOneWidget,
    );

    await tester.tap(_row('Study'));
    await settle(tester);
    expect(connection(tester).host, '10.0.0.6');
  });

  testWidgets('scanning again asks the saved servers again', (tester) async {
    await pumpPage(tester);
    await tester.pump(savedServerProbeTimeout);
    expect(
      _inRow('Study', find.textContaining('Not answering')),
      findsOneWidget,
    );

    await browse.stopScan();
    await tester.pump();
    await tester.tap(find.byTooltip('Scan again'));
    await tester.pump();
    expect(probed, ['10.0.0.6', '10.0.0.6']);
    expect(browse.browses, 2);
    expect(_inRow('Study', find.textContaining('Checking…')), findsOneWidget);

    answers['10.0.0.6']!.complete('box-2');
    await tester.pump();
    expect(_inRow('Study', find.textContaining('Online')), findsOneWidget);
  });

  testWidgets('old servers sharing a host are listed apart', (tester) async {
    await pumpPage(tester);
    for (final port in [8000, 8001]) {
      browse.announce(
        DiscoveredServer(
          name: 'Old $port',
          host: '10.0.0.9',
          port: port,
          latencyMs: 12,
          endpoints: [
            ServerEndpoint(host: '10.0.0.9', port: port, latencyMs: 12),
          ],
        ),
      );
    }
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(_row('Old 8000'), findsOneWidget);
    expect(_row('Old 8001'), findsOneWidget);
    await tester.pump(savedServerProbeTimeout);
  });

  testWidgets('another server answering at a saved address is not taken for '
      'it', (tester) async {
    await pumpPage(tester);
    answers['10.0.0.6']!.complete('box-9');
    await tester.pump();
    expect(
      _inRow('Study', find.textContaining('Not answering')),
      findsOneWidget,
    );
  });

  testWidgets('an announced server merges into its saved row by id, and a '
      'new one appears as it is announced', (tester) async {
    await pumpPage(tester);
    await tester.pump(const Duration(seconds: 2));

    // Study took a new lease; its saved address went quiet.
    browse.announce(_announced('Study', '10.0.0.77', 'box-2'));
    await tester.pump();
    expect(find.text('Study'), findsOneWidget);
    expect(
      _inRow('Study', find.textContaining('10.0.0.77:8000 · ')),
      findsOneWidget,
    );
    expect(_inRow('Study', find.textContaining('Online')), findsOneWidget);
    expect(find.text('Kitchen'), findsNothing);

    browse.announce(_announced('Kitchen', '10.0.0.8', 'box-3'));
    await tester.pump();
    expect(_row('Kitchen'), findsOneWidget);
    expect(
      tester.getTopLeft(_row('Kitchen')).dy,
      greaterThan(tester.getTopLeft(find.text('NEW ON THIS NETWORK')).dy),
    );
    // The connected server's own announcement is its row's, not a new one.
    browse.announce(_announced('Living room', '10.0.0.5', 'box-1'));
    await tester.pump();
    expect(find.text('Living room'), findsOneWidget);

    await tester.tap(_row('Study'));
    await settle(tester);
    expect(connection(tester).host, '10.0.0.77');
  });

  testWidgets('a new server connects from its row', (tester) async {
    await pumpPage(tester);
    browse.announce(_announced('Kitchen', '10.0.0.8', 'box-3'));
    await tester.pump();

    await tester.tap(_row('Kitchen'));
    await settle(tester);
    final settings = connection(tester);
    expect((settings.name, settings.host), ('Kitchen', '10.0.0.8'));
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('forgetting a server asks first, then takes its row and what '
      'is kept for it', (tester) async {
    final pins = ServerStorageKey.ofServer('box-2').pinnedCatalogs;
    await pumpPage(tester, stored: {pins: '[]'});

    // The server in use cannot be forgotten from here.
    await tester.longPress(_row('Living room'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Forget Living room?'), findsNothing);

    await tester.longPress(_row('Study'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Forget Study?'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_row('Study'), findsOneWidget);
    expect(prefs.getString(pins), '[]');

    await tester.longPress(_row('Study'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Forget'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_row('Study'), findsNothing);
    expect(prefs.containsKey(pins), isFalse);
    expect(
      ProviderScope.containerOf(tester.element(find.byType(DiscoveryScreen)))
          .read(savedServersProvider)
          .map((s) => s.name),
      ['Living room'],
    );
  });

  testWidgets('a swipe forgets a server too, its row staying until that is '
      'confirmed', (tester) async {
    HapticRecorder.install();
    await pumpPage(tester);
    final height = tester.getSize(_row('Study')).height;
    final left = tester.getTopLeft(find.text('Study')).dx;
    Future<void> swipe() async {
      final gesture = await tester.startGesture(
        tester.getCenter(_row('Study')),
      );
      for (final dx in [-20.0, -20.0, -160.0]) {
        await gesture.moveBy(Offset(dx, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await swipe();
    expect(find.text('Forget Study?'), findsOneWidget);
    expect(tester.getSize(_row('Study')).height, height);

    await tester.tap(find.text('Cancel').last);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(tester.getSize(_row('Study')).height, height);
    expect(
      tester.getTopLeft(find.text('Study')).dx,
      moreOrLessEquals(left, epsilon: 1),
    );

    await swipe();
    await tester.tap(find.text('Forget'));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(_row('Study'), findsNothing);
  });

  testWidgets('Add by address still connects', (tester) async {
    await pumpPage(tester, current: null);
    expect(find.text('CURRENT'), findsNothing);
    expect(find.text('ADD BY ADDRESS'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '10.0.0.40:8000');
    await tester.tap(find.text('Connect'));
    await settle(tester);
    expect(connection(tester).host, '10.0.0.40');
  });

  testWidgets('fits a 320dp phone at twice the text size', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpPage(tester);
    await tester.binding.setSurfaceSize(const Size(320, 640));
    browse.announce(_announced('Kitchen', '10.0.0.8', 'box-3'));
    await tester.pump(const Duration(seconds: 2));
    expect(_row('Kitchen'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the browse runs while the page is open and stops when it '
      'closes', (tester) async {
    await pumpPage(tester);
    expect(browse.browses, 1);
    expect(browse.stops, 0);

    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(find.byType(DiscoveryScreen), findsNothing);
    expect(browse.stops, 1);
    expect(browse.state.isScanning, isFalse);
  });
}
