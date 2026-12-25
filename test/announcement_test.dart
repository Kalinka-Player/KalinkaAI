import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/plugin_catalog.dart';
import 'package:kalinka/data_model/release_note.dart';
import 'package:kalinka/data_model/settings_destination.dart';
import 'package:kalinka/providers/announcement_provider.dart';
import 'package:kalinka/providers/app_update_provider.dart';
import 'package:kalinka/providers/app_version_provider.dart';
import 'package:kalinka/providers/box_control_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/demo_mode.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/modules_state_provider.dart';
import 'package:kalinka/providers/plugin_catalog_provider.dart';
import 'package:kalinka/providers/release_notes_provider.dart';
import 'package:kalinka/providers/server_info_provider.dart';
import 'package:kalinka/providers/server_update_provider.dart';
import 'package:kalinka/providers/shell_nav_provider.dart';
import 'package:kalinka/providers/supervisor_api.dart';
import 'package:kalinka/providers/toast_provider.dart';
import 'package:kalinka/widgets/announcement_banner.dart';
import 'package:kalinka/screens/plugin_catalog_screen.dart';
import 'package:kalinka/widgets/release_notes_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/home_shell.dart';
import 'support/server_answer.dart';

class _Api extends HomeApi {
  _Api(this.notes, {this.server = '5.28.0', this.renderer = '0.23.1'});

  final List<ReleaseNote> notes;
  String server;
  final String renderer;

  @override
  Future<List<ReleaseNote>> getReleaseNotes() async => [...notes];

  @override
  Future<Map<String, dynamic>?> getServerUpdateInfo() async => {
    'current_version': server,
    'packages': [
      {
        'name': 'kalinka-renderer',
        'label': 'Renderer',
        'current_version': renderer,
      },
      {'name': 'kalinka-transcoder', 'label': 'Transcoder'},
    ],
  };
}

class _NoAppUpdate extends AppUpdateCheck {
  @override
  AppUpdate? build() => null;
}

/// No plugin operation is under way. The catalog lists one plugin, which is
/// not installed.
class _Plugins implements PluginCatalogApi {
  @override
  Future<PluginCatalog> read() async => const PluginCatalog(
    status: 'available',
    plugins: [
      CatalogPlugin(
        id: 'tidal',
        name: 'Tidal',
        description: '',
        type: 'input_module',
        tier: 'community',
        maturity: 'stable',
        delivery: 'package',
        creator: 'Kalinka',
        license: 'Apache-2.0',
        distribution: 'kalinka-plugin-tidal',
      ),
    ],
  );

  @override
  Future<PluginOperationsReport> operations() async =>
      const PluginOperationsReport();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Modules extends ModulesStateNotifier {
  @override
  Future<ModulesAndDevices> build() async => ModulesAndDevices(
    inputModules: [
      ModuleInfo(
        name: 'localfiles',
        title: 'My Library',
        enabled: true,
        state: ModuleState.ready,
      ),
    ],
    devices: const [],
  );
}

ReleaseNote _note(
  String version,
  String? text, {
  String component = 'server',
  String? action,
  String? link,
}) => ReleaseNote.fromJson({
  'component': component,
  'version': version,
  'published_at': '2026-12-26T10:00:00Z',
  'url': 'https://example.org',
  'notes': 'Notes of $version.',
  'announcement': text == null
      ? null
      : {'text': text, 'action': action, 'link': link},
});

/// Answers which version it runs only once told to.
class _SlowApi extends _Api {
  _SlowApi(super.notes);

  final answer = Completer<Map<String, dynamic>?>();

