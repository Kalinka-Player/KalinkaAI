import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kalinka/data_model/presentation_schema.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/settings_provider.dart';
import 'package:kalinka/widgets/settings_controls/settings_binding.dart';
import 'package:kalinka/widgets/settings_controls/settings_enum_dropdown.dart';
import 'package:kalinka/widgets/settings_renderer.dart';

const _path = 'input_modules.example.account';
const _report = 'input_modules.example.status_view';
const _draft = 'base_config.server.port';
const _account = FieldSpec(
  path: _path,
  label: 'Account',
  widget: WidgetKind.enumDropdown,
  type: 'enum',
  dynamicOptions: true,
  applyImmediately: true,
  apply: Apply.instant,
  defaultValue: 'idle',
);
const _status = FieldSpec(
  path: _report,
  label: 'Status',
  widget: WidgetKind.richText,
  type: 'str',
  readonly: true,
  dynamic_: true,
);
const _schema = PresentationSchema(
  schemaVersion: '1',
  expertFields: [_account],
  pages: [
    PageSpec(
      id: 'sources',
      title: 'Sources',
      modules: [
        ModuleSpec(
          id: 'example',
          kind: 'input_module',
          title: 'Source',
          fields: [_account, _status],
        ),
      ],
    ),
  ],
);

class _Service implements KalinkaPlayerProxy {
  final writes = <Map<String, dynamic>>[];
  int reads = 0;
  bool pending = false;
  bool linked = false;
  bool legacy = false;
  bool failRead = false;
  bool loseReply = false;
  String label = "Connect";
  Completer<void>? saving;
  Completer<void>? reading;

  @override
  Future<PresentationSchema> getSettingsSchema() async => _schema;

  @override
  Future<Map<String, dynamic>> getSettings() async {
    reads++;
    if (failRead) throw Exception('private error');
    final result = {
      'schema_version': '1',
      'values': {
        _path: 'idle',
        _report: pending
            ? 'Approve on another device.\n`DEMO-4826`'
            : linked
            ? 'Connected'
            : '',
      },
      'secrets_set': [if (linked) 'token'],
      'enum_options': {
        _path: [
          {'value': 'idle', 'label': 'No change'},
          if (pending)
            {'value': 'abort', 'label': 'Cancel', 'action': 'cancel'}
          else if (linked) ...[
            {
              'value': 'start',
              'label': 'Switch account',
              'action': 'secondary',
            },
            {'value': 'remove', 'label': 'Disconnect', 'action': 'destructive'},
          ] else
            {
              'value': 'start',
              'label': label,
              if (!legacy) 'action': 'primary',
            },
        ],
      },
    };
    final wait = reading;
    reading = null;
    await wait?.future;
    return result;
  }

  @override
  Future<Set<String>?> saveSettings({
    required String schemaVersion,
    required Map<String, dynamic> changes,
  }) async {
    writes.add(changes);
    await saving?.future;
    pending = changes[_path] == 'start';
    if (changes[_path] == 'remove') linked = false;
    if (loseReply) throw TimeoutException('No response');
    return null;
  }

