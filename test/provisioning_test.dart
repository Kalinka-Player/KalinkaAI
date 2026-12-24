import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kalinka/data_model/box_network.dart';
import 'package:kalinka/providers/box_control_provider.dart';
import 'package:kalinka/providers/provisioning_controller.dart';
import 'package:kalinka/providers/provisioning_protocol.dart';
import 'package:kalinka/providers/provisioning_transport.dart';
import 'package:kalinka/screens/provisioning_screen.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/discovery_fakes.dart';
import 'support/field_text.dart';
import 'support/prefs_scope.dart';

class FakeTransport implements ProvisioningTransport {
  final stream = StreamController<NearbyBox>.broadcast();
  final commands = <Map<String, dynamic>>[];
  final buffer = <int>[];
  BoxState state = BoxState.idle;
  int reason = 0;
  int connects = 0;
  int disconnects = 0;
  Completer<void>? pendingConnection;
  bool connected = true;
  int writtenFrames = 0;
  int? dropNetworkReadPage;
  bool dropNetworkPageAcknowledgement = false;
  bool dropRead = false;
  bool dropJoinAcknowledgement = false;
  int failedReconnects = 0;
  bool rejectJoinWrite = false;
  bool failJoin = false;
  bool disposed = false;
  bool canScan = false;
  bool failScan = false;
  bool failRead = false;
  bool holdScan = false;
  bool holdJoin = false;
  bool holdNetworkChange = false;
  bool changeSupported = false;
  bool fixedAddressSupported = false;
  int failReason = 2;
  int? currentStage;
  final progressStages = <int>[];
  int scanId = 0;
  int page = 0;
  List<int> identity = List.generate(16, (i) => i * 17);
  Completer<Uint8List>? pendingScan;
  final networkList = [
    {'ssid': 'Home', 'signal': -42, 'security': 'wpa2'},
    {'ssid': 'Office', 'signal': -55, 'security': 'wpa2'},
    {'ssid': 'Public', 'signal': -60, 'security': 'open'},
    {'ssid': 'Café', 'signal': -70, 'security': 'wpa2'},
  ];

  @override
  Stream<NearbyBox> get boxes => stream.stream;
  @override
  Future<void> scan() async {}
  @override
  Future<void> stopScan() async {}
  @override
  Future<void> connect(String id) async {
    connects++;
    if (connects > 1 && failedReconnects > 0) {
      failedReconnects--;
      throw StateError('temporary reconnect failure');
    }
    await pendingConnection?.future;
    connected = true;
  }

  @override
  Future<void> disconnect() async {
    disconnects++;
    connected = false;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await stream.close();
  }

  @override
  Future<Uint8List> read(String characteristic) async {
    if (failRead || !connected) throw StateError('box not responding');
    if (characteristic == provisionProgressUuid) {
      if (currentStage != null) return Uint8List.fromList([1, currentStage!]);
      final stage = progressStages.removeAt(0);
      if (progressStages.isEmpty) state = BoxState.joined;
      return Uint8List.fromList([1, stage]);
    }
    if (characteristic == provisionNetworksUuid) {
      if (dropNetworkReadPage == page) {
        dropNetworkReadPage = null;
        connected = false;
        throw StateError('scan connection lost');
      }
      if (pendingScan != null) return pendingScan!.future;
      return Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'v': 1,
            'id': scanId,
            'page': page,
            'pages': 2,
            'state': failScan
                ? 'failed'
                : holdScan
                ? 'scanning'
                : 'ready',
            'networks': networkList.skip(page * 3).take(3).toList(),
          }),
        ),
      );
    }
    if (dropRead && state == BoxState.joined) {
      dropRead = false;
      throw StateError('simulated BLE disconnect');
    }
    if (characteristic == provisionIdentityUuid) {
      return Uint8List.fromList(identity);
    }
    return Uint8List.fromList([
      1,
      1 |
          (canScan ? 4 : 0) |
          (progressStages.isNotEmpty || currentStage != null ? 8 : 0) |
          (changeSupported ? 16 : 0) |
          (fixedAddressSupported ? 32 : 0),
      state.index,
      reason,
      192,
      168,
      1,
      4,
      31,
      187,
    ]);
  }

  @override
  Future<void> write(Uint8List frame) async {
    writtenFrames++;
    if (!connected) throw StateError('write on disconnected transport');
    expect(frame.length, lessThanOrEqualTo(20));
    if (frame[0] & 1 != 0) buffer.clear();
    buffer.addAll(frame.skip(1));
    if (frame[0] & 2 == 0) return;
    final command = jsonDecode(utf8.decode(buffer)) as Map<String, dynamic>;
    if (command['op'] == 'join' && rejectJoinWrite) {
      throw StateError('join never reached the box');
    }
    commands.add(command);
    if (command['op'] == 'scan') {
      scanId++;
      page = 0;
    }
    if (command['op'] == 'networks') {
      page = command['page'] as int;
      if (dropNetworkPageAcknowledgement) {
        dropNetworkPageAcknowledgement = false;
        connected = false;
        throw StateError('page acknowledgement lost');
      }
    }
    if (command['op'] == 'change_network') {
      state = holdNetworkChange ? BoxState.joining : BoxState.idle;
      reason = 0;
    }
    if (command['op'] == 'join') {
      state = failJoin
          ? BoxState.failed
          : holdJoin
          ? BoxState.joining
          : BoxState.joined;
      reason = failJoin ? failReason : 0;
      if (dropJoinAcknowledgement) {
        dropJoinAcknowledgement = false;
        throw StateError('final acknowledgement lost');
      }
    }
  }
}