  @override
  Future<Map<String, dynamic>?> getServerUpdateInfo() => answer.future;
}

final _appVersion = appVersionProvider.overrideWith(
  (ref) async => PackageInfo(
    appName: 'Kalinka',
    packageName: 'org.kalinka.kalinka',
    version: '0.35.0',
    buildNumber: '1',
  ),
);

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

const _acoustid = 'kalinka:settings/sources/localfiles';

final _banner = find.descendant(
  of: find.byType(AnnouncementBanner),
  matching: find.byType(InkWell),
);

Future<ProviderContainer> _home(
  WidgetTester tester,
  _Api api, {
  Size size = const Size(400, 800),
  double scale = 1,
  bool demo = false,
  bool onDisplay = false,
  bool? reducedMotion,
  Key? captureKey,
}) => pumpHomeShell(
  tester,
  queue: SettableQueue(queueOf(0)),
  api: api,
  size: size,
  themed: true,
  captureKey: captureKey,
  reducedMotion: reducedMotion,
  textScaler: TextScaler.linear(scale),
  overrides: [
    demoModeProvider.overrideWithValue(demo),
    appUpdateProvider.overrideWith(_NoAppUpdate.new),
    pluginCatalogApiProvider.overrideWithValue(_Plugins()),
    pluginCatalogAvailableProvider.overrideWithValue(true),
    supervisorApiProvider.overrideWithValue(null),
    if (onDisplay) flutterPiProvider.overrideWithValue(true),
    modulesStateProvider.overrideWith(_Modules.new),
    _appVersion,
  ],
);

void main() {
  testWidgets('a release is announced once it is installed, until closed', (
    tester,
  ) async {
    final api = _Api([_note('5.28.0', 'Connect again.')], server: '5.27.0');
    final container = await _home(tester, api);
    expect(find.text('Connect again.'), findsNothing);
    final entry = tester.getTopLeft(find.text('What shall we play?')).dy;

    api.server = '5.28.0';
    container.invalidate(serverUpdateProvider);
    await tester.pumpAndSettle();
    expect(find.text('New in Server 5.28.0'), findsOneWidget);
    expect(find.text('Connect again.'), findsOneWidget);
    // Home makes room rather than being covered.
    expect(
      tester.getTopLeft(find.text('What shall we play?')).dy,
      greaterThan(tester.getBottomLeft(find.byType(AnnouncementBanner)).dy),
    );

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Connect again.'), findsNothing);
    expect(tester.getTopLeft(find.text('What shall we play?')).dy, entry);

    // Neither the next check nor a patch without one brings it back.
    api.server = '5.28.1';
    container.invalidate(serverUpdateProvider);
    await tester.pumpAndSettle();
    expect(find.text('Connect again.'), findsNothing);
  });

  testWidgets('releases skipped over are announced in turn', (tester) async {
    await _home(
      tester,
      _Api([
        _note('0.36.0', 'Newer app.', component: 'app'),
        _note('5.30.0', 'Third.'),
        _note('5.29.0', null),
        _note('0.1.0', 'Not installed here.', component: 'transcoder'),
        _note('0.23.1', 'Second.', component: 'renderer'),
        _note('0.35.0', 'First.', component: 'app'),
      ], server: '5.30.0'),
    );
    for (final text in ['First.', 'Second.', 'Third.']) {
      expect(find.text(text), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
    }
    expect(_banner, findsNothing);
  });

  testWidgets('a link to a plugin opens its settings and closes the banner', (
    tester,
  ) async {
    final container = await _home(
      tester,
      _Api([
        _note(
          '5.28.0',
          'Sign-in changed.',
          action: 'Connect My Library',
          link: _acoustid,
        ),
      ]),
    );
    SettingsSearchResult? opened;
    container.listen(settingsPageRequestProvider, (_, page) => opened = page);
    await tester.tap(find.text('Connect My Library'));
    await tester.pumpAndSettle();
    expect(find.byType(PluginCatalogScreen), findsOneWidget);
    expect(opened?.section, SettingsDestination.sources);
    expect(opened?.plugin?.id, 'localfiles');
    expect(opened?.about, isFalse);
    expect(container.read(announcementProvider), isNull);
  });

  for (final (name, link, onDisplay) in [
    ('without a link', null, false),
    ('with a page this app does not know', 'kalinka:settings/new', false),
    ('with a page this server lacks', 'kalinka:settings/network', false),
    ('with an unsafe link', 'file:///etc/passwd', false),
    ('with a web page on the built-in display', 'https://a.org', true),
  ]) {
    testWidgets('an announcement $name opens the release notes', (
      tester,
    ) async {
      await _home(
        tester,
        _Api([
          _note(
            '5.28.0',
            'Changed.',
            action: link == null ? null : 'Go',
            link: link,
          ),
        ]),
        onDisplay: onDisplay,
      );
      expect(find.text('Go'), findsNothing);
      await tester.tap(find.text('Release notes'));
      await tester.pumpAndSettle();
      expect(find.byType(ReleaseNotesDialog), findsOneWidget);
      expect(find.text('Notes of 5.28.0.'), findsOneWidget);
      expect(find.text('Changed.'), findsNothing);
    });
  }

  testWidgets('the banner and its close button answer the keyboard', (
    tester,
  ) async {
    await _home(
      tester,
      _Api([_note('5.28.0', 'Changed.')]),
      size: const Size(1024, 600),
    );
    final close = find.descendant(
      of: find.byType(AnnouncementBanner),
      matching: find.byType(IconButton),
    );
    bool focused(Finder finder) => Focus.of(
      tester.element(
        find.descendant(of: finder, matching: find.byType(Icon)).first,
      ),
    ).hasPrimaryFocus;

    Focus.of(tester.element(find.text('Release notes'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focused(close), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Changed.'), findsNothing);
  });

  testWidgets('the demo and a lost connection show none', (tester) async {
    await _home(tester, _Api([_note('5.28.0', 'Changed.')]), demo: true);
    expect(find.text('Changed.'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());

    final container = await _home(tester, _Api([_note('5.28.0', 'Changed.')]));
    expect(find.text('Changed.'), findsOneWidget);
    (container.read(connectionStateProvider.notifier) as SettableConnection)
        .set(ConnectionStatus.reconnecting);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Changed.'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a link to a plugin not installed opens what it is', (
    tester,
  ) async {
    final container = await _home(
      tester,
      _Api([
        _note(
          '5.28.0',
          'Tidal is back.',
          action: 'See Tidal',
          link: 'kalinka:settings/sources/tidal',
        ),
      ]),
    );
    SettingsSearchResult? opened;
    container.listen(settingsPageRequestProvider, (_, page) => opened = page);
    await tester.tap(find.text('See Tidal'));
    await tester.pumpAndSettle();
    expect(opened?.plugin?.id, 'tidal');
    expect(opened?.about, isTrue);
  });

  testWidgets('a page that cannot be opened leaves the banner', (tester) async {
    var opens = false;
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => opens,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final container = await _home(
      tester,
      _Api([_note('5.28.0', 'Read it.', action: 'Go', link: 'https://a.org')]),
    );
    await tester.tap(find.text('Go'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      container.read(toastProvider).single.message,
      'Could not open the link.',
    );
    expect(find.text('Read it.'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 1));

    opens = true;
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    expect(find.text('Read it.'), findsNothing);
  });

  testWidgets('the release notes open on the release announced', (
    tester,
  ) async {
    await _home(
      tester,
      _Api([
        _note('0.23.2', null, component: 'renderer'),
        _note('5.28.0', 'Changed.'),
      ]),
    );
    await tester.tap(find.text('Release notes'));
    await tester.pumpAndSettle();
    expect(find.text('Notes of 5.28.0.'), findsOneWidget);
    expect(find.text('Notes of 0.23.2.'), findsNothing);
  });

  testWidgets('the pulse comes to rest at its faintest', (tester) async {
    await _home(tester, _Api([_note('5.28.0', 'Changed.')]));
    final paint = find.descendant(
      of: find.byType(AnnouncementBanner),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint &&
            '${widget.painter.runtimeType}' == '_PulsePainter',
      ),
    );
    final painter = tester.widget<CustomPaint>(paint).painter! as dynamic;
    expect((painter.pulse as Animation<double>).value, 1);
  });

  testWidgets('notes the server had yet to read are asked for again', (
    tester,
  ) async {
    final api = _Api([]);
    await _home(tester, api);
    expect(_banner, findsNothing);
    api.notes.add(_note('5.28.0', 'Connect again.'));
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('Connect again.'), findsOneWidget);
  });

  testWidgets('a development build has only the releases before it', (
    tester,
  ) async {
    await _home(
      tester,
      _Api([
        _note('0.24.0', 'Later.', component: 'renderer'),
        _note('0.23.2', 'Not out yet.', component: 'renderer'),
        _note('0.23.1', 'Installed.', component: 'renderer'),
      ], renderer: '0.23.2~dev3+g1a2b3c4'),
    );
    expect(find.text('Installed.'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(_banner, findsNothing);
  });

  group('joining a streamer', () {
    const met = {'Kalinka.serverIdAt.box:8000': 'old-box'};

    Future<(ProviderContainer, _Api)> join(
      String id, {
      Map<String, Object> stored = const {},
      List<ReleaseNote>? notes,
    }) async {
      SharedPreferences.setMockInitialValues({
        'Kalinka.host': 'box',
        'Kalinka.port': 8000,
        ...stored,
      });
      final prefs = await SharedPreferences.getInstance();
      final api = _Api(
        notes ??
            [
              _note('5.28.0', 'Server.'),
              _note('0.35.0', 'App.', component: 'app'),
            ],
      );
      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          kalinkaProxyProvider.overrideWithValue(api),
          connectionStateProvider.overrideWith(SettableConnection.new),
          serverAnswering(id),
          _appVersion,
        ],
      );
      addTearDown(container.dispose);
      container.listen(rememberServerIdentityProvider, (_, _) {});
      container.listen(announcementProvider, (_, _) {});
      await _settle();
      return (container, api);
    }

    String? announced(ProviderContainer container) =>
        container.read(announcementProvider)?.announcement?.text;

    test('a new device is not told what changed before', () async {
      final (container, api) = await join('new-box');
      expect(announced(container), isNull);

      api.notes.insert(0, _note('5.29.0', 'New to it.'));
      api.server = '5.29.0';
      container.invalidate(serverUpdateProvider);
      await _settle();
      expect(announced(container), 'New to it.');
    });

    test('nothing to announce yet still counts as joined', () async {
      final (container, api) = await join('new-box', notes: []);
      api.notes.add(_note('5.29.0', 'New to it.'));
      api.server = '5.29.0';
      container.invalidate(serverUpdateProvider);
      await _settle();
      expect(announced(container), 'New to it.');
    });

    test('another streamer leaves the app\'s own unread', () async {
      final (container, _) = await join('new-box', stored: met);
      expect(announced(container), 'App.');
      await container.read(announcementProvider.notifier).close();
      await _settle();
      expect(announced(container), isNull);
    });

    test('one already known is announced after its upgrade', () async {
      final (container, _) = await join('old-box', stored: met);
      expect(announced(container), 'App.');
      await container.read(announcementProvider.notifier).close();
      await _settle();
      expect(announced(container), 'Server.');
    });
  });

  test('another streamer does not take on the last one\'s versions', () async {
    SharedPreferences.setMockInitialValues({
      'Kalinka.host': 'a',
      'Kalinka.port': 8000,
    });
    final prefs = await SharedPreferences.getInstance();
    final a = _Api([_note('5.28.0', 'On A.')]);
    final b = _SlowApi(a.notes);
    final container = ProviderContainer(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        kalinkaProxyProvider.overrideWith(
          (ref) => ref.watch(connectionSettingsProvider).host == 'a' ? a : b,
        ),
        connectionStateProvider.overrideWith(SettableConnection.new),
        serverAnswering('box'),
        _appVersion,
      ],
    );
    addTearDown(container.dispose);
    container.listen(announcementProvider, (_, _) {});
    await _settle();
    expect(container.read(announcementProvider)?.version, '5.28.0');

    await container
        .read(connectionSettingsProvider.notifier)
        .setDevice('B', 'b', 8000);
    await _settle();
    expect(container.read(announcementProvider), isNull);
    container.invalidate(serverUpdateProvider);
    await _settle();
    expect(container.read(announcementProvider), isNull);
    b.answer.complete({'current_version': '5.27.0'});
    await _settle();
    expect(container.read(installedVersionProvider('server')), '5.27.0');
    expect(container.read(announcementProvider), isNull);
  });

  for (final reducedMotion in [false, true]) {
    testWidgets('long words and large text fit '
        '(reduced motion: $reducedMotion)', (tester) async {
      await _home(
        tester,
        _Api([
          _note(
            '5.28.0',
            'AcoustID needs **your own account** from 1 January. ' * 4,
            action: 'Connect My Library to AcoustID again',
            link: _acoustid,
          ),
        ]),
        size: const Size(320, 568),
        scale: 2,
        reducedMotion: reducedMotion,
      );
      expect(_banner, findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }
}
