import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/box_network.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/network_setup_api.dart';
import 'package:kalinka/providers/onboarding_provider.dart';
import 'package:kalinka/screens/setup_method_screen.dart';
import 'package:kalinka/screens/network_setup_screen.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/configuration_appearance.dart';
import 'package:kalinka/widgets/keyboard/app_keyboard_navigation.dart';
import 'package:kalinka/widgets/onboarding/hotspot_setup_guide.dart';
import 'package:kalinka/widgets/onboarding/step_network.dart';
import 'package:kalinka/widgets/settings_controls/option_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/focus.dart';
import 'support/setup_api_fake.dart';
import 'support/home_shell.dart';
import 'support/field_text.dart';
import 'support/prefs_scope.dart';

Map<String, dynamic> status({
  String? kind,
  int state = 0,
  bool available = true,
  String? ssid,
  String? serverId,
  String? wifiCountry,
}) => {
  'available': available,
  'server_id': ?serverId,
  'wifi_country': ?wifiCountry,
  'network': {
    'connected': kind != null,
    'kind': kind,
    'address': '192.168.1.20',
    'ssid': ?ssid,
  },
  'setup': {
    'state': state,
    'scan_state': 'idle',
    'networks': [
      {'ssid': 'Home', 'security': 'wpa2'},
      {'ssid': 'Open', 'security': 'open'},
    ],
  },
};

const manualEntry = 'Can’t find your network? Enter SSID manually';
final countryField = find.byKey(const ValueKey('network-country'));
final countrySearch = find.byKey(const ValueKey('country-search'));
final ssidField = find.byKey(const ValueKey('network-ssid'));
final passwordField = find.byKey(const ValueKey('network-password'));
final scanAgain = find.ancestor(
  of: find.byTooltip('Scan again'),
  matching: find.byType(IconButton),
);

Future<void> mountPanel(
  WidgetTester tester,
  FakeSetupApi api, {
  ValueChanged<bool>? onBusy,
  ValueChanged<Uri>? onReconnect,
  ValueChanged<Uri>? onLost,
  VoidCallback? onServerRenamed,
  List<Locale> locales = const [Locale('en', 'GB')],
  SharedPreferences? prefs,
  double scale = 1,
  bool inSettings = false,
}) async {
  tester.platformDispatcher.localesTestValue = locales;
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  await tester.pumpWidget(
    await withPrefs(
      MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: inSettings ? ConfigurationAppearance(child: child!) : child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: NetworkSetupPanel(
              endpoint: api.base,
              api: api,
              onBusy: onBusy,
              onReconnect: onReconnect,
              onLost: onLost,
              onServerRenamed: onServerRenamed,
            ),
          ),
        ),
      ),
      prefs,
    ),
  );
  await tester.pump();
}

Future<void> finishScan(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 2));
  await tester.pump();
}

Future<void> manualCredentials(WidgetTester tester) async {
  await tester.ensureVisible(find.text(manualEntry));
  await tester.tap(find.text(manualEntry));
  await tester.pump();
  await tester.enterText(ssidField, 'Home');
  await tester.enterText(passwordField, 'test-password');
}

Future<void> join(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Connect to Wi-Fi'));
  await tester.tap(find.text('Connect to Wi-Fi'));
  await tester.pump();
}

Future<void> chooseCountry(
  WidgetTester tester,
  String query,
  String label,
) async {
  await tester.ensureVisible(countryField);
  await tester.tap(countryField);
  await tester.pumpAndSettle();
  await tester.enterText(countrySearch, query);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(OptionRow, label));
  await tester.pumpAndSettle();
}

