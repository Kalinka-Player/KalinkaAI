import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:kalinka/widgets/settings_navigation.dart';
import 'package:flutter/rendering.dart' show OffsetLayer, RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/display_date_format.dart';
import 'package:kalinka/data_model/playqueue_events.dart' show PlayQueueEvent;
import 'package:kalinka/data_model/plugin_catalog.dart';
import 'package:kalinka/data_model/presentation_schema.dart';
import 'package:kalinka/data_model/configuration_sections.dart';
import 'package:kalinka/widgets/settings_controls/settings_toggle.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/demo_mode.dart';
import 'package:kalinka/providers/display_settings_provider.dart';
import 'package:kalinka/providers/on_screen_keyboard_provider.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/box_addressing_api.dart';
import 'package:kalinka/providers/box_control_provider.dart';
import 'package:kalinka/providers/supervisor_api.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/log_export_provider.dart';
import 'package:kalinka/providers/modules_state_provider.dart';
import 'package:kalinka/providers/network_setup_api.dart';
import 'package:kalinka/providers/plugin_catalog_provider.dart';
import 'package:kalinka/providers/onboarding_provider.dart';
import 'package:kalinka/providers/renderer_settings_route_provider.dart';
import 'package:kalinka/providers/renderer_provider.dart';
import 'package:kalinka/providers/server_info_provider.dart';
import 'package:kalinka/providers/release_notes_provider.dart';
import 'package:kalinka/providers/server_update_provider.dart';
import 'package:kalinka/providers/settings_provider.dart';
import 'package:kalinka/providers/restart_provider.dart';
import 'package:kalinka/providers/plugin_state.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/screens/server_configuration_screen.dart';
import 'package:kalinka/providers/source_modules_provider.dart';
import 'package:kalinka/providers/toast_provider.dart';
import 'package:kalinka/providers/websocket_provider.dart';
import 'package:kalinka/providers/wire_event_provider.dart'
    show playQueueEventBusProvider;
import 'package:kalinka/screens/music_player_screen.dart';
import 'package:kalinka/widgets/log_export_dialog.dart';
import 'package:kalinka/widgets/problem_report_form.dart';
import 'package:kalinka/screens/plugin_about_screen.dart';
import 'package:kalinka/screens/plugin_catalog_screen.dart';
import 'package:kalinka/screens/plugin_settings_screen.dart';
import 'package:kalinka/screens/renderer_settings_screen.dart';
import 'package:kalinka/widgets/server_sheet.dart';
import 'package:kalinka/widgets/breadcrumb_crumb.dart';
import 'package:kalinka/widgets/kalinka_bottom_sheet.dart';
import 'package:kalinka/widgets/kalinka_button.dart';
import 'package:kalinka/widgets/kalinka_dialog.dart';
import 'package:kalinka/widgets/mini_player.dart';
import 'package:kalinka/widgets/page_banner.dart';
import 'package:kalinka/widgets/demo_read_only_dialog.dart';
import 'package:kalinka/widgets/configuration_appearance.dart';
import 'package:kalinka/widgets/settings_controls/settings_action_row.dart';
import 'package:kalinka/widgets/settings_controls/settings_enum_dropdown.dart';
import 'package:kalinka/widgets/settings_controls/settings_jump_target.dart';
import 'package:kalinka/screens/configuration_review_screen.dart';
import 'package:kalinka/widgets/search/browse_toolbar_metrics.dart';
import 'package:kalinka/widgets/settings_top_bar.dart';
import 'package:kalinka/widgets/settings_page_intro.dart';
import 'package:kalinka/widgets/server_chip.dart';
import 'package:kalinka/widgets/plugin_catalog_entry.dart';
import 'package:kalinka/widgets/restart_overlay.dart';
import 'package:kalinka/widgets/now_playing_content.dart';
import 'package:kalinka/widgets/search/search_session_view.dart';
import 'package:kalinka/widgets/renderer_switcher.dart';
import 'package:kalinka/widgets/sheet_anchor.dart';
import 'package:kalinka/widgets/settings_controls/inline_markdown.dart';
import 'package:kalinka/widgets/expert_settings_screen.dart';
import 'package:kalinka/widgets/settings_controls/module_status_badge.dart';
import 'package:kalinka/widgets/settings_controls/settings_row.dart';
import 'package:kalinka/widgets/settings_controls/settings_text_input.dart';

import 'package:kalinka/data_model/release_note.dart';
import 'package:kalinka/data_model/storage.dart';
import 'package:kalinka/screens/drives_and_shares_screen.dart';

import 'support/addressing_fakes.dart';
import 'support/field_text.dart';
import 'support/server_answer.dart';
import 'support/settings_fonts.dart';
import 'support/setup_api_fake.dart';
import 'support/soundcard_fakes.dart' show FakeBox;
import 'support/tooltip.dart';