void main() {
  test('changing network waits for the full server rollback budget', () {
    fakeAsync((async) {
      final transport = FakeTransport()
        ..changeSupported = true
        ..holdNetworkChange = true;
      final controller = ProvisioningController(
        transport,
        (_, _) async => null,
      );
      controller.select(const NearbyBox('radio', 'Box'));
      async.flushMicrotasks();
      controller.changeNetwork();
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 55));
      expect(controller.phase, SetupPhase.changingNetwork);
      expect(controller.error, isNull);
      transport.state = BoxState.idle;
      async.elapse(const Duration(seconds: 2));
      expect(controller.phase, SetupPhase.credentials);
      expect(controller.error, isNull);
      expect(transport.commands.map((c) => c['op']), ['change_network']);
      controller.dispose();
      async.flushMicrotasks();
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('changing network still times out when rollback never finishes', () {
    fakeAsync((async) {
      final transport = FakeTransport()
        ..changeSupported = true
        ..holdNetworkChange = true;
      final controller = ProvisioningController(
        transport,
        (_, _) async => null,
      );
      controller.select(const NearbyBox('radio', 'Box'));
      async.flushMicrotasks();
      controller.changeNetwork();
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 76));
      expect(controller.phase, SetupPhase.choosing);
      expect(controller.error, contains('has not reopened'));
      expect(transport.commands.map((c) => c['op']), ['change_network']);
      controller.dispose();
      async.flushMicrotasks();
      expect(async.pendingTimers, isEmpty);
    });
  });

  testWidgets('the server list offers to set up a streamer', (tester) async {
    await pumpEmptyDiscovery(tester);
    await tester.tap(find.text('SET UP A STREAMER'));
    await tester.pumpAndSettle();
    expect(find.text('Set up a streamer'), findsOneWidget);
    expect(
      find.text(
        'Find nearby streamers and send Wi-Fi settings over Bluetooth.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'wizard keeps its action above the keyboard on a small screen with large text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final transport = FakeTransport()..canScan = true;
      await tester.pumpWidget(
        await withPrefs(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: ProvisioningScreen(transport: transport),
          ),
        ),
      );
      await tester.pump();
      transport.stream.add(
        const NearbyBox('radio', 'A box with a longer name'),
      );
      await tester.pump();
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Enter custom SSID'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getBottomLeft(find.text('Connect to Wi-Fi')).dy,
        lessThan(460),
      );
      // Back edits the network choice rather than abandoning setup.
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Enter custom SSID'), findsOneWidget);
      expect(find.byKey(const ValueKey('custom-ssid')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('Back walks through the wizard before leaving setup', (
    tester,
  ) async {
    final transport = FakeTransport()..canScan = true;
    await tester.pumpWidget(
      await withPrefs(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ProvisioningScreen(transport: transport),
                ),
              ),
              child: const Text('Player discovery'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Player discovery'));
    await tester.pumpAndSettle();
    transport.stream.add(const NearbyBox('radio', 'Box'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('wifi-password')),
      'dummy secret',
    );
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Choose your Wi-Fi.'), findsOneWidget);
    expect(transport.disconnects, 0);
    // System navigation has the same behavior as the footer.
    await Navigator.of(tester.element(find.byType(ProvisioningScreen)))
        .maybePop();
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('STEP 1 OF 2'), findsOneWidget);
    expect(find.text('Meet your Kalinka.'), findsOneWidget);
    expect(transport.disconnects, 1);
    transport.stream.add(const NearbyBox('radio', 'Box'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('wifi-password')))
          .controller!
          .text,
      isEmpty,
    );
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Player discovery'), findsOneWidget);
    expect(find.byType(ProvisioningScreen), findsNothing);
    expect(
      transport.commands.any((command) => command['op'] == 'join'),
      isFalse,
    );
  });

  test('returning to box discovery discards a pending Wi-Fi scan', () async {
    final transport = FakeTransport()
      ..canScan = true
      ..pendingScan = Completer<Uint8List>();
    final controller = ProvisioningController(transport, (_, _) async => null);
    addTearDown(controller.dispose);
    await controller.select(const NearbyBox('radio', 'Box'));
    final pending = controller.scanWifi('GB');
    await Future<void>.delayed(Duration.zero);
    await controller.scan();
    transport.pendingScan!.complete(
      Uint8List.fromList(
        utf8.encode(
          '{"v":1,"id":1,"state":"ready","page":0,"pages":1,"networks":[{"ssid":"Stale","signal":-42,"security":"wpa2"}]}',
        ),
      ),
    );
    await pending;
    expect(controller.phase, SetupPhase.scanning);
    expect(controller.selected, isNull);
    expect(controller.status, isNull);
    expect(controller.networks, isEmpty);
    expect(controller.scanningWifi, isFalse);
    expect(transport.disconnects, 1);
  });

  test(
    'a late pairing result cannot disconnect a newly selected box',
    () async {
      final transport = FakeTransport()..pendingConnection = Completer<void>();
      final oldConnection = transport.pendingConnection!;
      final controller = ProvisioningController(
        transport,
        (_, _) async => null,
      );
      addTearDown(controller.dispose);
      final oldSelection = controller.select(const NearbyBox('old', 'Old box'));
      await controller.scan();
      transport.pendingConnection = null;
      await controller.select(const NearbyBox('new', 'New box'));
      oldConnection.complete();
      await oldSelection;
      expect(controller.selected!.id, 'new');
      expect(controller.phase, SetupPhase.credentials);
      expect(transport.disconnects, 1);
    },
  );

  test(
    'choosing another network cancels a late successful player handoff',
    () async {
      final transport = FakeTransport()..changeSupported = true;
      final pending = Completer<ProvisionedEndpoint?>();
      final reaching = Completer<void>();
      final controller = ProvisioningController(transport, (_, _) {
        reaching.complete();
        return pending.future;
      });
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      final join = controller.join('Home', 'dummy secret', 'GB');
      await reaching.future;
      await controller.changeNetwork();
      pending.complete(
        const ProvisionedEndpoint('Box', '192.168.1.4', 8123, null),
      );
      await join;
      expect(controller.phase, SetupPhase.credentials);
      expect(transport.commands.map((c) => c['op']), [
        'join',
        'change_network',
      ]);
    },
  );

  test('reports real join stages and changes network without resending credentials', () async {
    final transport = FakeTransport()
      ..holdJoin = true
      ..changeSupported = true;
    transport.progressStages.addAll([1, 2, 3]);
    final controller = ProvisioningController(
      transport,
      (_, _) async => null,
      pollInterval: const Duration(milliseconds: 1),
      handoffTimeout: const Duration(milliseconds: 5),
    );
    addTearDown(controller.dispose);
    final stages = <WifiJoinStage?>[];
    controller.addListener(() => stages.add(controller.wifiStage));
    await controller.select(const NearbyBox('radio', 'Box'));
    await controller.join('Home', 'dummy secret', 'GB');
    expect(
      stages,
      containsAll([
        WifiJoinStage.preparing,
        WifiJoinStage.authenticating,
        WifiJoinStage.gettingAddress,
        WifiJoinStage.saving,
      ]),
    );
    expect(controller.phase, SetupPhase.reaching);
    await controller.changeNetwork();
    expect(controller.phase, SetupPhase.credentials);
    expect(transport.commands.map((c) => c['op']), ['join', 'change_network']);
  });

  testWidgets(
    'player checks stay active without Retry and Back reopens networks',
    (tester) async {
      final transport = FakeTransport()
        ..canScan = true
        ..changeSupported = true
        ..state = BoxState.joined;
      await tester.pumpWidget(
        await withPrefs(
          MaterialApp(
            home: ProvisioningScreen(
              transport: transport,
              reach: (_, _) async => null,
            ),
          ),
        ),
      );
      await tester.pump();
      transport.stream.add(const NearbyBox('radio', 'Box'));
      await tester.pump();
      await tester.tap(find.text('Box'));
      expect(transport.connects, 0);
      await tester.tap(find.text('Connect'));
      await tester.pump();
      expect(find.text('STEP 2 OF 2'), findsOneWidget);
      expect(find.text('Your streamer is on Wi-Fi.'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      await tester.pump(const Duration(seconds: 11));
      expect(find.text('Retry'), findsNothing);
      expect(find.text('Choose another network'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Enter custom SSID'), findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      expect(transport.commands.first['op'], 'change_network');
      expect(transport.commands.any((c) => c['op'] == 'join'), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('only a reported failure stops progress and offers Retry', (
    tester,
  ) async {
    final transport = FakeTransport()
      ..canScan = true
      ..changeSupported = true
      ..holdJoin = true
      ..currentStage = 1;
    await tester.pumpWidget(
      await withPrefs(
        MaterialApp(
          home: ProvisioningScreen(
            transport: transport,
            reach: (_, _) async => null,
          ),
        ),
      ),
    );
    await tester.pump();
    transport.stream.add(const NearbyBox('radio', 'Box'));
    await tester.pump();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('wifi-password')),
      'dummy secret',
    );
    await tester.tap(find.text('Connect to Wi-Fi'));
    await tester.pump();
    for (final stage in [1, 2, 3]) {
      transport.currentStage = stage;
      await tester.pump(const Duration(seconds: 12));
      expect(find.text('Retry'), findsNothing);
      expect(find.text('Choose another network'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    }
    transport.state = BoxState.failed;
    transport.reason = 6;
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byIcon(Icons.cancel_rounded), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));
    expect(find.textContaining('could not save'), findsOneWidget);
    transport.currentStage = 1;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(find.byIcon(Icons.cancel_rounded), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(transport.commands.where((c) => c['op'] == 'join'), hasLength(2));
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Choose your Wi-Fi.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });

  test(
    'join timeout preserves the last reported stage for failure display',
    () async {
      final transport = FakeTransport()
        ..holdJoin = true
        ..currentStage = 3;
      final controller = ProvisioningController(
        transport,
        (_, _) async => null,
        pollInterval: const Duration(milliseconds: 1),
        joinTimeout: const Duration(milliseconds: 8),
      );
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      await controller.join('Home', 'dummy secret', 'GB');
      expect(controller.phase, SetupPhase.joining);
      expect(controller.wifiStage, WifiJoinStage.saving);
      expect(controller.error, contains('not confirmed'));
      expect(controller.endpoint, isNull);
    },
  );

  test('network level and description share their cut-offs', () {
    for (final (signal, level, description) in [
      (-42, 3, 'Strong signal'),
      (-55, 3, 'Strong signal'),
      (-56, 2, 'Good signal'),
      (-70, 2, 'Good signal'),
      (-71, 1, 'Weak signal'),
    ]) {
      final network = ProvisioningNetwork('Home', signal, 'wpa2');
      expect(network.level, level, reason: '$signal dBm');
      expect(network.description, description, reason: '$signal dBm');
    }
  });

  test('Wi-Fi picker reads all pages and leaves credentials unsent', () async {
    final transport = FakeTransport()..canScan = true;
    final controller = ProvisioningController(transport, (_, _) async => null);
    addTearDown(controller.dispose);
    await controller.select(const NearbyBox('radio', 'Box'));
    await controller.scanWifi('GB');
    expect(controller.networks.map((n) => n.ssid), [
      'Home',
      'Office',
      'Public',
      'Café',
    ]);
    expect(controller.networks[2].supported, isFalse);
    expect(controller.wifiScanError, isNull);
    expect(controller.phase, SetupPhase.credentials);
    expect(transport.commands.map((c) => c['op']), ['scan', 'networks']);
  });

  test(
    'scan failure and timeout allow retry and older boxes allow manual entry',
    () async {
      final transport = FakeTransport();
      final controller = ProvisioningController(
        transport,
        (_, _) async => null,
        pollInterval: const Duration(milliseconds: 1),
        wifiScanTimeout: const Duration(milliseconds: 5),
      );
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      await controller.scanWifi('GB');
      expect(transport.commands, isEmpty);
      expect(controller.phase, SetupPhase.credentials);
      transport.canScan = true;
      await controller.reconnect();
      await controller.scanWifi('invalid');
      expect(transport.commands, isEmpty);
      for (final timeout in [false, true]) {
        transport.failScan = !timeout;
        transport.holdScan = timeout;
        await controller.scanWifi('GB');
        expect(controller.wifiScanError, contains('Retry'));
        expect(controller.scanningWifi, isFalse);
        expect(controller.phase, SetupPhase.credentials);
      }
      transport.holdScan = false;
      await controller.scanWifi('GB');
      expect(controller.wifiScanError, isNull);
      expect(controller.networks, hasLength(4));
    },
  );

  test('leaving while reading scan results cannot update or join', () async {
    final transport = FakeTransport()
      ..canScan = true
      ..pendingScan = Completer<Uint8List>();
    final controller = ProvisioningController(transport, (_, _) async => null);
    await controller.select(const NearbyBox('radio', 'Box'));
    final scan = controller.scanWifi('GB');
    await Future<void>.delayed(Duration.zero);
    await controller.join('Home', 'dummy secret', 'GB');
    expect(transport.commands.map((c) => c['op']), ['scan']);
    controller.dispose();
    transport.pendingScan!.complete(
      Uint8List.fromList(
        utf8.encode(
          '{"v":1,"id":1,"state":"ready","page":0,"pages":1,"networks":[]}',
        ),
      ),
    );
    await scan;
    expect(controller.networks, isEmpty);
    expect(transport.commands.map((c) => c['op']), ['scan']);
  });

  test(
    'BLE retry retrieves joined status without resending credentials',
    () async {
      final transport = FakeTransport()..failRead = true;
      final controller = ProvisioningController(
        transport,
        (status, id) async =>
            ProvisionedEndpoint('Box', status.address!, status.port, id),
      );
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      expect(controller.phase, SetupPhase.choosing);
      expect(controller.error, isNotNull);
      transport.failRead = false;
      transport.state = BoxState.joined;
      await controller.reconnect();
      expect(controller.phase, SetupPhase.done);
      expect(transport.commands.map((c) => c['op']), ['complete']);
    },
  );

  testWidgets('each network row draws the strength its subtitle names', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final transport = FakeTransport()..canScan = true;
    // Studio sits where the old -65 dBm icon cut-off disagreed with the text.
    transport.networkList.addAll([
      {'ssid': 'Studio', 'signal': -60, 'security': 'wpa2'},
      {'ssid': 'Garden', 'signal': -78, 'security': 'wpa2'},
    ]);
    await tester.pumpWidget(
      await withPrefs(
        MaterialApp(home: ProvisioningScreen(transport: transport)),
      ),
    );
    await tester.pump();
    transport.stream.add(const NearbyBox('radio', 'Box'));
    await tester.pump();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('Choose your Wi-Fi.'), findsOneWidget);
    Finder inRow(String ssid, Finder matching) => find.descendant(
      of: find.ancestor(of: find.text(ssid), matching: find.byType(InkWell)),
      matching: matching,
    );
    for (final (ssid, subtitle, icon) in [
      ('Home', 'Strong signal', Icons.signal_wifi_4_bar_rounded),
      ('Office', 'Strong signal', Icons.signal_wifi_4_bar_rounded),
      (
        'Public',
        'Open network — not supported yet',
        Icons.network_wifi_3_bar_rounded,
      ),
      ('Café', 'Good signal', Icons.network_wifi_3_bar_rounded),
      ('Studio', 'Good signal', Icons.network_wifi_3_bar_rounded),
      ('Garden', 'Weak signal', Icons.network_wifi_1_bar_rounded),
    ]) {
      expect(inRow(ssid, find.text(subtitle)), findsOneWidget, reason: ssid);
      expect(inRow(ssid, find.byIcon(icon)), findsOneWidget, reason: ssid);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'network picker fills SSID, rejects unsupported choices and permits manual entry',
    (tester) async {
      final transport = FakeTransport()..canScan = true;
      await tester.pumpWidget(
        await withPrefs(
          MaterialApp(home: ProvisioningScreen(transport: transport)),
        ),
      );
      await tester.pump();
      transport.stream.add(const NearbyBox('radio', 'Box'));
      await tester.pump();
      await tester.tap(find.text('Box'));
      expect(transport.connects, 0);
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('Choose your Wi-Fi.'), findsOneWidget);
      expect(find.byKey(const ValueKey('custom-ssid')), findsNothing);
      expect(find.byKey(const ValueKey('wifi-password')), findsNothing);
      await tester.scrollUntilVisible(find.text('Public'), 100);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Public'));
      await tester.pump();
      expect(find.byKey(const ValueKey('wifi-password')), findsNothing);
      await tester.scrollUntilVisible(find.text('Home'), -100);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(find.byKey(const ValueKey('custom-ssid')), findsNothing);
      expect(find.byKey(const ValueKey('wifi-password')), findsOneWidget);
      expect(find.text('Office'), findsNothing);
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Enter custom SSID'));
      await tester.tap(find.text('Enter custom SSID'));
      await tester.pumpAndSettle();
      final ssid = find.byKey(const ValueKey('custom-ssid'));
      await tester.enterText(ssid, 'Hidden network');
      expect(
        tester.widget<TextFormField>(ssid).controller!.text,
        'Hidden network',
      );
      expect(transport.commands.any((c) => c['op'] == 'join'), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  group('the Wi-Fi region', () {
    const boxId = '00112233-4455-6677-8899-aabbccddeeff';
    final saved = ServerStorageKey.ofServer(boxId).wifiCountry;
    final region = find.text('Wi-Fi region');
    final scanAgain = find.ancestor(
      of: find.byTooltip('Scan again'),
      matching: find.byType(IconButton),
    );

    Future<FakeTransport> connect(
      WidgetTester tester, {
      List<Locale> locales = const [Locale('en', 'GB')],
      SharedPreferences? prefs,
      FakeTransport? transport,
      Future<ProvisionedEndpoint?> Function(ProvisioningStatus, String?)? reach,
    }) async {
      tester.platformDispatcher.localesTestValue = locales;
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      transport ??= FakeTransport()..canScan = true;
      await tester.pumpWidget(
        await withPrefs(
          MaterialApp(
            theme: AppTheme.dark(),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        ProvisioningScreen(transport: transport, reach: reach),
                  ),
                ),
                child: const Text('Player discovery'),
              ),
            ),
          ),
          prefs,
        ),
      );
      await tester.tap(find.text('Player discovery'));
      await tester.pumpAndSettle();
      transport.stream.add(const NearbyBox('radio', 'Box'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      return transport;
    }

    List<Object?> scans(FakeTransport transport) => [
      for (final command in transport.commands)
        if (command['op'] == 'scan') command['country'],
    ];

    Future<void> choose(WidgetTester tester, String name) async {
      await tester.scrollUntilVisible(region, 100);
      await tester.pumpAndSettle();
      await tester.tap(region);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('country-search')),
        name,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('$name ('));
      await tester.pumpAndSettle();
    }

    testWidgets('is the first locale that names a country', (tester) async {
      final transport = await connect(
        tester,
        locales: const [Locale('en'), Locale('de', 'DE')],
      );
      expect(scans(transport), ['DE']);
    });

    testWidgets('is asked for when no locale names one', (tester) async {
      final transport = await connect(
        tester,
        locales: const [Locale('en'), Locale('en', '001')],
      );
      expect(scans(transport), isEmpty);
      expect(
        find.text('Choose your country below to find nearby networks.'),
        findsOneWidget,
      );
      expect(tester.widget<IconButton>(scanAgain).onPressed, isNull);
      await tester.scrollUntilVisible(region, 100);
      expect(find.text('Choose a country'), findsOneWidget);
      await choose(tester, 'Germany');
      expect(scans(transport), ['DE']);
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('is the one last chosen for this streamer', (tester) async {
      SharedPreferences.setMockInitialValues({saved: 'FR'});
      final prefs = await SharedPreferences.getInstance();
      final transport = await connect(tester, prefs: prefs);
      expect(scans(transport), ['FR']);
      await tester.scrollUntilVisible(find.text('France (FR)'), 100);
    });

    testWidgets('chosen here is kept for this streamer', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final transport = await connect(tester, prefs: prefs);
      await choose(tester, 'Germany');
      expect(scans(transport), ['GB', 'DE']);
      expect(prefs.getString(saved), 'DE');
    });

    testWidgets('chosen for another streamer does not replace this one\'s', (
      tester,
    ) async {
      const other = '00010203-0405-0607-0809-0a0b0c0d0e0f';
      SharedPreferences.setMockInitialValues({
        ServerStorageKey.ofServer(other).wifiCountry: 'FR',
      });
      final prefs = await SharedPreferences.getInstance();
      final transport = await connect(tester, prefs: prefs);
      await choose(tester, 'Germany');
      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 300));
      transport.identity = List.generate(16, (i) => i);
      transport.stream.add(const NearbyBox('other', 'Other box'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(scans(transport), ['GB', 'DE', 'FR']);
    });

    testWidgets('chosen before the streamer has an id survives going back', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final transport = FakeTransport()
        ..canScan = true
        ..identity = const [];
      await connect(tester, prefs: prefs, transport: transport);
      await choose(tester, 'Germany');
      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 300));
      transport.stream.add(const NearbyBox('radio', 'Box'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(scans(transport), ['GB', 'DE', 'DE']);
    });

    testWidgets('chosen before the streamer has an id is kept once it does', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final transport = FakeTransport()
        ..canScan = true
        ..identity = const [];
      await connect(
        tester,
        prefs: prefs,
        transport: transport,
        reach: (_, _) async =>
            const ProvisionedEndpoint('Box', '192.168.1.4', 8000, boxId),
      );
      await choose(tester, 'Germany');
      expect(prefs.getKeys(), isEmpty);
      await tester.scrollUntilVisible(find.text('Home'), -100);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('wifi-password')),
        'dummy secret',
      );
      await tester.tap(find.text('Connect to Wi-Fi'));
      await tester.pumpAndSettle();
      expect(find.byType(ProvisioningScreen), findsNothing);
      expect(
        transport.commands.firstWhere((c) => c['op'] == 'join')['country'],
        'DE',
      );
      expect(prefs.getString(saved), 'DE');
    });
  });

  testWidgets('the Wi-Fi fields draw what is typed in primary text', (
    tester,
  ) async {
    final transport = FakeTransport()..canScan = true;
    await tester.pumpWidget(
      await withPrefs(
        MaterialApp(
          theme: AppTheme.dark(),
          home: ProvisioningScreen(transport: transport),
        ),
      ),
    );
    await tester.pump();
    transport.stream.add(const NearbyBox('radio', 'Box'));
    await tester.pump();
    await tester.tap(find.text('Box'));
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Home'), 100);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(
      fieldTextColor(tester, find.byKey(const ValueKey('wifi-password'))),
      KalinkaColors.textPrimary,
    );
    await tester.ensureVisible(find.text('Wi-Fi region'));
    await tester.ensureVisible(find.text('Wi-Fi region'));
    await tester.pump();
    await tester.tap(find.text('Wi-Fi region'));
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('country-search'));
    expect(fieldTextColor(tester, search), KalinkaColors.textPrimary);
    await tester.enterText(search, 'de');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Germany (DE)'));
    await tester.pumpAndSettle();
    expect(find.text('Germany (DE)'), findsOneWidget);
    await tester.ensureVisible(find.text('Change'));
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Scan again'));
    await tester.tap(find.byTooltip('Scan again'));
    await tester.pumpAndSettle();
    expect(
      transport.commands.lastWhere((c) => c['op'] == 'scan')['country'],
      'DE',
    );
    await tester.ensureVisible(find.text('Enter custom SSID'));
    await tester.tap(find.text('Enter custom SSID'));
    await tester.pumpAndSettle();
    expect(
      fieldTextColor(tester, find.byKey(const ValueKey('custom-ssid'))),
      KalinkaColors.textPrimary,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  test(
    'leaving during pairing disconnects a connection that completes late',
    () async {
      final transport = FakeTransport()..pendingConnection = Completer<void>();
      final controller = ProvisioningController(
        transport,
        (_, _) async => null,
      );
      final select = controller.select(const NearbyBox('radio', 'Box'));
      controller.dispose();
      transport.pendingConnection!.complete();
      await select;
      expect(transport.disconnects, 1);
      expect(transport.commands, isEmpty);
    },
  );

  test(
    'wire format matches image protocol, including default MTU and UTF-8',
    () {
      final data = Uint8List.fromList([1, 3, 2, 0, 192, 168, 1, 4, 31, 187]);
      final status = ProvisioningStatus.decode(data);
      expect(status.state, BoxState.joined);
      expect(status.address, '192.168.1.4');
      expect(status.port, 8123);
      expect(status.isTest, isTrue);
      expect(decodeProvisioningIdentity(Uint8List(0)), isNull);
      expect(
        decodeProvisioningIdentity(
          Uint8List.fromList(List.generate(16, (i) => i * 17)),
        ),
        '00112233-4455-6677-8899-aabbccddeeff',
      );
      final frames = provisionFrames({
        'op': 'join',
        'ssid': " Café'\\ room ",
        'password': 'dummy secret',
        'country': 'GB',
      });
      expect(frames.first[0] & 1, 1);
      expect(frames.last[0] & 2, 2);
      expect(frames.every((f) => f.length <= 20), isTrue);
      final decoded = jsonDecode(
        utf8.decode(frames.expand((f) => f.skip(1)).toList()),
      );
      expect(decoded['ssid'], " Café'\\ room ");
      expect(
        () =>
            ProvisioningStatus.decode(Uint8List.fromList([2, ...data.skip(1)])),
        throwsFormatException,
      );
    },
  );

  test('credentials sent once; reconnect resumes result and completes network handoff', () async {
    final transport = FakeTransport()..dropRead = true;
    var reaches = 0;
    final controller = ProvisioningController(transport, (status, id) async {
      expect(id, '00112233-4455-6677-8899-aabbccddeeff');
      reaches++;
      if (reaches == 1) return null; // Core's cold start
      return ProvisionedEndpoint(
        'Living room',
        status.address!,
        status.port,
        id,
      );
    }, pollInterval: Duration.zero);
    addTearDown(controller.dispose);
    await controller.scan();
    transport.stream.add(const NearbyBox('radio', 'Kalinka-1234'));
    await Future<void>.delayed(Duration.zero);
    expect(controller.boxes.single.name, 'Kalinka-1234');
    await controller.select(controller.boxes.single);
    expect(controller.phase, SetupPhase.credentials);
    await controller.join(' Home ', 'dummy secret', 'GB');
    expect(controller.phase, SetupPhase.done);
    expect(transport.connects, 2);
    expect(transport.commands.map((c) => c['op']), ['join', 'complete']);
    expect(transport.commands.first['ssid'], ' Home ');
    expect(controller.endpoint!.host, '192.168.1.4');
  });

  test(
    'lost final join acknowledgement resumes without resending credentials',
    () async {
      final transport = FakeTransport()
        ..dropJoinAcknowledgement = true
        ..dropRead = true;
      final controller = ProvisioningController(
        transport,
        (status, id) async =>
            ProvisionedEndpoint('Box', status.address!, status.port, id),
        pollInterval: Duration.zero,
      );
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      await controller.join('Home', 'dummy secret', 'GB');
      expect(controller.phase, SetupPhase.done);
      expect(controller.error, isNull);
      expect(transport.commands.map((c) => c['op']), ['join', 'complete']);
      expect(transport.disconnects, 1);
    },
  );

  test('a temporary reconnect failure during joining is recovered', () async {
    final transport = FakeTransport()
      ..dropRead = true
      ..failedReconnects = 1;
    final controller = ProvisioningController(
      transport,
      (status, id) async =>
          ProvisionedEndpoint('Box', status.address!, status.port, id),
      pollInterval: Duration.zero,
    );
    addTearDown(controller.dispose);
    await controller.select(const NearbyBox('radio', 'Box'));
    await controller.join('Home', 'dummy secret', 'GB');
    expect(controller.phase, SetupPhase.done);
    expect(transport.connects, 3);
    expect(transport.commands.map((c) => c['op']), ['join', 'complete']);
  });

  test(
    'persistent disconnection exposes failure after bounded recovery',
    () async {
      final transport = FakeTransport();
      final controller = ProvisioningController(
        transport,
        (_, _) async => null,
        pollInterval: Duration.zero,
      );
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      transport.failRead = true;
      await controller.join('Home', 'dummy secret', 'GB');
      expect(controller.phase, SetupPhase.joining);
      expect(controller.error, isNotNull);
      expect(transport.connects, 3);
      expect(transport.commands, isEmpty);
      expect(transport.writtenFrames, 0);
    },
  );

  test(
    'unreceived join is not automatically resent or reported successful',
    () async {
      final transport = FakeTransport()..rejectJoinWrite = true;
      final controller = ProvisioningController(
        transport,
        (_, _) async => null,
        pollInterval: Duration.zero,
      );
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      await controller.join('Home', 'dummy secret', 'GB');
      expect(controller.phase, SetupPhase.joining);
      expect(controller.error, isNotNull);
      expect(controller.endpoint, isNull);
      expect(transport.commands, isEmpty);
    },
  );

  test(
    'disconnect during password entry reconnects before any write',
    () async {
      final transport = FakeTransport();
      final controller = ProvisioningController(
        transport,
        (status, id) async =>
            ProvisionedEndpoint('Box', status.address!, status.port, id),
        pollInterval: Duration.zero,
      );
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      transport.connected = false;
      transport.failedReconnects = 1;
      await controller.join('Home', 'dummy secret', 'GB');
      expect(controller.phase, SetupPhase.done);
      expect(controller.error, isNull);
      expect(transport.connects, 3);
      expect(transport.commands.map((c) => c['op']), ['join', 'complete']);
      expect(
        transport.writtenFrames,
        provisionFrames({
              'op': 'join',
              'ssid': 'Home',
              'password': 'dummy secret',
              'country': 'GB',
            }).length +
            provisionFrames({'op': 'complete'}).length,
      );
    },
  );

  test(
    'preflight resumes an existing join without sending credentials',
    () async {
      final transport = FakeTransport();
      final controller = ProvisioningController(
        transport,
        (status, id) async =>
            ProvisionedEndpoint('Box', status.address!, status.port, id),
        pollInterval: Duration.zero,
      );
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      transport.state = BoxState.joined;
      await controller.join('Home', 'dummy secret', 'GB');
      expect(controller.phase, SetupPhase.done);
      expect(transport.commands.map((c) => c['op']), ['complete']);
    },
  );

  test('leaving during preflight recovery never submits credentials', () async {
    final transport = FakeTransport();
    final controller = ProvisioningController(
      transport,
      (_, _) async => null,
      pollInterval: Duration.zero,
    );
    addTearDown(controller.dispose);
    await controller.select(const NearbyBox('radio', 'Box'));
    transport.connected = false;
    transport.pendingConnection = Completer<void>();
    final join = controller.join('Home', 'dummy secret', 'GB');
    while (transport.connects < 2) {
      await Future<void>.delayed(Duration.zero);
    }
    await controller.scan();
    transport.pendingConnection!.complete();
    await join;
    expect(controller.phase, SetupPhase.scanning);
    expect(transport.writtenFrames, 0);
  });

  for (final page in [0, 1]) {
    test(
      'scan recovers a disconnect reading page $page without rescanning',
      () async {
        final transport = FakeTransport()
          ..canScan = true
          ..dropNetworkReadPage = page;
        final controller = ProvisioningController(
          transport,
          (_, _) async => null,
          pollInterval: Duration.zero,
        );
        addTearDown(controller.dispose);
        await controller.select(const NearbyBox('radio', 'Box'));
        await controller.scanWifi('GB');
        expect(controller.wifiScanError, isNull);
        expect(controller.networks.map((n) => n.ssid), [
          'Home',
          'Office',
          'Public',
          'Café',
        ]);
        expect(
          transport.commands.where((c) => c['op'] == 'scan'),
          hasLength(1),
        );
        expect(transport.commands.where((c) => c['op'] == 'join'), isEmpty);
        expect(transport.connects, 2);
      },
    );
  }

  test(
    'scan page acknowledgement loss safely retries the page selection',
    () async {
      final transport = FakeTransport()
        ..canScan = true
        ..dropNetworkPageAcknowledgement = true;
      final controller = ProvisioningController(
        transport,
        (_, _) async => null,
        pollInterval: Duration.zero,
      );
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      await controller.scanWifi('GB');
      expect(controller.wifiScanError, isNull);
      expect(controller.networks, hasLength(4));
      expect(transport.commands.map((c) => c['op']), [
        'scan',
        'networks',
        'networks',
      ]);
    },
  );

  test(
    'persistent scan disconnect ends recovery with an actionable error',
    () async {
      final transport = FakeTransport()
        ..canScan = true
        ..dropNetworkReadPage = 0
        ..failedReconnects = 2;
      final controller = ProvisioningController(
        transport,
        (_, _) async => null,
        pollInterval: Duration.zero,
      );
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      await controller.scanWifi('GB');
      expect(controller.scanningWifi, isFalse);
      expect(controller.networks, isEmpty);
      expect(controller.wifiScanError, contains('Retry'));
      expect(transport.connects, 3);
      expect(transport.commands.map((c) => c['op']), ['scan']);
    },
  );

  group('a fixed address', () {
    const fixed = Ipv4Settings.fixed(
      Ipv4Config(
        address: '192.168.1.50',
        prefix: 24,
        gateway: '192.168.1.1',
        dns: ['192.168.1.1'],
      ),
    );

    Future<ProvisioningController> connected(FakeTransport transport) async {
      final setup = ProvisioningController(
        transport,
        (_, _) async => null,
        pollInterval: Duration.zero,
        handoffTimeout: Duration.zero,
      );
      addTearDown(setup.dispose);
      await setup.select(const NearbyBox('radio', 'Box'));
      return setup;
    }

    test('goes with the join to a streamer that takes one', () async {
      final transport = FakeTransport()..fixedAddressSupported = true;
      final setup = await connected(transport);
      await setup.join('Home', 'test-password', 'GB', ipv4: fixed);
      expect(transport.commands.single['ipv4'], {
        'method': 'manual',
        'address': '192.168.1.50',
        'prefix': 24,
        'gateway': '192.168.1.1',
        'dns': ['192.168.1.1'],
      });
      expect(setup.error, contains('could not be reached there'));
    });

    test('sends nothing to a streamer that would ignore it', () async {
      final transport = FakeTransport();
      final setup = await connected(transport);
      await setup.join('Home', 'test-password', 'GB', ipv4: fixed);
      expect(transport.writtenFrames, 0);
      expect(setup.error, fixedAddressUnsupported);
      expect(setup.phase, SetupPhase.credentials);
      await setup.join('Home', 'test-password', 'GB');
      expect(transport.commands.single.containsKey('ipv4'), isFalse);
    });

    test('the network refuses names the address', () async {
      final transport = FakeTransport()
        ..fixedAddressSupported = true
        ..failJoin = true
        ..failReason = 3;
      final setup = await connected(transport);
      await setup.join('Home', 'test-password', 'GB', ipv4: fixed);
      expect(setup.error, contains('could not use 192.168.1.50'));
      await setup.join('Home', 'test-password', 'GB');
      expect(setup.error, contains('did not provide an address'));
    });

    Future<void> openPassword(
      WidgetTester tester,
      FakeTransport transport, {
      bool custom = false,
    }) async {
      tester.view
        ..physicalSize = const Size(400, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.localesTestValue = const [Locale('en', 'GB')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await tester.pumpWidget(
        await withPrefs(
          MaterialApp(
            theme: AppTheme.dark(),
            home: ProvisioningScreen(
              transport: transport,
              reach: (_, _) async => null,
            ),
          ),
        ),
      );
      await tester.pump();
      transport.stream.add(const NearbyBox('radio', 'Box'));
      await tester.pump();
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(custom ? 'Enter custom SSID' : 'Home'));
      await tester.pumpAndSettle();
      if (custom) {
        await tester.enterText(
          find.byKey(const ValueKey('custom-ssid')),
          'Hidden',
        );
      }
      await tester.enterText(
        find.byKey(const ValueKey('wifi-password')),
        'test-password',
      );
    }

    Iterable<Map<String, dynamic>> joins(FakeTransport transport) =>
        transport.commands.where((c) => c['op'] == 'join');

    for (final custom in [false, true]) {
      testWidgets('is checked, then sent (typed network: $custom)', (
        tester,
      ) async {
        final transport = FakeTransport()
          ..canScan = true
          ..fixedAddressSupported = true
          ..holdJoin = true;
        await openPassword(tester, transport, custom: custom);
        expect(find.byKey(const ValueKey('ip-address')), findsNothing);
        await tester.tap(find.text('Fixed address'));
        await tester.pump();
        await tester.tap(find.text('Connect to Wi-Fi'));
        await tester.pump();
        expect(
          find.text('Enter the address the streamer should use.'),
          findsOne,
        );
        expect(joins(transport), isEmpty);
        await tester.enterText(
          find.byKey(const ValueKey('ip-address')),
          '192.168.1.50',
        );
        await tester.pump();
        await tester.tap(find.text('Connect to Wi-Fi'));
        await tester.pump();
        await tester.pump();
        expect(joins(transport).single['ssid'], custom ? 'Hidden' : 'Home');
        expect(joins(transport).single['ipv4'], {
          'method': 'manual',
          'address': '192.168.1.50',
          'prefix': 24,
          'dns': [],
        });
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 3));
      });
    }

    testWidgets('an older streamer cannot take is explained, and held back', (
      tester,
    ) async {
      final transport = FakeTransport()
        ..canScan = true
        ..holdJoin = true;
      await openPassword(tester, transport);
      await tester.tap(find.text('Fixed address'));
      await tester.pump();
      expect(find.text(fixedAddressUnsupported), findsOne);
      expect(find.byKey(const ValueKey('ip-address')), findsNothing);
      await tester.tap(find.text('Connect to Wi-Fi'));
      await tester.pump();
      expect(joins(transport), isEmpty);
      await tester.tap(find.text('Automatic'));
      await tester.pump();
      await tester.tap(find.text('Connect to Wi-Fi'));
      await tester.pump();
      await tester.pump();
      expect(joins(transport).single.containsKey('ipv4'), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    });
  });

  test('wrong password stops on failed join and allows retry', () async {
    final transport = FakeTransport()..failJoin = true;
    final controller = ProvisioningController(
      transport,
      (status, id) async =>
          ProvisionedEndpoint('Box', status.address!, status.port, id),
    );
    addTearDown(controller.dispose);
    await controller.select(const NearbyBox('radio', 'Box'));
    await controller.join('Home', 'dummy secret', 'GB');
    expect(controller.phase, SetupPhase.joining);
    expect(controller.wifiStage, WifiJoinStage.authenticating);
    expect(controller.error, contains('password was rejected'));
    expect(transport.commands.any((c) => c['op'] == 'complete'), isFalse);
    transport.failJoin = false;
    await controller.join('Home', 'corrected dummy', 'GB');
    expect(controller.phase, SetupPhase.done);
    expect(controller.error, isNull);
  });

  test(
    'unreachable LAN does not falsely finish setup; handoff can be retried',
    () async {
      final transport = FakeTransport();
      var reachable = false;
      final controller = ProvisioningController(
        transport,
        (status, id) async => reachable
            ? ProvisionedEndpoint('Box', status.address!, status.port, id)
            : null,
        pollInterval: const Duration(milliseconds: 1),
        handoffTimeout: const Duration(milliseconds: 8),
      );
      addTearDown(controller.dispose);
      await controller.select(const NearbyBox('radio', 'Box'));
      await controller.join('Home', 'dummy secret', 'GB');
      expect(controller.phase, SetupPhase.reaching);
      expect(controller.error, contains('same network'));
      expect(transport.commands.length, 1);
      reachable = true;
      await controller.retryHandoff();
      expect(controller.phase, SetupPhase.done);
      expect(transport.commands.map((c) => c['op']), ['join', 'complete']);
    },
  );

  test('disposing during a pending handoff never connects or acknowledges afterwards', () async {
    final transport = FakeTransport();
    final pending = Completer<ProvisionedEndpoint?>();
    final reaching = Completer<void>();
    final controller = ProvisioningController(transport, (status, id) {
      reaching.complete();
      return pending.future;
    });
    await controller.select(const NearbyBox('radio', 'Box'));
    final join = controller.join('Home', 'dummy secret', 'GB');
    await reaching.future;
    controller.dispose();
    pending.complete(
      const ProvisionedEndpoint('Box', '192.168.1.4', 8123, null),
    );
    await join;
    expect(transport.commands.map((c) => c['op']), ['join']);
    expect(transport.disposed, isTrue);
  });
}