  @override
  Future<List<ConfigIssue>> validateSettings({
    required String schemaVersion,
    required Map<String, dynamic> changes,
  }) async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Future<ProviderContainer> _open(WidgetTester tester, _Service api) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      kalinkaProxyProvider.overrideWithValue(api),
    ],
  );
  addTearDown(container.dispose);
  await container.read(settingsProvider.notifier).loadConfig();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (_, ref, _) => SettingsScope(
              binding: ServerSettingsBinding(
                ref.watch(settingsProvider),
                ref.read(settingsProvider.notifier),
              ),
              child: const SchemaFieldRenderer(
                field: _account,
                statusField: _status,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return container;
}

void main() {
  testWidgets('one tap sends only the action and refreshes until approval', (
    tester,
  ) async {
    final api = _Service()..saving = Completer();
    final container = await _open(tester, api);
    container.read(settingsProvider.notifier).stageChange(_draft, 9000);
    await tester.pump();
    expect(find.byType(SettingsEnumDropdown), findsNothing);
    await tester.tap(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    api.saving!.complete();
    await tester.pumpAndSettle();
    expect(api.writes, [
      {_path: 'start'},
    ]);
    expect(find.text('DEMO-4826'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    api.pending = false;
    api.linked = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Connected', findRichText: true), findsOneWidget);
    expect(find.text('Switch account'), findsOneWidget);
    final state = container.read(settingsProvider);
    expect(state.stagedChanges, {_draft: 9000});
    expect(state.secretsSet, contains('token'));
    expect(state.values[_path], 'idle');
    final reads = api.reads;
    await tester.pump(const Duration(seconds: 8));
    expect(api.reads, reads);
  });

  testWidgets(
    'keyboard and mouse can switch and cancel during an outstanding poll',
    (tester) async {
      final api = _Service()..linked = true;
      await _open(tester, api);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('DEMO-4826'), findsOneWidget);
      final poll = Completer<void>();
      api.reading = poll;
      await tester.pump(const Duration(seconds: 4));
      await tester.tap(find.text('Cancel'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      poll.complete();
      await tester.pumpAndSettle();
      expect(find.text('DEMO-4826'), findsNothing);
      expect(find.text('Switch account'), findsOneWidget);
      expect(api.writes, [
        {_path: 'start'},
        {_path: 'abort'},
      ]);
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.writes, hasLength(2));
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disconnect').last);
      await tester.pumpAndSettle();
      expect(api.writes.last, {_path: 'remove'});
      expect(find.text('Connect'), findsOneWidget);
    },
  );

  testWidgets('a failed refresh retries only the read and stops when closed', (
    tester,
  ) async {
    final api = _Service();
    await _open(tester, api);
    api.failRead = true;
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('private error', findRichText: true),
      findsNothing,
    );
    api.failRead = false;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('DEMO-4826'), findsOneWidget);
    expect(api.writes, hasLength(1));
    final reads = api.reads;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
    expect(api.reads, reads);
  });

  testWidgets('an older server still gets the staged dropdown', (tester) async {
    final api = _Service()..legacy = true;
    await _open(tester, api);
    expect(find.byType(SettingsEnumDropdown), findsOneWidget);
    expect(find.text('No change'), findsOneWidget);
    expect(api.writes, isEmpty);
  });

  testWidgets('folder suggestions cannot leave the code after approval', (
    tester,
  ) async {
    final api = _Service()..pending = true;
    final app = await _open(tester, api);
    expect(find.text('DEMO-4826'), findsOneWidget);
    api.pending = false;
    api.linked = true;
    await app.read(settingsProvider.notifier).refreshOptions();
    await tester.pumpAndSettle();
    expect(find.text('DEMO-4826'), findsNothing);
    expect(find.text('Connected', findRichText: true), findsOneWidget);
    expect(app.read(settingsProvider).secretsSet, contains('token'));
  });

  testWidgets('a background refresh leaves an action its own read', (
    tester,
  ) async {
    final api = _Service()..saving = Completer();
    final app = await _open(tester, api);
    final settings = app.read(settingsProvider.notifier);
    await tester.tap(find.text('Connect'));
    await tester.pump();
    final early = settings.refreshOptions();
    final read = api.reading = Completer<void>();
    api.saving!.complete();
    await tester.pump();
    final reads = api.reads;
    api.failRead = true;
    final joined = settings.refreshOptions();
    await tester.pump();
    expect(api.reads, reads);
    read.complete();
    await Future.wait([early, joined]);
    await tester.pumpAndSettle();
    expect(find.text('DEMO-4826'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the approval details survive leaving during the save', (
    tester,
  ) async {
    final api = _Service()..saving = Completer();
    final app = await _open(tester, api);
    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    api.saving!.complete();
    await tester.pumpAndSettle();
    expect(app.read(settingsProvider).values[_report], contains('DEMO-4826'));
    expect(
      app.read(settingsProvider).optionsFor(_path)!.last.action,
      OptionAction.cancel,
    );
  });

  testWidgets('a late reply cannot leave an error after approval', (
    tester,
  ) async {
    final api = _Service()..loseReply = true;
    await _open(tester, api);
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('DEMO-4826'), findsOneWidget);
    api.pending = false;
    api.linked = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Connected', findRichText: true), findsOneWidget);
    expect(
      find.textContaining('Could not confirm', findRichText: true),
      findsNothing,
    );
    expect(api.writes, hasLength(1));
  });

  testWidgets('long actions fit a narrow pane with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _open(tester, _Service()..label = 'Connect to AcoustID');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Connect to AcoustID'));
    await tester.pumpAndSettle();
    expect(find.text('DEMO-4826'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