PluginCatalog _catalog({
  String status = 'available',
  Map<String, dynamic>? qobuzCompatibility,
}) {
  final json = jsonDecode(
    File('test/fixtures/plugin_catalog.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  json['status'] = status;
  if (qobuzCompatibility != null) {
    (json['plugins'] as List).singleWhere(
      (p) => p['id'] == 'qobuz',
    )['compatibility'] = qobuzCompatibility;
  }
  return PluginCatalog.fromJson(json);
}

class _Connected extends ConnectionStateNotifier {
  @override
  ConnectionStatus build() => ConnectionStatus.connected;
  void setStatus(ConnectionStatus value) => state = value;
}

class _Settings extends SettingsNotifier {
  final SettingsState initial;
  _Settings([this.initial = const SettingsState()]);
  int loads = 0;
  bool? preservedChanges;
  int saves = 0;
  @override
  Future<void> applyChanges({
    bool deferImmediate = false,
    bool onlyImmediate = false,
  }) async {
    saves++;
    state = state.copyWith(
      values: {...state.values, ...state.stagedChanges},
      stagedChanges: {},
    );
  }

  @override
  SettingsState build() => initial;
  @override
  Future<void> loadConfig({bool preserveStagedChanges = false}) async {
    loads++;
    preservedChanges = preserveStagedChanges;
  }
}

class _Restart extends RestartNotifier {
  final bool fail;
  _Restart({this.fail = false});
  int calls = 0;
  final followed = <String>[];

  /// What the next followed restart ends in: done, abandoned or an error.
  String follow = 'done';
  @override
  RestartState build() => const RestartState();
  @override
  Future<void> executeRestart() async {
    calls++;
    if (fail) {
      state = const RestartState(
        isRestarting: true,
        error: 'Could not save settings',
      );
      return;
    }
    await ref.read(settingsProvider.notifier).applyChanges();
    state = const RestartState(isRestarting: true, isDone: true);
  }

  @override
  Future<void> followRestart({String subtitle = ''}) async {
    followed.add(subtitle);
    // Each restart begins afresh, as the real one does once dismissed, and
    // takes a moment, as the real one does.
    state = const RestartState();
    state = RestartState(
      isRestarting: true,
      currentStep: RestartStep.starting,
      subtitle: subtitle,
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    state = switch (follow) {
      'error' => RestartState(
        isRestarting: true,
        error: 'Server did not come back after restart.',
        subtitle: subtitle,
      ),
      'abandoned' => const RestartState(),
      _ => RestartState(isRestarting: true, isDone: true, subtitle: subtitle),
    };
    // Done puts itself away a moment later, as the real one does.
    if (state.isDone) {
      Timer(const Duration(milliseconds: 2200), () {
        if (ref.mounted) state = const RestartState();
      });
    }
  }
}

class _Proxy implements KalinkaPlayerProxy {
  Map<String, dynamic> capabilities;
  Map<String, dynamic>? updateInfo;

  /// What `/server/version` says of storage; null for a server before it.
  Map<String, dynamic>? storage;
  Map<String, dynamic>? meter;
  int reads = 0;
  _Live live = _Live();
  _Proxy(this.capabilities);
  @override
  Future<ModulesAndDevices> listModules() async => live.value;
  @override
  Future<List<RendererInfo>> listRenderers() async => [];
  List<ReleaseNote> releaseNotes = [];
  @override
  Future<List<ReleaseNote>> getReleaseNotes() async => releaseNotes;
  int updateChecks = 0;
  @override
  Future<Map<String, dynamic>?> getServerUpdateInfo() async {
    updateChecks++;
    return updateInfo;
  }

  @override
  Future<Map<String, dynamic>> getServerVersion() async {
    reads++;
    return {
      'server_version': '5.5.0',
      'plugin_management': capabilities,
      'storage': ?storage,
      'meter': ?meter,
    };
  }

  /// What `/server/config` answers, and how often it was asked.
  Map<String, dynamic>? settings;
  int settingsReads = 0;
  @override
  Future<Map<String, dynamic>> getSettings() async {
    settingsReads++;
    return {'values': settings ?? (throw Exception('offline'))};
  }

  @override
  Future<StorageDeviceList> listStorageDevices() async =>
      StorageDeviceList.fromJson({
        'devices': [
          {
            'id': 'internal',
            'medium': 'internal',
            'label': 'Internal storage',
            'summary': 'On this server · 212 GB free',
            'state': 'mounted',
          },
        ],
        'scan': {'running': false},
      });

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Logs extends LogExportController {
  @override
  LogExportView build() => const LogExportView(unsupported: true);
}

class _CatalogApi implements PluginCatalogApi {
  PluginCatalog result;
  int reads = 0;
  Completer<PluginCatalog>? pending;
  _CatalogApi(this.result);

  /// Thrown by the next reads, as a server that cannot answer would.
  PluginCatalogException? failure;

  @override
  Future<PluginCatalog> read() async {
    reads++;
    if (failure case final failure?) throw failure;
    return pending == null ? result : pending!.future;
  }

  List<PluginUpdate> available = const [];
  int updateReads = 0;
  final runs = <(String, PluginOperation)>[];
  Completer<void>? running;
  String? refusal;

  /// Whether the server restarts to carry an accepted operation out, or
  /// carries it out as it runs, and what its record then says: one entry
  /// per read while the operation runs, the last one standing after.
  bool restarts = false;
  bool applies = false;
  PluginOperationRecord? record;
  int recordReads = 0;
  final progress = <PluginOperationRecord?>[];
  int operationReads = 0;

  @override
  Future<List<PluginUpdate>> updates() async {
    updateReads++;
    return available;
  }

  @override
  Future<PluginAcceptance> run(
    String pluginId,
    PluginOperation operation,
  ) async {
    runs.add((pluginId, operation));
    await running?.future;
    if (refusal case final refusal?) throw PluginCatalogException(refusal);
    if (acceptances.isNotEmpty) return acceptances.removeAt(0);
    return PluginAcceptance(
      restarts
          ? PluginAccepted.restarting
          : applies
          ? PluginAccepted.applying
          : PluginAccepted.done,
    );
  }

  /// A server that queues (API 0.23): what each run answers in turn, and its
  /// reports, one per read while any is set, the last one standing after.
  final acceptances = <PluginAcceptance>[];
  final reports = <PluginOperationsReport>[];
  int reportReads = 0;
  final updatedAll = <List<String>>[];
  PluginUpdatesAccepted bulk = const PluginUpdatesAccepted();

  @override
  Future<PluginUpdatesAccepted> updateAll(List<String> pluginIds) async {
    updatedAll.add(pluginIds);
    return bulk;
  }

  @override
  Future<PluginOperationsReport> operations() async {
    if (reports.isEmpty) {
      return PluginOperationsReport(current: await operation());
    }
    reportReads++;
    return reports.length > 1 ? reports.removeAt(0) : reports.first;
  }

  @override
  Future<PluginOperationRecord?> operation() async {
    operationReads++;
    if (progress.isEmpty) return record;
    return progress.length > 1 ? progress.removeAt(0) : progress.first;
  }

  @override
  Future<PluginOperationRecord?> lastOperation() async {
    recordReads++;
    return record;
  }
}

/// What `/server/modules` answers; tests change it as the server would.
class _Live {
  ModulesAndDevices value;
  _Live([ModulesAndDevices? value])
    : value = value ?? ModulesAndDevices(inputModules: [], devices: []);
}

ModuleInfo _module(
  String name, {
  bool enabled = true,
  String state = 'ready',
  String? summary,
  String? message,
}) => ModuleInfo.fromJson({
  'name': name,
  'title': name,
  'enabled': enabled,
  'state': state,
  'summary': ?summary,
  'error_message': ?message,
});

Map<String, dynamic> _moduleSpec(String id, {bool device = false}) {
  final prefix = device ? 'devices' : 'input_modules';
  return {
    'id': id,
    'kind': device ? 'device' : 'input_module',
    'title': id,
    'fields': [
      {
        'path': '$prefix.$id.enabled',
        'label': 'Module enabled',
        'widget': 'toggle',
        'type': 'bool',
        'default': true,
        'apply': 'instant',
      },
      {
        'path': '$prefix.$id.region',
        'label': 'Store region',
        'widget': 'text_input',
        'type': 'str',
        'apply': 'instant',
      },
    ],
  };
}

/// Settings whose schema carries a switch and one field for each plugin.
SettingsState _settingsWith(Map<String, bool> enabled) => SettingsState(
  schema: PresentationSchema.fromJson({
    'schema_version': '1',
    'pages': [
      {
        'id': 'input_modules',
        'title': 'Modules',
        'modules': [
          for (final id in enabled.keys)
            if (id != 'musiccast') _moduleSpec(id),
        ],
      },
      {
        'id': 'devices',
        'title': 'Devices',
        'modules': [
          if (enabled.containsKey('musiccast'))
            _moduleSpec('musiccast', device: true),
        ],
      },
    ],
  }),
  values: {
    for (final MapEntry(key: id, value: on) in enabled.entries)
      '${id == 'musiccast' ? 'devices' : 'input_modules'}.$id.enabled': on,
  },
);

SettingsState _serverSettings({
  bool details = false,
  bool storage = false,
  bool queue = false,
}) {
  final plugins = _settingsWith({'localfiles': true});
  return plugins.copyWith(
    schema: PresentationSchema(
      schemaVersion: '1',
      pages: [
        PageSpec(
          id: 'base_config',
          title: 'Server',
          sections: [
            SectionSpec(
              id: 'base_config.server',
              title: 'Server',
              fields: [
                FieldSpec(
                  path: 'base_config.server.service_name',
                  label: 'Service name',
                  help: 'How this server appears in the app when found on your network',
                  widget: WidgetKind.text,
                  type: 'str',
                  apply: Apply.restartRequired,
                ),
                if (details) ...const [
                  FieldSpec(
                    path: 'base_config.server.auto_upgrade',
                    label: 'Auto upgrade',
                    widget: WidgetKind.toggle,
                    type: 'bool',
                    defaultValue: false,
                  ),
                  FieldSpec(
                    path: 'base_config.server.supervisor_status',
                    label: 'Supervisor status',
                    widget: WidgetKind.text,
                    type: 'str',
                    readonly: true,
                    defaultValue: 'Not installed',
                    help: 'Detailed service information.',
                  ),
                ],
              ],
            ),
            SectionSpec(
              id: 'base_config.device_automation',
              title: 'Device automation',
              fields: [
                FieldSpec(
                  path: 'base_config.device_automation.auto_power_on',
                  label: 'Auto power on',
                  widget: WidgetKind.toggle,
                  type: 'bool',
                  defaultValue: false,
                ),
                FieldSpec(
                  path: 'base_config.device_automation.auto_power_off',
                  label: 'Auto power off',
                  widget: WidgetKind.toggle,
                  type: 'bool',
                  defaultValue: false,
                ),
                FieldSpec(
                  path: ConfigurationSections.timeoutPath,
                  label: 'Pause timeout',
                  widget: WidgetKind.numberInput,
                  type: 'int',
                  defaultValue: 0,
                  constraints: Constraints(ge: 0),
                ),
              ],
            ),
            if (queue)
              const SectionSpec(
                id: 'base_config.queue',
                title: 'Queue',
                fields: [
                  FieldSpec(
                    path: 'base_config.queue.keep_playing',
                    label: 'Keep playing',
                    widget: WidgetKind.toggle,
                    type: 'bool',
                    defaultValue: true,
                  ),
                ],
              ),
            if (storage)
              const SectionSpec(
                id: 'base_config.storage',
                title: 'Storage',
                fields: [
                  FieldSpec(
                    path: 'base_config.storage.automount_usb',
                    label: 'Mount USB drives automatically',
                    widget: WidgetKind.toggle,
                    type: 'bool',
                    defaultValue: true,
                  ),
                ],
              ),
            SectionSpec(
              id: 'base_config.new_feature',
              title: 'Future feature',
              fields: [
                FieldSpec(
                  path: 'base_config.new_feature.value',
                  label: 'Future setting',
                  widget: WidgetKind.text,
                  type: 'str',
                ),
              ],
            ),
          ],
        ),
        ...plugins.schema!.pages,
      ],
    ),
  );
}

Future<ProviderContainer> _container(
  _Proxy proxy,
  _CatalogApi api, {
  bool player = false,
  bool localDisplay = false,
  bool kioskLaunch = false,
  _Proxy? otherServer,
  _Live? live,
  SettingsState settings = const SettingsState(),
  String? name,
  _Restart? restart,
  FakeBox? box,
  List<Override> overrides = const [],
  Stream<PlayQueueEvent>? events,
}) async {
  live ??= _Live();
  proxy.live = live;
  SharedPreferences.setMockInitialValues({
    'Kalinka.name': ?name,
    if (events != null) ...{'Kalinka.host': 'localhost', 'Kalinka.port': 8080},
    if (player) ...{
      'Kalinka.host': 'localhost',
      'Kalinka.port': 8080,
      'Kalinka.name': 'Test server',
      OnboardingStatusNotifier.sharedPrefOobeComplete: true,
      OnboardingStatusNotifier.sharedPrefCoachMarksShown: true,
    },
  });
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      ...overrides,
      sharedPrefsProvider.overrideWithValue(prefs),
      localDisplayKioskProvider.overrideWithValue(localDisplay),
      kioskLaunchProvider.overrideWithValue(kioskLaunch || localDisplay),
      if (box != null) ...[
        supervisorApiProvider.overrideWithValue(box),
        serverIdentityProvider.overrideWith((ref) async => 'box-1'),
      ],
      if (restart != null) restartProvider.overrideWith(() => restart),
      connectionStateProvider.overrideWith(_Connected.new),
      serverAnswering('box-1'),
      settingsProvider.overrideWith(() => _Settings(settings)),
      // With events, the real module state reads the proxy and follows them.
      if (events != null)
        playQueueEventBusProvider.overrideWith((ref) => events)
      else
        modulesStateProvider.overrideWithBuild((ref, _) async => live!.value),
      kalinkaProxyProvider.overrideWith(
        (ref) =>
            ref.watch(connectionSettingsProvider).host == 'other' &&
                otherServer != null
            ? otherServer
            : proxy,
      ),
      pluginCatalogApiProvider.overrideWithValue(api),
      if (!player)
        rendererListProvider.overrideWithBuild(
          (ref, _) => const RendererListState(),
        ),
      if (player) ...[
        logExportProvider.overrideWith(_Logs.new),
        sourceModulesProvider.overrideWith((ref) => <ModuleInfo>[]),
        sourceCountProvider.overrideWithValue(1),
        webSocketProvider.overrideWith(
          (ref, path) => Completer<WebSocketChannel>().future,
        ),
      ],
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> _screen(
  WidgetTester tester,
  ProviderContainer container, {
  Size size = const Size(400, 850),
  double scale = 1,
  double? appWidth,
  bool disableAnimations = false,
  bool showBack = true,
  VoidCallback? onClose,
  GlobalKey? captureKey,
  SettingsDestination initial = SettingsDestination.sources,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            size: Size(appWidth ?? size.width, size.height),
            textScaler: TextScaler.linear(scale),
            disableAnimations: disableAnimations,
          ),
          child: child!,
        ),
        home: RepaintBoundary(
          key: captureKey,
          child: Scaffold(
            body: PluginCatalogScreen(
              initial: initial,
              onClose: onClose,
              showBack: showBack,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _scrollable => find
    .descendant(
      of: find.byKey(const ValueKey('catalog-scroll')),
      matching: find.byType(Scrollable),
    )
    .first;

/// Taps a plugin's row: an installed one opens its configuration page, one
/// the server lacks its About page.
Future<void> _open(WidgetTester tester, String id) async {
  if (find.byType(SettingsOverview).evaluate().isNotEmpty) {
    await _tapTab(tester, PluginTab.sources);
  }
  final row = find.byKey(ValueKey('plugin-$id'));
  // From the top, so a row scrolled past is found too.
  tester
      .widget<CustomScrollView>(find.byKey(const ValueKey('catalog-scroll')))
      .controller!
      .jumpTo(0);
  await tester.pump();
  await tester.scrollUntilVisible(row, 150, scrollable: _scrollable);
  await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
  await tester.pumpAndSettle();
  expect(row.hitTestable(), findsOneWidget);
  await tester.tap(row);
  await tester.pumpAndSettle();
}

/// Opens a plugin's About page, from its configuration page where it has one.
Future<void> _about(WidgetTester tester, String id) async {
  final about = find.byKey(ValueKey('plugin-about-$id'));
  if (about.evaluate().isEmpty) await _open(tester, id);
  if (find.byType(PluginAboutScreen).evaluate().isEmpty) {
    await tester.tap(about);
    await tester.pumpAndSettle();
  }
  expect(find.byType(PluginAboutScreen), findsOneWidget);
}

Future<void> _navigate(
  WidgetTester tester,
  String name, {
  bool settle = true,
}) async {
  final menu = find.byKey(const ValueKey('settings-sections'));
  if (menu.evaluate().isNotEmpty) {
    await tester.tap(menu.last);
    await tester.pumpAndSettle();
  }
  final button = find.byKey(ValueKey('settings-nav-$name')).last;
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }
}

Future<void> _openDisplaySettings(WidgetTester tester) async {
  await _navigate(tester, 'display');
  expect(find.byKey(const ValueKey('display-settings')), findsOneWidget);
}

Future<void> _tapTab(WidgetTester tester, PluginTab tab) =>
    _navigate(tester, tab.name);

Finder _tabBadge(PluginTab tab) =>
    find.byKey(ValueKey('settings-update-${tab.name}'));

void _expectTab(WidgetTester tester, PluginTab selected) {
  final bar = tester.widget<SettingsTopBar>(find.byType(SettingsTopBar).last);
  expect(bar.title, SettingsDestination.values.byName(selected.name).title);
  if (find.byKey(const ValueKey('settings-sidebar')).evaluate().isNotEmpty) {
    for (final tab in PluginTab.values) {
      final button = find.byKey(ValueKey('settings-nav-${tab.name}'));
      final nav = SettingsNavigation.maybeOf(tester.element(button))!;
      expect(nav.current.name == tab.name, tab == selected);
    }
  }
}

/// The plugins listed, top to bottom, built or not.
List<String> _listed(WidgetTester tester) => tester
    .widgetList<PluginRow>(find.byType(PluginRow, skipOffstage: false))
    .map((row) => row.plugin.id)
    .toList();

String _statusOf(WidgetTester tester, String id) => tester
    .widget<Text>(
      find.descendant(
        of: find.byKey(ValueKey('plugin-$id')),
        matching: find.byKey(const ValueKey('plugin-status')),
      ),
    )
    .data!;

/// The word a row's badge says.
ModuleStatusBadge? _badgeOf(WidgetTester tester, String id) {
  final badge = find.descendant(
    of: find.byKey(ValueKey('plugin-$id')),
    matching: find.byKey(const ValueKey('plugin-badge')),
  );
  return badge.evaluate().isEmpty
      ? null
      : tester.widget<ModuleStatusBadge>(badge);
}

List<double> _opacitiesOf(WidgetTester tester, String id) => tester
    .widgetList<Opacity>(
      find.descendant(
        of: find.byKey(ValueKey('plugin-$id')),
        matching: find.byType(Opacity),
      ),
    )
    .map((o) => o.opacity)
    .toList();

/// A section heading's spans: its name, then its count.
List<InlineSpan> _headingSpans(WidgetTester tester, String text) =>
    (tester.widget<Text>(find.textContaining(text).first).textSpan! as TextSpan)
        .children!;

Finder _onPage<T>(Finder matching) =>
    find.descendant(of: find.byType(T), matching: matching);

/// Configuration's changes bar, under every page it opens.
/// Revert and Apply in the top bar of the page on top.
final _revert = find
    .byKey(const ValueKey('pending-changes-revert'))
    .hitTestable();
final _apply = find
    .byKey(const ValueKey('pending-changes-apply'))
    .hitTestable();
final _dialogDiscard = find.byKey(
  const ValueKey('pending-changes-dialog-discard'),
);

/// Writes the whole window, dialogs included, to [path] for review.
Future<void> _captureWindow(WidgetTester tester, String path) =>
    tester.runAsync(() async {
      final view = tester.binding.renderViews.first;
      // The root layer is in physical pixels; written at 2x.
      final ratio = view.flutterView.devicePixelRatio;
      final image = await (view.debugLayer! as OffsetLayer).toImage(
        Offset.zero & view.size * ratio,
        pixelRatio: 2 / ratio,
      );
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });

/// Dismisses the leave dialog by its scrim, staying on the page.
Future<void> _stay(WidgetTester tester) async {
  await tester.tapAt(const Offset(4, 4));
  await tester.pumpAndSettle();
}

void main() {
  final captures = Platform.environment['KALINKA_REVIEW_DIR'];
  setUpAll(loadSettingsFonts);

  for (final (width, height, wifi) in [
    (1180, 930, true),
    (1024, 600, true),
    (390, 844, false),
  ]) {
    testWidgets('Network search opens the right IP configuration at $width', (
      tester,
    ) async {
      final status = <String, dynamic>{
        'host_name': 'kalinka',
        'server_name': 'Living room',
        'available': true,
        'wifi_country': 'GB',
        'wifi_enabled': wifi,
        'network': {
          'connected': true,
          'kind': wifi ? 'wifi' : 'wired',
          if (wifi) 'ssid': 'Home',
        },
      };
      final addresses = FakeAddressing(
        network: wifi
            ? piNetwork
            : {
                'interfaces': [
                  {
                    'interface': 'end0',
                    'kind': 'wired',
                    'connection': {
                      'ipv4': {'method': 'auto'},
                      'current': {'address': '192.168.50.20'},
                    },
                  },
                  {'interface': 'wlan0', 'kind': 'wifi'},
                ],
              },
      );
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        settings: _serverSettings(details: true),
        box: FakeBox(answers: [addressingInfo]),
        kioskLaunch: width == 1024,
        localDisplay: width == 1024,
        overrides: [
          networkSetupApiFactoryProvider.overrideWithValue(
            (_) => FakeSetupApi(status),
          ),
          boxAddressingProvider.overrideWithValue(addresses),
        ],
      );
      await _screen(
        tester,
        container,
        size: Size(width.toDouble(), height.toDouble()),
        initial: SettingsDestination.overview,
      );
      await tester.tap(find.byKey(const ValueKey('settings-search')));
      await tester.pumpAndSettle();
      final input = find.byKey(const ValueKey('settings-search-query'));
      for (final query in ['static IP', 'DHCP']) {
        await tester.enterText(input, query);
        await tester.pumpAndSettle();
        expect(find.text('Network › Ethernet'), findsOneWidget);
        expect(
          find.text('Network › Wi-Fi'),
          wifi ? findsOneWidget : findsNothing,
        );
      }
      await tester.tap(
        find.text(wifi ? 'Network › Wi-Fi' : 'Network › Ethernet'),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(
        ValueKey(wifi ? 'ip-address-wlan0' : 'ip-address-end0'),
      );
      expect(row.hitTestable(), findsOneWidget);
      expect(
        find.ancestor(
          of: row,
          matching: find.byWidgetPredicate(
            (w) => w is SettingsHighlight && w.active,
          ),
        ),
        findsOneWidget,
      );
      if (captures != null) {
        await _captureWindow(tester, '$captures/network-$width.png');
      }
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(
        find.text(
          wifi ? 'WI-FI IP CONFIGURATION' : 'ETHERNET IP CONFIGURATION',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Fixed address'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ip-address')), findsOneWidget);
      if (captures != null) {
        await _captureWindow(tester, '$captures/fixed-address-$width.png');
      }
      expect(addresses.set, isEmpty);
    });
  }

  testWidgets('Network rename refreshes General without discarding edits', (
    tester,
  ) async {
    final api = FakeSetupApi({
      'host_name': 'kalinka',
      'server_name': 'Living room',
      'available': false,
    });
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
      settings: _serverSettings(details: true),
      box: FakeBox(),
      overrides: [networkSetupApiFactoryProvider.overrideWithValue((_) => api)],
    );
    await _screen(tester, container, initial: SettingsDestination.network);
    final settings = container.read(settingsProvider.notifier) as _Settings;
    final loads = settings.loads;
    expect(find.text('IP configuration'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('streamer-rename')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('streamer-server-name')),
      'Study',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.commands, ['set_server_name']);
    expect(settings.loads, loads + 1);
    expect(settings.preservedChanges, isTrue);
  });

  testWidgets(
    'Search opens a normal setting and skips expert paths and hidden fields',
    (tester) async {
      final state = _serverSettings();
      final container = await _container(
        _Proxy({'enabled': true}),
        _CatalogApi(_catalog()),
        settings: state.copyWith(
          schema: PresentationSchema(
            schemaVersion: state.schema!.schemaVersion,
            pages: state.schema!.pages,
            expertFields: configurationFields(state.schema).toList(),
          ),
        ),
      );
      await _screen(tester, container, initial: SettingsDestination.overview);
      await tester.tap(find.byKey(const ValueKey('settings-search')));
      await tester.pumpAndSettle();
      final input = find.byKey(const ValueKey('settings-search-query'));
      for (final query in [
        'base_config.new_feature.value',
        'Auto power on',
        'Device automation',
      ]) {
        await tester.enterText(input, query);
        await tester.pumpAndSettle();
        expect(
          find.text('No matching settings'),
          findsOneWidget,
          reason: query,
        );
      }
      await tester.enterText(input, 'future feature');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Future feature'), findsOneWidget);
      await tester.enterText(input, 'future setting');
      await tester.pumpAndSettle();
      expect(find.text('General › Future feature'), findsOneWidget);
      expect(find.text('base_config.new_feature.value'), findsNothing);
      await tester.tap(find.widgetWithText(ListTile, 'Future setting'));
      await tester.pumpAndSettle();
      expect(find.text('Future setting').hitTestable(), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text('Future setting'),
          matching: find.byWidgetPredicate(
            (w) => w is SettingsHighlight && w.active,
          ),
        ),
        findsOneWidget,
      );
      expect(find.byType(ExpertSettingsScreen), findsNothing);
      expect(find.text('Streamer details'), findsOneWidget);
    },
  );

  for (final (size, top, keyboard, scale) in [
    (const Size(375, 812), 56.0, 320.0, 1.0),
    (const Size(812, 375), 24.0, 180.0, 1.0),
    (const Size(320, 640), 44.0, 280.0, 2.0),
  ]) {
    testWidgets('Search fits between system bars and keyboard at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.padding = FakeViewPadding(top: top);
      addTearDown(tester.view.reset);
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        settings: _serverSettings(queue: true),
      );
      await _screen(tester, container, size: size, scale: scale);
      await tester.tap(find.byKey(const ValueKey('settings-search')));
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      final input = find.byKey(const ValueKey('settings-search-query'));
      final field = tester.widget<TextField>(input);
      expect(field.style, KalinkaTextStyles.textFieldInput);
      expect(field.decoration!.fillColor, KalinkaColors.surfaceInput);
      expect(field.decoration!.focusedBorder, isA<OutlineInputBorder>());
      expect(tester.getSize(sheet).height, lessThanOrEqualTo(424));
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(sheet);
      expect(bounds.bottom, size.height - keyboard);
      expect(bounds.top, greaterThanOrEqualTo(top));
      if (size.height > 500) expect(bounds.top, greaterThan(top + 32));
      expect(tester.getRect(input).top - bounds.top, lessThanOrEqualTo(28));
      final first = find.widgetWithText(ListTile, 'Overview');
      expect(first.hitTestable(), findsOneWidget);
      expect(
        tester.getRect(first).top - tester.getRect(input).bottom,
        inInclusiveRange(0, 20),
      );
      if (captures != null) {
        await _captureWindow(
          tester,
          '$captures/settings-search-${size.width.toInt()}.png',
        );
      }
      await tester.enterText(input, 'queue');
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(ListTile, 'Playback queue').hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Close search'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(find.byType(PluginCatalogScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Search can scroll past the field above a tall keyboard', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.reset);
    final container = await _container(
      _Proxy({'enabled': true}),
      _CatalogApi(_catalog()),
      settings: _serverSettings(queue: true),
    );
    await _screen(tester, container, size: const Size(640, 320));
    await tester.tap(find.byKey(const ValueKey('settings-search')));
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('settings-search-query'));
    await tester.enterText(input, 'queue');
    tester.view.viewInsets = const FakeViewPadding(bottom: 216);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.byType(BottomSheet)).dy,
      greaterThanOrEqualTo(24),
    );
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.controller.text, 'queue');
    expect(field.focusNode.hasFocus, isTrue);
    final result = find.widgetWithText(ListTile, 'Playback queue');
    final list = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(CustomScrollView),
    );
    await tester.drag(list, const Offset(0, -80));
    await tester.pumpAndSettle();
    await tester.tap(result);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Playback queue'), findsOneWidget);
  });

  testWidgets('Submitting a new query before repaint opens its first match', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true}),
      _CatalogApi(_catalog()),
      settings: _serverSettings(queue: true),
    );
    await _screen(tester, container);
    await tester.tap(find.byKey(const ValueKey('settings-search')));
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('queue');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Playback queue'), findsOneWidget);
  });

  testWidgets('Search opens the installed plugin that owns the setting', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
      settings: _settingsWith({'localfiles': true, 'qobuz': true}),
      live: _Live(
        ModulesAndDevices(
          inputModules: [_module('localfiles'), _module('qobuz')],
          devices: [],
        ),
      ),
    );
    await _screen(
      tester,
      container,
      size: const Size(390, 844),
      initial: SettingsDestination.overview,
    );
    await tester.tap(find.byKey(const ValueKey('settings-search')));
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('settings-search-query'));
    await tester.enterText(input, 'store region');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Store region'), findsNWidgets(2));
    await tester.enterText(input, 'qobuz region');
    await tester.pumpAndSettle();
    expect(find.text('Music sources › Qobuz'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PluginSettingsScreen>(find.byType(PluginSettingsScreen))
          .plugin
          .id,
      'qobuz',
    );
    expect(find.text('Store region').hitTestable(), findsOneWidget);
  });

  for (final (width, height, kiosk) in [
    (1180, 930, false),
    (1024, 600, true),
    (390, 844, false),
  ]) {
    testWidgets('settings destinations follow capabilities at $width', (
      tester,
    ) async {
      final proxy = _Proxy({'enabled': true, 'catalog_browsing': true})
        ..storage = {'folders': true, 'devices': true}
        ..meter = {'levels': true, 'spectrum': true};
      final container = await _container(
        proxy,
        _CatalogApi(_catalog()),
        box: FakeBox(),
        kioskLaunch: kiosk,
        localDisplay: kiosk,
        name: 'Living room',
        settings: _serverSettings(details: true, storage: true, queue: true),
      );
      await _screen(
        tester,
        container,
        size: Size(width.toDouble(), height.toDouble()),
        initial: SettingsDestination.overview,
      );
      final nav = SettingsNavigation.maybeOf(
        tester.element(find.byType(SettingsOverview)),
      )!;
      List<String> group(String name) => [
        for (final item in nav.entries)
          if (item.group == name) item.title,
      ];
      expect(group('Listening'), [
        'Music sources',
        'Playback queue',
        'Audio output',
        'HiFi control',
        'This display',
      ]);
      expect(group('Streamer'), [
        'General',
        'Network',
        'Drives & shares',
        'Power & restart',
        'Expert settings',
      ]);
      expect(group('Maintenance'), isEmpty);
      expect(group('Kalinka'), ['Help & Support']);
      final bar = find.byType(SettingsTopBar);
      expect(
        find.descendant(of: bar, matching: find.text('Living room')),
        findsNothing,
      );
      expect(
        find.bySemanticsLabel('Living room, Server online'),
        findsOneWidget,
      );
      final dot = find.byKey(const ValueKey('settings-connection-status'));
      expect(tester.getSize(dot), const Size.square(8));
      final back = tester.getRect(find.byKey(const ValueKey('settings-back')));
      final search = tester.getRect(
        find.byKey(const ValueKey('settings-search')),
      );
      final status = tester.getRect(dot);
      final right = tester.getRect(bar).right - browseToolbarPadding.right;
      expect(back.topLeft, const Offset(6, 2));
      expect(search.center.dy, back.center.dy);
      expect(search.right, right - browseToolbarStatusWidth);
      expect(
        status.center,
        Offset(right - browseToolbarStatusWidth / 2, back.center.dy),
      );
      final frame = tester.getRect(
        find.byKey(const ValueKey('settings-tile-server')),
      );
      expect(frame.right, status.right);
      expect(
        frame.left - tester.getRect(bar).left,
        tester.getRect(bar).right - status.right,
      );
      expect(
        tester.widget<Text>(find.text('Streamer')).style,
        KalinkaTextStyles.settingsHeading,
      );
      if (nav.wide) {
        expect(
          tester.widget<Text>(find.text('STREAMER')).style,
          KalinkaTextStyles.sectionHeaderMuted,
        );
        final last = find.byKey(const ValueKey('settings-nav-expert'));
        expect(tester.getBottomLeft(last).dy, lessThanOrEqualTo(height));
        final lastTile = find.byKey(const ValueKey('settings-tile-expert'));
        expect(tester.getBottomLeft(lastTile).dy, lessThanOrEqualTo(height));
      } else {
        final menu = tester.getRect(
          find.byKey(const ValueKey('settings-sections')),
        );
        expect(menu.left - back.right, 12);
      }
      if (captures != null) {
        await _captureWindow(tester, '$captures/settings-groups-$width.png');
      }

      await tester.tap(find.byKey(const ValueKey('settings-search')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'report a bug');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Report a problem'));
      await tester.pumpAndSettle();
      final report = find.widgetWithText(SettingsActionRow, 'Report a problem');
      expect(report.hitTestable(), findsOneWidget);
      expect(find.byType(ProblemReportForm), findsNothing);
      expect(
        find.descendant(
          of: report,
          matching: find.byWidgetPredicate(
            (w) => w is SettingsHighlight && w.active,
          ),
        ),
        findsOneWidget,
      );
      await tester.pump(SettingsHighlight.duration);
      await tester.pumpAndSettle();
      expect(find.text('Export recent logs'), findsOneWidget);
      expect(find.text('Known app issues'), findsOneWidget);
      expect(find.text('Known server issues'), findsOneWidget);
      if (captures != null) {
        await _captureWindow(tester, '$captures/support-$width.png');
      }
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      final opened = <String>[];
      messenger.setMockMethodCallHandler(launcher, (call) async {
        opened.add(call.arguments['url'] as String);
        return false;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
      for (final (label, url) in [
        ('Documentation', 'https://kalinkaplayer.com/docs/'),
        (
          'Known app issues',
          'https://github.com/Kalinka-Player/KalinkaAI/issues',
        ),
        (
          'Known server issues',
          'https://github.com/Kalinka-Player/KalinkaPlayer/issues',
        ),
      ]) {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(opened.last, url);
        expect(find.text(url), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(report);
      await tester.tap(report);
      await tester.pumpAndSettle();
      expect(find.byType(ProblemReportForm), findsOneWidget);
      final phone = width == 390;
      expect(find.byType(KalinkaDialog), phone ? findsNothing : findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(phone ? 1 : 2));
      if (phone) {
        expect(
          find.descendant(
            of: find.byType(SettingsPane),
            matching: find.byType(ProblemReportForm),
          ),
          findsOneWidget,
        );
        expect(find.text('Export recent logs'), findsNothing);
      }
      if (captures != null) {
        await _captureWindow(tester, '$captures/report-$width.png');
      }
      const description = 'Playback stops between tracks';
      await tester.enterText(find.byType(TextField).first, description);
      if (!phone) {
        await tester.enterText(
          find.byType(TextField).last,
          'Continuous playback',
        );
      }
      final review = find.text('Review report');
      await tester.ensureVisible(review);
      await tester.pumpAndSettle();
      await tester.tap(review);
      await tester.pumpAndSettle();
      expect(find.text('Open GitHub'), findsOneWidget);
      expect(find.byType(KalinkaDialog), phone ? findsNothing : findsOneWidget);
      if (captures != null) {
        await _captureWindow(tester, '$captures/review-$width.png');
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(description), findsOneWidget);
      if (phone) {
        await tester.tap(find.byKey(const ValueKey('settings-back')));
      } else {
        expect(find.text('Continuous playback'), findsOneWidget);
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      expect(find.byType(ProblemReportForm), findsNothing);
      expect(report.hitTestable(), findsOneWidget);

      await _navigate(tester, 'queue');
      expect(find.text('Keep playing'), findsOneWidget);
      await tester.tap(find.byType(SettingsToggle));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).stagedChanges, {
        'base_config.queue.keep_playing': false,
      });

      await _navigate(tester, 'server');
      expect(
        tester.widget<Text>(find.text('Streamer details')).style,
        KalinkaTextStyles.settingsHeading,
      );
      expect(find.text('Keep playing'), findsNothing);
      expect(find.text('Mount USB drives automatically'), findsNothing);
      expect(find.text('Time zone'), findsOneWidget);
      expect(find.text('Future setting'), findsOneWidget);
      expect(find.text('Diagnostics'), findsOneWidget);
      expect(find.text('Software updates'), findsOneWidget);
      expect(
        find.text('Streamer dashboard'),
        kiosk ? findsNothing : findsOneWidget,
      );
      expect(
        find.widgetWithText(SettingsActionRow, 'Download server logs'),
        findsOneWidget,
      );
      await _navigate(tester, 'power');
      expect(find.text('Restart Kalinka'), findsOneWidget);
      expect(find.text('Restart streamer'), findsOneWidget);
      expect(find.text('Power off streamer'), findsOneWidget);
      expect(container.read(settingsProvider).stagedChanges, {
        'base_config.queue.keep_playing': false,
      });
      await _openDisplaySettings(tester);
      expect(container.read(settingsProvider).stagedChanges, {
        'base_config.queue.keep_playing': false,
      });
      container.read(settingsProvider.notifier).discardAll();
      await tester.pumpAndSettle();
      expect(find.text('Time format'), findsOneWidget);
      expect(find.text('Date format'), findsOneWidget);
      expect(find.text('Now Playing shows'), findsOneWidget);
      final fields = find.byType(SettingsDropdownField);
      final count = kiosk ? 4 : 5;
      expect(fields, findsNWidgets(count));
      for (var i = 0; i < count; i++) {
        final field = fields.at(i);
        final menu = tester.getRect(field);
        final parent = find.ancestor(
          of: field,
          matching: find.byType(SettingsRow),
        );
        final row = tester.getRect(parent);
        expect(menu.right, row.right - kSettingsGutter);
        if (width == 390) {
          final help = find.descendant(
            of: parent,
            matching: find.byType(InlineMarkdown),
          );
          expect(menu.top, greaterThan(tester.getBottomLeft(help).dy));
          expect(menu.left, row.left + kSettingsGutter);
        } else {
          // Equal columns with a 12dp gap, as in Audio output.
          expect(menu.left, closeTo(row.center.dx + 6, .01));
        }
      }
      expect(
        find.text('On-screen keyboard'),
        kiosk ? findsOneWidget : findsNothing,
      );
      if (captures != null) {
        await _captureWindow(tester, '$captures/settings-display-$width.png');
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final (width, scale, paired) in [
    (1180.0, 1.0, true),
    (390.0, 1.0, true),
    (320.0, 1.0, false),
    (390.0, 2.0, false),
  ]) {
    testWidgets('Overview groups four and five tiles at $width / $scale', (
      tester,
    ) async {
      final proxy = _Proxy({'enabled': true, 'catalog_browsing': true})
        ..storage = {'folders': true, 'devices': true};
      final container = await _container(
        proxy,
        _CatalogApi(_catalog()),
        box: FakeBox(),
        kioskLaunch: true,
        name: 'Living room',
        settings: _serverSettings(details: true),
      );
      await _screen(
        tester,
        container,
        size: Size(width, 960),
        scale: scale,
        initial: SettingsDestination.overview,
      );
      Rect tile(String name) =>
          tester.getRect(find.byKey(ValueKey('settings-tile-$name')));
      final lead = tile('server');
      final pairs = [
        (tile('sources'), tile('output')),
        (tile('devices'), tile('display')),
        (tile('network'), tile('drives')),
        (tile('power'), tile('expert')),
      ];
      expect(tile('output').bottom, lessThan(tile('devices').top));
      expect(tile('display').bottom, lessThan(lead.top));
      expect(tile('server').bottom, lessThan(tile('network').top));
      expect(tile('drives').bottom, lessThan(tile('power').top));
      for (final (left, right) in pairs) {
        expect(left.left, lead.left);
        expect(right.right, closeTo(lead.right, 0.01));
        expect(left.width, right.width);
        if (paired) {
          expect(left.right, lessThan(right.left));
          expect(left.top, right.top);
          expect(left.bottom, right.bottom);
        } else {
          expect(left.width, lead.width);
          expect(left.bottom, lessThan(right.top));
        }
      }
      expect(tester.takeException(), isNull);
      if (captures != null && scale == 1) {
        await _captureWindow(tester, '$captures/overview-${width.toInt()}.png');
      }
    });
  }

  testWidgets(
    'Overview, search and Expert settings share responsive navigation',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        kioskLaunch: true,
        name: 'Living room',
        settings: _serverSettings(details: true),
      );
      await _screen(
        tester,
        container,
        size: const Size(1180, 830),
        initial: SettingsDestination.overview,
      );
      final sidebar = find.byKey(const ValueKey('settings-sidebar'));
      final expert = find.byKey(const ValueKey('settings-nav-expert'));
      expect(sidebar, findsOneWidget);
      expect(
        tester.getTopLeft(expert).dy,
        greaterThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('settings-nav-power')))
              .dy,
        ),
      );
      final details = find.byKey(const ValueKey('settings-tile-server'));
      expect(details, findsOneWidget);
      if (captures != null) {
        await _captureWindow(tester, '$captures/overview.png');
      }
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(find.text('General'), findsNWidgets(2));
      expect(find.text('Streamer details'), findsOneWidget);
      if (captures != null) {
        await _captureWindow(tester, '$captures/streamer-details.png');
      }
      final heading = find.text('Streamer details');
      final original = tester.getRect(heading);
      await tester.tap(find.byKey(const ValueKey('settings-search')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'Streamer details',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Streamer details'));
      await tester.pumpAndSettle();
      final active = find.ancestor(
        of: heading,
        matching: find.byWidgetPredicate(
          (w) => w is SettingsHighlight && w.active,
        ),
      );
      expect(active, findsOneWidget);
      final outline = find.descendant(
        of: active,
        matching: find.byType(DecoratedBox),
      );
      expect(
        tester.getRect(outline),
        const EdgeInsets.symmetric(
          horizontal: 8,
          vertical: 6,
        ).inflateRect(original),
      );
      if (captures != null) {
        await _captureWindow(tester, '$captures/heading-highlight.png');
      }
      await tester.pump(SettingsHighlight.duration);
      expect(active, findsNothing);
      expect(tester.getRect(heading), original);

      await tester.tap(find.byKey(const ValueKey('settings-search')));
      await tester.pumpAndSettle();
      for (final (query, label) in [
        ('diagnostics', 'Diagnostics'),
        ('software updates', 'Software updates'),
        ('server logs', 'Download server logs'),
        ('bug', 'Report a problem'),
        ('this display', 'This display'),
        ('pixel shift', 'Pixel shift'),
      ]) {
        await tester.enterText(find.byType(TextField).last, query);
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(ListTile, label),
          findsOneWidget,
          reason: query,
        );
      }
      await tester.enterText(find.byType(TextField).last, 'expert');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Expert settings'), findsNWidgets(2));
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      expect(sidebar, findsNothing);
      final menu = find.byKey(const ValueKey('settings-sections'));
      expect(menu, findsOneWidget);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overview').last);
      await tester.pumpAndSettle();
      expect(details, findsOneWidget);
      if (captures != null) await _captureWindow(tester, '$captures/phone.png');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keyboard and pixel shift preferences save locally without a server display',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        kioskLaunch: true,
        settings: _serverSettings(),
      );
      await _screen(tester, container);
      await _openDisplaySettings(tester);
      final toggle = find.byKey(const ValueKey('on-screen-keyboard-setting'));
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(container.read(onScreenKeyboardProvider), isTrue);
      expect(
        container
            .read(sharedPrefsProvider)
            .getBool(OnScreenKeyboardNotifier.preferenceKey),
        isTrue,
      );
      final shift = find.descendant(
        of: find.widgetWithText(SettingsRow, 'Pixel shift'),
        matching: find.byType(SettingsToggle),
      );
      await tester.ensureVisible(shift);
      await tester.pumpAndSettle();
      expect(tester.widget<SettingsToggle>(shift).value, isTrue);
      await tester.tap(shift);
      await tester.pumpAndSettle();
      expect(tester.widget<SettingsToggle>(shift).value, isFalse);
      expect(
        container
            .read(sharedPrefsProvider)
            .getBool(KioskPixelShiftNotifier.preferenceKey),
        isFalse,
      );
      expect(container.read(settingsProvider).hasPendingChanges, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  group('Display settings', () {
    for (final enabled in [false, true]) {
      testWidgets('local timers work regardless of server settings: $enabled', (
        tester,
      ) async {
        final container = await _container(
          _Proxy({'enabled': true, 'catalog_browsing': true}),
          _CatalogApi(_catalog()),
          localDisplay: true,
          settings: _serverSettings().copyWith(
            values: {'base_config.display.enabled': enabled},
            stagedChanges: {'base_config.display.enabled': !enabled},
          ),
        );
        await _screen(tester, container);
        await _openDisplaySettings(tester);
        expect(find.text('Pixel shift'), findsOneWidget);
        expect(find.text('On-screen keyboard'), findsOneWidget);
        expect(find.text('Return to now playing'), findsOneWidget);
        expect(find.text('Blank screen after'), findsOneWidget);
        expect(find.text('Idle timeout'), findsNothing);
      });
    }

    for (final (size, scale) in const [
      (Size(400, 850), 1.0),
      (Size(320, 800), 2.0),
      (Size(900, 600), 1.0),
    ]) {
      testWidgets(
        'display timeouts save without server changes at $size / $scale',
        (tester) async {
          final container = await _container(
            _Proxy({'enabled': true, 'catalog_browsing': true}),
            _CatalogApi(_catalog()),
            localDisplay: true,
            settings: _serverSettings(),
          );
          await _screen(
            tester,
            container,
            size: size,
            scale: scale,
            disableAnimations: true,
          );
          await _openDisplaySettings(tester);
          final kiosk = find.byKey(const ValueKey('display-kiosk-seconds'));
          final blank = find.byKey(const ValueKey('display-blank-seconds'));
          expect(
            find.descendant(of: kiosk, matching: find.text('30 s')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: blank, matching: find.text('5 min')),
            findsOneWidget,
          );
          for (final (control, title) in [
            (kiosk, 'Return to now playing'),
            (blank, 'Blank screen after'),
          ]) {
            final label = tester.getRect(find.text(title));
            final menu = tester.getRect(control);
            if (size.width <= 400) {
              expect(menu.top, greaterThan(label.bottom));
              expect(menu.left, label.left);
            } else {
              expect(menu.left, greaterThan(label.right));
            }
          }
          await tester.ensureVisible(kiosk);
          await tester.pumpAndSettle();
          await tester.tap(kiosk);
          await tester.pumpAndSettle();
          expect(find.byType(BottomSheet), findsNothing);
          final items = find.byType(PopupMenuItem<int>);
          expect(
            tester.getSize(items.first).width,
            tester.getSize(kiosk).width,
          );
          expect(
            tester
                .widgetList<PopupMenuItem<int>>(items)
                .map((item) => item.value),
            [15, 30, 60, 120],
          );
          for (final label in ['15 s', '30 s', '1 min', '2 min']) {
            expect(
              find.descendant(of: items, matching: find.text(label)),
              findsOneWidget,
            );
          }
          await tester.tap(
            find.descendant(of: items, matching: find.text('1 min')),
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(blank);
          await tester.pumpAndSettle();
          await tester.tap(blank);
          await tester.pumpAndSettle();
          expect(find.byType(BottomSheet), findsNothing);
          expect(
            tester
                .widgetList<PopupMenuItem<int>>(items)
                .map((item) => item.value),
            [0, 300, 600, 900, 1800],
          );
          for (final label in ['Off', '5 min', '10 min', '15 min', '30 min']) {
            expect(
              find.descendant(of: items, matching: find.text(label)),
              findsOneWidget,
            );
          }
          await tester.tap(
            find.descendant(of: items, matching: find.text('30 min')),
          );
          await tester.pumpAndSettle();
          expect(
            find.descendant(of: blank, matching: find.text('30 min')),
            findsOneWidget,
          );
          await tester.ensureVisible(blank);
          await tester.pumpAndSettle();
          await tester.tap(blank);
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(of: items, matching: find.text('Off')),
          );
          await tester.pumpAndSettle();
          final prefs = container.read(sharedPrefsProvider);
          expect(prefs.getInt(DisplaySettingsNotifier.kioskKey), 60);
          expect(prefs.getInt(DisplaySettingsNotifier.blankKey), 0);
          expect(
            find.descendant(of: kiosk, matching: find.text('1 min')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: blank, matching: find.text('Off')),
            findsOneWidget,
          );
          expect(container.read(settingsProvider).hasPendingChanges, isFalse);
          expect(find.text('Return to now playing'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final platform24Hour in [false, true]) {
      testWidgets(
        'time format starts from the platform (24-hour: $platform24Hour) '
        'and saves the choice locally',
        (tester) async {
          // A built MediaQuery re-reads the test value only on a metrics change.
          tester.platformDispatcher.alwaysUse24HourFormatTestValue =
              platform24Hour;
          tester.binding.handleMetricsChanged();
          addTearDown(() {
            tester.platformDispatcher.clearAlwaysUse24HourTestValue();
            tester.binding.handleMetricsChanged();
          });
          final container = await _container(
            _Proxy({'enabled': true, 'catalog_browsing': true}),
            _CatalogApi(_catalog()),
            kioskLaunch: true,
            settings: _serverSettings(),
          );
          await _screen(tester, container);
          await _openDisplaySettings(tester);
          final format = find.byKey(const ValueKey('display-time-format'));
          Finder segment(String label) =>
              find.descendant(of: format, matching: find.text(label));
          List<String> active() => [
            for (final label in ['12hr', '24hr'])
              if (tester
                      .widget<Material>(
                        find
                            .ancestor(
                              of: segment(label),
                              matching: find.byType(Material),
                            )
                            .first,
                      )
                      .color ==
                  KalinkaColors.accent)
                label,
          ];
          final platform = platform24Hour ? '24hr' : '12hr';
          final other = platform24Hour ? '12hr' : '24hr';
          expect(active(), [platform]);
          expect(
            tester.getRect(segment('12hr')).right,
            lessThan(tester.getRect(segment('24hr')).left),
          );
          expect(
            tester.getRect(find.text('Time format')).top,
            lessThan(tester.getRect(find.text('Pixel shift')).top),
          );
          await tester.ensureVisible(format);
          await tester.pumpAndSettle();
          await tester.tap(segment(other));
          await tester.pumpAndSettle();
          expect(active(), [other]);
          expect(
            container
                .read(sharedPrefsProvider)
                .getBool(Use24HourClockNotifier.preferenceKey),
            !platform24Hour,
          );
          expect(container.read(settingsProvider).hasPendingChanges, isFalse);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final (size, scale, beside) in const [
      (Size(400, 850), 1.0, true),
      (Size(1024, 600), 1.3, true),
      (Size(320, 800), 1.0, false),
      (Size(400, 850), 2.0, false),
    ]) {
      testWidgets('time format pills sit beside the label: $beside at '
          '$size / $scale', (tester) async {
        final container = await _container(
          _Proxy({'enabled': true, 'catalog_browsing': true}),
          _CatalogApi(_catalog()),
          kioskLaunch: true,
          settings: _serverSettings(),
        );
        await _screen(tester, container, size: size, scale: scale);
        await _openDisplaySettings(tester);
        final format = tester.getRect(
          find.byKey(const ValueKey('display-time-format')),
        );
        final label = tester.getRect(find.text('Time format'));
        if (beside) {
          expect(format.left, greaterThan(label.right));
        } else {
          expect(format.top, greaterThan(label.bottom));
          expect(format.left, label.left);
        }
        for (final segment in ['12hr', '24hr']) {
          final text = find.descendant(
            of: find.byKey(const ValueKey('display-time-format')),
            matching: find.text(segment),
          );
          final fill = find
              .ancestor(of: text, matching: find.byType(Material))
              .first;
          expect(
            tester.getRect(fill).width,
            lessThan(
              tester
                      .renderObject<RenderBox>(text)
                      .getMaxIntrinsicWidth(double.infinity) *
                  2,
            ),
          );
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('on the streamer, time format follows the timeouts', (
      tester,
    ) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        localDisplay: true,
        settings: _serverSettings().copyWith(
          values: {'base_config.display.enabled': true},
        ),
      );
      await _screen(tester, container, size: const Size(1024, 600));
      await _openDisplaySettings(tester);
      double top(String label) => tester.getRect(find.text(label)).top;
      expect(top('Blank screen after'), lessThan(top('Time format')));
      expect(top('Time format'), lessThan(top('Pixel shift')));
    });

    for (final kioskLaunch in [false, true]) {
      testWidgets(
        'This display is separate from General, kiosk launch $kioskLaunch',
        (tester) async {
          final container = await _container(
            _Proxy({'enabled': true, 'catalog_browsing': true}),
            _CatalogApi(_catalog()),
            kioskLaunch: kioskLaunch,
            settings: _serverSettings().copyWith(
              values: {'base_config.display.enabled': true},
            ),
          );
          await _screen(tester, container);
          await _navigate(tester, 'server');
          expect(find.text('Time format'), findsNothing);
          await _openDisplaySettings(tester);
          expect(find.text('Streamer details'), findsNothing);
          for (final text in [
            'Time format',
            'Date format',
            'Pixel shift',
            'Idle timeout',
            'When idle',
          ]) {
            expect(find.text(text), findsOneWidget, reason: text);
          }
          expect(
            find.text('On-screen keyboard'),
            kioskLaunch ? findsOneWidget : findsNothing,
          );
          expect(find.text('Now Playing shows'), findsNothing);
          expect(find.text('Return to now playing'), findsNothing);
          expect(find.text('Blank screen after'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'search opens Date format on a regular client and edits stay local',
      (tester) async {
        final container = await _container(
          _Proxy({'enabled': true, 'catalog_browsing': true}),
          _CatalogApi(_catalog()),
        );
        await _screen(tester, container, initial: SettingsDestination.overview);
        await tester.tap(find.byKey(const ValueKey('settings-search')));
        await tester.pumpAndSettle();
        final input = find.byKey(const ValueKey('settings-search-query'));
        for (final hidden in [
          'on-screen keyboard',
          'return to now playing',
          'now playing shows',
        ]) {
          await tester.enterText(input, hidden);
          await tester.pumpAndSettle();
          expect(
            find.text('No matching settings'),
            findsOneWidget,
            reason: hidden,
          );
        }
        await tester.enterText(input, 'date format');
        await tester.pumpAndSettle();
        final result = find.widgetWithText(ListTile, 'Date format');
        expect(
          find.descendant(of: result, matching: find.text('This display')),
          findsOneWidget,
        );
        await tester.tap(result);
        await tester.pumpAndSettle();
        final date = find.byKey(const ValueKey('display-date-format'));
        expect(date.hitTestable(), findsOneWidget);
        expect(
          find.ancestor(
            of: date,
            matching: find.byWidgetPredicate(
              (w) => w is SettingsHighlight && w.active,
            ),
          ),
          findsOneWidget,
        );
        await tester.pump(SettingsHighlight.duration);
        Future<void> choose(String key, String choice) async {
          final target = find.byKey(ValueKey('display-$key'));
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target, kind: ui.PointerDeviceKind.mouse);
          await tester.pumpAndSettle();
          await tester.tap(
            find.text(choice).last,
            kind: ui.PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
        }

        await choose('date-format', '2026-09-29');
        expect(
          container.read(displayDateFormatProvider),
          DisplayDateFormat.iso,
        );
        await choose('time-format', '24hr');
        expect(container.read(use24HourClockProvider), isTrue);
        await choose('time-format', 'Device default');
        expect(container.read(use24HourClockProvider), isNull);
        await choose('idle-appearance', 'Black screen');
        await choose('idle-seconds', '5 min');
        expect(container.read(nowPlayingIdleProvider), (
          appearance: IdleAppearance.blank,
          seconds: 300,
        ));
        expect(container.read(settingsProvider).hasPendingChanges, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });

  for (final feed in ['available', 'unavailable', 'error', 'disabled']) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'unlisted Bluetooth settings survive $feed feed at $scale text',
        (tester) async {
          final api = _CatalogApi(
            PluginCatalog(status: feed == 'error' ? 'available' : feed),
          );
          if (feed == 'error') {
            api.failure = const PluginCatalogException('The feed is down.');
          }
          final container = await _container(
            _Proxy({
              'enabled': feed != 'disabled',
              'catalog_browsing': true,
              'installation': true,
            }),
            api,
            live: _Live(
              ModulesAndDevices(
                inputModules: [
                  _module('bluetooth'),
                  ModuleInfo.fromJson({
                    ..._module('drives').toJson(),
                    'builtin': true,
                  }),
                ],
                devices: [_module('kalinka-renderer')],
              ),
            ),
            settings: _settingsWith({'bluetooth': true}),
          );
          await _screen(
            tester,
            container,
            size: const Size(375, 850),
            scale: scale,
          );
          expect(
            find.byKey(const ValueKey('plugin-bluetooth')),
            findsOneWidget,
          );
          expect(find.byKey(const ValueKey('plugin-drives')), findsNothing);
          expect(find.text('Unofficial'), findsNothing);
          await _open(tester, 'bluetooth');
          expect(find.text('bluetooth'), findsOneWidget);
          expect(find.text('Store region'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('plugin-about-bluetooth')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('plugin-uninstall-bluetooth')),
            findsNothing,
          );
          final toggle = find.byKey(const ValueKey('plugin-enabled-bluetooth'));
          await tester.ensureVisible(toggle);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(
            container
                .read(settingsProvider)
                .stagedChanges['input_modules.bluetooth.enabled'],
            false,
          );
          expect(api.runs, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final withSettings in [true, false]) {
    testWidgets(
      'live plugin errors stay with status and appear once, settings: $withSettings',
      (tester) async {
        final live = _Live(
          ModulesAndDevices(inputModules: [_module('localfiles')], devices: []),
        );
        final container = await _container(
          _Proxy({'enabled': true, 'catalog_browsing': true}),
          _CatalogApi(_catalog()),
          live: live,
          settings: withSettings
              ? _settingsWith({'localfiles': true})
              : const SettingsState(),
        );
        await _screen(
          tester,
          container,
          size: withSettings ? const Size(375, 812) : const Size(320, 850),
          scale: withSettings ? 1 : 2,
          disableAnimations: true,
        );
        await _open(tester, 'localfiles');
        final status = _onPage<PluginSettingsScreen>(
          find.byType(PluginStatusSummary),
        );
        expect(
          find.descendant(of: status, matching: find.text('Ready')),
          findsOneWidget,
        );
        const message =
            'Cannot open **Music library**. Check the server folder permissions.';
        live.value = ModulesAndDevices(
          inputModules: [
            _module('localfiles', state: 'error', message: message),
          ],
          devices: [],
        );
        container.invalidate(modulesStateProvider);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: status, matching: find.text('Error')),
          findsOneWidget,
        );
        final messages = _onPage<PluginSettingsScreen>(
          find.byWidgetPredicate(
            (w) => w is InlineMarkdown && w.text == message,
          ),
        );
        expect(messages, findsOneWidget);
        expect(find.descendant(of: status, matching: messages), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.descendant(of: status, matching: find.text('Error')),
              )
              .style!
              .color,
          KalinkaColors.statusError,
        );
        live.value = ModulesAndDevices(
          inputModules: [_module('localfiles', summary: '2 folders connected')],
          devices: [],
        );
        container.invalidate(modulesStateProvider);
        await tester.pumpAndSettle();
        expect(messages, findsNothing);
        expect(
          find.descendant(of: status, matching: find.text('Ready')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: status,
            matching: find.text('2 folders connected'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'software status and automatic updates share one card and stage edits',
    (tester) async {
      final proxy = _Proxy({'enabled': true, 'catalog_browsing': true})
        ..updateInfo = {
          'current_version': '5.5.0',
          'latest_version': '5.5.0',
          'update_available': false,
          'upgrade_supported': true,
        };
      final container = await _container(
        proxy,
        _CatalogApi(_catalog()),
        settings: _serverSettings(details: true),
      );
      await _screen(tester, container);
      await _navigate(tester, 'server');
      await container.read(serverUpdateProvider.future);
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('server-software-updates'));
      expect(
        find.descendant(of: card, matching: find.text('Streamer up to date')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('Automatic updates')),
        findsOneWidget,
      );
      final toggle = find.descendant(
        of: card,
        matching: find.byType(SettingsToggle),
      );
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).stagedChanges, {
        ConfigurationSections.updatePath: true,
      });
      expect(
        find.descendant(of: card, matching: find.text('Changed')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('release notes open from the software updates card', (
    tester,
  ) async {
    final proxy = _Proxy({'enabled': true, 'catalog_browsing': true});
    final container = await _container(
      proxy,
      _CatalogApi(_catalog()),
      settings: _serverSettings(details: true),
    );
    await _screen(tester, container);
    await _navigate(tester, 'server');
    await tester.pumpAndSettle();
    expect(find.text('Release notes'), findsNothing);

    proxy.releaseNotes = [
      ReleaseNote(
        component: 'server',
        version: '5.27.0',
        publishedAt: DateTime(2026, 12, 22),
        url: Uri.parse('https://example.org'),
        notes: 'Smart Search is faster.',
      ),
    ];
    container.invalidate(releaseNotesProvider);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Release notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Release notes'));
    await tester.pumpAndSettle();
    expect(find.text('Server 5.27.0'), findsOneWidget);
    expect(find.text('Smart Search is faster.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Drives & shares combines storage preferences and the live list',
    (tester) async {
      final proxy = _Proxy({'enabled': true, 'catalog_browsing': true})
        ..storage = {'folders': true, 'devices': true};
      final container = await _container(
        proxy,
        _CatalogApi(_catalog()),
        settings: _serverSettings(storage: true),
      );
      await _screen(tester, container);
      await _navigate(tester, 'drives');
      expect(
        tester.getRect(find.text('Mount USB drives automatically')).top,
        lessThan(tester.getRect(find.text('Internal storage')).top),
      );
      expect(find.byType(DrivesAndSharesScreen), findsOneWidget);
      expect(find.text('Internal storage'), findsOneWidget);
      await tester.tap(find.byTooltip('Back').last);
      await tester.pumpAndSettle();
      expect(find.byType(DrivesAndSharesScreen), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Drives & shares keeps only storage preferences on an older server',
    (tester) async {
      final proxy = _Proxy({'enabled': true, 'catalog_browsing': true})
        ..storage = {'folders': true};
      final container = await _container(
        proxy,
        _CatalogApi(_catalog()),
        settings: _serverSettings(storage: true),
      );
      await _screen(tester, container);
      await _navigate(tester, 'drives');

      expect(find.text('Mount USB drives automatically'), findsOneWidget);
      expect(find.byType(DrivesAndSharesScreen), findsNothing);
    },
  );

  testWidgets(
    'General includes streamer details, time zone, updates and diagnostics',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        settings: _serverSettings(details: true),
        box: FakeBox(),
      );
      await container
          .read(connectionSettingsProvider.notifier)
          .setDevice('RPi 4B', '192.168.1.42', 8000);
      await _screen(tester, container, size: const Size(400, 700));
      await _tapTab(tester, PluginTab.server);
      expect(find.text('Server address').hitTestable(), findsOneWidget);
      expect(
        find.text('http://192.168.1.42:8000').hitTestable(),
        findsOneWidget,
      );
      expect(find.text('Server version').hitTestable(), findsOneWidget);
      expect(find.text('5.5.0').hitTestable(), findsOneWidget);
      expect(find.text('Supervisor status'), findsOneWidget);
      expect(find.text('Not installed'), findsOneWidget);
      expect(find.text('RPi 4B'), findsOneWidget);
      expect(find.byTooltip('Edit server name'), findsOneWidget);
      expect(find.text('Service name'), findsNothing);
      expect(find.text('Automatic updates'), findsOneWidget);
      expect(find.text('Diagnostics'), findsOneWidget);
      expect(find.text('Streamer dashboard'), findsOneWidget);
      expect(find.text('Download server logs'), findsOneWidget);
      expect(find.text('Time zone'), findsOneWidget);
      expect(find.text('Detailed service information.'), findsNothing);
      expect(find.text('Maintenance'), findsNothing);
      expect(find.text('System details'), findsNothing);
      expect(find.text('Sound card'), findsNothing);
      expect(find.byType(BreadcrumbCrumb), findsNothing);
      for (final label in [
        'Restart Kalinka',
        'Restart streamer',
        'Power off streamer',
      ]) {
        expect(find.text(label), findsNothing);
      }
      // Expert settings now has its own destination.
      expect(find.text('Advanced settings'), findsNothing);
      expect(find.byKey(const ValueKey('expert-mode-toggle')), findsNothing);
      final summary = find.byKey(const ValueKey('server-summary'));
      expect(
        find.descendant(of: summary, matching: find.text('RPi 4B')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: summary, matching: find.byType(TextField)),
        findsNothing,
      );
      await tester.binding.setSurfaceSize(const Size(400, 380));
      await tester.pumpAndSettle();
      final summaryRect = tester.getRect(summary);
      final titleBar = find.byType(SettingsTopBar).last;
      final barRect = tester.getRect(titleBar);
      final card = tester.widget<Container>(
        find.descendant(of: summary, matching: find.byType(Container)).first,
      );
      final inset =
          barRect.right -
          tester
              .getRect(find.byKey(const ValueKey('settings-connection-status')))
              .right;
      expect(card.margin, EdgeInsets.fromLTRB(inset, 0, inset, 12));
      await tester.drag(
        find.byKey(const ValueKey('catalog-scroll')),
        const Offset(0, -180),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(summary).top, lessThan(summaryRect.top));
      expect(tester.getRect(titleBar), barRect);
      await tester.binding.setSurfaceSize(const Size(400, 700));
      await _navigate(tester, 'power');
      await tester.ensureVisible(find.text('Restart streamer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restart streamer'));
      await tester.pumpAndSettle();
      expect(find.text('Restart streamer?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await _navigate(tester, 'server');
      await tester.ensureVisible(find.byTooltip('Edit server name'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit server name'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(
        find.descendant(of: summary, matching: find.byType(TextField)),
        findsNothing,
      );
      final nameInput = find.byKey(const ValueKey('server-name-input'));
      expect(tester.widget<TextField>(nameInput).controller!.text, 'RPi 4B');
      expect(tester.widget<TextField>(nameInput).focusNode!.hasFocus, isTrue);
      await tester.enterText(nameInput, 'Cancelled name');
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).hasPendingChanges, isFalse);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('RPi 4B'), findsOneWidget);
      await tester.tap(find.byTooltip('Edit server name'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(nameInput).controller!.text, 'RPi 4B');
      await tester.enterText(nameInput, '   ');
      await tester.pumpAndSettle();
      final done = find.widgetWithText(KalinkaButton, 'Done');
      expect(tester.widget<KalinkaButton>(done).enabled, isFalse);
      await tester.enterText(nameInput, 'Living room');
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).hasPendingChanges, isFalse);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Living room'), findsOneWidget);
      expect(nameInput, findsNothing);
      expect(container.read(settingsProvider).stagedChanges, {
        ConfigurationSections.namePath: 'Living room',
      });
      await tester.tap(find.byTooltip('Edit server name'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(nameInput).controller!.text,
        'Living room',
      );
      await tester.enterText(nameInput, 'Abandoned edit');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(ServerSettingsBody), findsOneWidget);
      expect(container.read(settingsProvider).stagedChanges, {
        ConfigurationSections.namePath: 'Living room',
      });
      await tester.tap(_revert);
      await tester.pumpAndSettle();
      expect(find.text('RPi 4B'), findsOneWidget);
      expect(container.read(settingsProvider).hasPendingChanges, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  for (final loading in [true, false]) {
    testWidgets(
      'server summary and management survive missing schema, loading: $loading',
      (tester) async {
        final container = await _container(
          _Proxy({'enabled': true, 'catalog_browsing': true}),
          _CatalogApi(_catalog()),
          settings: SettingsState(
            isLoading: loading,
            error: loading ? null : 'Unavailable',
          ),
          box: FakeBox(),
        );
        await _screen(tester, container);
        // A loading spinner never settles, so only advance frames for this case.
        await _navigate(tester, 'server', settle: false);
        await container.read(boxControlProvider.future);
        await tester.pump();
        expect(find.text('Server address'), findsOneWidget);
        expect(find.text('Server version'), findsOneWidget);
        expect(find.text('Retry'), loading ? findsNothing : findsOneWidget);
        expect(find.byTooltip('Edit server name'), findsNothing);
        // While loading, the details screen still has an animated spinner.
        tester
            .state<PluginCatalogScreenState>(find.byType(PluginCatalogScreen))
            .select(SettingsDestination.power);
        await tester.pumpAndSettle();
        expect(find.text('Restart Kalinka'), findsOneWidget);
        expect(find.text('Power off streamer'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'review opens the named invalid settings and preserves edits on Back',
    (tester) async {
      const path = 'base_config.server.service_name';
      final settings = _serverSettings().copyWith(
        stagedChanges: {path: ''},
        issues: {
          path: [
            const ConfigIssue(path: path, message: 'Enter a player name.'),
          ],
        },
      );
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        settings: settings,
      );
      await _screen(tester, container);
      expect(
        findTooltip('Cannot apply yet, check Service name'),
        findsOneWidget,
      );
      await tester.tap(_apply);
      await tester.pumpAndSettle();
      expect(find.byType(ConfigurationReviewScreen), findsOneWidget);
      expect(
        find.byKey(const ValueKey('review-base_config.server.service_name')),
        findsOneWidget,
      );
      expect(find.text('Enter a player name.'), findsOneWidget);
      expect(find.byType(ChangedSettingLabel), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Listening room');
      await tester.pumpAndSettle();
      expect(
        container.read(settingsProvider).stagedChanges[path],
        'Listening room',
      );
      expect(find.byType(TextField), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ConfigurationReviewScreen), findsNothing);
      expect(container.read(settingsProvider).hasPendingChanges, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'changes bar wraps at large text and retains generous action targets',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        settings: _serverSettings().copyWith(
          stagedChanges: {'base_config.server.service_name': 'Room'},
        ),
      );
      await _screen(tester, container, size: const Size(320, 640), scale: 1.8);
      expect(
        findTooltip('Apply 1 change, restarts Kalinka'),
        findsOneWidget,
      );
      // No room for their names beside the title: glyphs only, still in
      // full-size targets, and nothing overflows.
      expect(find.text('Revert'), findsNothing);
      for (final action in [_revert, _apply]) {
        expect(action, findsOneWidget);
        expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(action).width, greaterThanOrEqualTo(48));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ready status uses the brighter text without changing its subtle fill',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: const Scaffold(
            body: ModuleStatusBadge(
              label: 'READY',
              color: KalinkaColors.statusOnline,
            ),
          ),
        ),
      );
      final text = tester.widget<Text>(find.text('READY'));
      expect(text.style!.color, KalinkaColors.statusOnlineLight);
      expect(text.style!.fontSize, greaterThanOrEqualTo(12));
      final badge = tester.widget<Container>(
        find.descendant(
          of: find.byType(ModuleStatusBadge),
          matching: find.byType(Container),
        ),
      );
      expect(
        (badge.decoration as BoxDecoration).color,
        KalinkaColors.statusOnline.withValues(alpha: .1),
      );
    },
  );

  testWidgets('a status line is kept current while its page is on screen', (
    tester,
  ) async {
    const status = 'input_modules.localfiles.database.status_view';
    const region = 'input_modules.localfiles.region';
    final module = _moduleSpec('localfiles')
      ..['sections'] = [
        {
          'id': 'input_modules.localfiles.database',
          'title': 'Database',
          'fields': [
            {
              'path': status,
              'label': 'Status',
              'widget': 'rich_text',
              'type': 'str',
              'readonly': true,
              'dynamic': true,
            },
          ],
        },
      ];
    final proxy = _Proxy({'enabled': true, 'catalog_browsing': true})
      ..settings = {status: 'Downloading 32%'};
    final container = await _container(
      proxy,
      _CatalogApi(_catalog()),
      settings: SettingsState(
        schema: PresentationSchema.fromJson({
          'schema_version': '1',
          'pages': [
            {
              'id': 'input_modules',
              'title': 'Modules',
              'modules': [module],
            },
          ],
        }),
        values: const {
          'input_modules.localfiles.enabled': true,
          status: 'Downloading 0%',
        },
      ),
      live: _Live(
        ModulesAndDevices(inputModules: [_module('localfiles')], devices: []),
      ),
    );
    Finder says(String text) => find.textContaining(text, findRichText: true);
    Future<void> wait() async {
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
    }

    await _screen(tester, container);
    expect(proxy.settingsReads, 0);
    await _open(tester, 'localfiles');
    expect(says('Downloading 32%'), findsOneWidget);

    final field = _onPage<PluginSettingsScreen>(find.byType(TextField));
    await tester.enterText(field, 'GB');
    proxy.settings = {status: 'Downloading 35%', region: 'US'};
    await wait();
    expect(says('Downloading 35%'), findsOneWidget);
    expect(container.read(settingsProvider).stagedChanges, {region: 'GB'});
    expect(tester.testTextInput.hasAnyClients, isTrue);

    proxy.settings = null;
    await wait();
    expect(says('Downloading 35%'), findsOneWidget);
    proxy.settings = {status: 'Ready'};
    await wait();
    expect(says('Ready'), findsWidgets);

    Future<void> still() async {
      await tester.pump();
      final reads = proxy.settingsReads;
      await tester.pump(const Duration(minutes: 2));
      expect(proxy.settingsReads, reads);
    }

    Future<int> readsIn(int minutes) async {
      final before = proxy.settingsReads;
      for (var s = 0; s < 60 * minutes; s++) {
        await tester.pump(const Duration(seconds: 1));
      }
      return proxy.settingsReads - before;
    }

    // Nothing changes, so the streamer is asked less, then no more.
    expect(await readsIn(1), 4);
    expect(await readsIn(10), 10);
    await still();
    // A saved change may set something going.
    await container.read(settingsProvider.notifier).applyChanges();
    proxy.settings = {status: 'Downloading 0%'};
    await wait();
    expect(says('Downloading 0%'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final unfocused = proxy.settingsReads;
    await wait();
    expect(proxy.settingsReads, unfocused + 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await still();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final back = proxy.settingsReads;
    await tester.pump();
    expect(proxy.settingsReads, back);
    await wait();
    expect(proxy.settingsReads, back + 1);

    await _about(tester, 'localfiles');
    await still();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PluginSettingsScreen), findsNothing);
    await still();
  });

  testWidgets(
    'plugin descriptions sit below the settings title and ordinary edits stay pending on return',
    (tester) async {
      final catalog = _catalog();
      final plugin = catalog.plugins.singleWhere((p) => p.id == 'localfiles');
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(catalog),
        settings: _settingsWith({'localfiles': true}),
        live: _Live(
          ModulesAndDevices(inputModules: [_module('localfiles')], devices: []),
        ),
      );
      await _screen(tester, container);
      expect(find.text(plugin.description), findsNothing);
      await _open(tester, 'localfiles');
      final intro = _onPage<PluginSettingsScreen>(
        find.byType(SettingsPageIntro),
      );
      final description = find.descendant(
        of: intro,
        matching: find.text(plugin.description),
      );
      expect(description, findsOneWidget);
      expect(tester.widget<Text>(description).maxLines, isNull);
      expect(
        tester.getRect(description).top,
        greaterThan(
          tester
              .getRect(
                find.descendant(
                  of: _onPage<PluginSettingsScreen>(
                    find.byType(SettingsTopBar),
                  ),
                  matching: find.text('Folders & NAS'),
                ),
              )
              .bottom,
        ),
      );
      final field = _onPage<PluginSettingsScreen>(find.byType(TextField));
      await tester.ensureVisible(field);
      await tester.enterText(field, 'GB');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(KalinkaDialog), findsNothing);
      expect(container.read(settingsProvider).stagedChanges, {
        'input_modules.localfiles.region': 'GB',
      });
      expect(_statusOf(tester, 'localfiles'), 'Changes pending');
      expect(_badgeOf(tester, 'localfiles')!.label, 'READY');
      container.read(settingsProvider.notifier).discardAll();
      await tester.pumpAndSettle();
      expect(find.text('Changes pending'), findsNothing);
    },
  );

  test('pending changes include nested and collection settings, and stay with their plugin', () {
    final settings = _settingsWith({'localfiles': true, 'qobuz': true})
        .copyWith(
          stagedChanges: {
            'input_modules.localfiles.folders': [
              {'path': '/music'},
            ],
            'input_modules.localfiles.indexer.enabled': true,
          },
        );
    final modules = ModulesAndDevices(
      inputModules: [_module('localfiles'), _module('qobuz')],
      devices: [],
    );
    PluginState state(String id) => PluginState.of(
      _catalog().plugins.singleWhere((p) => p.id == id),
      modules: modules,
      settings: settings,
    );
    expect(state('localfiles').hasPendingChanges, isTrue);
    expect(state('qobuz').hasPendingChanges, isFalse);
  });

  for (final systemBack in [false, true]) {
    testWidgets(
      'leaving Configuration asks before discarding, system back: $systemBack',
      (tester) async {
        var closes = 0;
        final container = await _container(
          _Proxy({'enabled': true, 'catalog_browsing': true}),
          _CatalogApi(_catalog()),
          settings: _serverSettings(),
        );
        await _screen(tester, container, onClose: () => closes++);
        container
            .read(settingsProvider.notifier)
            .stageChange('base_config.server.service_name', 'Listening room');
        await tester.pumpAndSettle();
        Future<void> back() async {
          if (systemBack) {
            await tester.binding.handlePopRoute();
          } else {
            await tester.tap(find.byKey(const ValueKey('settings-back')));
          }
          await tester.pumpAndSettle();
        }

        await back();
        expect(find.text('Apply your changes?'), findsOneWidget);
        expect(closes, 0);
        await _stay(tester);
        expect(container.read(settingsProvider).hasPendingChanges, isTrue);
        await back();
        await tester.tap(_dialogDiscard);
        await tester.pumpAndSettle();
        expect(closes, 1);
        expect(container.read(settingsProvider).hasPendingChanges, isFalse);
      },
    );
  }

  testWidgets('pairing applies without restarting Core', (tester) async {
    const pair = 'input_modules.bluetooth.pair_phone';
    final restart = _Restart();
    final settings = SettingsState(
      schemaVersion: 'v1',
      schema: PresentationSchema(
        schemaVersion: 'v1',
        pages: [],
        expertFields: [
          FieldSpec.fromJson({
            'path': pair,
            'label': 'Pair phone',
            'widget': 'toggle',
            'type': 'boolean',
            'apply': 'instant',
            'apply_immediately': true,
          }),
        ],
      ),
      stagedChanges: const {pair: true},
    );
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
      restart: restart,
      settings: settings,
    );
    await _screen(tester, container);
    expect(find.textContaining('restart'), findsNothing);
    expect(findTooltip('Apply 1 change'), findsOneWidget);
    await tester.tap(_apply);
    await tester.pumpAndSettle();
    expect(restart.calls, 0);
    expect((container.read(settingsProvider.notifier) as _Settings).saves, 1);
    expect(container.read(settingsProvider).hasPendingChanges, false);
    expect(find.byType(RestartOverlay), findsNothing);
  });

  for (final result in ['success', 'validation', 'failure']) {
    testWidgets('apply on exit handles $result without losing changes', (
      tester,
    ) async {
      var closes = 0;
      final restart = _Restart(fail: result == 'failure');
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        restart: restart,
        settings: _serverSettings().copyWith(
          stagedChanges: {'base_config.server.service_name': 'Listening room'},
          issues: result == 'validation'
              ? {
                  'base_config.server.service_name': [
                    const ConfigIssue(
                      path: 'base_config.server.service_name',
                      message: 'Choose a name',
                      severity: IssueSeverity.error,
                    ),
                  ],
                }
              : {},
        ),
      );
      await _screen(tester, container, onClose: () => closes++);
      await tester.tap(find.byKey(const ValueKey('settings-back')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('pending-changes-dialog-apply')),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      if (result == 'failure') {
        expect(find.text('Could not save settings'), findsOneWidget);
        await tester.tap(find.text('Dismiss'));
      }
      await tester.pumpAndSettle();
      expect(closes, result == 'success' ? 1 : 0);
      expect(
        container.read(settingsProvider).hasPendingChanges,
        result != 'success',
      );
      expect(restart.calls, result == 'validation' ? 0 : 1);
      // Held back, it shows what to put right.
      expect(
        find.byType(ConfigurationReviewScreen),
        result == 'validation' ? findsOneWidget : findsNothing,
      );
      expect(
        (container.read(settingsProvider.notifier) as _Settings).saves,
        result == 'success' ? 1 : 0,
      );
    });
  }

  testWidgets('leaving lists what is staged under where it lives', (
    tester,
  ) async {
    var closes = 0;
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
      settings: _serverSettings().copyWith(
        stagedChanges: {
          'base_config.server.service_name': 'Room',
          'input_modules.localfiles.region': 'GB',
        },
      ),
    );
    await _screen(tester, container, onClose: () => closes++);
    await tester.tap(find.byKey(const ValueKey('settings-back')));
    await tester.pumpAndSettle();
    final dialog = find.byType(KalinkaDialog);
    expect(
      find.descendant(
        of: dialog,
        matching: find.byIcon(Icons.warning_amber_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.text('Applying them restarts Kalinka and briefly stops the music.'),
      findsOneWidget,
    );
    final list = find.byKey(const ValueKey('pending-changes-list'));
    for (final row in ['Server · Service name', 'localfiles · Store region']) {
      expect(
        find.descendant(of: list, matching: find.text(row)),
        findsOneWidget,
      );
    }
    // Two choices, and no third way out but staying.
    expect(
      find.descendant(of: dialog, matching: find.byType(KalinkaButton)),
      findsNWidgets(2),
    );
    if (captures != null) {
      await _captureWindow(tester, '$captures/settings-leave-dialog.png');
    }
    await tester.tap(_dialogDiscard);
    await tester.pumpAndSettle();
    expect(closes, 1);
    expect(container.read(settingsProvider).hasPendingChanges, isFalse);
  });

  for (final (width, named) in [(900.0, true), (390.0, false), (320.0, true)]) {
    testWidgets('Revert and Apply lead the top bar, named: $named at $width', (
      tester,
    ) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        settings: _serverSettings().copyWith(
          stagedChanges: {'base_config.server.service_name': 'Room'},
        ),
      );
      await _screen(tester, container, size: Size(width, 850));
      await _tapTab(tester, PluginTab.server);
      final bar = find.byType(SettingsTopBar);
      Rect rectOf(Finder finder) =>
          tester.getRect(find.descendant(of: bar, matching: finder));
      final revert = rectOf(_revert);
      final apply = rectOf(_apply);
      final search = rectOf(find.byKey(const ValueKey('settings-search')));
      expect(
        search.right,
        width - browseToolbarPadding.right - browseToolbarStatusWidth,
      );
      expect(find.byKey(const ValueKey('expert-mode-toggle')), findsNothing);
      expect(revert.right, lessThanOrEqualTo(apply.left));
      expect(revert.top, greaterThanOrEqualTo(tester.getTopLeft(bar).dy));
      expect(revert.center.dy, apply.center.dy);
      if (width == 320) {
        expect(revert.top, greaterThanOrEqualTo(search.bottom));
        expect(apply.right, width - settingsFrameInset);
        expect(rectOf(find.text('1 change')).left, settingsFrameInset);
      } else {
        expect(apply.center.dy, search.center.dy);
      }
      final labels = [find.text('Revert'), find.text('Apply')];
      for (final label in labels) {
        expect(
          find.descendant(of: bar, matching: label),
          named ? findsOneWidget : findsNothing,
        );
      }
      expect(tester.takeException(), isNull);
      if (captures != null) {
        await _captureWindow(tester, '$captures/settings-top-bar-$width.png');
      }
    });
  }

  testWidgets(
    'beside the rail the toolbar keeps edits and Expert is last in the sidebar',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        settings: _serverSettings().copyWith(
          stagedChanges: {'base_config.server.service_name': 'Room'},
        ),
      );
      await _screen(
        tester,
        container,
        size: const Size(900, 850),
        showBack: false,
      );
      await _tapTab(tester, PluginTab.server);
      expect(find.byType(SettingsTopBar), findsOneWidget);
      final rail = find.byKey(const ValueKey('settings-sidebar'));
      final expert = find.byKey(const ValueKey('settings-nav-expert'));
      expect(tester.getRect(rail).contains(tester.getCenter(expert)), isTrue);
      expect(
        tester.getTopLeft(expert).dy,
        greaterThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('settings-nav-power')))
              .dy,
        ),
      );
      expect(
        tester
            .getRect(find.byType(SettingsTopBar))
            .contains(tester.getCenter(_apply)),
        isTrue,
      );
      if (captures != null) {
        await _captureWindow(tester, '$captures/settings-rail-tabs.png');
      }

      await tester.tap(_revert);
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).hasPendingChanges, isFalse);
      expect(_revert, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Expert filter and fields fit above a landscape keyboard', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = await _container(
      _Proxy({'enabled': true}),
      _CatalogApi(_catalog()),
      overrides: [
        serverExpertFieldsProvider.overrideWithValue(
          configurationFields(_serverSettings().schema).toList(),
        ),
      ],
    );
    await _screen(
      tester,
      container,
      size: const Size(375, 812),
      initial: SettingsDestination.expert,
    );
    if (captures != null) {
      await _captureWindow(tester, '$captures/expert-phone.png');
    }
    final filter = _onPage<ExpertSettingsScreen>(find.byType(TextField)).first;
    await tester.enterText(filter, 'auto power');
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    await tester.binding.setSurfaceSize(const Size(640, 320));
    tester.view.viewInsets = const FakeViewPadding(bottom: 216);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final field = tester.widget<TextField>(filter);
    expect(field.focusNode!.hasFocus, isTrue);
    expect(field.controller!.text, 'auto power');
    final list = _onPage<ExpertSettingsScreen>(find.byType(CustomScrollView));
    await tester.drag(list, const Offset(0, -90));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsToggle).hitTestable(), findsWidgets);
  });

  testWidgets('device automation is editable only in expert settings', (
    tester,
  ) async {
    final api = _CatalogApi(_catalog())
      ..failure = const PluginCatalogException('Catalog unavailable');
    final settings = _serverSettings();
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      api,
      settings: settings.copyWith(
        schema: PresentationSchema(
          schemaVersion: settings.schema!.schemaVersion,
          pages: settings.schema!.pages,
          expertFields: configurationFields(settings.schema).toList(),
        ),
      ),
    );
    await _screen(tester, container);
    await _tapTab(tester, PluginTab.server);
    expect(find.byTooltip('Edit server name'), findsOneWidget);
    expect(find.text('Future setting'), findsOneWidget);
    for (final label in [
      'DEVICE AUTOMATION',
      'Auto power on',
      'Auto power off',
      'Pause timeout',
    ]) {
      expect(find.text(label), findsNothing);
    }
    await tester.tap(find.byTooltip('Edit server name'));
    await tester.pumpAndSettle();
    final name = find.byKey(const ValueKey('server-name-input'));
    await tester.enterText(name, 'Listening room');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await _navigate(tester, 'expert');
    await tester.pumpAndSettle();
    await tester.enterText(
      _onPage<ExpertSettingsScreen>(find.byType(TextField)).first,
      'device_automation',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    for (final label in ['Auto power on', 'Auto power off', 'Pause timeout']) {
      expect(find.text(label), findsOneWidget);
    }
    final power = find.byKey(
      const ValueKey('base_config.device_automation.auto_power_on'),
    );
    await tester.ensureVisible(power);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: power, matching: find.byType(SettingsToggle)),
    );
    await tester.pumpAndSettle();
    final timeout = find.descendant(
      of: find.byKey(const ValueKey(ConfigurationSections.timeoutPath)),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(timeout);
    await tester.pumpAndSettle();
    await tester.enterText(timeout, '60');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await _navigate(tester, 'server');
    await tester.pumpAndSettle();
    expect(find.byType(ExpertSettingsScreen), findsNothing);
    expect(find.text('Auto power on'), findsNothing);
    expect(find.text('Pause timeout'), findsNothing);
    await _tapTab(tester, PluginTab.devices);
    await _tapTab(tester, PluginTab.server);
    expect(container.read(settingsProvider).stagedChanges, {
      'base_config.server.service_name': 'Listening room',
      'base_config.device_automation.auto_power_on': true,
      ConfigurationSections.timeoutPath: 60,
    });
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    if (find.byType(SettingsOverview).evaluate().isNotEmpty) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(find.text('Apply your changes?'), findsOneWidget);
    await tester.tap(_dialogDiscard);
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).hasPendingChanges, false);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the server name field draws what is typed in primary text', (
    tester,
  ) async {
    final api = _CatalogApi(_catalog())
      ..failure = const PluginCatalogException('Catalog unavailable');
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      api,
      settings: _serverSettings(),
    );
    await _screen(tester, container);
    await _tapTab(tester, PluginTab.server);
    await tester.tap(find.byTooltip('Edit server name'));
    await tester.pumpAndSettle();
    expect(
      fieldTextColor(tester, find.byKey(const ValueKey('server-name-input'))),
      KalinkaColors.textPrimary,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale) in [
    (const Size(375, 812), 1.0),
    (const Size(320, 850), 2.0),
    (const Size(812, 375), 1.0),
    (const Size(1024, 768), 1.0),
  ]) {
    testWidgets('Streamer fits $size at text scale $scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        settings: _serverSettings(details: true),
        box: FakeBox(),
      );
      await container
          .read(connectionSettingsProvider.notifier)
          .setDevice(
            'Listening room',
            'kalinka-long-server-address.local',
            8000,
          );
      await _screen(
        tester,
        container,
        size: size,
        scale: scale,
        disableAnimations: true,
      );
      for (final (destination, label) in [
        ('power', 'Power off streamer'),
        ('server', 'Automatic updates'),
        ('server', 'Server address'),
        ('server', 'Server version'),
        ('server', 'Listening room'),
      ]) {
        await _navigate(tester, destination);
        if (captures != null && label == 'Automatic updates') {
          await _captureWindow(
            tester,
            '$captures/general-${size.width.toInt()}.png',
          );
        }
        final visible = find.descendant(
          of: find.byType(ServerSettingsBody),
          matching: find.text(label),
        );
        await tester.ensureVisible(visible);
        await tester.pumpAndSettle();
        expect(visible.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      final summary = find.byKey(const ValueKey('server-summary'));
      final rename = find.descendant(
        of: summary,
        matching: find.widgetWithText(KalinkaButton, 'Rename'),
      );
      await tester.ensureVisible(rename);
      await tester.pumpAndSettle();
      final action = tester.getRect(rename);
      final status = tester.getRect(
        find.byKey(const ValueKey('settings-connection-status')),
      );
      expect(action.right, status.right - 16);
      final name = tester.getRect(find.text('Listening room'));
      final address = tester.getRect(find.text('Server address'));
      expect(name.left, address.left);
      if (scale == 1) {
        expect(action.top, tester.getRect(summary).top + 16);
        expect(action.top, name.top);
        expect(name.right, lessThan(action.left));
      } else {
        expect(action.top, greaterThan(name.bottom));
      }
      expect(action.bottom, lessThan(address.top));
      final heading = tester.getRect(find.text('Streamer details'));
      expect(
        heading.left - tester.getRect(find.byType(SettingsTopBar)).left,
        size.width - status.right,
      );
      expect(
        tester.widget<KalinkaButton>(rename).variant,
        KalinkaButtonVariant.neutral,
      );
      await tester.tap(rename);
      await tester.pumpAndSettle();
      tester.view.viewInsets = FakeViewPadding(
        bottom: size.height < 500 ? 140 : 300,
      );
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final nameInput = find.byKey(const ValueKey('server-name-input'));
      await tester.ensureVisible(nameInput);
      await tester.pumpAndSettle();
      expect(nameInput.hitTestable(), findsOneWidget);
      await tester.enterText(nameInput, 'Living room');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Done').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        container
            .read(settingsProvider)
            .stagedChanges[ConfigurationSections.namePath],
        'Living room',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Streamer support rows lead with their icons, and expert swaps the body',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        settings: _serverSettings(),
      );
      await _screen(tester, container);
      for (final (destination, label, icon) in [
        ('power', 'Restart Kalinka', Icons.restart_alt),
        ('server', 'Download server logs', Icons.description_outlined),
      ]) {
        await _navigate(tester, destination);
        expect(find.text('Now-playing display'), findsNothing);
        final text = find.text(label);
        final row = find.ancestor(
          of: text,
          matching: find.byType(SettingsActionRow),
        );
        final leading = find.descendant(of: row, matching: find.byIcon(icon));
        expect(
          tester.getRect(leading).right,
          lessThan(tester.getRect(text).left),
        );
        expect(
          find.descendant(of: row, matching: find.byIcon(Icons.chevron_right)),
          findsNothing,
        );
      }
      // Expert swaps the tab's body for the flat list, and back.
      await _navigate(tester, 'expert');
      await tester.pumpAndSettle();
      expect(find.byType(ExpertSettingsScreen), findsOneWidget);
      expect(find.byType(ServerSettingsBody), findsNothing);
      await _navigate(tester, 'server');
      await tester.pumpAndSettle();
      expect(find.byType(ServerSettingsBody), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the exit question stays usable with large text on a narrow screen',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        settings: _serverSettings(),
      );
      await _screen(
        tester,
        container,
        size: const Size(320, 850),
        scale: 1.8,
        onClose: () {},
      );
      container
          .read(settingsProvider.notifier)
          .stageChange('base_config.server.service_name', 'Listening room');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-back')));
      await tester.pumpAndSettle();
      expect(find.text('Apply your changes?'), findsOneWidget);
      await _stay(tester);
      expect(container.read(settingsProvider).hasPendingChanges, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('catalog uses the actual settings row and input typography', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SettingsRow(
            label: 'Setting label',
            sublabel: 'Setting explanation',
            isVertical: true,
            control: SettingsTextInput(
              value: 'Setting value',
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    final labelStyle = tester.widget<Text>(find.text('Setting label')).style;
    final explanationStyle = tester
        .widget<InlineMarkdown>(find.byType(InlineMarkdown))
        .style;

    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
    );
    await _screen(tester, container);
    final tabStyle = tester.widget<Text>(find.text('Music sources')).style!;
    expect(tabStyle, KalinkaTextStyles.settingsPageTitle);
    expect(
      _headingSpans(tester, 'More sources').first.style,
      KalinkaTextStyles.settingsHeading,
    );
    final row = find.byKey(const ValueKey('plugin-jamendo'));
    final text = tester
        .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
        .toList();
    expect(text[0].style, labelStyle);
    expect(text[1].style, explanationStyle);
    expect(
      text[2].style,
      explanationStyle!.copyWith(color: KalinkaColors.textMuted),
    );
    await _about(tester, 'jamendo');
    expect(
      tester.widget<Text>(find.text('Created by')).style,
      explanationStyle,
    );
    expect(
      tester.widget<Text>(find.text('Managed with Kalinka Player')).style,
      labelStyle!.copyWith(color: KalinkaColors.textPrimary),
    );
    expect(
      _onPage<PluginAboutScreen>(find.text('Included with Kalinka Player')),
      findsOneWidget,
    );
    expect(find.text('Included with Kalinka'), findsNothing);
    expect(find.text('Managed with Kalinka'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'active settings tab stays visible when resizing to phone width',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
      );
      await _screen(tester, container, size: const Size(900, 850));
      await _tapTab(tester, PluginTab.server);
      await tester.binding.setSurfaceSize(const Size(375, 812));
      await tester.pumpAndSettle();
      _expectTab(tester, PluginTab.server);
      expect(find.byKey(const ValueKey('settings-sidebar')), findsNothing);
      expect(
        find.byKey(const ValueKey('settings-sections')).hitTestable(),
        findsOneWidget,
      );
      await _tapTab(tester, PluginTab.devices);
      _expectTab(tester, PluginTab.devices);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the sidebar follows the active settings section', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
    );
    await _screen(tester, container, size: const Size(1000, 920));
    _expectTab(tester, PluginTab.sources);
    expect(find.byType(ChoiceChip), findsNothing);
    final sidebar = tester.getRect(
      find.byKey(const ValueKey('settings-sidebar')),
    );
    expect(sidebar.right, tester.getTopLeft(find.byType(SettingsTopBar)).dx);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('settings-nav-sources'))).dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('settings-nav-devices')))
            .dy,
      ),
    );
    for (final tab in [
      PluginTab.devices,
      PluginTab.server,
      PluginTab.sources,
      PluginTab.sources,
    ]) {
      await _tapTab(tester, tab);
      _expectTab(tester, tab);
      final description = find.byKey(const ValueKey('catalog-description'));
      if (tab == PluginTab.devices) {
        expect(
          tester
              .widget<Text>(
                find.descendant(of: description, matching: find.byType(Text)),
              )
              .data,
          'Let Kalinka adjust your amplifier’s volume and switch inputs.',
        );
      } else {
        expect(description, findsNothing);
      }
      expect(find.byType(PageBanner), findsNothing);
      expect(
        find.byKey(const ValueKey('settings-nav-devices')),
        findsOneWidget,
      );
      expect(find.text('Settings'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'installed plugins come first, then the rest, counted, in either tab',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        live: _Live(
          ModulesAndDevices(
            inputModules: [
              _module('upnp'),
              // Switched off is still installed.
              _module('jamendo', enabled: false, state: 'disabled'),
              _module('localfiles'),
            ],
            devices: [_module('musiccast')],
          ),
        ),
        settings: _settingsWith({'jamendo': false}),
      );
      await _screen(tester, container, size: const Size(400, 1400));
      // Official and stable first within each, else as the catalog lists
      // them.
      expect(_listed(tester), [
        'jamendo',
        'localfiles',
        'upnp',
        'qobuz',
        'spotify',
      ]);
      expect(find.text('Your sources · 3'), findsOneWidget);
      expect(find.text('More sources · 2'), findsOneWidget);
      expect(find.bySemanticsLabel('Your sources, 3'), findsOneWidget);
      expect(find.bySemanticsLabel('More sources, 2'), findsOneWidget);
      expect(
        _headingSpans(tester, 'Your sources · 3').last.style!.color,
        KalinkaColors.textMuted,
      );
      expect(
        tester.getRect(find.textContaining('More sources')).top,
        greaterThan(
          tester.getRect(find.byKey(const ValueKey('entry-upnp'))).bottom,
        ),
      );
      // The two sections stand further apart than rows do.
      final gap =
          tester.getRect(find.textContaining('More sources')).top -
          tester.getRect(find.byKey(const ValueKey('entry-upnp'))).bottom;
      expect(gap, greaterThanOrEqualTo(32));
      // With installation unavailable, all rows point to a detail page.
      for (final id in ['jamendo', 'localfiles', 'upnp', 'qobuz', 'spotify']) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('entry-$id')),
            matching: find.byIcon(Icons.chevron_right),
          ),
          findsOneWidget,
        );
      }

      await _tapTab(tester, PluginTab.devices);
      expect(_listed(tester), ['musiccast', 'dummydevice']);
      expect(find.bySemanticsLabel('Your controls, 1'), findsOneWidget);
      expect(find.bySemanticsLabel('More controls, 1'), findsOneWidget);
      // It comes with the server, so there is nothing to install.
      expect(_statusOf(tester, 'dummydevice'), 'Included with Kalinka Player');
      expect(
        find.byKey(const ValueKey('plugin-install-dummydevice')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('source and HiFi rows align status just before the chevron', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true, 'installation': true}),
      _CatalogApi(_catalog()),
      live: _Live(
        ModulesAndDevices(
          inputModules: [
            _module('localfiles'),
            _module('jamendo', enabled: false, state: 'disabled'),
          ],
          devices: [
            _module('musiccast'),
            _module('dummydevice', enabled: false, state: 'disabled'),
          ],
        ),
      ),
    );
    await _screen(tester, container, size: const Size(1250, 1000));
    void check(String first, String second) {
      double statusRight(String id) {
        final row = find.byKey(ValueKey('plugin-$id'));
        Rect rect(String key) => tester.getRect(
          find.descendant(of: row, matching: find.byKey(ValueKey(key))),
        );
        final badge = rect('plugin-badge');
        final chevron = rect('plugin-chevron');
        expect(chevron.left - badge.right, closeTo(6, .1));
        expect(badge.center.dy, closeTo(chevron.center.dy, .1));
        expect(badge.left, greaterThan(tester.getCenter(row).dx));
        return badge.right;
      }

      expect(statusRight(first), closeTo(statusRight(second), .1));
    }

    check('localfiles', 'jamendo');
    await _tapTab(tester, PluginTab.devices);
    check('musiccast', 'dummydevice');
  });

  testWidgets('badges and what a plugin does come from the catalog', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
      live: _Live(
        ModulesAndDevices(
          inputModules: [_module('localfiles', summary: '2 folders connected')],
          devices: [],
        ),
      ),
      name: 'Living room',
    );
    await _screen(tester, container, size: const Size(900, 1400));
    Finder inRow(String id, Finder matching) => find.descendant(
      of: find.byKey(ValueKey('plugin-$id')),
      matching: matching,
    );

    expect(inRow('localfiles', find.text('Folders & NAS')), findsOneWidget);
    expect(
      inRow(
        'localfiles',
        find.text('Music from USB drives, this device or network storage.'),
      ),
      findsOneWidget,
    );
    // Its state as its badge words it, then the module's own words.
    expect(_badgeOf(tester, 'localfiles')!.label, 'READY');
    expect(_badgeOf(tester, 'localfiles')!.color, KalinkaColors.statusOnline);
    expect(_statusOf(tester, 'localfiles'), '2 folders connected');
    expect(
      find.bySemanticsLabel(
        RegExp(r'^Folders & NAS\. Ready\. 2 folders connected$'),
      ),
      findsOneWidget,
    );
    expect(
      inRow(
        'upnp',
        find.text('Send music to Living room from compatible apps.'),
      ),
      findsOneWidget,
    );
    // Publisher and maturity are separate facts; a plugin may carry both.
    expect(inRow('qobuz', find.text('Unofficial')), findsOneWidget);
    expect(inRow('qobuz', find.text('Experimental')), findsOneWidget);
    expect(inRow('upnp', find.text('Unofficial')), findsOneWidget);
    expect(inRow('upnp', find.text('Experimental')), findsNothing);
    expect(inRow('jamendo', find.text('Unofficial')), findsNothing);
    final experimental = tester.widget<Text>(
      inRow('qobuz', find.text('Experimental')),
    );
    expect(experimental.style!.color, KalinkaColors.statusPendingLight);
    final unofficial = tester.widget<Text>(
      inRow('qobuz', find.text('Unofficial')),
    );
    expect(unofficial.style!.color, KalinkaColors.textSecondary);

    expect(inRow('qobuz', find.text('Browse in Kalinka')), findsNothing);
    expect(inRow('qobuz', find.text('Play from another app')), findsNothing);
    expect(
      find.bySemanticsLabel('Qobuz. Unofficial. Experimental'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'only wide catalog rows show publisher and maturity by the name',
    (tester) async {
      final api = _CatalogApi(_catalog());
      final container = await _container(
        _Proxy({
          'enabled': true,
          'catalog_browsing': true,
          'installation': true,
        }),
        api,
        live: _Live(
          ModulesAndDevices(inputModules: [_module('upnp')], devices: []),
        ),
      );
      await _screen(tester, container, size: const Size(1024, 600));
      final row = find.byKey(const ValueKey('plugin-qobuz'));
      final name = find.descendant(of: row, matching: find.text('Qobuz'));
      final install = find.byKey(const ValueKey('plugin-install-qobuz'));
      for (final (size, wide) in const [
        (Size(1024, 600), true),
        (Size(425, 944), false),
        (Size(375, 812), false),
        (Size(812, 375), false),
        (Size(1180, 830), true),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpAndSettle();
        expect(_badgeOf(tester, 'upnp')!.label, 'READY');
        await Scrollable.ensureVisible(tester.element(row), alignment: .6);
        await tester.pumpAndSettle();
        expect(install.hitTestable(), findsOneWidget);
        expect(tester.getCenter(install).dy, tester.getCenter(row).dy);
        if (!wide) {
          expect(find.text('Unofficial'), findsNothing);
          expect(find.text('Experimental'), findsNothing);
          expect(tester.getSemantics(row).label, 'Qobuz');
        } else {
          for (final label in ['Unofficial', 'Experimental']) {
            final tag = find.descendant(of: row, matching: find.text(label));
            expect(
              tester.getCenter(tag).dy,
              closeTo(tester.getCenter(name).dy, 1),
            );
            expect(
              tester.getRect(tag).left,
              greaterThan(tester.getRect(name).right),
            );
            expect(
              tester.getRect(tag).right,
              lessThan(tester.getRect(install).left),
            );
          }
        }
        if (captures != null) {
          await _captureWindow(
            tester,
            '$captures/plugin-rows-${size.width.toInt()}.png',
          );
        }
      }
      await tester.tap(
        find.descendant(of: row, matching: find.text('Experimental')),
        kind: ui.PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.byType(PluginAboutScreen), findsOneWidget);
      await tester.binding.setSurfaceSize(const Size(375, 812));
      await tester.pumpAndSettle();
      expect(find.text('Unofficial · Experimental'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings-back')));
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(name)).hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(PluginAboutScreen), findsOneWidget);
      expect(api.runs, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a row not yet installed is one target, Install apart', (
    tester,
  ) async {
    final api = _CatalogApi(_catalog());
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true, 'installation': true}),
      api,
    );
    await _screen(tester, container, size: const Size(400, 1400));
    final row = find.byKey(const ValueKey('entry-qobuz'));
    final install = find.byKey(const ValueKey('plugin-install-qobuz'));
    final ink = tester.getRect(
      find.descendant(of: row, matching: find.byType(InkWell)).first,
    );
    expect(ink.left, tester.getRect(row).left);
    expect(ink.right, tester.getRect(row).right);
    expect(ink.contains(tester.getRect(install).center), isTrue);
    expect(
      find.descendant(of: row, matching: find.byIcon(Icons.chevron_right)),
      findsNothing,
    );
    // The name still opens About when the row ends with Install.
    await tester.tap(find.descendant(of: row, matching: find.text('Qobuz')));
    await tester.pumpAndSettle();
    expect(find.byType(PluginAboutScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // Install installs, and opens nothing.
    await tester.tap(install);
    await tester.pumpAndSettle();
    expect(api.runs, [('qobuz', PluginOperation.install)]);
    expect(find.byType(PluginAboutScreen), findsNothing);
    // Its own button, within the row's.
    expect(
      tester.getSemantics(install),
      isSemantics(isButton: true, label: 'Install'),
    );
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('pulling the list down rereads the catalog', (tester) async {
    final api = _CatalogApi(_catalog());
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      api,
    );
    await _screen(tester, container);
    expect(find.byKey(const ValueKey('catalog-reload')), findsNothing);
    await tester.fling(
      find.byKey(const ValueKey('catalog-scroll')),
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();
    expect(api.reads, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a catalog the server cannot read offers Try again', (
    tester,
  ) async {
    final api = _CatalogApi(_catalog())
      ..failure = const PluginCatalogException('The feed is down.');
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      api,
    );
    await _screen(tester, container);
    expect(find.text('The feed is down.'), findsOneWidget);
    api.failure = null;
    await tester.tap(find.byKey(const ValueKey('catalog-retry')));
    await tester.pumpAndSettle();
    expect(api.reads, 2);
    expect(find.text('The feed is down.'), findsNothing);
    expect(find.byKey(const ValueKey('plugin-jamendo')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'title bar shows Configuration, the streamer and its connection',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        name: 'Living room',
      );
      await _screen(tester, container);
      expect(find.byIcon(Icons.more_vert), findsNothing);
      expect(find.byTooltip('Catalog options'), findsNothing);
      final back = tester.widget<Icon>(find.byIcon(Icons.arrow_back));
      expect(back.size, 22);
      expect(
        IconTheme.of(tester.element(find.byIcon(Icons.arrow_back))).color,
        KalinkaColors.textPrimary,
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('settings-back'))),
        const Size(48, 48),
      );
      // The Settings menu stays sans serif above the page title.
      final bar = find.byType(SettingsTopBar);
      final title = tester.widget<Text>(
        find.descendant(of: bar, matching: find.text('Settings')),
      );
      expect(title.style!.fontFamily, KalinkaFonts.sansFamily);
      expect(title.style!.fontSize, KalinkaTextStyles.trayRowSublabel.fontSize);
      expect(tester.getSize(bar).height, kKalinkaTopBarHeight);
      expect(find.byType(BreadcrumbCrumb), findsNothing);
      expect(
        find.descendant(of: bar, matching: find.text('Living room')),
        findsNothing,
      );
      expect(
        tester.getSize(
          find.byKey(const ValueKey('settings-connection-status')),
        ),
        const Size(8, 8),
      );
      expect(find.byKey(const ValueKey('catalog-description')), findsNothing);
      expect(find.byType(PageBanner), findsNothing);
      expect(find.text('Music sources'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      expect(
        tester.getRect(find.text('More sources · 5')).top -
            tester.getRect(bar).bottom,
        24,
      );
      expect(find.byKey(const ValueKey('catalog-art')), findsNothing);
      for (final (status, color, label) in [
        (
          ConnectionStatus.connected,
          KalinkaColors.statusOnline,
          'Server online',
        ),
        (
          ConnectionStatus.reconnecting,
          KalinkaColors.statusPending,
          'Reconnecting',
        ),
        (
          ConnectionStatus.offline,
          KalinkaColors.statusOffline,
          'Server offline',
        ),
        (
          ConnectionStatus.connecting,
          KalinkaColors.statusPending,
          'Connecting',
        ),
        (ConnectionStatus.none, KalinkaColors.textMuted, 'Not connected'),
        (
          ConnectionStatus.connected,
          KalinkaColors.statusOnline,
          'Server online',
        ),
      ]) {
        (container.read(connectionStateProvider.notifier) as _Connected)
            .setStatus(status);
        // Reconnecting deliberately has a continuously pulsing banner.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final dot = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey('settings-connection-status')),
        );
        expect((dot.decoration as BoxDecoration).color, color);
        expect(findTooltip(label), findsOneWidget);
        expect(find.bySemanticsLabel('Living room, $label'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final (size, appWidth, scale) in [
    (const Size(375, 730), 375.0, 1.0),
    (const Size(390, 730), 390.0, 1.0),
    (const Size(812, 375), 812.0, 1.0),
    (const Size(483, 619), 1024.0, 1.0),
    (const Size(320, 640), 320.0, 1.8),
    (const Size(320, 640), 320.0, 2.0),
    (const Size(483, 619), 1024.0, 1.8),
  ]) {
    testWidgets('description scrolls under a fixed breadcrumb menu at $size, '
        'text scale $scale', (tester) async {
      final captureKey = GlobalKey();
      final catalog = PluginCatalog(
        status: 'available',
        plugins: [
          ..._catalog().plugins,
          // Enough controls to exercise scrolling even on the wider panel.
          for (var i = 0; i < 4; i++)
            CatalogPlugin.fromJson({
              'id': 'amplifier_$i',
              'name': 'Amplifier $i',
              'description': 'Control a compatible amplifier.',
              'type': 'output_device',
              'tier': 'official',
              'maturity': 'stable',
              'delivery': 'bundle',
            }),
        ],
      );
      final container = await _container(
        _Proxy({
            'enabled': true,
            'catalog_browsing': true,
            'update_checks': true,
            'installation': true,
          })
          ..updateInfo = {
            'current_version': '5.5.0',
            'latest_version': '5.6.0',
            'update_available': true,
            'upgrade_supported': true,
          },
        _CatalogApi(catalog)
          ..available = const [
            PluginUpdate(pluginId: 'spotify', version: '0.4.0'),
            PluginUpdate(pluginId: 'musiccast', version: '1.1.0'),
          ],
        live: _Live(
          ModulesAndDevices(
            inputModules: [_module('spotify')],
            devices: [_module('musiccast')],
          ),
        ),
        name: 'A streamer with a long name',
        settings: _serverSettings(details: true),
      );
      await _screen(
        tester,
        container,
        size: size,
        appWidth: appWidth,
        scale: scale,
        disableAnimations: scale > 1,
        captureKey: captureKey,
      );
      expect(find.byKey(const ValueKey('catalog-description')), findsNothing);
      await _tapTab(tester, PluginTab.devices);
      final description = find.byKey(const ValueKey('catalog-description'));
      final tabs = find.byKey(const ValueKey('settings-sections'));
      final viewport = tester.getRect(
        find.byKey(const ValueKey('catalog-scroll')),
      );
      final bar = tester.getRect(find.byType(SettingsTopBar));
      final scroll = tester
          .widget<CustomScrollView>(
            find.byKey(const ValueKey('catalog-scroll')),
          )
          .controller!;
      expect(bar.bottom, viewport.top);
      expect(tester.getRect(description).top, viewport.top);
      expect(find.byType(PageBanner), findsNothing);
      final descriptionText = tester.widget<Text>(
        find.descendant(of: description, matching: find.byType(Text)),
      );
      expect(descriptionText.maxLines, isNull);
      expect(descriptionText.softWrap, isTrue);
      expect(descriptionText.overflow, TextOverflow.clip);
      expect(tester.getSize(description).width, lessThanOrEqualTo(size.width));
      final resting = tester.getRect(tabs);
      for (final tab in PluginTab.values) {
        await _tapTab(tester, tab);
        _expectTab(tester, tab);
        expect(tabs.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (captures != null) {
          await tester.runAsync(() async {
            final image =
                await (captureKey.currentContext!.findRenderObject()
                        as RenderRepaintBoundary)
                    .toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final file = File(
              '$captures/settings-tabs-${size.width}-${size.height}-$scale-${tab.name}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
      }
      await _tapTab(tester, PluginTab.devices);
      for (var pass = 0; pass < 2; pass++) {
        scroll.jumpTo(tester.getSize(description).height + 200);
        await tester.pumpAndSettle();
        expect(description.hitTestable(), findsNothing);
        expect(tester.getRect(tabs).top, resting.top);
        expect(tester.getRect(find.byType(SettingsTopBar)), bar);
        for (final key in ['settings-back', 'settings-sections']) {
          expect(find.byKey(ValueKey(key)).hitTestable(), findsOneWidget);
        }
        expect(findTooltip('Server online').hitTestable(), findsOneWidget);
        scroll.jumpTo(0);
        await tester.pumpAndSettle();
        expect(tester.getRect(tabs), resting);
        expect(find.byKey(const ValueKey('catalog-art')), findsNothing);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    });
  }

  for (final (capabilities, notice) in [
    (<String, dynamic>{}, 'does not offer the plugin catalog'),
    (
      {'enabled': true, 'catalog_browsing': false},
      'does not offer the plugin catalog',
    ),
    (
      {'enabled': false, 'catalog_browsing': true},
      'plugin catalog is turned off on this server',
    ),
  ]) {
    testWidgets('the catalog stays hidden unless the server lists it: '
        '$capabilities', (tester) async {
      final api = _CatalogApi(_catalog());
      final container = await _container(_Proxy(capabilities), api);
      await _screen(tester, container);
      expect(find.textContaining(notice), findsOneWidget);
      expect(api.reads, 0);
      expect(
        (await container.read(pluginCatalogProvider.future)).status,
        'disabled',
      );
      expect(api.reads, 0);
    });
  }

  testWidgets('opening Configuration re-checks for a release', (tester) async {
    final proxy = _Proxy({'enabled': true, 'catalog_browsing': true});
    final container = await _container(proxy, _CatalogApi(_catalog()));
    // Watched as the update banner watches it, so the refresh on open must
    // not rebuild the scope mid-build.
    final subscription = container.listen(serverUpdateProvider, (_, _) {});
    addTearDown(subscription.close);
    await container.read(serverUpdateProvider.future);
    expect(proxy.updateChecks, 1);

    await _screen(tester, container);
    await container.read(serverUpdateProvider.future);
    expect(proxy.updateChecks, 2);
    expect(tester.takeException(), isNull);
  });

  test(
    'disconnect revokes access and a late catalog response cannot reopen it',
    () async {
      final api = _CatalogApi(_catalog())..pending = Completer<PluginCatalog>();
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        api,
      );
      final subscription = container.listen(
        pluginCatalogProvider,
        (_, next) {},
      );
      addTearDown(subscription.close);
      await container.read(serverInfoProvider.future);
      await Future<void>.delayed(Duration.zero);
      (container.read(connectionStateProvider.notifier) as _Connected)
          .setStatus(ConnectionStatus.offline);
      expect(container.read(pluginCatalogAvailableProvider), false);
      api.pending!.complete(_catalog());
      expect(
        (await container.read(pluginCatalogProvider.future)).status,
        'disabled',
      );
    },
  );

  testWidgets(
    'a row opens a page rather than unfolding, and nothing installs from a URL',
    (tester) async {
      final api = _CatalogApi(_catalog());
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        api,
        live: _Live(
          ModulesAndDevices(inputModules: [_module('localfiles')], devices: []),
        ),
        settings: _settingsWith({'localfiles': true}),
      );
      await _screen(tester, container);
      expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
      expect(find.text('Manage folders'), findsNothing);
      expect(find.text('Settings'), findsWidgets);
      expect(find.text('Browse other plugins'), findsNothing);
      await _open(tester, 'localfiles');
      expect(find.byType(PluginSettingsScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _open(tester, 'qobuz');
      expect(find.byType(PluginAboutScreen), findsOneWidget);
      expect(find.byType(PluginSettingsScreen), findsNothing);
      expect(find.text('Install from URL'), findsNothing);
      expect(api.reads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the same server at another of its addresses keeps its tab', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
      settings: _serverSettings(details: true),
      box: FakeBox(),
    );
    await container
        .read(connectionSettingsProvider.notifier)
        .setDevice('RPi 4B', '192.168.1.42', 8000);
    await _screen(tester, container, size: const Size(400, 700));
    await _tapTab(tester, PluginTab.server);
    expect(find.text('http://192.168.1.42:8000').hitTestable(), findsOneWidget);

    await container
        .read(connectionSettingsProvider.notifier)
        .moveTo('192.168.1.43', 8000);
    await tester.pumpAndSettle();
    expect(find.text('http://192.168.1.43:8000').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching to a server without the catalog revokes browsing', (
    tester,
  ) async {
    final api = _CatalogApi(_catalog());
    final other = _Proxy({});
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      api,
      otherServer: other,
    );
    await _screen(tester, container);
    container
        .read(connectionSettingsProvider.notifier)
        .setDeviceEphemeral('Other server', 'other', 8080);
    expect(container.read(pluginCatalogAvailableProvider), false);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('does not offer the plugin catalog'),
      findsOneWidget,
    );
    expect(find.byType(PluginRow), findsNothing);
    // The new streamer's name, at once.
    expect(
      find.descendant(
        of: find.byType(SettingsTopBar),
        matching: find.text('Other server'),
      ),
      findsNothing,
    );
    expect(other.reads, 1);
    expect(api.reads, 1);
    expect(tester.takeException(), isNull);
  });

  for (final bottomInset in [0.0, 34.0]) {
    testWidgets(
      'Configuration pages leave the mini-player usable with inset $bottomInset',
      (tester) async {
        final container = await _container(
          _Proxy({'enabled': true, 'catalog_browsing': true}),
          _CatalogApi(_catalog()),
          player: true,
          settings: _serverSettings(),
          live: _Live(
            ModulesAndDevices(
              inputModules: [_module('localfiles')],
              devices: [],
            ),
          ),
        );
        await tester.binding.setSurfaceSize(const Size(480, 850));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(480, 850),
                  padding: EdgeInsets.only(top: 24, bottom: bottomInset),
                  viewPadding: EdgeInsets.only(top: 24, bottom: bottomInset),
                ),
                child: const MusicPlayerScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final miniPlayer = find.byType(MiniPlayer);
        final playerRect = tester.getRect(miniPlayer);
        final playerState = tester.state(miniPlayer);
        expect(playerRect.bottom, 850);

        void expectAbovePlayer(Finder page) {
          expect(tester.getRect(page).bottom, playerRect.top);
          expect(tester.getRect(miniPlayer), playerRect);
          expect(tester.state(miniPlayer), same(playerState));
          expect(miniPlayer.hitTestable(), findsOneWidget);
          expect(MediaQuery.of(tester.element(page)).padding.bottom, 0);
          expect(tester.takeException(), isNull);
        }

        await tester.tap(find.byType(ServerChip));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Settings').hitTestable());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 160));
        expectAbovePlayer(find.byType(PluginCatalogScreen));
        await tester.pumpAndSettle();
        expectAbovePlayer(find.byType(PluginCatalogScreen));

        await _open(tester, 'localfiles');
        expectAbovePlayer(find.byType(PluginSettingsScreen));
        container
            .read(settingsProvider.notifier)
            .stageChange('input_modules.localfiles.region', 'gb');
        await tester.pumpAndSettle();
        // Revert and Apply ride in the page's own top bar; nothing is laid
        // between the page and the player.
        expect(_revert, findsOneWidget);
        expectAbovePlayer(find.byType(PluginSettingsScreen));
        await _about(tester, 'localfiles');
        expect(_revert, findsOneWidget);
        expectAbovePlayer(find.byType(PluginAboutScreen));
        await tester.tap(_revert);
        await tester.pumpAndSettle();
        expect(container.read(settingsProvider).hasPendingChanges, isFalse);
        expectAbovePlayer(find.byType(PluginAboutScreen));

        // Playback can be opened without losing the current configuration page.
        await tester.tap(miniPlayer);
        await tester.pumpAndSettle();
        expect(find.byType(NowPlayingContent), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(NowPlayingContent), findsNothing);
        expectAbovePlayer(find.byType(PluginAboutScreen));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        await _navigate(tester, 'server');
        final logs = find.text('Download server logs');
        await tester.ensureVisible(logs);
        await tester.pumpAndSettle();
        await tester.tap(logs);
        await tester.pumpAndSettle();
        expect(find.byType(LogExportDialog), findsOneWidget);
        expect(find.byType(ServerSettingsBody), findsOneWidget);
        expect(tester.getRect(miniPlayer), playerRect);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(LogExportDialog), findsNothing);
        expect(logs.hitTestable(), findsOneWidget);

        container
            .read(rendererSettingsRouteProvider.notifier)
            .open('living-room', 'Living Room');
        await tester.pumpAndSettle();
        expectAbovePlayer(find.byType(RendererSettingsScreen));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expectAbovePlayer(find.byType(PluginCatalogScreen));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(SettingsOverview), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(PluginCatalogScreen), findsNothing);
        expect(tester.getRect(miniPlayer), playerRect);
        expect(miniPlayer.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'player catalog keeps an open page across resize and Back closes it first',
    (tester) async {
      final api = _CatalogApi(_catalog());
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        api,
        player: true,
      );
      await tester.binding.setSurfaceSize(const Size(400, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const MusicPlayerScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ServerChip));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings').hitTestable());
      await tester.pumpAndSettle();
      await _open(tester, 'jamendo');
      final panel = tester.state(find.byType(PluginCatalogScreen));
      for (final size in [const Size(1280, 850), const Size(400, 850)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pump();
        // Existing outgoing player layout can overflow for one resize frame
        // with test fonts, as in settings_panel_resize_test.dart.
        final exception = tester.takeException();
        if (exception != null) {
          expect('$exception', contains('RenderFlex overflowed'));
        }
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(PluginCatalogScreen)), same(panel));
        expect(find.byType(PluginAboutScreen), findsOneWidget);
        if (size.width == 400) {
          final miniPlayer = find.byType(MiniPlayer);
          expect(miniPlayer.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(find.byType(PluginAboutScreen)).bottom,
            tester.getRect(miniPlayer).top,
          );
        }
        expect(tester.takeException(), isNull);
      }
      expect(api.reads, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PluginAboutScreen), findsNothing);
      expect(find.byType(PluginCatalogScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsOverview), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PluginCatalogScreen), findsNothing);
      expect(find.byType(MusicPlayerScreen), findsOneWidget);
      // The Settings-style arrow must dismiss the same panel as system Back.
      await tester.tap(find.byType(ServerChip));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-back')));
      await tester.pumpAndSettle();
      expect(find.byType(PluginCatalogScreen), findsNothing);
      expect(find.byType(MusicPlayerScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('device control lists device plugins with their model scope', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
    );
    await _screen(tester, container);
    await _tapTab(tester, PluginTab.devices);
    expect(find.byKey(const ValueKey('plugin-jamendo')), findsNothing);
    expect(find.byKey(const ValueKey('plugin-musiccast')), findsOneWidget);
    expect(find.byKey(const ValueKey('plugin-dummydevice')), findsOneWidget);
    await _about(tester, 'musiccast');
    expect(find.text('Supported models'), findsOneWidget);
    expect(find.text('Supported families'), findsOneWidget);
    expect(find.text('Controls and limitations'), findsOneWidget);
    expect(
      find.text('Yamaha MusicCast / Yamaha Extended Control'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(320, 640), const Size(640, 800)]) {
    testWidgets('narrow and tablet panes handle large text at $size', (
      tester,
    ) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        live: _Live(
          ModulesAndDevices(
            inputModules: [
              _module('localfiles', summary: '2 folders connected'),
              _module('upnp'),
            ],
            devices: [],
          ),
        ),
        settings: _settingsWith({'localfiles': true, 'upnp': true}),
        name: 'Living room',
      );
      await _screen(tester, container, size: size, scale: 1.8);
      // Chevrons line up at the edge; Install stays on screen and easy to
      // hit.
      final chevrons = <Rect>[];
      for (final id in ['localfiles', 'upnp', 'qobuz']) {
        final chevron = find.descendant(
          of: find.byKey(ValueKey('entry-$id')),
          matching: find.byIcon(Icons.chevron_right),
        );
        await tester.scrollUntilVisible(chevron, 150, scrollable: _scrollable);
        await tester.pumpAndSettle();
        chevrons.add(tester.getRect(chevron));
      }
      expect(chevrons[0].right, chevrons[1].right);
      expect(chevrons[0].right, chevrons[2].right);
      expect(chevrons[0].right, lessThanOrEqualTo(size.width));
      final install = find.byKey(const ValueKey('plugin-install-qobuz'));
      await tester.scrollUntilVisible(install, 150, scrollable: _scrollable);
      await tester.pumpAndSettle();
      expect(tester.getRect(install).right, lessThanOrEqualTo(size.width));
      expect(tester.getSize(install).height, greaterThanOrEqualTo(40));
      await _open(tester, 'localfiles');
      expect(find.byType(PluginSettingsScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _about(tester, 'jamendo');
      expect(
        find.byKey(
          const ValueKey('plugin-details-jamendo'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('stale feed stays visible with a warning', (tester) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog(status: 'stale')),
    );
    await _screen(tester, container);
    expect(find.textContaining('Showing a cached catalog'), findsOneWidget);
    expect(find.byKey(const ValueKey('plugin-jamendo')), findsOneWidget);
  });

  for (final (status, heading, detail) in [
    (
      'metadata_compatible',
      'Requirements met',
      'Version 5.0.1 (stable) matches this server.',
    ),
    ('blocked', 'Requirements not met', 'SDK 1.0 does not meet >=2.'),
    (
      'unknown_future_status',
      'Requirements not checked',
      'has not reported a compatibility check',
    ),
    (
      'missing',
      'Requirements not checked',
      'has not reported a compatibility check',
    ),
  ]) {
    testWidgets(
      'shows server compatibility $status without install permission',
      (tester) async {
        final result = status == 'missing'
            ? null
            : <String, dynamic>{
                'status': status,
                'channel': 'stable',
                'latest_compatible_version': status == 'metadata_compatible'
                    ? '5.0.1'
                    : null,
                'installation_allowed': false,
                'releases': [
                  {
                    'version': '5.0.1',
                    'channel': 'stable',
                    'status': status,
                    'reasons': status == 'blocked'
                        ? [
                            {
                              'code': 'incompatible_sdk',
                              'installed': '1.0',
                              'required': '>=2',
                            },
                            {
                              'code': 'renderer_unavailable',
                              'renderer_id': 'living-room',
                            },
                            {'code': 'no_compatible_artifact'},
                          ]
                        : [],
                    'artifacts': status == 'blocked'
                        ? [
                            {
                              'filename': 'qobuz.deb',
                              'status': 'blocked',
                              'reasons': [
                                {
                                  'code': 'unsupported_distribution',
                                  'id': 'debian',
                                  'version': '12',
                                },
                              ],
                            },
                          ]
                        : [],
                  },
                ],
              };
        final api = _CatalogApi(_catalog(qobuzCompatibility: result));
        final container = await _container(
          _Proxy({'enabled': true, 'catalog_browsing': true}),
          api,
        );
        await _screen(
          tester,
          container,
          size: const Size(320, 640),
          scale: 1.8,
        );
        final rowInstall = find.byKey(const ValueKey('plugin-install-qobuz'));
        await tester.scrollUntilVisible(
          rowInstall,
          150,
          scrollable: _scrollable,
        );
        await tester.pumpAndSettle();
        void expectReadOnlyInstall(Finder finder) {
          final install = tester.widget<KalinkaButton>(finder);
          expect(install.label, 'Install');
          expect(install.enabled, isFalse);
        }

        expectReadOnlyInstall(rowInstall);
        await _about(tester, 'qobuz');
        expect(rowInstall, findsNothing);
        expectReadOnlyInstall(
          find.byKey(const ValueKey('about-install-qobuz')),
        );
        final details = find.byKey(
          const ValueKey('plugin-details-qobuz'),
          skipOffstage: false,
        );
        // Long descriptions remain fully readable at large text sizes; the
        // requirements follow them in the same scroll.
        await tester.scrollUntilVisible(
          details,
          160,
          scrollable: find
              .descendant(
                of: find.byKey(const ValueKey('plugin-page-about')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        final text = tester
            .widgetList<Text>(
              find.descendant(
                of: details,
                matching: find.byType(Text, skipOffstage: false),
              ),
            )
            .map((text) => text.data ?? '')
            .join('\n');
        expect(text, contains(heading));
        expect(text, contains(detail));
        // Said once, at the top, with its reasons; nothing below repeats it,
        // and each release states what it requires as a plain fact.
        expect('\n$text\n'.split('\n$heading\n'), hasLength(2));
        for (final repeat in [
          'Server check',
          'Declared requirements',
          'No release meets',
          'Compatibility with this server has not been checked',
        ]) {
          expect(text, isNot(contains(repeat)));
        }
        expect(
          text,
          contains('Server >=5.2,<6 · SDK >=3.4,<4 · Python >=3.10'),
        );
        final qobuz = api.result.plugins.singleWhere((p) => p.id == 'qobuz');
        expect(
          tester.getRect(find.text(heading, skipOffstage: false)).top,
          greaterThan(
            tester
                .getRect(find.text(qobuz.description, skipOffstage: false))
                .bottom,
          ),
        );
        if (status == 'blocked') {
          expect(text, contains('SDK 1.0 does not meet >=2.'));
          expect(
            text,
            contains('Renderer is not connected. (renderer living-room)'),
          );
          expect(
            text,
            contains(
              'qobuz.deb: Server distribution debian 12 is not supported.',
            ),
          );
        }
        expect(text, contains('Catalog signatures are not verified'));
        expect(
          text,
          contains(
            'Package dependencies and actual device support have not been checked',
          ),
        );
        expect(
          text,
          contains('This server cannot install, remove or update plugins yet.'),
        );
        expect(api.runs, isEmpty);
        expect(api.reads, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('older matching release does not hide a newer blocked version', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(
        _catalog(
          qobuzCompatibility: {
            'status': 'metadata_compatible',
            'channel': 'stable',
            'latest_available_version': '6.0',
            'latest_compatible_version': '5.0.1',
            'newer_blocked_release': {
              'version': '6.0',
              'channel': 'stable',
              'status': 'blocked',
            },
          },
        ),
      ),
    );
    await _screen(tester, container);
    await _about(tester, 'qobuz');
    // Both in the one banner, the match and what it leaves out.
    final banner = find.textContaining(
      'Version 5.0.1 (stable) matches this server.',
      skipOffstage: false,
    );
    expect(banner, findsOneWidget);
    expect(tester.widget<Text>(banner).data, contains('Version 6.0 does not.'));
  });

  testWidgets(
    'compact Back restores the source row and catalog scroll offset',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        live: _Live(
          ModulesAndDevices(inputModules: [_module('localfiles')], devices: []),
        ),
        settings: _settingsWith({'localfiles': true}),
      );
      await _screen(
        tester,
        container,
        size: const Size(390, 390),
        initial: SettingsDestination.overview,
      );
      await _navigate(tester, 'sources');
      final row = find.byKey(const ValueKey('plugin-qobuz'));
      await tester.scrollUntilVisible(row, 120, scrollable: _scrollable);
      await Scrollable.ensureVisible(tester.element(row), alignment: .5);
      await tester.pumpAndSettle();
      final original = tester.getRect(row);
      final offset = tester.state<ScrollableState>(_scrollable).position.pixels;
      expect(offset, greaterThan(0));
      await tester.tap(row);
      await tester.pump();
      expect(find.byType(PluginAboutScreen), findsOneWidget);
      expect(
        find.byKey(const ValueKey('catalog-scroll'), skipOffstage: false),
        findsNothing,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-back')));
      await tester.pumpAndSettle();
      expect(tester.getRect(row), original);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsOverview), findsOneWidget);
    },
  );

  testWidgets(
    'an installed row opens its page: the switch, About and upkeep at the top',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        live: _Live(
          ModulesAndDevices(
            inputModules: [
              _module('jamendo', enabled: false, state: 'disabled'),
              _module('spotify'),
            ],
            devices: [],
          ),
        ),
        settings: _settingsWith({'jamendo': false, 'spotify': true}),
      );
      await _screen(tester, container, size: const Size(483, 619));
      // Nothing on the overview acts on an installed plugin.
      for (final key in [
        'plugin-enabled-jamendo',
        'plugin-about-jamendo',
        'plugin-uninstall-spotify',
        'plugin-settings-jamendo',
      ]) {
        expect(find.byKey(ValueKey(key)), findsNothing);
      }
      expect(find.text('Settings'), findsWidgets);

      await _open(tester, 'jamendo');
      final page = find.byType(PluginSettingsScreen);
      expect(page, findsOneWidget);
      expect(
        _onPage<PluginSettingsScreen>(
          find.byKey(const ValueKey('plugin-enabled-jamendo')),
        ),
        findsOneWidget,
      );
      // Bundled with the server, so nothing to uninstall; and what the
      // catalog says waits behind About.
      expect(
        find.byKey(const ValueKey('plugin-uninstall-jamendo')),
        findsNothing,
      );
      expect(find.text('Created by'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await _open(tester, 'spotify');
      final about = find.byKey(const ValueKey('plugin-about-spotify'));
      expect(
        find.descendant(of: about, matching: find.byIcon(Icons.info_outline)),
        findsOneWidget,
      );
      expect(find.byTooltip('About Spotify Connect'), findsOneWidget);
      expect(tester.getSize(about), const Size(48, 48));
      // About sits before the fixed Search and status controls.
      final title = tester.getRect(
        _onPage<PluginSettingsScreen>(
          find.descendant(
            of: find.byType(SettingsTopBar),
            matching: find.text('Spotify Connect'),
          ),
        ),
      );
      final aboutRect = tester.getRect(about);
      expect(aboutRect.top, lessThan(title.bottom));
      final search = tester.getRect(
        find.byKey(const ValueKey('settings-search')),
      );
      expect(aboutRect.right, search.left);
      expect(
        search.right,
        483 - browseToolbarPadding.right - browseToolbarStatusWidth,
      );
      final uninstall = tester.getRect(
        find.byKey(const ValueKey('plugin-uninstall-spotify')),
      );
      expect(uninstall.top, greaterThan(aboutRect.bottom));
      expect(
        tester
            .widget<KalinkaButton>(
              find.byKey(const ValueKey('plugin-uninstall-spotify')),
            )
            .variant,
        KalinkaButtonVariant.neutral,
      );
      expect(find.text('About'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Settings covers only the tablet content pane and preserves state across resize',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        player: true,
      );
      await tester.binding.setSurfaceSize(const Size(1280, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const MusicPlayerScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final queue = tester.getRect(find.byType(SearchSessionView));
      final nowPlaying = tester.getRect(find.byType(NowPlayingContent));
      await tester.tap(find.byType(ServerChip));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(ServerSheetContent),
          matching: find.text('Settings'),
        ),
      );
      // The incoming management panel never blocks the left-hand controls.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(
        find.byType(RendererSwitcherDropdown).hitTestable(),
        findsOneWidget,
      );
      await tester.pumpAndSettle();

      final panel = find.byType(PluginCatalogScreen);
      final panelState = tester.state(panel);
      final panelRect = tester.getRect(panel);
      expect(panelRect.left, queue.left);
      expect(panelRect.right, queue.right);
      expect(panelRect.right, lessThan(nowPlaying.left));
      expect(tester.getRect(find.byType(NowPlayingContent)), nowPlaying);
      expect(
        find.byType(RendererSwitcherDropdown).hitTestable(),
        findsOneWidget,
      );
      expect(find.byType(ServerChip).hitTestable(), findsNothing);
      final anchor = SheetAnchor.elementOf(tester.element(panel));
      expect(SheetAnchor.paddingFor(anchor, 1280).left, panelRect.left);
      expect(
        SheetAnchor.paddingFor(anchor, 1280).right,
        1280 - panelRect.right,
      );

      final settings = container.read(settingsProvider.notifier) as _Settings;
      settings.stageChange('base_config.server.name', 'Staged name');
      final loads = settings.loads;
      // Now Playing can open renderer settings without discarding the panel
      // underneath. System Back must dismiss only that topmost overlay.
      container
          .read(rendererSettingsRouteProvider.notifier)
          .open('living-room', 'Living Room');
      await tester.pumpAndSettle();
      final rendererRect = tester.getRect(find.byType(RendererSettingsScreen));
      expect(rendererRect, panelRect);
      expect(
        find.byType(RendererSwitcherDropdown).hitTestable(),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(RendererSettingsScreen), findsNothing);
      expect(tester.state(panel), same(panelState));
      expect(find.byType(ServerChip).hitTestable(), findsNothing);

      for (final size in [const Size(400, 850), const Size(1280, 850)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pump();
        final exception = tester.takeException();
        if (exception != null) {
          expect('$exception', contains('RenderFlex overflowed'));
        }
        await tester.pumpAndSettle();
        expect(tester.state(panel), same(panelState));
        final rect = tester.getRect(panel);
        expect(rect.left, size.width == 400 ? 0 : queue.left);
        expect(rect.right, size.width == 400 ? size.width : queue.right);
        expect(settings.loads, loads);
        expect(
          container
              .read(settingsProvider)
              .getEffective('base_config.server.name'),
          'Staged name',
        );
        expect(tester.takeException(), isNull);
      }

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(_dialogDiscard);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(find.byType(ServerChip).hitTestable(), findsOneWidget);
      expect(
        find.byType(RendererSwitcherDropdown).hitTestable(),
        findsOneWidget,
      );
      expect(tester.getRect(find.byType(SearchSessionView)), queue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('model lookup stays inline and never claims verification', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
    );
    await _screen(tester, container);
    await _tapTab(tester, PluginTab.devices);
    await _about(tester, 'musiccast');
    final search = find.byKey(const ValueKey('model-search-musiccast'));
    await tester.ensureVisible(search);
    await tester.enterText(search, 'nonexistent model');
    await tester.pumpAndSettle();
    expect(find.text('No catalog match · Not verified'), findsOneWidget);
    expect(find.byType(PluginCatalogScreen), findsOneWidget);
    expect(find.text('Check connected device'), findsNothing);
    // System Back closes only the About page.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PluginAboutScreen), findsNothing);
    expect(find.byKey(const ValueKey('plugin-musiccast')), findsOneWidget);
    _expectTab(tester, PluginTab.devices);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone sheet offers Settings, which opens Configuration', (
    tester,
  ) async {
    // Even a server without the catalog has Configuration for its settings.
    final container = await _container(_Proxy({}), _CatalogApi(_catalog()));
    ServerSheetAction? action;
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.8)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  action = await showKalinkaBottomSheet<ServerSheetAction>(
                    context: context,
                    contentBuilder: (_) => const ServerSheetContent(),
                  );
                },
                child: const Text('Open menu'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open menu'));
    await tester.pumpAndSettle();
    expect(find.text('Server settings'), findsNothing);
    expect(find.text('Now-playing display'), findsNothing);
    expect(find.text('THIS APP'), findsNothing);
    await tester.ensureVisible(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').hitTestable());
    await tester.pumpAndSettle();
    expect(action, ServerSheetAction.openPlugins);

    // With the server unreachable there is nothing to configure.
    (container.read(connectionStateProvider.notifier) as _Connected).setStatus(
      ConnectionStatus.offline,
    );
    await tester.tap(find.text('Open menu'));
    await tester.pumpAndSettle();
    expect(
      find.text('Music sources, your player and hi-fi controls'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  test(
    'installing and update checks need browsing and their own flags',
    () async {
      for (final (capabilities, installs, checks) in [
        (
          <String, dynamic>{'enabled': true, 'catalog_browsing': true},
          false,
          false,
        ),
        (
          {
            'enabled': true,
            'catalog_browsing': true,
            'installation': true,
            'update_checks': true,
          },
          true,
          true,
        ),
        ({'installation': true, 'update_checks': true}, false, false),
        (
          {
            'enabled': false,
            'catalog_browsing': true,
            'installation': true,
            'update_checks': true,
          },
          false,
          false,
        ),
      ]) {
        final container = await _container(
          _Proxy(capabilities),
          _CatalogApi(_catalog()),
        );
        final subscription = container.listen(serverInfoProvider, (_, _) {});
        await container.read(serverInfoProvider.future);
        expect(container.read(pluginInstallationProvider), installs);
        expect(container.read(pluginUpdateChecksProvider), checks);
        subscription.close();
      }
    },
  );

  testWidgets(
    'each row says how its plugin stands and switched-off ones stay readable',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        live: _Live(
          ModulesAndDevices(
            inputModules: [
              _module('localfiles'),
              _module('jamendo', enabled: false, state: 'disabled'),
              _module('upnp', state: 'warning'),
              _module('spotify', state: 'error'),
            ],
            devices: [],
          ),
        ),
        settings: _settingsWith({
          'localfiles': true,
          'jamendo': false,
          'upnp': true,
          'spotify': true,
        }),
      );
      await _screen(tester, container, size: const Size(400, 1400));
      // The words and colours of the status badges.
      for (final (id, label, color) in [
        ('localfiles', 'READY', KalinkaColors.statusOnline),
        ('jamendo', 'DISABLED', KalinkaColors.textMuted),
        ('upnp', 'WARNING', KalinkaColors.statusPending),
        ('spotify', 'ERROR', KalinkaColors.statusError),
      ]) {
        expect(_badgeOf(tester, id)!.label, label);
        expect(_badgeOf(tester, id)!.color, color);
      }
      // Ready, with nothing of its own to say.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin-localfiles')),
          matching: find.byKey(const ValueKey('plugin-status')),
        ),
        findsNothing,
      );
      // Not installed says itself in the heading above.
      expect(_badgeOf(tester, 'qobuz'), isNull);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin-qobuz')),
          matching: find.byKey(const ValueKey('plugin-status')),
        ),
        findsNothing,
      );
      expect(_opacitiesOf(tester, 'jamendo'), isEmpty);
      expect(_opacitiesOf(tester, 'localfiles'), isEmpty);
      expect(_opacitiesOf(tester, 'qobuz'), isEmpty);
      expect(find.bySemanticsLabel('Jamendo. Disabled'), findsOneWidget);
      await _open(tester, 'jamendo');
      expect(find.byType(PluginSettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a row follows its plugin\'s status as the server reports it', (
    tester,
  ) async {
    final events = StreamController<PlayQueueEvent>.broadcast();
    addTearDown(events.close);
    ModulesAndDevices qobuz(String state) => ModulesAndDevices(
      inputModules: [
        _module('localfiles'),
        _module(
          'qobuz',
          state: state,
          message: state == 'error' ? 'Not paired yet.' : null,
        ),
      ],
      devices: [],
    );
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
      live: _Live(qobuz('error')),
      settings: _settingsWith({'localfiles': true, 'qobuz': true}),
      events: events.stream,
    );
    await _screen(tester, container, size: const Size(400, 1400));
    expect(_badgeOf(tester, 'qobuz')!.label, 'ERROR');

    events.add(PlayQueueEvent.modulesChanged(modules: qobuz('ready'), seq: 2));
    await tester.pumpAndSettle();
    expect(_badgeOf(tester, 'qobuz')!.label, 'READY');
    expect(_badgeOf(tester, 'qobuz')!.color, KalinkaColors.statusOnline);

    events.add(PlayQueueEvent.modulesChanged(modules: qobuz('error'), seq: 3));
    await tester.pumpAndSettle();
    expect(_badgeOf(tester, 'qobuz')!.label, 'ERROR');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the switch on its page stages a plugin on or off to be applied',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        live: _Live(
          ModulesAndDevices(
            inputModules: [
              _module('localfiles'),
              _module('jamendo', enabled: false, state: 'disabled'),
            ],
            devices: [],
          ),
        ),
        settings: _settingsWith({'localfiles': true, 'jamendo': false}),
      );
      await _screen(tester, container);
      int pending() => container.read(settingsProvider).pendingCount;
      expect(pending(), 0);
      expect(_apply, findsNothing);

      await _open(tester, 'jamendo');
      final toggle = find.byKey(const ValueKey('plugin-enabled-jamendo'));
      expect(tester.getSemantics(toggle), isSemantics(isToggled: false));
      expect(tester.getSize(toggle).height, greaterThanOrEqualTo(48));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).stagedChanges, {
        'input_modules.jamendo.enabled': true,
      });
      expect(
        _onPage<PluginSettingsScreen>(find.text('Turns on when applied')),
        findsOneWidget,
      );
      expect(pending(), 1);
      expect(_apply, findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      // Off as it runs now, on once applied.
      expect(_badgeOf(tester, 'jamendo')!.label, 'DISABLED');
      expect(_statusOf(tester, 'jamendo'), 'Turns on when applied');
      expect(_opacitiesOf(tester, 'jamendo'), isEmpty);
      expect(pending(), 1);

      await _open(tester, 'jamendo');
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).stagedChanges, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_badgeOf(tester, 'jamendo')!.label, 'DISABLED');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin-jamendo')),
          matching: find.byKey(const ValueKey('plugin-status')),
        ),
        findsNothing,
      );
      expect(pending(), 0);

      // A plugin the server does not have has nothing to switch.
      await _open(tester, 'qobuz');
      expect(find.byType(PluginAboutScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin-enabled-qobuz')), findsNothing);
      expect(
        find.byKey(const ValueKey('plugin-uninstall-qobuz')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('sidebar plugin and section choices share a single wide page', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
      live: _Live(
        ModulesAndDevices(inputModules: [_module('localfiles')], devices: []),
      ),
      settings: _settingsWith({'localfiles': true}),
    );
    var closed = false;
    await _screen(
      tester,
      container,
      size: const Size(1180, 830),
      initial: SettingsDestination.overview,
      onClose: () => closed = true,
    );
    final plugin = find.byKey(const ValueKey('settings-nav-plugin-localfiles'));
    expect(plugin, findsNothing);
    await _navigate(tester, 'sources');
    expect(plugin, findsOneWidget);
    // A catalog-only plugin has no editor to return to.
    await _open(tester, 'qobuz');
    await tester.tap(find.byTooltip('Close plugin information'));
    await tester.pumpAndSettle();
    expect(find.byType(PluginAboutScreen), findsNothing);
    expect(find.byKey(const ValueKey('catalog-scroll')), findsOneWidget);
    expect(closed, isFalse);
    expect(
      find.byKey(const ValueKey('settings-nav-plugin-upnp')),
      findsNothing,
    );
    await _navigate(tester, 'plugin-localfiles');
    expect(find.byType(PluginSettingsScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-sidebar')), findsOneWidget);
    await _navigate(tester, 'server');
    expect(plugin, findsNothing);
    expect(find.byType(PluginSettingsScreen), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  });

  testWidgets(
    'an installed row opens its settings with a page title and Back',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        live: _Live(
          ModulesAndDevices(
            inputModules: [_module('localfiles'), _module('upnp')],
            devices: [],
          ),
        ),
        settings: _settingsWith({'localfiles': true}),
      );
      await _screen(tester, container);

      await _open(tester, 'localfiles');
      final page = find.byType(PluginSettingsScreen);
      expect(find.byType(BreadcrumbCrumb), findsNothing);
      expect(
        tester
            .widget<SettingsTopBar>(
              find.descendant(of: page, matching: find.byType(SettingsTopBar)),
            )
            .title,
        'Folders & NAS',
      );
      final title = find.descendant(
        of: find.descendant(of: page, matching: find.byType(SettingsTopBar)),
        matching: find.text('Folders & NAS'),
      );
      expect(
        tester.widget<Text>(title).style,
        KalinkaTextStyles.settingsPageTitle,
      );
      expect(
        find.descendant(of: page, matching: find.byType(PageBanner)),
        findsNothing,
      );
      expect(
        find.descendant(of: page, matching: find.text('Folders & NAS')),
        findsOneWidget,
      );
      // The badge its row shows, under the title.
      expect(
        tester
            .widget<ModuleStatusBadge>(
              find.descendant(
                of: page,
                matching: find.byKey(const ValueKey('plugin-badge')),
              ),
            )
            .label,
        'READY',
      );
      // The page's own switch stands in for the schema's.
      expect(find.text('Module enabled'), findsNothing);
      expect(
        find.descendant(of: page, matching: find.text('Store region')),
        findsOneWidget,
      );
      await tester.enterText(
        find.descendant(of: page, matching: find.byType(TextField)),
        'nl',
      );
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).stagedChanges, {
        'input_modules.localfiles.region': 'nl',
      });
      expect(_apply, findsOneWidget);

      // The Back button returns to the overview and keeps staged edits.
      await tester.tap(find.byKey(const ValueKey('settings-back')).last);
      await tester.pumpAndSettle();
      expect(find.byType(PluginSettingsScreen), findsNothing);

      // System Back closes only the settings page.
      await _open(tester, 'localfiles');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PluginSettingsScreen), findsNothing);
      expect(find.byType(PluginCatalogScreen), findsOneWidget);
      expect(container.read(settingsProvider).stagedChanges, {
        'input_modules.localfiles.region': 'nl',
      });

      // UPnP is installed, but the settings schema has nothing for it: its
      // page says so, and has no switch to offer.
      await _open(tester, 'upnp');
      expect(
        find.text('The server lists no other settings for this plugin.'),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('plugin-enabled-upnp'))),
        isSemantics(isEnabled: false),
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [
    const Size(375, 812),
    const Size(1024, 600),
    const Size(1180, 830),
  ]) {
    testWidgets(
      'Plugin information keeps the editor and header in place at $size',
      (tester) async {
        final container = await _container(
          _Proxy({'enabled': true, 'catalog_browsing': true}),
          _CatalogApi(_catalog()),
          live: _Live(
            ModulesAndDevices(
              inputModules: [_module('localfiles')],
              devices: [],
            ),
          ),
          settings: _settingsWith({'localfiles': true}),
        );
        await _screen(tester, container, size: size, disableAnimations: true);
        await _open(tester, 'localfiles');
        final about = find.byTooltip('About Folders & NAS');
        final search = find.byKey(const ValueKey('settings-search'));
        final start = tester.getRect(about);
        expect(start.center.dy, tester.getCenter(search).dy);
        final bar = find.byType(SettingsTopBar);
        expect(tester.getSize(bar).height, kKalinkaTopBarHeight);
        final editor = _onPage<PluginSettingsScreen>(find.byType(TextField));
        final state = tester.state(editor);
        await tester.enterText(editor, 'nl');
        await tester.pumpAndSettle();
        expect(tester.getRect(about), start);
        expect(tester.getCenter(search).dy, start.center.dy);
        final wide = find
            .byKey(const ValueKey('settings-sidebar'))
            .evaluate()
            .isNotEmpty;
        if (wide) {
          expect(tester.getCenter(_apply).dy, start.center.dy);
        } else {
          expect(
            tester.getSize(bar).height,
            kKalinkaTopBarHeight + kKalinkaPillTarget,
          );
          expect(tester.getRect(_apply).right, size.width - settingsFrameInset);
          expect(
            tester.getRect(_apply).top,
            greaterThanOrEqualTo(start.bottom),
          );
        }
        if (captures != null) {
          await _captureWindow(
            tester,
            '$captures/plugin-pending-${size.width.toInt()}.png',
          );
        }
        final kind = wide
            ? ui.PointerDeviceKind.mouse
            : ui.PointerDeviceKind.touch;
        await tester.tap(about, kind: kind);
        await tester.pumpAndSettle();
        expect(editor, findsNothing);
        expect(find.byType(PluginAboutScreen), findsOneWidget);
        final close = wide
            ? find.byTooltip('Close plugin information')
            : find.byKey(const ValueKey('settings-back'));
        if (wide) expect(tester.getCenter(close), start.center);
        if (captures != null) {
          await _captureWindow(
            tester,
            '$captures/plugin-info-${size.width.toInt()}.png',
          );
        }
        await tester.tap(close, kind: kind);
        await tester.pumpAndSettle();
        expect(tester.state(editor), same(state));
        expect(tester.widget<TextField>(editor).controller!.text, 'nl');
        expect(
          tester
              .widget<IconButton>(
                find.byKey(const ValueKey('plugin-about-localfiles')),
              )
              .focusNode!
              .hasFocus,
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byType(PluginAboutScreen), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.state(editor), same(state));
        await tester.tap(_revert);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(editor).controller!.text, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'About returns to the plugin settings with both system and button Back',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
        live: _Live(
          ModulesAndDevices(inputModules: [_module('localfiles')], devices: []),
        ),
        settings: _settingsWith({'localfiles': true}),
      );
      await _screen(tester, container);
      await _about(tester, 'localfiles');
      expect(find.byType(BreadcrumbCrumb), findsNothing);
      expect(
        tester.widget<SettingsTopBar>(find.byType(SettingsTopBar).last).title,
        'About Folders & NAS',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PluginAboutScreen), findsNothing);
      expect(find.byType(PluginSettingsScreen), findsOneWidget);

      await _about(tester, 'localfiles');
      await tester.tap(
        find.descendant(
          of: find.byType(PluginAboutScreen),
          matching: find.byKey(const ValueKey('settings-back')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PluginAboutScreen), findsNothing);
      expect(find.byType(PluginSettingsScreen), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings-back')).last);
      await tester.pumpAndSettle();
      expect(find.byType(PluginSettingsScreen), findsNothing);
      expect(find.byType(PluginCatalogScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'on the demo server nothing installs, updates, uninstalls or applies',
    (tester) async {
      final api = _CatalogApi(_catalog())
        ..available = const [
          PluginUpdate(pluginId: 'spotify', version: '0.4.0'),
        ];
      final plugins = _settingsWith({
        'localfiles': true,
        'spotify': true,
        'jamendo': false,
      });
      final container = await _container(
        _Proxy({
          'enabled': true,
          'catalog_browsing': true,
          'installation': true,
          'update_checks': true,
        }),
        api,
        live: _Live(
          ModulesAndDevices(
            inputModules: [
              _module('localfiles'),
              _module('spotify'),
              _module('jamendo', enabled: false, state: 'disabled'),
            ],
            devices: [],
          ),
        ),
        settings: plugins.copyWith(
          values: {...plugins.values, demoModeFlagPath: true},
        ),
      );
      final settings = container.read(settingsProvider.notifier) as _Settings;
      await _screen(tester, container, size: const Size(900, 1400));

      // Each change says why it cannot happen, and goes no further.
      Future<void> refused(Finder control) async {
        await tester.ensureVisible(control);
        await tester.pumpAndSettle();
        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(find.byType(DemoReadOnlyDialog), findsOneWidget);
        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();
        expect(find.byType(DemoReadOnlyDialog), findsNothing);
      }

      await refused(find.byKey(const ValueKey('plugin-install-qobuz')));
      await refused(find.byKey(const ValueKey('plugin-row-update-spotify')));
      await _open(tester, 'spotify');
      await refused(find.byKey(const ValueKey('plugin-update-spotify')));
      await refused(find.byKey(const ValueKey('plugin-uninstall-spotify')));
      await _navigate(tester, 'sources');
      expect(api.runs, isEmpty);

      // A switch still stages, to look at; applying it is refused.
      await _open(tester, 'jamendo');
      await tester.tap(find.byKey(const ValueKey('plugin-enabled-jamendo')));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).stagedChanges, {
        'input_modules.jamendo.enabled': true,
      });
      await refused(_apply);
      expect(settings.saves, 0);
      expect(container.read(settingsProvider).stagedChanges, isNotEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Install and Uninstall run on a server that manages its plugins',
    (tester) async {
      final api = _CatalogApi(_catalog());
      final live = _Live(
        ModulesAndDevices(
          inputModules: [_module('localfiles'), _module('spotify')],
          devices: [],
        ),
      );
      final container = await _container(
        _Proxy({
          'enabled': true,
          'catalog_browsing': true,
          'installation': true,
        }),
        api,
        live: live,
      );
      await _screen(tester, container);
      List<String> toasts() =>
          container.read(toastProvider).map((t) => t.message).toList();

      // Part of the server install, so nothing to remove on its own.
      await _open(tester, 'localfiles');
      expect(
        find.byKey(const ValueKey('plugin-uninstall-localfiles')),
        findsNothing,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // The row ends with a quiet Install action and a plus icon.
      final install = find.byKey(const ValueKey('plugin-install-qobuz'));
      await tester.scrollUntilVisible(install, 150, scrollable: _scrollable);
      await tester.pumpAndSettle();
      expect(tester.widget<KalinkaButton>(install).enabled, isTrue);
      expect(
        tester.widget<KalinkaButton>(install).variant,
        KalinkaButtonVariant.neutral,
      );
      expect(
        find.descendant(of: install, matching: find.byIcon(Icons.add)),
        findsOneWidget,
      );
      final row = find.byKey(const ValueKey('entry-qobuz'));
      expect(tester.getRect(row).right - tester.getRect(install).right, 16);
      // About keeps its action beside the status, below the fixed title
      // and above what the catalog says.
      await _about(tester, 'qobuz');
      final top = tester.getRect(
        find.byKey(const ValueKey('about-install-qobuz')),
      );
      final title = tester.getRect(
        find.descendant(
          of: find.descendant(
            of: find.byType(PluginAboutScreen),
            matching: find.byType(SettingsTopBar),
          ),
          matching: find.text('About Qobuz'),
        ),
      );
      expect(
        top.right,
        tester
            .getRect(find.byKey(const ValueKey('settings-connection-status')))
            .right,
      );
      expect(top.top, greaterThan(title.bottom));
      expect(top.bottom, lessThan(tester.getRect(find.text('Created by')).top));
      // The catalog row was replaced, with no second Install at the foot.
      expect(install, findsNothing);
      expect(find.text('Install'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings-back')).last);
      await tester.pumpAndSettle();

      api.running = Completer<void>();
      await tester.tap(install);
      await tester.pump();
      expect(api.runs, [('qobuz', PluginOperation.install)]);
      // Busy, not dimmed, and deaf to a second tap.
      expect(tester.widget<KalinkaButton>(install).label, 'Installing…');
      expect(tester.widget<KalinkaButton>(install).onTap, isNull);
      expect(tester.widget<KalinkaButton>(install).enabled, isTrue);
      expect(
        tester.widget<KalinkaButton>(install).variant,
        KalinkaButtonVariant.neutral,
      );
      expect(tester.widget<KalinkaButton>(install).progress, 0);
      expect(_badgeOf(tester, 'qobuz')!.label, 'INSTALLING');
      live.value = ModulesAndDevices(
        inputModules: [..._liveInputs(live), _module('qobuz')],
        devices: [],
      );
      api.running!.complete();
      api.running = null;
      await tester.pumpAndSettle();
      expect(toasts(), isEmpty);
      // Moved up among the installed, opening its configuration.
      expect(install, findsNothing);
      expect(
        _listed(tester).indexOf('qobuz'),
        lessThan(_listed(tester).indexOf('jamendo')),
      );
      expect(_badgeOf(tester, 'qobuz')!.label, 'READY');
      await _open(tester, 'qobuz');
      expect(find.byType(PluginSettingsScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // Uninstall is grey, on the plugin's page, and asks first.
      await _open(tester, 'spotify');
      final uninstall = find.byKey(const ValueKey('plugin-uninstall-spotify'));
      expect(
        tester.widget<KalinkaButton>(uninstall).variant,
        KalinkaButtonVariant.neutral,
      );
      await tester.tap(uninstall);
      await tester.pumpAndSettle();
      expect(find.text('Uninstall Spotify Connect?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.runs, hasLength(1));

      Future<void> confirmUninstall() async {
        await tester.tap(uninstall);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(KalinkaDialog),
            matching: find.text('Uninstall'),
          ),
        );
        await tester.pumpAndSettle();
      }

      api.refusal = 'Spotify Connect is playing. Stop playback first.';
      await confirmUninstall();
      expect(api.runs.last, ('spotify', PluginOperation.uninstall));
      // The refusal stays on the plugin's page, in the server's words.
      expect(container.read(toastProvider).where((t) => t.isError), isEmpty);
      final note = _onPage<PluginSettingsScreen>(
        find.byKey(const ValueKey('plugin-failure')),
      );
      expect(
        tester.widget<Text>(note).textSpan!.toPlainText(),
        'Uninstall failed. ${api.refusal}',
      );
      expect(find.byType(PluginSettingsScreen), findsOneWidget);
      // About shows it too, under the Uninstall it carries.
      await _about(tester, 'spotify');
      final failed = _onPage<PluginAboutScreen>(
        find.byKey(const ValueKey('plugin-failure')),
      );
      expect(failed, findsOneWidget);
      final aboutUninstall = find.byKey(
        const ValueKey('about-uninstall-spotify'),
      );
      expect(
        tester.getRect(failed).top,
        greaterThan(tester.getRect(aboutUninstall).bottom),
      );
      expect(
        tester.getRect(failed).bottom,
        lessThan(tester.getRect(find.text('Created by')).top),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      // Put away by hand.
      await tester.tap(
        _onPage<PluginSettingsScreen>(
          find.byKey(const ValueKey('plugin-failure-dismiss')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('plugin-failure')), findsNothing);

      // Done: its page goes with it, and it waits among the rest.
      api.refusal = null;
      live.value = ModulesAndDevices(
        inputModules: [
          for (final m in _liveInputs(live))
            if (m.name != 'spotify') m,
        ],
        devices: [],
      );
      await confirmUninstall();
      expect(find.byType(PluginSettingsScreen), findsNothing);
      expect(toasts(), isEmpty);
      expect(
        find.byKey(const ValueKey('plugin-install-spotify')),
        findsOneWidget,
      );
      // Let the toasts time out.
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a failed install stays in its row until put away', (
    tester,
  ) async {
    final api = _CatalogApi(_catalog())
      ..refusal = 'No space left on the server for this package.';
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true, 'installation': true}),
      api,
    );
    await _screen(tester, container, size: const Size(400, 1400));
    await tester.tap(find.byKey(const ValueKey('plugin-install-qobuz')));
    await tester.pumpAndSettle();
    final note = find.descendant(
      of: find.byKey(const ValueKey('entry-qobuz')),
      matching: find.byKey(const ValueKey('plugin-failure')),
    );
    expect(
      tester.widget<Text>(note).textSpan!.toPlainText(),
      'Install failed. ${api.refusal}',
    );
    expect(container.read(toastProvider), isEmpty);
    // Never claimed: it stays among those not installed.
    expect(find.byKey(const ValueKey('plugin-install-qobuz')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('plugin-failure-dismiss')));
    await tester.pumpAndSettle();
    expect(note, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'updates head each list, with Update beside the row until it is done',
    (tester) async {
      final api = _CatalogApi(_catalog())
        ..available = const [
          PluginUpdate(pluginId: 'spotify', version: '0.4.0'),
          PluginUpdate(pluginId: 'musiccast', version: '1.1.0'),
          // Not installed here: nothing to update.
          PluginUpdate(pluginId: 'qobuz', version: '6.0.0'),
        ];
      final container = await _container(
        _Proxy({
          'enabled': true,
          'catalog_browsing': true,
          'installation': true,
          'update_checks': true,
        }),
        api,
        live: _Live(
          ModulesAndDevices(
            inputModules: [_module('spotify'), _module('jamendo')],
            devices: [_module('musiccast')],
          ),
        ),
      );
      await _screen(tester, container, size: const Size(900, 1400));
      expect(find.byKey(const ValueKey('catalog-tab-updates')), findsNothing);
      expect(_tabBadge(PluginTab.sources), findsOneWidget);
      expect(_tabBadge(PluginTab.devices), findsOneWidget);
      expect(_tabBadge(PluginTab.server), findsNothing);
      final tabBounds = tester.getRect(
        find.byKey(const ValueKey('settings-sidebar')),
      );
      // Listed once, above the plugins already up to date.
      expect(_listed(tester).first, 'spotify');
      expect(find.text('Update available · 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Update available, 1'), findsOneWidget);
      expect(find.text('Your sources · 1'), findsOneWidget);
      expect(
        tester.getRect(find.text('Update available · 1')).bottom,
        lessThan(
          tester.getRect(find.byKey(const ValueKey('entry-spotify'))).top,
        ),
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('entry-spotify'))).bottom,
        lessThan(tester.getRect(find.text('Your sources · 1')).top),
      );
      expect(_statusOf(tester, 'spotify'), 'Update available · 0.4.0');
      final update = find.byKey(const ValueKey('plugin-row-update-spotify'));
      expect(tester.widget<KalinkaButton>(update).label, 'Update');
      // Update leaves the settings chevron available.
      final row = find.byKey(const ValueKey('entry-spotify'));
      expect(
        tester.getRect(update).right,
        lessThan(
          tester
              .getRect(
                find.descendant(
                  of: row,
                  matching: find.byKey(const ValueKey('plugin-chevron')),
                ),
              )
              .left,
        ),
      );
      expect(
        find.byKey(const ValueKey('plugin-row-update-jamendo')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('plugin-install-qobuz')),
        findsOneWidget,
      );

      api.running = Completer<void>();
      api.available = const [
        PluginUpdate(pluginId: 'musiccast', version: '1.1.0'),
      ];
      await tester.tap(update);
      await tester.pump();
      expect(api.runs, [('spotify', PluginOperation.update)]);
      final busy = tester.widget<KalinkaButton>(update);
      expect(busy.label, 'Updating…');
      expect(busy.onTap, isNull);
      expect(_badgeOf(tester, 'spotify')!.label, 'UPDATING');
      expect(_tabBadge(PluginTab.sources), findsOneWidget);
      api.running!.complete();
      await tester.pumpAndSettle();
      // Done: back among the others, with nothing to offer.
      expect(update, findsNothing);
      expect(find.textContaining('Update available'), findsNothing);
      expect(find.text('Your sources · 2'), findsOneWidget);
      expect(_badgeOf(tester, 'spotify')!.label, 'READY');
      expect(_tabBadge(PluginTab.sources), findsNothing);
      expect(_tabBadge(PluginTab.devices), findsOneWidget);
      expect(find.byTooltip('Music sources'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('settings-sidebar'))),
        tabBounds,
      );

      await _tapTab(tester, PluginTab.devices);
      expect(_listed(tester).first, 'musiccast');
      expect(find.text('Update available · 1'), findsOneWidget);
      expect(
        tester
            .widget<KalinkaButton>(
              find.byKey(const ValueKey('plugin-row-update-musiccast')),
            )
            .label,
        'Update',
      );
      // Nothing left to update: the section goes.
      api.available = const [];
      container.invalidate(pluginUpdatesProvider);
      await tester.pumpAndSettle();
      expect(find.textContaining('Update available'), findsNothing);
      expect(find.text('Your controls · 1'), findsOneWidget);
      expect(_tabBadge(PluginTab.sources), findsNothing);
      expect(_tabBadge(PluginTab.devices), findsNothing);
      expect(find.byTooltip('HiFi control'), findsOneWidget);
      // Let the toast time out.
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
    },
  );

  for (final (size, scale) in [
    (const Size(900, 1400), 1.0),
    (const Size(320, 900), 1.8),
  ]) {
    testWidgets('the configuration page offers a short Update before Uninstall '
        'at ${size.width.round()} px, ${scale}x text', (tester) async {
      final api = _CatalogApi(_catalog())
        ..available = const [
          PluginUpdate(pluginId: 'spotify', version: '0.4.0'),
        ];
      final container = await _container(
        _Proxy({
          'enabled': true,
          'catalog_browsing': true,
          'installation': true,
          'update_checks': true,
        }),
        api,
        live: _Live(
          ModulesAndDevices(inputModules: [_module('spotify')], devices: []),
        ),
      );
      await _screen(
        tester,
        container,
        size: size,
        scale: scale,
        disableAnimations: scale > 1,
      );
      // By its name: on a narrow phone the row's own Update sits mid-row.
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('entry-spotify')),
          matching: find.text('Spotify Connect'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PluginSettingsScreen), findsOneWidget);
      final update = find.byKey(const ValueKey('plugin-update-spotify'));
      await tester.scrollUntilVisible(
        update,
        100,
        scrollable: _onPage<PluginSettingsScreen>(find.byType(Scrollable))
            .first,
      );
      await tester.pumpAndSettle();
      final button = tester.widget<KalinkaButton>(update);
      expect(button.label, 'Update');
      expect(button.size, KalinkaButtonSize.compact);
      expect(button.fullWidth, isFalse);
      final updateRect = tester.getRect(update);
      final uninstall = tester.getRect(
        find.byKey(const ValueKey('plugin-uninstall-spotify')),
      );
      if (scale == 1) {
        // Side by side, Update first.
        expect(updateRect.right, lessThan(uninstall.left));
        expect(updateRect.center.dy, closeTo(uninstall.center.dy, 0.5));
      } else {
        expect(updateRect.top, lessThanOrEqualTo(uninstall.top));
      }
      expect(updateRect.right, lessThanOrEqualTo(size.width));
      expect(uninstall.right, lessThanOrEqualTo(size.width));

      api.running = Completer<void>();
      await tester.tap(update);
      await tester.pump();
      expect(api.runs, [('spotify', PluginOperation.update)]);
      expect(tester.widget<KalinkaButton>(update).label, 'Updating…');
      // Greyed out with its bar, deaf to a tap, rather than dimmed away.
      expect(tester.widget<KalinkaButton>(update).enabled, isTrue);
      expect(
        tester.widget<KalinkaButton>(update).variant,
        KalinkaButtonVariant.neutral,
      );
      expect(tester.widget<KalinkaButton>(update).onTap, isNull);
      expect(tester.widget<KalinkaButton>(update).progress, 0);
      api.available = const [];
      api.running!.complete();
      await tester.pumpAndSettle();
      expect(update, findsNothing);
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a server that checks but cannot update says so once', (
    tester,
  ) async {
    final api = _CatalogApi(_catalog())
      ..available = const [PluginUpdate(pluginId: 'spotify', version: '0.4.0')];
    final container = await _container(
      _Proxy({
        'enabled': true,
        'catalog_browsing': true,
        'update_checks': true,
      }),
      api,
      live: _Live(
        ModulesAndDevices(inputModules: [_module('spotify')], devices: []),
      ),
    );
    await _screen(tester, container, size: const Size(400, 1400));
    final update = tester.widget<KalinkaButton>(
      find.byKey(const ValueKey('plugin-row-update-spotify')),
    );
    expect(update.enabled, isFalse);
    final note = find.byKey(const ValueKey('catalog-manage-note'));
    expect(note, findsOneWidget);
    expect(
      tester.getRect(note).top,
      greaterThan(tester.getRect(find.text('Update available · 1')).bottom),
    );
    expect(
      tester.getRect(note).bottom,
      lessThan(tester.getRect(find.byKey(const ValueKey('entry-spotify'))).top),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('tab badges follow installed updates while Streamer is open', (
    tester,
  ) async {
    final api = _CatalogApi(_catalog())
      ..available = const [
        PluginUpdate(pluginId: 'musiccast', version: '1.1.0'),
        PluginUpdate(pluginId: 'qobuz', version: '6.0.0'),
        PluginUpdate(pluginId: 'local-plugin', version: '2.0.0'),
      ];
    final live = _Live(
      ModulesAndDevices(
        inputModules: [
          _module('spotify'),
          _module('jamendo'),
          _module('local-plugin'),
        ],
        devices: [_module('musiccast', enabled: false)],
      ),
    );
    final proxy = _Proxy({
      'enabled': true,
      'catalog_browsing': true,
      'update_checks': true,
    });
    final container = await _container(proxy, api, live: live);
    await _screen(
      tester,
      container,
      size: const Size(1280, 1100),
      scale: 1.6,
      showBack: false,
    );
    // The default tab exposes updates on inactive tabs, including disabled
    // installed plugins. Uninstalled and unlisted plugins do not count.
    expect(_tabBadge(PluginTab.sources), findsNothing);
    expect(_tabBadge(PluginTab.devices), findsOneWidget);
    expect(
      find.bySemanticsLabel('HiFi control, 1 update available'),
      findsOneWidget,
    );
    expect(_tabBadge(PluginTab.server), findsNothing);

    await _tapTab(tester, PluginTab.server);
    final expert = find.byKey(const ValueKey('settings-nav-expert'));
    await tester.ensureVisible(expert);
    await tester.pumpAndSettle();
    expect(expert.hitTestable(), findsOneWidget);
    for (final tab in PluginTab.values) {
      final button = find.byKey(ValueKey('settings-nav-${tab.name}'));
      final bounds = tester.getRect(button);
      expect(bounds.width, greaterThanOrEqualTo(48));
      expect(bounds.height, greaterThanOrEqualTo(48));
      expect(bounds.bottom, lessThanOrEqualTo(tester.getRect(expert).top));
    }
    api.available = const [
      PluginUpdate(pluginId: 'spotify', version: '0.4.0'),
      PluginUpdate(pluginId: 'jamendo', version: '2.0.0'),
    ];
    container.invalidate(pluginUpdatesProvider);
    await tester.pumpAndSettle();
    expect(_tabBadge(PluginTab.devices), findsNothing);
    expect(_tabBadge(PluginTab.sources), findsOneWidget);
    expect(
      find.bySemanticsLabel('Music sources, 2 updates available'),
      findsOneWidget,
    );
    expect(_tabBadge(PluginTab.server), findsNothing);

    // Refreshing only part of the list keeps the remaining update visible.
    api.available = const [PluginUpdate(pluginId: 'jamendo', version: '2.0.0')];
    container.invalidate(pluginUpdatesProvider);
    await tester.pumpAndSettle();
    expect(_tabBadge(PluginTab.sources), findsOneWidget);
    expect(
      find.bySemanticsLabel('Music sources, 1 update available'),
      findsOneWidget,
    );

    // Losing update-check support hides even a previously cached update.
    proxy.capabilities = {'enabled': true, 'catalog_browsing': true};
    container.invalidate(serverInfoProvider);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('section-tab-badge')), findsNothing);
    expect(find.bySemanticsLabel('Music sources'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final packagesOnly in [false, true]) {
    testWidgets(
      'Streamer badge follows system updates independently of plugin checks, '
      'packages only: $packagesOnly',
      (tester) async {
        final proxy = _Proxy({'enabled': true, 'catalog_browsing': true})
          ..updateInfo = {
            'current_version': '5.5.0',
            'latest_version': packagesOnly ? '5.5.0' : '5.6.0',
            'update_available': true,
            'upgrade_supported': true,
            if (packagesOnly) ...{
              'renderer_update_available': true,
              'renderer_current_version': '1.0.0',
              'renderer_latest_version': '1.1.0',
            },
          };
        final api = _CatalogApi(_catalog())
          ..available = const [
            PluginUpdate(pluginId: 'spotify', version: '0.4.0'),
          ];
        final container = await _container(
          proxy,
          api,
          live: _Live(
            ModulesAndDevices(inputModules: [_module('spotify')], devices: []),
          ),
          settings: _serverSettings(),
        );
        await _screen(tester, container, size: const Size(1100, 1050));
        final tab = find.byKey(const ValueKey('settings-nav-server'));
        final label = find.text('General');
        final originalTabBounds = tester.getRect(tab);
        final originalLabelBounds = tester.getRect(label);
        expect(_tabBadge(PluginTab.server), findsOneWidget);
        expect(_tabBadge(PluginTab.sources), findsNothing);
        expect(_tabBadge(PluginTab.devices), findsNothing);
        expect(api.updateReads, 0);
        expect(
          tester.getSemantics(tab),
          isSemantics(label: 'General, System update available'),
        );
        expect(
          find.byTooltip('General, System update available'),
          findsOneWidget,
        );

        // A pull-to-refresh from Music sources also refreshes system status.
        proxy.updateInfo = {
          ...proxy.updateInfo!,
          'update_available': false,
          'renderer_update_available': false,
        };
        await tester.fling(
          find.byKey(const ValueKey('catalog-scroll')),
          const Offset(0, 400),
          1000,
        );
        await tester.pumpAndSettle();
        expect(_tabBadge(PluginTab.server), findsNothing);
        expect(tester.getRect(tab), originalTabBounds);
        expect(tester.getRect(label), originalLabelBounds);
        expect(tester.getSemantics(tab), isSemantics(label: 'General'));

        // Reappear from a provider refresh without opening the Streamer tab.
        proxy.updateInfo = {...proxy.updateInfo!, 'update_available': true};
        container.invalidate(serverUpdateProvider);
        await tester.pumpAndSettle();
        expect(_tabBadge(PluginTab.server), findsOneWidget);
        expect(tester.getRect(label), originalLabelBounds);

        // Match the software card: unsupported upgrades advertise no update.
        proxy.updateInfo = {...proxy.updateInfo!, 'upgrade_supported': false};
        container.invalidate(serverUpdateProvider);
        await tester.pumpAndSettle();
        expect(_tabBadge(PluginTab.server), findsNothing);
        proxy.updateInfo = null;
        container.invalidate(serverUpdateProvider);
        await tester.pumpAndSettle();
        expect(_tabBadge(PluginTab.server), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a server without update checks never offers an update', (
    tester,
  ) async {
    final api = _CatalogApi(_catalog())
      ..available = const [PluginUpdate(pluginId: 'spotify', version: '0.4.0')];
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      api,
      live: _Live(
        ModulesAndDevices(inputModules: [_module('spotify')], devices: []),
      ),
    );
    await _screen(tester, container, size: const Size(400, 1400));
    expect(find.textContaining('Update available'), findsNothing);
    expect(find.byKey(const ValueKey('section-tab-badge')), findsNothing);
    expect(api.updateReads, 0);
    expect(
      find.byKey(const ValueKey('plugin-row-update-spotify')),
      findsNothing,
    );
    expect(_badgeOf(tester, 'spotify')!.label, 'READY');
    await _open(tester, 'spotify');
    expect(find.byKey(const ValueKey('plugin-update-spotify')), findsNothing);
    // Uninstall is offered, but out of reach on this server, which says so.
    final uninstall = tester.widget<KalinkaButton>(
      find.byKey(const ValueKey('plugin-uninstall-spotify')),
    );
    expect(uninstall.enabled, isFalse);
    expect(
      find.byTooltip('This server cannot remove plugins yet'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('plugin-manage-note')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a server that cannot install says so once, under More sources', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true}),
      _CatalogApi(_catalog()),
    );
    await _screen(tester, container, size: const Size(400, 1400));
    final note = find.byKey(const ValueKey('catalog-manage-note'));
    expect(note, findsOneWidget);
    expect(
      find.descendant(
        of: note,
        matching: find.text(
          'This server cannot install, remove or update plugins yet.',
        ),
      ),
      findsOneWidget,
    );
    // Under the heading it holds back, not under each plugin.
    expect(
      tester.getRect(note).top,
      greaterThan(tester.getRect(find.textContaining('More sources')).bottom),
    );
    expect(
      tester.getRect(note).bottom,
      lessThan(tester.getRect(find.byKey(const ValueKey('entry-jamendo'))).top),
    );
    // Out of reach, and looks it.
    final install = tester.widget<KalinkaButton>(
      find.byKey(const ValueKey('plugin-install-qobuz')),
    );
    expect(install.enabled, isFalse);
    expect(find.textContaining('cannot install or update'), findsNothing);
    // Every device plugin here comes with the server: nothing to say.
    await _tapTab(tester, PluginTab.devices);
    expect(note, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a server that installs says nothing over the list', (
    tester,
  ) async {
    final container = await _container(
      _Proxy({'enabled': true, 'catalog_browsing': true, 'installation': true}),
      _CatalogApi(_catalog()),
    );
    await _screen(tester, container);
    expect(find.byKey(const ValueKey('catalog-manage-note')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'plugin summaries wrap on tiles and full descriptions appear on About',
    (tester) async {
      final container = await _container(
        _Proxy({'enabled': true, 'catalog_browsing': true}),
        _CatalogApi(_catalog()),
      );
      await _screen(tester, container, size: const Size(320, 1400));
      final qobuz = _catalog().plugins.singleWhere((p) => p.id == 'qobuz');
      final short = find.descendant(
        of: find.byKey(const ValueKey('plugin-qobuz')),
        matching: find.text(qobuz.summary!),
      );
      expect(short, findsOneWidget);
      expect(tester.widget<Text>(short).maxLines, isNull);
      expect(tester.widget<Text>(short).softWrap, isTrue);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('plugin-qobuz'))).value,
        qobuz.summary,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin-qobuz')),
          matching: find.text(qobuz.description),
        ),
        findsNothing,
      );
      // HiFi controls use the same catalog summary and description fallback.
      await _tapTab(tester, PluginTab.devices);
      final musiccast = _catalog().plugins.singleWhere(
        (p) => p.id == 'musiccast',
      );
      final deviceSummary = find.descendant(
        of: find.byKey(const ValueKey('plugin-musiccast')),
        matching: find.byKey(const ValueKey('plugin-summary')),
      );
      expect(
        tester.widget<Text>(deviceSummary).data,
        musiccast.blurb('your player'),
      );
      expect(tester.widget<Text>(deviceSummary).maxLines, isNull);
      expect(tester.widget<Text>(deviceSummary).softWrap, isTrue);
      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('plugin-musiccast')))
            .value,
        musiccast.blurb('your player'),
      );
      await _tapTab(tester, PluginTab.sources);
      await _about(tester, 'qobuz');
      expect(find.text(qobuz.description), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'an accepted operation follows the server\'s restart and reports what the helper left behind',
    (tester) async {
      final api = _CatalogApi(_catalog())..restarts = true;
      final live = _Live(
        ModulesAndDevices(
          inputModules: [_module('localfiles'), _module('spotify')],
          devices: [],
        ),
      );
      final restart = _Restart();
      final container = await _container(
        _Proxy({
          'enabled': true,
          'catalog_browsing': true,
          'installation': true,
        }),
        api,
        live: live,
        restart: restart,
      );
      await _screen(tester, container);
      List<String> toasts() =>
          container.read(toastProvider).map((t) => t.message).toList();

      final install = find.byKey(const ValueKey('plugin-install-qobuz'));
      await tester.scrollUntilVisible(install, 150, scrollable: _scrollable);
      await tester.pumpAndSettle();
      api.running = Completer<void>();
      await tester.tap(install);
      await tester.pump();
      expect(restart.followed, isEmpty);
      expect(find.byType(RestartOverlay), findsNothing);

      // Accepted: the server restarts, and that shows here as Apply's does,
      // naming the plugin. Nothing is claimed until it is back.
      live.value = ModulesAndDevices(
        inputModules: [..._liveInputs(live), _module('qobuz')],
        devices: [],
      );
      api.running!.complete();
      api.running = null;
      await tester.pump();
      await tester.pump();
      expect(restart.followed, ['Installing Qobuz\u2026']);
      expect(find.byType(RestartOverlay), findsOneWidget);
      expect(find.text('Installing Qobuz\u2026'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(toasts(), isEmpty);
      // The overlay puts itself away a moment after the server is back.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.byType(RestartOverlay), findsNothing);
      expect(api.recordReads, 1);
      expect(_badgeOf(tester, 'qobuz')!.label, 'READY');

      // The helper's failure is the plugin's, in the server's words, and
      // nothing is toasted as done.
      api.record = const PluginOperationRecord(
        pluginId: 'spotify',
        operation: PluginOperation.uninstall,
        status: 'failed',
        error: 'apt-get did not complete; see the restart service\'s log.',
      );
      Future<void> confirmUninstall() async {
        await tester.tap(
          find.byKey(const ValueKey('plugin-uninstall-spotify')),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Anything playing from it stops'),
          findsOneWidget,
        );
        await tester.tap(
          find.descendant(
            of: find.byType(KalinkaDialog),
            matching: find.text('Uninstall'),
          ),
        );
        // Through the followed restart, which takes a moment, and the overlay
        // putting itself away a moment after; one left showing an error stays
        // until dismissed, spinner and all.
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(seconds: 3));
        final dismiss = find.descendant(
          of: find.byType(RestartOverlay),
          matching: find.text('Dismiss'),
        );
        if (dismiss.evaluate().isNotEmpty) await tester.tap(dismiss);
        await tester.pumpAndSettle();
      }

      await _open(tester, 'spotify');
      await confirmUninstall();
      expect(restart.followed.last, 'Uninstalling Spotify Connect\u2026');
      expect(toasts(), isNot(contains('Spotify Connect uninstalled')));
      Finder failure() => _onPage<PluginSettingsScreen>(
        find.byKey(const ValueKey('plugin-failure')),
      );
      expect(
        tester.widget<Text>(failure()).textSpan!.toPlainText(),
        'Uninstall failed. ${api.record!.error}',
      );

      // A record about another plugin says nothing about this one, and a
      // wait given up claims nothing either way.
      api.record = const PluginOperationRecord(
        pluginId: 'other',
        status: 'failed',
        error: 'Unrelated.',
      );
      restart.follow = 'abandoned';
      await confirmUninstall();
      expect(toasts(), isNot(contains('Spotify Connect uninstalled')));
      expect(failure(), findsNothing);
      expect(api.recordReads, 2);

      // A server that never came back leaves the outcome unknown, and says so.
      restart.follow = 'error';
      await confirmUninstall();
      expect(
        tester.widget<Text>(failure()).textSpan!.toPlainText(),
        contains('did not come back'),
      );
      expect(api.recordReads, 2);
    },
  );

  PluginOperationRecord running(String step, int index, {int count = 5}) =>
      PluginOperationRecord(
        pluginId: 'qobuz',
        operation: PluginOperation.install,
        status: 'running',
        step: step,
        stepIndex: index,
        stepCount: count,
      );
  const done = PluginOperationRecord(
    pluginId: 'qobuz',
    operation: PluginOperation.install,
    status: 'ok',
    step: 'loading',
    stepIndex: 5,
    stepCount: 5,
  );

  testWidgets(
    'a server that carries an operation out as it runs shows how far it has got',
    (tester) async {
      final api = _CatalogApi(_catalog())..applies = true;
      final live = _Live(
        ModulesAndDevices(
          inputModules: [_module('localfiles'), _module('spotify')],
          devices: [],
        ),
      );
      final container = await _container(
        _Proxy({
          'enabled': true,
          'catalog_browsing': true,
          'installation': true,
        }),
        api,
        live: live,
      );
      await _screen(tester, container);
      List<String> toasts() =>
          container.read(toastProvider).map((t) => t.message).toList();
      api.progress.addAll([
        running('downloading', 1),
        running('checking', 2),
        running('installing_package', 3),
        done,
      ]);

      final install = find.byKey(const ValueKey('plugin-install-qobuz'));
      await tester.scrollUntilVisible(install, 150, scrollable: _scrollable);
      await tester.pumpAndSettle();
      await tester.tap(install);
      await tester.pump();
      KalinkaButton button() => tester.widget<KalinkaButton>(install);
      // Greyed out, filling from the left as the server reports its steps.
      expect(button().label, 'Installing\u2026');
      expect(button().variant, KalinkaButtonVariant.neutral);
      expect(button().onTap, isNull);
      expect(button().progress, 0);
      expect(find.byType(RestartOverlay), findsNothing);

      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(button().progress, closeTo(0.2, 1e-9));
      expect(_statusOf(tester, 'qobuz'), 'Downloading\u2026');
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(button().progress, closeTo(0.4, 1e-9));
      expect(_statusOf(tester, 'qobuz'), 'Checking\u2026');

      live.value = ModulesAndDevices(
        inputModules: [..._liveInputs(live), _module('qobuz')],
        devices: [],
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      // Done: nothing said, the row just moved up among the installed.
      expect(toasts(), isEmpty);
      expect(install, findsNothing);
      expect(_badgeOf(tester, 'qobuz')!.label, 'READY');
      expect(api.operationReads, 5);
    },
  );

  testWidgets(
    'an operation the server could not finish fails in place, until put away',
    (tester) async {
      final api = _CatalogApi(_catalog())..applies = true;
      final container = await _container(
        _Proxy({
          'enabled': true,
          'catalog_browsing': true,
          'installation': true,
        }),
        api,
        live: _Live(
          ModulesAndDevices(inputModules: [_module('localfiles')], devices: []),
        ),
      );
      await _screen(tester, container);
      api.progress.add(
        const PluginOperationRecord(
          pluginId: 'qobuz',
          operation: PluginOperation.install,
          status: 'failed',
          step: 'installing_package',
          stepIndex: 3,
          stepCount: 5,
          error: 'apt-get did not complete; see the helper\'s log.',
        ),
      );

      final install = find.byKey(const ValueKey('plugin-install-qobuz'));
      await tester.scrollUntilVisible(install, 150, scrollable: _scrollable);
      await tester.pumpAndSettle();
      await tester.tap(install);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      KalinkaButton button() => tester.widget<KalinkaButton>(install);
      expect(button().label, 'Failed\u2026');
      expect(button().labelColor, KalinkaColors.statusPending);
      expect(button().variant, KalinkaButtonVariant.neutral);
      expect(button().progress, isNull);
      expect(button().enabled, isTrue);
      expect(find.byType(RestartOverlay), findsNothing);
      expect(
        container.read(pluginFailuresProvider)['qobuz']!.message,
        contains('apt-get did not complete'),
      );

      // Tapped, it tries again, and the failure goes with the new attempt.
      api.progress.clear();
      api.applies = false;
      api.running = Completer<void>();
      await tester.tap(install);
      await tester.pump();
      expect(api.runs.length, 2);
      expect(button().label, 'Installing\u2026');
      expect(container.read(pluginFailuresProvider), isEmpty);
      api.running!.complete();
      api.running = null;
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'an operation still under way on the server is picked up when the page opens',
    (tester) async {
      final api = _CatalogApi(_catalog());
      api.progress.addAll([running('installing_environment', 4), done]);
      final live = _Live(
        ModulesAndDevices(inputModules: [_module('localfiles')], devices: []),
      );
      final container = await _container(
        _Proxy({
          'enabled': true,
          'catalog_browsing': true,
          'installation': true,
        }),
        api,
        live: live,
      );
      await _screen(tester, container);
      await tester.pump();

      final install = find.byKey(const ValueKey('plugin-install-qobuz'));
      await tester.scrollUntilVisible(install, 150, scrollable: _scrollable);
      await tester.pumpAndSettle();
      KalinkaButton button() => tester.widget<KalinkaButton>(install);
      expect(button().label, 'Installing\u2026');
      expect(button().progress, closeTo(0.8, 1e-9));
      expect(api.runs, isEmpty);

      live.value = ModulesAndDevices(
        inputModules: [..._liveInputs(live), _module('qobuz')],
        devices: [],
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(install, findsNothing);
      expect(_badgeOf(tester, 'qobuz')!.label, 'READY');
    },
  );

  PluginOperationRecord record(
    String id,
    String pluginId,
    PluginOperation operation,
    String status, {
    String? step,
    int index = 0,
    int count = 5,
    String? error,
  }) => PluginOperationRecord(
    id: id,
    pluginId: pluginId,
    operation: operation,
    status: status,
    step: step,
    stepIndex: index,
    stepCount: count,
    error: error,
  );
  const queueing = {
    'enabled': true,
    'catalog_browsing': true,
    'installation': true,
    'update_checks': true,
    'operation_queue': true,
  };
  const update = PluginOperation.update;
  const install = PluginOperation.install;

  testWidgets(
    'a server that queues takes the next operation while one runs, and each ends in its own row',
    (tester) async {
      final api = _CatalogApi(_catalog())
        ..available = const [
          PluginUpdate(pluginId: 'spotify', version: '0.4.0'),
        ];
      final live = _Live(
        ModulesAndDevices(
          inputModules: [_module('localfiles'), _module('spotify')],
          devices: [],
        ),
      );
      final container = await _container(_Proxy(queueing), api, live: live);
      await _screen(tester, container, size: const Size(900, 1400));
      api.acceptances.addAll([
        const PluginAcceptance(PluginAccepted.applying, id: 'a'),
        const PluginAcceptance(PluginAccepted.queued, id: 'b'),
      ]);
      final failed = record(
        'a',
        'spotify',
        update,
        'failed',
        step: 'installing_package',
        index: 4,
        count: 6,
        error: 'apt-get did not complete.',
      );
      api.reports.addAll([
        PluginOperationsReport(
          queues: true,
          current: record(
            'a',
            'spotify',
            update,
            'running',
            step: 'checking',
            index: 2,
            count: 6,
          ),
          queued: const [
            PluginQueuedOperation(
              id: 'b',
              pluginId: 'qobuz',
              operation: install,
            ),
          ],
        ),
        PluginOperationsReport(
          queues: true,
          current: record(
            'b',
            'qobuz',
            install,
            'running',
            step: 'downloading',
            index: 1,
          ),
          results: [failed],
        ),
        PluginOperationsReport(
          queues: true,
          current: record(
            'b',
            'qobuz',
            install,
            'ok',
            step: 'loading',
            index: 5,
          ),
          results: [failed],
        ),
      ]);

      final updating = find.byKey(const ValueKey('plugin-row-update-spotify'));
      final installing = find.byKey(const ValueKey('plugin-install-qobuz'));
      KalinkaButton button(Finder finder) =>
          tester.widget<KalinkaButton>(finder);
      await tester.tap(updating);
      await tester.pump();
      // Another plugin's button is not held back by this one.
      expect(button(installing).onTap, isNotNull);
      await tester.tap(installing);
      await tester.pump();
      expect(api.runs, [('spotify', update), ('qobuz', install)]);
      expect(button(updating).label, 'Updating\u2026');
      expect(button(installing).label, 'Queued');
      expect(button(installing).onTap, isNull);
      expect(_badgeOf(tester, 'qobuz')!.label, 'QUEUED');
      expect(_statusOf(tester, 'qobuz'), 'Waiting its turn\u2026');

      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(button(updating).progress, closeTo(2 / 6, 1e-9));
      expect(button(installing).label, 'Queued');

      // The update failed on its own; the install moves up.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(button(updating).label, 'Failed\u2026');
      expect(
        container.read(pluginFailuresProvider)['spotify']!.message,
        'apt-get did not complete.',
      );
      expect(button(installing).label, 'Installing\u2026');
      expect(button(installing).progress, closeTo(0.2, 1e-9));
      expect(_statusOf(tester, 'qobuz'), 'Downloading\u2026');

      live.value = ModulesAndDevices(
        inputModules: [..._liveInputs(live), _module('qobuz')],
        devices: [],
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(installing, findsNothing);
      expect(_badgeOf(tester, 'qobuz')!.label, 'READY');
      expect(container.read(pluginOperationsProvider), isEmpty);
      expect(api.reportReads, 3);
    },
  );

  testWidgets(
    'Update all asks for every update in one go, each row following its own',
    (tester) async {
      final api = _CatalogApi(_catalog())
        ..available = const [
          PluginUpdate(pluginId: 'spotify', version: '0.4.0'),
          PluginUpdate(pluginId: 'jamendo', version: '2.0.0'),
        ]
        ..bulk = const PluginUpdatesAccepted(
          accepted: {
            'spotify': PluginAcceptance(PluginAccepted.applying, id: 's'),
          },
          refused: {'jamendo': 'Jamendo is part of the server bundle.'},
        );
      final container = await _container(
        _Proxy(queueing),
        api,
        live: _Live(
          ModulesAndDevices(
            inputModules: [
              _module('localfiles'),
              _module('spotify'),
              _module('jamendo'),
            ],
            devices: [],
          ),
        ),
      );
      await _screen(tester, container, size: const Size(900, 1400));
      expect(find.text('Updates available · 2'), findsOneWidget);
      final all = find.byKey(const ValueKey('plugin-update-all'));
      expect(tester.widget<KalinkaButton>(all).label, 'Update all');
      expect(
        tester.widget<KalinkaButton>(all).variant,
        KalinkaButtonVariant.neutral,
      );
      api.reports.add(
        PluginOperationsReport(
          queues: true,
          current: record(
            's',
            'spotify',
            update,
            'ok',
            step: 'loading',
            index: 6,
            count: 6,
          ),
        ),
      );
      api.available = const [
        PluginUpdate(pluginId: 'jamendo', version: '2.0.0'),
      ];

      await tester.tap(all);
      await tester.pump();
      // As they are listed.
      expect(api.updatedAll, [
        ['jamendo', 'spotify'],
      ]);
      expect(api.runs, isEmpty);
      expect(
        tester
            .widget<KalinkaButton>(
              find.byKey(const ValueKey('plugin-row-update-spotify')),
            )
            .label,
        'Updating\u2026',
      );
      expect(
        container.read(pluginFailuresProvider)['jamendo']!.message,
        'Jamendo is part of the server bundle.',
      );

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin-row-update-spotify')),
        findsNothing,
      );
      // One left: nothing to update all of.
      expect(find.text('Update available · 1'), findsOneWidget);
      expect(all, findsNothing);
    },
  );

  testWidgets(
    'what the server has under way and queued is picked up when the page opens',
    (tester) async {
      final api = _CatalogApi(_catalog())
        ..available = const [
          PluginUpdate(pluginId: 'spotify', version: '0.4.0'),
        ];
      final installed = record(
        'a',
        'qobuz',
        install,
        'ok',
        step: 'loading',
        index: 5,
      );
      api.reports.addAll([
        PluginOperationsReport(
          queues: true,
          current: record(
            'a',
            'qobuz',
            install,
            'running',
            step: 'installing_environment',
            index: 4,
          ),
          queued: const [
            PluginQueuedOperation(
              id: 'b',
              pluginId: 'spotify',
              operation: update,
            ),
          ],
        ),
        PluginOperationsReport(
          queues: true,
          current: record(
            'b',
            'spotify',
            update,
            'running',
            step: 'downloading',
            index: 1,
            count: 6,
          ),
          results: [installed],
        ),
        PluginOperationsReport(
          queues: true,
          current: record(
            'b',
            'spotify',
            update,
            'ok',
            step: 'loading',
            index: 6,
            count: 6,
          ),
          results: [installed],
        ),
      ]);
      final live = _Live(
        ModulesAndDevices(
          inputModules: [_module('localfiles'), _module('spotify')],
          devices: [],
        ),
      );
      final container = await _container(_Proxy(queueing), api, live: live);
      await _screen(tester, container, size: const Size(900, 1400));
      await tester.pump();

      final installing = find.byKey(const ValueKey('plugin-install-qobuz'));
      final updating = find.byKey(const ValueKey('plugin-row-update-spotify'));
      KalinkaButton button(Finder finder) =>
          tester.widget<KalinkaButton>(finder);
      expect(button(installing).label, 'Installing\u2026');
      expect(button(installing).progress, closeTo(0.8, 1e-9));
      expect(button(updating).label, 'Queued');
      expect(api.runs, isEmpty);

      live.value = ModulesAndDevices(
        inputModules: [..._liveInputs(live), _module('qobuz')],
        devices: [],
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(button(updating).label, 'Updating\u2026');
      api.available = const [];
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(installing, findsNothing);
      expect(updating, findsNothing);
      expect(_badgeOf(tester, 'qobuz')!.label, 'READY');
      expect(container.read(pluginOperationsProvider), isEmpty);
    },
  );
}

List<ModuleInfo> _liveInputs(_Live live) => live.value.inputModules;