void main() {
  test(
    'HTTP setup uses bounded same-endpoint requests and a stable session',
    () async {
      final dio = Dio();
      final api = NetworkSetupApi(Uri.parse('http://192.168.4.1'), client: dio);
      final requests = <RequestOptions>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            requests.add(r);
            h.resolve(
              Response(
                requestOptions: r,
                statusCode: r.method == 'GET' ? 200 : 202,
                data: {'available': true},
              ),
            );
          },
        ),
      );
      expect((await api.status())['available'], true);
      await api.command('open');
      await api.command('join', {
        'ssid': 'home',
        'password': 'test-password',
        'country': 'GB',
      });
      expect(
        requests.every(
          (r) => r.uri.toString() == 'http://192.168.4.1/v1/setup',
        ),
        true,
      );
      expect(requests[1].headers['X-Kalinka-Setup-Client'], api.session);
      expect(requests[2].headers['X-Kalinka-Setup-Client'], api.session);
      expect(requests[2].data['password'], 'test-password');
      api.dispose();
    },
  );

  test('reopening setup retains the client identity for cancellation', () {
    final first = NetworkSetupApi(Uri.parse('http://192.168.4.1'));
    final firstSession = first.session;
    first.dispose();
    final reopened = NetworkSetupApi(Uri.parse('http://192.168.4.1'));
    expect(reopened.session, firstSession);
    expect(reopened.session, matches(RegExp(r'^[a-f0-9]{32}$')));
    reopened.dispose();
  });

  test('old wizard resume steps migrate past the new Network step', () {
    final old = {
      'name': 'Box',
      'scheme': 'http',
      'host': 'box.local',
      'port': 8000,
      'step': 5,
    };
    final resume = OobeResume.fromJson(old)!;
    expect(resume.step, 6);
    expect(
      OobeResume.fromJson(jsonDecode(jsonEncode(resume.toJson())))!.step,
      6,
    );
  });

  testWidgets('remote enters Wi-Fi credentials with the virtual keyboard', (
    tester,
  ) async {
    final api = FakeSetupApi(status(kind: 'wired', state: 4));
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(0)),
      size: const Size(1280, 720),
      onScreenKeyboard: true,
      reducedMotion: true,
      overrides: [localDisplayKioskProvider.overrideWithValue(true)],
      screen: Scaffold(
        body: Shortcuts(
          shortcuts: directionalFocusShortcuts,
          child: FocusScope(
            autofocus: true,
            child: SingleChildScrollView(
              child: NetworkSetupPanel(endpoint: api.base, api: api),
            ),
          ),
        ),
      ),
    );
    Future<void> key(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    Future<void> moveTo(Finder control, LogicalKeyboardKey arrow) async {
      for (var i = 0; i < 12 && !focusIsOn(control); i++) {
        await key(arrow);
      }
      expect(focusIsOn(control), isTrue, reason: control.toString());
    }

    final keyboard = find.byKey(const ValueKey('on-screen-keyboard'));
    Future<void> submit() async {
      // Reach the bottom row, then move to its action key.
      for (var i = 0; i < 3; i++) {
        await key(LogicalKeyboardKey.arrowDown);
      }
      final action = find.descendant(
        of: keyboard,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.focused == true &&
              w.properties.label == 'Done',
        ),
      );
      for (var i = 0; i < 8 && action.evaluate().isEmpty; i++) {
        await key(LogicalKeyboardKey.arrowRight);
      }
      expect(action, findsOneWidget);
      await key(LogicalKeyboardKey.enter);
    }

    await moveTo(countryField, LogicalKeyboardKey.arrowDown);
    await key(LogicalKeyboardKey.select);
    final search = find.ancestor(
      of: countrySearch,
      matching: find.byType(AppKeyboardTextEntry),
    );
    await moveTo(search, LogicalKeyboardKey.arrowDown);
    await key(LogicalKeyboardKey.select);
    expect(keyboard, findsOneWidget);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'Germany',
        selection: TextSelection.collapsed(offset: 7),
      ),
    );
    await tester.pumpAndSettle();
    await submit();
    expect(keyboard, findsNothing);
    final germany = find.widgetWithText(OptionRow, 'Germany (DE)');
    await moveTo(germany, LogicalKeyboardKey.arrowDown);
    await key(LogicalKeyboardKey.select);
    expect(api.payloads.last, {'country': 'DE'});
    await finishScan(tester);

    final manual = find.widgetWithText(TextButton, manualEntry);
    await moveTo(manual, LogicalKeyboardKey.arrowUp);
    await key(LogicalKeyboardKey.enter);
    for (final entry in [ssidField, passwordField]) {
      final target = find.ancestor(
        of: entry,
        matching: find.byType(AppKeyboardTextEntry),
      );
      await moveTo(
        target,
        entry == ssidField
            ? LogicalKeyboardKey.arrowUp
            : LogicalKeyboardKey.arrowDown,
      );
      expect(keyboard, findsNothing);
      await key(LogicalKeyboardKey.select);
      expect(keyboard, findsOneWidget);
      await key(LogicalKeyboardKey.arrowRight);
      await key(LogicalKeyboardKey.enter);
      expect(
        tester.widget<TextFormField>(entry).controller!.text,
        hasLength(1),
      );
      if (entry == passwordField) {
        await submit();
      } else {
        await key(LogicalKeyboardKey.escape);
      }
      expect(keyboard, findsNothing);
      expect(focusIsOn(target), isTrue);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Network uses the main pane headings in Settings', (
    tester,
  ) async {
    final response = Completer<Map<String, dynamic>>();
    final api = FakeSetupApi(status(kind: 'wired', state: 4))
      ..readStatus = () => response.future;
    await mountPanel(tester, api, inSettings: true);
    expect(
      tester.widget<Text>(find.text('Your streamer')).style,
      KalinkaTextStyles.settingsHeading,
    );
    response.complete(api.response);
    await tester.pump();
    expect(
      tester.widget<Text>(find.text('Available networks')).style,
      KalinkaTextStyles.settingsHeading,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('waits for box status before showing its network connection', (
    tester,
  ) async {
    final response = Completer<Map<String, dynamic>>();
    final api = FakeSetupApi(status(kind: 'wired', state: 4));
    api.readStatus = () => response.future;
    await mountPanel(tester, api);
    expect(find.text('Looking for your streamer…'), findsOneWidget);
    expect(find.text('Network connection'), findsNothing);
    expect(api.commands, isEmpty);
    response.complete(api.response);
    await tester.pump();
    expect(find.text('Looking for your streamer…'), findsNothing);
    expect(find.text('Connected by Ethernet'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('AVAILABLE NETWORKS')).style,
      KalinkaTextStyles.sectionHeaderMuted,
    );
    expect(find.text('Finding Wi-Fi networks…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final kind in ['wired', 'wifi', null]) {
    testWidgets('discovers automatically once while keeping $kind connection', (
      tester,
    ) async {
      final api = FakeSetupApi(status(kind: kind, state: kind == null ? 0 : 4));
      await mountPanel(tester, api);
      expect(api.commands, ['open', 'scan']);
      expect(api.payloads.last, {'country': 'GB'});
      expect(find.text('Finding Wi-Fi networks…'), findsOneWidget);
      expect(ssidField, findsNothing);
      expect(passwordField, findsNothing);
      if (kind != null) {
        expect(
          find.text(
            kind == 'wired' ? 'Connected by Ethernet' : 'Connected by Wi-Fi',
          ),
          findsOneWidget,
        );
      }
      await finishScan(tester);
      expect(find.text('Home'), findsOneWidget);
      await finishScan(tester);
      expect(api.commands, ['open', 'scan']);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('selecting a network asks only for its password', (tester) async {
    final api = FakeSetupApi(status());
    await mountPanel(tester, api);
    await finishScan(tester);
    await tester.tap(find.text('Open'));
    await tester.pump();
    expect(passwordField, findsNothing);
    await tester.tap(find.text('Home'));
    await tester.pump();
    expect(passwordField, findsOneWidget);
    expect(ssidField, findsNothing);
    await tester.enterText(passwordField, 'test-password');
    await join(tester);
    expect(api.commands, ['open', 'scan', 'open', 'join']);
    expect(api.payloads.last, {
      'ssid': 'Home',
      'password': 'test-password',
      'country': 'GB',
    });
    expect(find.text('Connecting to Home…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'shows the connected SSID and keeps it separate from a new join',
    (tester) async {
      final api = FakeSetupApi(
        status(kind: 'wifi', state: 4, ssid: 'Current Wi-Fi'),
      );
      await mountPanel(tester, api);
      expect(find.text('Current Wi-Fi'), findsOneWidget);
      expect(find.text('192.168.1.20'), findsOneWidget);
      await finishScan(tester);
      await manualCredentials(tester);
      await tester.enterText(ssidField, 'New Wi-Fi');
      await join(tester);
      expect(find.text('Current Wi-Fi'), findsOneWidget);
      expect(find.text('Connecting to New Wi-Fi…'), findsOneWidget);
      expect(passwordField, findsNothing);
      api.response.addAll(status(kind: 'wifi', state: 2, ssid: 'New Wi-Fi'));
      await finishScan(tester);
      expect(find.text('Current Wi-Fi'), findsNothing);
      expect(find.text('Connecting to New Wi-Fi…'), findsNothing);
      expect(find.text('New Wi-Fi'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('restores the joining network name from supervisor status', (
    tester,
  ) async {
    final response = status(state: 1);
    response['setup']['target_ssid'] = 'Café Wi-Fi';
    final api = FakeSetupApi(response);
    await mountPanel(tester, api);
    expect(find.text('Connecting to Café Wi-Fi…'), findsOneWidget);
    expect(find.text('Please wait…'), findsOneWidget);
    expect(api.commands, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Ethernet never displays a Wi-Fi name', (tester) async {
    final api = FakeSetupApi(
      status(kind: 'wired', state: 4, ssid: 'Other Wi-Fi'),
    );
    await mountPanel(tester, api);
    expect(find.text('Connected by Ethernet'), findsOneWidget);
    expect(find.text('Other Wi-Fi'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('manual entry validates credentials and can return to the list', (
    tester,
  ) async {
    final api = FakeSetupApi(status());
    await mountPanel(tester, api);
    await finishScan(tester);
    await tester.tap(find.text(manualEntry));
    await tester.pump();
    expect(ssidField, findsOneWidget);
    expect(passwordField, findsOneWidget);
    await join(tester);
    expect(api.commands, ['open', 'scan']);
    expect(find.text('Use a network name of 1–32 bytes.'), findsOneWidget);
    expect(
      find.text('Use 8–63 letters, numbers, spaces or symbols.'),
      findsOneWidget,
    );
    await tester.enterText(passwordField, 'test-password');
    await tester.ensureVisible(find.byTooltip('Back to available networks'));
    await tester.tap(find.byTooltip('Back to available networks'));
    await tester.pump();
    expect(find.text('Home'), findsOneWidget);
    expect(passwordField, findsNothing);
    await tester.tap(find.text('Home'));
    await tester.pump();
    expect(
      tester.widget<TextFormField>(passwordField).controller!.text,
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('missing locale country starts scanning when supplied', (
    tester,
  ) async {
    final api = FakeSetupApi(status());
    await mountPanel(
      tester,
      api,
      locales: const [Locale('en'), Locale('en', '001'), Locale('fr')],
    );
    expect(api.commands, isEmpty);
    expect(find.text('Choose a country'), findsOneWidget);
    expect(tester.widget<IconButton>(scanAgain).onPressed, isNull);
    expect(
      find.text('Choose your country below to find nearby networks.'),
      findsOneWidget,
    );
    await chooseCountry(tester, 'gb', 'United Kingdom (GB)');
    expect(api.commands, ['open', 'scan']);
    expect(api.payloads.last, {'country': 'GB'});
    await tester.pumpWidget(const SizedBox());
  });

  group('the Wi-Fi region it opens with', () {
    testWidgets('comes from a later locale when the first has no country', (
      tester,
    ) async {
      final api = FakeSetupApi(status());
      await mountPanel(
        tester,
        api,
        locales: const [Locale('en'), Locale('de'), Locale('en', 'GB')],
      );
      expect(api.commands, ['open', 'scan']);
      expect(api.payloads.last, {'country': 'GB'});
      await finishScan(tester);
      expect(find.text('United Kingdom (GB)'), findsOneWidget);
      expect(tester.widget<IconButton>(scanAgain).onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('is the streamer’s own ahead of the locale', (tester) async {
      final api = FakeSetupApi(status(wifiCountry: 'DE'));
      await mountPanel(tester, api);
      expect(api.commands, ['open', 'scan']);
      expect(api.payloads.last, {'country': 'DE'});
      await finishScan(tester);
      expect(find.text('Germany (DE)'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    for (final reported in ['', 'ZZ']) {
      testWidgets('is the locale’s when the streamer reports "$reported"', (
        tester,
      ) async {
        final api = FakeSetupApi(status(wifiCountry: reported));
        await mountPanel(tester, api, locales: const [Locale('en', 'US')]);
        expect(api.commands, ['open', 'scan']);
        expect(api.payloads.last, {'country': 'US'});
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('is the one last chosen for the same streamer', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var api = FakeSetupApi(status(serverId: 'box-1', wifiCountry: 'GB'));
      await mountPanel(tester, api, prefs: prefs);
      await finishScan(tester);
      await chooseCountry(tester, 'Germany', 'Germany (DE)');
      expect(api.payloads.last, {'country': 'DE'});
      await tester.pumpWidget(const SizedBox());

      api = FakeSetupApi(status(serverId: 'box-1', wifiCountry: 'GB'));
      await mountPanel(tester, api, prefs: prefs);
      expect(api.commands, ['open', 'scan']);
      expect(api.payloads.last, {'country': 'DE'});
      await finishScan(tester);
      expect(find.text('Germany (DE)'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      api = FakeSetupApi(status(serverId: 'box-2'));
      await mountPanel(tester, api, prefs: prefs);
      expect(api.payloads.last, {'country': 'GB'});
      await finishScan(tester);
      expect(find.text('United Kingdom (GB)'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stays once scanned when the streamer reports another', (
      tester,
    ) async {
      final api = FakeSetupApi(status(wifiCountry: 'DE'));
      await mountPanel(tester, api);
      await finishScan(tester);
      api.response['wifi_country'] = 'NL';
      await finishScan(tester);
      expect(find.text('Germany (DE)'), findsOneWidget);
      await manualCredentials(tester);
      await join(tester);
      expect(api.payloads.last['country'], 'DE');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stays as chosen when the streamer reports another', (
      tester,
    ) async {
      final api = FakeSetupApi(status(wifiCountry: 'DE'));
      await mountPanel(tester, api);
      await finishScan(tester);
      await chooseCountry(tester, 'France', 'France (FR)');
      expect(api.payloads.last, {'country': 'FR'});
      api.response['wifi_country'] = 'NL';
      await finishScan(tester);
      expect(find.text('France (FR)'), findsOneWidget);
      await manualCredentials(tester);
      await join(tester);
      expect(api.payloads.last['country'], 'FR');
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets(
    'country names are searchable and selection rescans with its code',
    (tester) async {
      final api = FakeSetupApi(status());
      await mountPanel(tester, api);
      await finishScan(tester);
      await chooseCountry(tester, 'Germany', 'Germany (DE)');
      expect(api.commands, ['open', 'scan', 'open', 'scan']);
      expect(api.payloads.last, {'country': 'DE'});
      await finishScan(tester);
      await manualCredentials(tester);
      await join(tester);
      expect(api.payloads.last['country'], 'DE');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'dismissing the picker or choosing the current region leaves Wi-Fi alone',
    (tester) async {
      final api = FakeSetupApi(status());
      await mountPanel(tester, api);
      await finishScan(tester);
      await tester.ensureVisible(countryField);
      await tester.tap(countryField);
      await tester.pumpAndSettle();
      await tester.enterText(countrySearch, 'unknown region');
      await tester.pump();
      expect(find.text('No country matches “unknown region”.'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(countrySearch, findsNothing);
      await chooseCountry(tester, ' GB ', 'United Kingdom (GB)');
      expect(api.commands, ['open', 'scan']);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('does not scan when setup is unavailable or joining', (
    tester,
  ) async {
    for (final response in [status(available: false), status(state: 1)]) {
      final api = FakeSetupApi(response);
      await mountPanel(tester, api);
      expect(api.commands, isEmpty);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('failed discovery offers manual entry and a retry', (
    tester,
  ) async {
    final api = FakeSetupApi(status());
    await mountPanel(tester, api);
    api.response['setup'] = {
      'state': 0,
      'scan_state': 'failed',
      'networks': [],
    };
    await finishScan(tester);
    expect(
      find.text(
        'Could not find networks. Try again or enter your network name manually.',
      ),
      findsOneWidget,
    );
    await manualCredentials(tester);
    expect(passwordField, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'accepted credentials offer reconnection without claiming success',
    (tester) async {
      final api = FakeSetupApi({
        ...status(),
        'hotspot': true,
        'host_name': 'livingroom',
      });
      Uri? reconnected;
      await mountPanel(tester, api, onReconnect: (uri) => reconnected = uri);
      await finishScan(tester);
      await manualCredentials(tester);
      await join(tester);
      expect(api.commands, ['open', 'scan', 'open', 'join']);
      expect(find.text('Reconnect after changing Wi-Fi'), findsOneWidget);
      await tester.ensureVisible(find.text('Reconnect after changing Wi-Fi'));
      await tester.tap(find.text('Reconnect after changing Wi-Fi'));
      expect(reconnected, Uri.parse('http://livingroom.local:8000'));
      expect(find.text('Connected by Wi-Fi'), findsNothing);
      expect(
        find.text('Your streamer is connected and ready to use.'),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'success replaces credentials and changing network starts discovery',
    (tester) async {
      final api = FakeSetupApi(status());
      await mountPanel(tester, api);
      await finishScan(tester);
      await manualCredentials(tester);
      await join(tester);
      api.response.addAll(status(kind: 'wifi', state: 2));
      await finishScan(tester);
      expect(
        find.text('Your streamer is connected and ready to use.'),
        findsOneWidget,
      );
      expect(find.text('Change Wi-Fi network'), findsOneWidget);
      expect(find.text('Choose another network'), findsNothing);
      expect(passwordField, findsNothing);
      expect(ssidField, findsNothing);
      api.response.addAll(status(kind: 'wifi', state: 4));
      await finishScan(tester);
      expect(
        find.text('Your streamer is connected and ready to use.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Change Wi-Fi network'));
      await tester.pump();
      await finishScan(tester);
      expect(api.commands, [
        'open',
        'scan',
        'open',
        'join',
        'open',
        'change_network',
        'open',
        'scan',
      ]);
      expect(find.text('Finding Wi-Fi networks…'), findsOneWidget);
      expect(
        find.text('Your streamer is connected and ready to use.'),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'connecting hides credentials and can be cancelled into discovery',
    (tester) async {
      final api = FakeSetupApi(status());
      await mountPanel(tester, api);
      await finishScan(tester);
      await manualCredentials(tester);
      final joining = Completer<void>();
      api.sendCommand = (operation) async {
        if (operation == 'join') await joining.future;
        if (operation == 'open' && api.response['setup']['state'] == 1) {
          throw StateError('Cannot open setup while joining');
        }
      };
      await join(tester);
      expect(passwordField, findsNothing);
      expect(ssidField, findsNothing);
      expect(find.text('Please wait…'), findsOneWidget);
      joining.complete();
      await tester.pump();
      final cancelling = Completer<void>();
      api.sendCommand = (operation) async {
        expect(operation, 'change_network');
        await cancelling.future;
      };
      await tester.tap(find.text('Choose another network'));
      await tester.pump();
      await tester.tap(find.text('Choose another network'));
      await tester.pump();
      expect(api.commands, ['open', 'scan', 'open', 'join', 'change_network']);
      cancelling.complete();
      await tester.pump();
      api.sendCommand = null;
      await finishScan(tester);
      expect(api.commands, [
        'open',
        'scan',
        'open',
        'join',
        'change_network',
        'open',
        'scan',
      ]);
      expect(find.text('Finding Wi-Fi networks…'), findsOneWidget);
      expect(passwordField, findsNothing);
      await finishScan(tester);
      await tester.tap(find.text(manualEntry));
      await tester.pump();
      expect(
        tester.widget<TextFormField>(passwordField).controller!.text,
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a failed cancellation keeps the waiting screen and offers retry',
    (tester) async {
      final api = FakeSetupApi(status());
      await mountPanel(tester, api);
      await finishScan(tester);
      await manualCredentials(tester);
      await join(tester);
      api.sendCommand = (_) async => throw StateError('unreachable');
      await tester.tap(find.text('Choose another network'));
      await tester.pump();
      expect(find.text('Please wait…'), findsOneWidget);
      expect(passwordField, findsNothing);
      api.sendCommand = null;
      await tester.tap(find.text('Choose another network'));
      await tester.pump();
      await finishScan(tester);
      expect(find.text('Finding Wi-Fi networks…'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a join failure keeps the selected network and allows retry', (
    tester,
  ) async {
    final api = FakeSetupApi(status());
    await mountPanel(tester, api);
    await finishScan(tester);
    await tester.tap(find.text('Home'));
    await tester.pump();
    await tester.enterText(passwordField, 'test-password');
    await join(tester);
    api.response['setup'] = {
      'state': 3,
      'reason': 2,
      'scan_state': 'ready',
      'networks': [],
    };
    await finishScan(tester);
    expect(
      find.text('The Wi-Fi password was not accepted. Try again.'),
      findsOneWidget,
    );
    expect(find.text('Home'), findsOneWidget);
    expect(passwordField, findsOneWidget);
    expect(find.text('Connect to Wi-Fi'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('text the user reads is primary, hints secondary', () {
    TextStyle styleOf(WidgetTester tester, Finder text) => tester
        .widget<RichText>(
          find.descendant(of: text, matching: find.byType(RichText)).first,
        )
        .text
        .style!;

    testWidgets('connection, network rows and the Wi-Fi region', (
      tester,
    ) async {
      final api = FakeSetupApi(
        status(kind: 'wifi', state: 4, ssid: 'Current Wi-Fi'),
      );
      await mountPanel(tester, api);
      await finishScan(tester);
      expect(
        styleOf(tester, find.text('Connected by Wi-Fi')).color,
        KalinkaColors.textPrimary,
      );
      final ssid = styleOf(tester, find.text('Current Wi-Fi'));
      final address = styleOf(tester, find.text('192.168.1.20'));
      expect(ssid.color, KalinkaColors.textPrimary);
      expect(address.color, KalinkaColors.textSecondary);
      expect(address.fontWeight, ssid.fontWeight);
      expect(
        styleOf(tester, find.text('Home')).color,
        KalinkaColors.textPrimary,
      );

      final region = find.text('Wi-Fi region');
      expect(styleOf(tester, region).color, KalinkaColors.textPrimary);
      expect(
        styleOf(
          tester,
          find.textContaining('This sets the available Wi-Fi channels.'),
        ).color,
        KalinkaColors.textSecondary,
      );
      await tester.ensureVisible(region);
      await tester.tap(region);
      await tester.pumpAndSettle();
      expect(fieldTextColor(tester, countrySearch), KalinkaColors.textPrimary);
      final current = tester.widget<OptionRow>(find.byType(OptionRow).first);
      expect(current.option.value, 'GB');
      expect(current.selected, isTrue);
      await tester.enterText(countrySearch, 'Germany');
      await tester.pumpAndSettle();
      final entry = find.text('Germany (DE)');
      final entryStyle = styleOf(tester, entry);
      expect(entryStyle.color, KalinkaColors.textPrimary);
      expect(entryStyle.fontFamily, KalinkaFonts.sansFamily);
      expect(entryStyle.fontSize, KalinkaTypography.baseSize + 3);
      expect(entryStyle.fontWeight, FontWeight.w400);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the password field, join progress and its result', (
      tester,
    ) async {
      final api = FakeSetupApi(status());
      await mountPanel(tester, api);
      await finishScan(tester);
      await tester.tap(find.text('Home'));
      await tester.pump();
      expect(
        styleOf(
          tester,
          find.text('Enter the password for this network.'),
        ).color,
        KalinkaColors.textSecondary,
      );
      await tester.enterText(passwordField, 'test-password');
      expect(fieldTextColor(tester, passwordField), KalinkaColors.textPrimary);
      await join(tester);
      expect(
        styleOf(
          tester,
          find.text(
            'Connecting your streamer… This page will reconnect when it is ready.',
          ),
        ).color,
        KalinkaColors.textPrimary,
      );
      api.response['setup'] = {
        'state': 3,
        'reason': 2,
        'scan_state': 'ready',
        'networks': [],
      };
      await finishScan(tester);
      expect(
        styleOf(
          tester,
          find.text('The Wi-Fi password was not accepted. Try again.'),
        ).color,
        KalinkaColors.textPrimary,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a network name typed by hand', (tester) async {
      final api = FakeSetupApi(status());
      await mountPanel(tester, api);
      await finishScan(tester);
      await manualCredentials(tester);
      expect(fieldTextColor(tester, ssidField), KalinkaColors.textPrimary);
      expect(fieldTextColor(tester, passwordField), KalinkaColors.textPrimary);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('in-flight network requests', () {
    late FakeSetupApi api;
    final busy = <bool>[];
    setUp(() {
      busy.clear();
      api = FakeSetupApi(status());
    });
    Future<void> ready(WidgetTester tester) async {
      await mountPanel(tester, api, onBusy: busy.add);
      await finishScan(tester);
      api.commands.clear();
      await manualCredentials(tester);
    }

    testWidgets('an older status cannot undo an accepted join', (tester) async {
      await ready(tester);
      final stale = Completer<Map<String, dynamic>>();
      api.readStatus = () => stale.future;
      await tester.pump(const Duration(seconds: 2));
      await join(tester);
      stale.complete(api.response);
      await tester.pump();
      expect(api.commands, ['open', 'join']);
      expect(busy.last, true);
      expect(find.text('Connect to Wi-Fi'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('scanning stays busy until results arrive', (tester) async {
      await mountPanel(tester, api, onBusy: busy.add);
      expect(api.commands, ['open', 'scan']);
      expect(busy.last, true);
      await finishScan(tester);
      expect(busy.last, false);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('leaving while opening discovery never sends scan', (
      tester,
    ) async {
      final opening = Completer<void>();
      api.sendCommand = (_) => opening.future;
      await mountPanel(tester, api);
      expect(api.commands, ['open']);
      await tester.pumpWidget(const SizedBox());
      opening.complete();
      await tester.pump();
      expect(api.commands, ['open']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('leaving while opening setup never sends credentials', (
      tester,
    ) async {
      await ready(tester);
      final opening = Completer<void>();
      api.sendCommand = (_) => opening.future;
      await join(tester);
      expect(api.commands, ['open']);
      await tester.pumpWidget(const SizedBox());
      opening.complete();
      await tester.pump();
      expect(api.commands, ['open']);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'leaving before the join reply does not touch disposed fields',
      (tester) async {
        await ready(tester);
        final joining = Completer<void>();
        api.sendCommand = (operation) async {
          if (operation == 'join') await joining.future;
        };
        await join(tester);
        expect(api.commands, ['open', 'join']);
        await tester.pumpWidget(const SizedBox());
        joining.complete();
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  });

  for (final size in [
    const Size(320, 640),
    const Size(375, 812),
    const Size(812, 375),
  ]) {
    for (final hotspot in [false, true]) {
      testWidgets('setup screen fits large text at $size (hotspot: $hotspot)', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          await withPrefs(
            MaterialApp(
              theme: AppTheme.dark(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: hotspot
                  ? NetworkSetupScreen(
                      endpoint: Uri.parse('http://192.168.4.1'),
                      hotspot: true,
                    )
                  : const SetupMethodScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  for (final size in [
    const Size(320, 640),
    const Size(375, 812),
    const Size(812, 375),
    const Size(1024, 768),
  ]) {
    testWidgets('discovery and manual entry support large text at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = FakeSetupApi(
        status(
          kind: 'wifi',
          state: 4,
          ssid: '12345678901234567890123456789012',
        ),
      );
      await mountPanel(tester, api, scale: 2);
      await finishScan(tester);
      await chooseCountry(tester, 'United States', 'United States (US)');
      await finishScan(tester);
      await manualCredentials(tester);
      await tester.ensureVisible(find.text('Connect to Wi-Fi'));
      await tester.enterText(ssidField, 'Another network with a long name');
      await join(tester);
      await tester.ensureVisible(find.text('Choose another network'));
      expect(
        find.text('Connecting to Another network with a long name…'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Back from hotspot setup returns to the transport choices', (
    tester,
  ) async {
    await tester.pumpWidget(
      await withPrefs(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SetupMethodScreen(),
                  ),
                ),
                child: const Text('Start setup'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start setup'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Use the temporary Wi-Fi hotspot'));
    await tester.tap(find.text('Use the temporary Wi-Fi hotspot'));
    await tester.pumpAndSettle();
    expect(find.text('Connect your streamer'), findsOneWidget);
    expect(find.byType(HotspotSetupGuide), findsOneWidget);
    expect(find.text('kalinka-setup'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Search using Bluetooth'), findsOneWidget);
    expect(find.text('Start setup'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final clipboardFails in [false, true]) {
    testWidgets(
      'hotspot guide copies the password (failure: $clipboardFails)',
      (tester) async {
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              if (clipboardFails) throw PlatformException(code: 'unavailable');
              copied = (call.arguments as Map)['text'] as String;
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
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(
              body: SingleChildScrollView(child: HotspotSetupGuide()),
            ),
          ),
        );
        expect(find.text('Kalinka-Setup-XXXX'), findsOneWidget);
        expect(find.text('kalinka-setup'), findsOneWidget);
        expect(find.text('http://192.168.4.1'), findsOneWidget);
        await tester.ensureVisible(find.text('Copy password'));
        await tester.tap(find.text('Copy password'));
        await tester.pump();
        expect(copied, clipboardFails ? isNull : 'kalinka-setup');
        expect(
          find.text(
            clipboardFails
                ? 'Could not copy. Select the password to copy it manually.'
                : 'Hotspot password copied',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('setup offers Bluetooth and hotspot choices', (tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.dark(), home: const SetupMethodScreen()),
    );
    expect(find.text('Search using Bluetooth'), findsOneWidget);
    expect(find.text('Use the temporary Wi-Fi hotspot'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('renaming the streamer', () {
    Map<String, dynamic> named({bool hostEditable = true, String? server}) => {
      ...status(kind: 'wired'),
      'host_name': 'kalinka',
      'host_name_editable': hostEditable,
      'server_name': ?server,
    };
    final serverField = find.byKey(const ValueKey('streamer-server-name'));
    final hostField = find.byKey(const ValueKey('streamer-host-name'));
    final suggestion = find.byKey(
      const ValueKey('streamer-host-name-suggestion'),
    );

    Future<void> openRename(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Rename'));
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    testWidgets('shows both names with Rename', (tester) async {
      await mountPanel(tester, FakeSetupApi(named(server: 'Living Room')));
      await tester.pump();
      expect(find.text('Living Room'), findsOneWidget);
      expect(find.text('kalinka.local'), findsOneWidget);
      expect(find.text('Rename'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('offers nothing to rename where nothing can be', (
      tester,
    ) async {
      await mountPanel(tester, FakeSetupApi(named(hostEditable: false)));
      await tester.pump();
      expect(find.text('kalinka.local'), findsOneWidget);
      expect(find.text('Rename'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a new server name offers its host name, taken on request', (
      tester,
    ) async {
      final api = FakeSetupApi(named(server: 'My Kalinka Service'));
      var renamed = 0;
      await mountPanel(tester, api, onServerRenamed: () => renamed++);
      await tester.pump();
      await openRename(tester);
      expect(suggestion, findsNothing);
      await tester.enterText(serverField, 'Living Room');
      await tester.pump();
      expect(
        find.text('Change the host name to kalinka-living-room as well?'),
        findsOneWidget,
      );
      await tester.tap(suggestion);
      await tester.pump();
      expect(
        tester.widget<TextField>(hostField).controller!.text,
        'kalinka-living-room',
      );
      expect(
        find.text(
          'How this streamer is seen on your network: http://kalinka-living-room.local:8000',
        ),
        findsOneWidget,
      );
      expect(suggestion, findsNothing);
      await save(tester);
      expect(
        api.commands,
        containsAllInOrder(['set_server_name', 'set_host_name']),
      );
      expect(api.payloads[api.commands.indexOf('set_server_name')], {
        'name': 'Living Room',
      });
      expect(api.payloads[api.commands.indexOf('set_host_name')], {
        'name': 'kalinka-living-room',
      });
      expect(renamed, 1);
      expect(find.text('Rename streamer'), findsNothing);
      expect(find.text('Living Room'), findsOneWidget);
      expect(find.text('kalinka-living-room.local'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a suggestion left alone keeps the host name', (tester) async {
      final api = FakeSetupApi(named(server: 'My Kalinka Service'));
      await mountPanel(tester, api);
      await tester.pump();
      await openRename(tester);
      await tester.enterText(serverField, 'Living Room');
      await tester.pump();
      expect(suggestion, findsOneWidget);
      await save(tester);
      expect(api.commands.where((c) => c.startsWith('set_')), [
        'set_server_name',
      ]);
      expect(find.text('kalinka.local'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    for (final name in ['Гостиная', 'kalinka']) {
      testWidgets('"$name" suggests no other host name', (tester) async {
        await mountPanel(tester, FakeSetupApi(named(server: 'Kitchen')));
        await tester.pump();
        await openRename(tester);
        await tester.enterText(serverField, name);
        await tester.pump();
        expect(suggestion, findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('a host name typed by hand is checked and not overruled', (
      tester,
    ) async {
      final api = FakeSetupApi(named(server: 'Kitchen'));
      await mountPanel(tester, api);
      await tester.pump();
      await openRename(tester);
      await tester.enterText(hostField, 'living room');
      await tester.pump();
      expect(
        find.text(
          'Use letters, digits and hyphens, up to 63, with no spaces or dots.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(api.commands.where((c) => c.startsWith('set_')), isEmpty);
      await tester.enterText(hostField, 'den');
      await tester.enterText(serverField, 'Living Room');
      await tester.pump();
      expect(suggestion, findsNothing);
      await save(tester);
      expect(api.payloads[api.commands.indexOf('set_host_name')], {
        'name': 'den',
      });
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a refused rename keeps the dialog open and says why', (
      tester,
    ) async {
      final api = FakeSetupApi(named(server: 'Kitchen'));
      api.sendCommand = (operation) async {
        if (operation == 'set_host_name') {
          final request = RequestOptions(path: '/v1/setup');
          throw DioException(
            requestOptions: request,
            response: Response(requestOptions: request, statusCode: 503),
          );
        }
      };
      await mountPanel(tester, api);
      await tester.pump();
      await openRename(tester);
      await tester.enterText(hostField, 'den');
      await tester.pump();
      await save(tester);
      expect(api.commands.last, 'set_host_name');
      expect(find.text('Rename streamer'), findsOneWidget);
      expect(
        find.text(
          'The streamer cannot take a new name now. Try again later.',
          findRichText: true,
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('cannot rename while a join is under way', (tester) async {
      final api = FakeSetupApi(named(server: 'Kitchen'));
      await mountPanel(tester, api);
      await finishScan(tester);
      await manualCredentials(tester);
      await join(tester);
      final rename = tester.widget<TextButton>(
        find.ancestor(
          of: find.text('Rename'),
          matching: find.byType(TextButton),
        ),
      );
      expect(rename.onPressed, isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('leaving the hotspot', () {
    Map<String, dynamic> onHotspot() => {
      ...status(),
      'hotspot': true,
      'host_name': 'livingroom',
    };

    testWidgets('the credentials say the app finds the streamer again', (
      tester,
    ) async {
      await mountPanel(tester, FakeSetupApi(onHotspot()));
      await finishScan(tester);
      await manualCredentials(tester);
      await tester.pump();
      expect(
        find.text(
          'Connecting closes this setup network. Then reconnect this device to your home Wi-Fi: the app finds your streamer there.',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an accepted join says where to go instead of spinning', (
      tester,
    ) async {
      await mountPanel(tester, FakeSetupApi(onHotspot()));
      await finishScan(tester);
      await manualCredentials(tester);
      await join(tester);
      expect(find.text('Your streamer is joining Home'), findsOneWidget);
      expect(find.text('1 · Reconnect this device to Home.'), findsOneWidget);
      expect(
        find.text(
          '2 · Return to discovery: the app finds your streamer there.',
        ),
        findsOneWidget,
      );
      expect(find.text('Connecting to Home…'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a join away from the hotspot still shows progress', (
      tester,
    ) async {
      await mountPanel(tester, FakeSetupApi(status(kind: 'wired')));
      await finishScan(tester);
      await manualCredentials(tester);
      await join(tester);
      expect(find.text('Connecting to Home…'), findsOneWidget);
      expect(find.text('Your streamer is joining Home'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    Map<String, dynamic> takingFixed() => {
      ...onHotspot(),
      'setup': {...status()['setup'] as Map, 'fixed_address': true},
    };
    final ipField = find.byKey(const ValueKey('ip-address'));

    Future<void> chooseFixed(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Fixed address'));
      await tester.tap(find.text('Fixed address'));
      await tester.pump();
    }

    Map<String, Object> joinSent(FakeSetupApi api) =>
        api.payloads[api.commands.indexOf('join')];

    testWidgets('a fixed address is checked, sent, and followed', (
      tester,
    ) async {
      final api = FakeSetupApi(takingFixed());
      final lost = <Uri>[];
      await mountPanel(tester, api, onLost: lost.add);
      await finishScan(tester);
      await manualCredentials(tester);
      await chooseFixed(tester);
      await join(tester);
      expect(
        find.text('Enter the address the streamer should use.'),
        findsOneWidget,
      );
      expect(api.commands, isNot(contains('join')));
      await tester.enterText(ipField, '192.168.1.50');
      await join(tester);
      expect(joinSent(api)['ipv4'], {
        'method': 'manual',
        'address': '192.168.1.50',
        'prefix': 24,
        'dns': [],
      });
      expect(find.text('Your streamer is joining Home'), findsOneWidget);
      api.readStatus = () async => throw DioException(
        requestOptions: RequestOptions(path: '/v1/setup'),
        type: DioExceptionType.connectionTimeout,
      );
      await finishScan(tester);
      expect(lost.first, Uri.parse('http://192.168.1.50:8000'));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a fixed address that failed can be corrected', (tester) async {
      final api = FakeSetupApi(takingFixed());
      await mountPanel(tester, api);
      await finishScan(tester);
      await manualCredentials(tester);
      await chooseFixed(tester);
      await tester.enterText(ipField, '192.168.1.50');
      await join(tester);
      api.response['setup'] = {
        ...api.response['setup'] as Map,
        'state': 3,
        'reason': 3,
      };
      await finishScan(tester);
      expect(find.textContaining('could not use 192.168.1.50'), findsOneWidget);
      expect(
        tester.widget<TextField>(ipField).controller!.text,
        '192.168.1.50',
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an older streamer is sent no fixed address', (tester) async {
      final api = FakeSetupApi(onHotspot());
      await mountPanel(tester, api);
      await finishScan(tester);
      await manualCredentials(tester);
      await chooseFixed(tester);
      expect(find.text(fixedAddressUnsupported), findsOneWidget);
      expect(ipField, findsNothing);
      await join(tester);
      expect(api.commands, isNot(contains('join')));
      await tester.tap(find.text('Automatic'));
      await tester.pump();
      await join(tester);
      expect(joinSent(api).containsKey('ipv4'), isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('losing the streamer after the join is reported', (
      tester,
    ) async {
      final api = FakeSetupApi(onHotspot());
      var lost = 0;
      await mountPanel(tester, api, onLost: (_) => lost++);
      await finishScan(tester);
      await manualCredentials(tester);
      expect(lost, 0);
      await join(tester);
      api.readStatus = () async => throw DioException(
        requestOptions: RequestOptions(path: '/v1/setup'),
        type: DioExceptionType.connectionTimeout,
      );
      await finishScan(tester);
      expect(lost, greaterThan(0));
      expect(find.text('Your streamer is joining Home'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
