import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:kalinka/widgets/settings_controls/settings_section.dart';
import 'package:kalinka/widgets/settings_navigation.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/display_date_format.dart';
import 'package:kalinka/providers/display_settings_provider.dart';
import 'package:kalinka/data_model/browse_filters.dart';
import 'package:kalinka/data_model/plugin_catalog.dart';
import 'package:kalinka/data_model/log_export.dart';
import 'package:kalinka/data_model/presentation_schema.dart';
import 'package:kalinka/widgets/expert_settings_screen.dart';
import 'package:kalinka/providers/log_export_provider.dart';
import 'package:kalinka/providers/app_update_provider.dart';
import 'package:kalinka/providers/app_version_provider.dart';
import 'package:kalinka/providers/settings_updates_provider.dart';
import 'package:kalinka/providers/update_preview.dart';
import 'package:kalinka/widgets/plugin_issue_mark.dart';
import 'package:kalinka/widgets/settings_update_badge.dart';
import 'package:kalinka/providers/box_control_provider.dart';
import 'package:kalinka/providers/power_off_status_provider.dart';
import 'package:kalinka/providers/supervisor_api.dart';
import 'package:kalinka/data_model/renderer_config.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/catalog_cards_provider.dart';
import 'package:kalinka/providers/catalog_sources_provider.dart';
import 'package:kalinka/providers/collection_edit_provider.dart';
import 'package:kalinka/providers/collections_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/modules_state_provider.dart';
import 'package:kalinka/providers/plugin_catalog_provider.dart';
import 'package:kalinka/providers/plugin_issues_provider.dart';
import 'package:kalinka/providers/queue_features_provider.dart';
import 'package:kalinka/providers/renderer_host_provider.dart';
import 'package:kalinka/providers/storage_volumes_provider.dart';
import 'package:kalinka/renderer/renderer_identity.dart';
import 'package:kalinka/providers/renderer_settings_provider.dart';
import 'package:kalinka/providers/shell_nav_provider.dart';
import 'package:kalinka/providers/renderer_settings_route_provider.dart';
import 'package:kalinka/providers/restart_provider.dart';
import 'package:kalinka/providers/search_session_provider.dart';
import 'package:kalinka/providers/server_info_provider.dart';
import 'package:kalinka/providers/server_update_provider.dart';
import 'package:kalinka/providers/settings_provider.dart';
import 'package:kalinka/screens/plugin_catalog_screen.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/widgets/log_export_dialog.dart';
import 'package:kalinka/widgets/settings_controls/settings_toggle.dart';
import 'package:kalinka/widgets/settings_controls/settings_action_row.dart';
import 'package:kalinka/screens/renderer_settings_screen.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/utils/local_platform.dart';
import 'package:kalinka/theme/kalinka_icons.dart';
import 'package:kalinka/widgets/home/home_source_list.dart';
import 'package:kalinka/widgets/mini_player.dart';
import 'package:kalinka/widgets/keyboard/app_keyboard_navigation.dart';
import 'package:kalinka/widgets/keyboard/on_screen_keyboard_host.dart';
import 'package:kalinka/widgets/now_playing_content.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart'
    show RendererConfigException;
import 'package:kalinka/providers/toast_provider.dart';
import 'package:kalinka/widgets/renderer_upgrade_dialog.dart';
import 'package:kalinka/widgets/kalinka_button.dart';
import 'package:kalinka/widgets/output_settings_dropdown.dart';
import 'package:kalinka/widgets/renderer_switcher.dart';
import 'package:kalinka/widgets/search/search_composer.dart';
import 'package:kalinka/widgets/search/search_session_view.dart';
import 'package:kalinka/widgets/search/catalog_cards_section.dart';
import 'package:kalinka/widgets/search/collections_section.dart';
import 'package:kalinka/widgets/search/results_view.dart';
import 'package:kalinka/widgets/shell_navigation.dart';
import 'package:kalinka/widgets/server_chip.dart';
import 'package:kalinka/widgets/server_sheet.dart';
import 'package:kalinka/widgets/settings_renderer.dart';

import 'support/focus.dart';
import 'support/home_shell.dart';
import 'support/tooltip.dart';

final _modules = [
  for (final (id, title, icon) in [
    ('localfiles', 'My Library', 'folder_outlined'),
    ('tidal', 'TIDAL', 'music_note_outlined'),
    ('jamendo', 'Jamendo', 'music_note_outlined'),
  ])
    ModuleInfo(
      name: id,
      title: title,
      icon: icon,
      enabled: true,
      state: ModuleState.ready,
      capabilities: const [ModuleCapability.catalogs],
    ),
];

BrowseItem _catalog(String source, String name, {String id = 'root'}) =>
    BrowseItem(
      id: 'kalinka:$source:catalog:$id',
      name: name,
      canBrowse: true,
      canAdd: false,
      catalog: Catalog(id: 'kalinka:$source:catalog:$id', title: name),
    );

class _Api extends HomeApi {
  int searchCalls = 0;

  @override
  Future<BrowseItemsList> searchMatches(
    String query, {
    List<String>? sources,
  }) async {
    searchCalls++;
    return BrowseItemsList(0, 1, 1, [
      BrowseItem(
        id: 'kalinka:${sources!.single}:track:evening',
        canBrowse: false,
        canAdd: true,
        track: Track(
          id: 'evening',
          title: 'Evening music',
          duration: 180,
          performer: Artist(id: 'artist', name: 'Someone'),
        ),
      ),
    ]);
  }

  @override
  Future<BrowseItemsList> browse(
    String id, {
    int offset = 0,
    int limit = 10,
    String? filter,
  }) async {
    final items = id.isEmpty
        ? [for (final module in _modules) _catalog(module.name, module.title)]
        : [
            for (var i = 0; i < 15; i++)
              _catalog('localfiles', 'Album collection $i', id: 'albums-$i'),
          ];
    return BrowseItemsList(
      offset,
      limit,
      items.length,
      items.skip(offset).take(limit).toList(),
    );
  }
}

class _RendererApi extends _Api {
  @override
  Future<List<RendererInfo>> listRenderers() async => const [
    RendererInfo(
      rendererId: 'living',
      friendlyName: 'Living Room',
      status: 'connected',
      active: true,
      selected: true,
    ),
  ];

  @override
  Future<RendererConfigSnapshot> getRendererConfig(String rendererId) async =>
      RendererConfigSnapshot.fromJson({
        'sections': [
          {
            'path': 'output',
            'title': 'Output',
            'fields': [
              for (final name in ['Mono', 'Mute', 'Normalise'])
                {
                  'path': 'output.$name',
                  'title': name,
                  'type': 'bool',
                  'value': 'false',
                },
              {
                'path': 'output.name',
                'title': 'Output name',
                'type': 'string',
                'value': '',
              },
            ],
          },
        ],
      });
}

/// Outputs of which only a connected, compatible one answers for its settings.
class _OutputsApi extends _RendererApi {
  _OutputsApi(this.outputs);

  final List<RendererInfo> outputs;
  final upgraded = <String>[];

  @override
  Future<List<RendererInfo>> listRenderers() async => outputs;

  @override
  Future<RendererConfigSnapshot> getRendererConfig(String rendererId) async {
    final asked = outputs.singleWhere((r) => r.rendererId == rendererId);
    if (!asked.isConnected || !asked.compatible) {
      throw RendererConfigException('${asked.friendlyName} did not answer');
    }
    return super.getRendererConfig(rendererId);
  }

  @override
  Future<String> upgradeRenderer(String rendererId) async {
    upgraded.add(rendererId);
    return '';
  }
}

class _SearchRendererApi extends _RendererApi {
  int configReads = 0;

  @override
  Future<RendererConfigSnapshot> getRendererConfig(String rendererId) async {
    configReads++;
    return RendererConfigSnapshot.fromJson({
      'sections': [
        {
          'path': 'output',
          'title': 'Output',
          'fields': [
            {
              'path': 'output.device',
              'title': 'Output device',
              'type': 'string',
              'value': 'DAC',
            },
            {
              'path': 'output.channel_map',
              'title': 'Map',
              'type': 'string',
              'value': 'L R SUB',
            },
            {
              'path': 'output.subwoofer',
              'title': 'Subwoofer',
              'type': 'bool',
              'value': 'false',
            },
            {
              'path': 'output.crossover_hz',
              'title': 'Crossover',
              'type': 'int',
              'value': '80',
            },
          ],
        },
      ],
    });
  }
}

class _Settings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState();
  @override
  Future<void> loadConfig({bool preserveStagedChanges = false}) async {}
  void stage() => state = state.copyWith(stagedChanges: {'example': true});
}

class _Restart extends RestartNotifier {
  @override
  RestartState build() => const RestartState();
  void complete() =>
      state = const RestartState(isRestarting: true, isDone: true);
}

class _IdlePluginOperations extends PluginOperationsNotifier {
  @override
  Future<void> reattach() async {}
}

Finder _nav(String id) => find.byKey(ValueKey('navigation-$id'));

final _dialogDiscard = find.byKey(
  const ValueKey('pending-changes-dialog-discard'),
);

/// Dismisses the leave dialog by its scrim, which stays on the page.
Future<void> _stay(WidgetTester tester) async {
  await tester.tapAt(const Offset(4, 4));
  await tester.pumpAndSettle();
}

const _streamerBox = BoxControl(
  SupervisorInfo(
    version: 'test',
    protocol: 1,
    minProtocol: 1,
    serverId: 'home-shell',
    actions: {'reboot', 'poweroff'},
  ),
  'home-shell',
);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  TextScaler textScaler = TextScaler.noScaling,
  bool reducedMotion = false,
  bool onScreenKeyboard = false,
  Key? captureKey,
  _Api? api,
  List<Override> extra = const [],
  SettableQueue? queue,
}) => pumpHomeShell(
  tester,
  queue: queue ?? SettableQueue(queueOf(3)),
  api: api ?? _Api(),
  size: size,
  sources: _modules,
  textScaler: textScaler,
  reducedMotion: reducedMotion,
  onScreenKeyboard: onScreenKeyboard,
  themed: true,
  captureKey: captureKey,
  collections: const CollectionsShelf(
    plan: CatalogCardPlan(
      id: 'kalinka:collections:catalog:root',
      title: 'Your collections',
      sourceName: 'collections',
    ),
    items: [],
    total: 0,
  ),
  overrides: [
    // This shell has no installed package or public release feed.
    appVersionProvider.overrideWith(
      (_) async => PackageInfo(
        appName: 'Kalinka',
        packageName: 'test',
        version: '',
        buildNumber: '',
      ),
    ),
    settingsProvider.overrideWith(_Settings.new),
    restartProvider.overrideWith(_Restart.new),
    serverInfoProvider.overrideWith(
      (ref) async =>
          const ServerInfo(version: 'test', latencyMs: 1, pluginCatalog: true),
    ),
    modulesStateProvider.overrideWithBuild(
      (ref, _) async =>
          ModulesAndDevices(inputModules: _modules, devices: const []),
    ),
    pluginCatalogProvider.overrideWith(
      (ref) async => const PluginCatalog(status: 'available'),
    ),
    pluginOperationsProvider.overrideWith(_IdlePluginOperations.new),
    serverUpdateProvider.overrideWith((ref) async => null),
    ...extra,
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Optional review captures use the bundled fonts, just like the real app.
  final captures = kIsWeb ? null : Platform.environment['KALINKA_REVIEW_DIR'];
  setUpAll(() async {
    if (captures == null) return;
    for (final (family, file) in [
      ('IBM Plex Sans', 'IBMPlexSans-Regular.ttf'),
      ('IBM Plex Sans', 'IBMPlexSans-SemiBold.ttf'),
      ('IBM Plex Mono', 'IBMPlexMono-Regular.ttf'),
      ('Playfair Display', 'PlayfairDisplay-Regular.ttf'),
    ]) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('assets/fonts/$file'))).load();
    }
    final material = File(
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (material.existsSync()) {
      await (FontLoader('MaterialIcons')..addFont(
            Future.value(ByteData.sublistView(material.readAsBytesSync())),
          ))
          .load();
    }
  });

  Future<void> capture(
    WidgetTester tester,
    GlobalKey captureKey,
    String filename,
  ) async {
    if (captures == null) return;
    await tester.runAsync(() async {
      final boundary =
          captureKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$captures/$filename.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets(
    'the update preview keeps app actions inside Software updates',
    (tester) async {
      final key = GlobalKey();
      final phone = defaultTargetPlatform == TargetPlatform.android;
      await _pump(
        tester,
        size: phone ? const Size(375, 812) : const Size(1440, 900),
        captureKey: key,
        extra: updatePreviewOverrides(enabled: true),
      );
      expect(
        find.text(phone ? 'Open Google Play' : 'Download update'),
        findsNothing,
      );
      final settings = phone
          ? find.byKey(const ValueKey('music-sources-settings-button'))
          : _nav('configuration');
      expect(
        find.descendant(
          of: settings,
          matching: find.byType(SettingsUpdateBadge),
        ),
        findsOneWidget,
      );
      expect(settings.hitTestable(), findsOneWidget);
      await capture(tester, key, phone ? 'preview-android' : 'preview-home');
      expect(find.byIcon(Icons.system_update_alt), findsNothing);
      expect(find.byTooltip('Dismiss this update notice'), findsNothing);
      await tester.tap(find.byType(ServerChip));
      await tester.pumpAndSettle();
      final menu = find.byType(ServerSheetContent);
      final menuBadge = find.descendant(
        of: menu,
        matching: find.byType(SettingsUpdateBadge),
      );
      expect(
        find.descendant(
          of: menuBadge,
          matching: find.byIcon(Icons.settings_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.text(phone ? 'Open Google Play' : 'Download update'),
        findsNothing,
      );
      await capture(
        tester,
        key,
        phone ? 'preview-android-menu' : 'preview-menu',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.ensureVisible(settings);
      await tester.pumpAndSettle();
      if (phone) {
        await tester.tap(settings);
      } else {
        expect(await tabTo(tester, find.byType(ShellNavigation)), isTrue);
        for (var i = 0; i < 12 && !focusIsOn(settings); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
        }
        expect(focusIsOn(settings), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      }
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      for (final item in ['sources', 'devices', 'server']) {
        final tile = find.byKey(ValueKey('settings-tile-$item'));
        expect(
          find.descendant(of: tile, matching: find.byIcon(Icons.circle)),
          findsOneWidget,
        );
      }
      await capture(
        tester,
        key,
        phone ? 'preview-android-settings' : 'preview-settings',
      );
      final general = find.byKey(const ValueKey('settings-tile-server'));
      await tester.ensureVisible(general);
      await tester.pumpAndSettle();
      await tester.tap(
        general,
        kind: phone ? ui.PointerDeviceKind.touch : ui.PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('server-software-updates'));
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      expect(find.text('Software updates'), findsOneWidget);
      expect(find.text('Update available'), findsOneWidget);
      expect(
        find.descendant(
          of: card,
          matching: find.text(phone ? 'Open Google Play' : 'Download update'),
        ),
        findsOneWidget,
      );
      if (!phone) expect(find.text('Release notes'), findsOneWidget);
      await capture(tester, key, phone ? 'update-android' : 'update-desktop');
    },
    skip: kIsWeb,
    variant: TargetPlatformVariant({
      if (isLinuxX64) TargetPlatform.linux else TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );

  for (final preview in [false, true]) {
    testWidgets(
      'server-managed clients show only streamer updates on Home and in the menu (preview: $preview)',
      (tester) async {
        final key = GlobalKey();
        final container = await _pump(
          tester,
          captureKey: key,
          extra: [
            // On the VM exercise flutter-pi browsing Home, with kiosk mode off.
            // In the browser exercise its actual platform, including mobile web.
            if (!kIsWeb && !const bool.fromEnvironment('KALINKA_FLUTTER_PI'))
              flutterPiProvider.overrideWithValue(true),
            kioskLaunchProvider.overrideWithValue(false),
            supervisorApiProvider.overrideWithValue(null),
            if (preview)
              ...updatePreviewOverrides(enabled: true)
            else
              settingsUpdatesProvider.overrideWithValue((
                sources: 0,
                devices: 0,
                system: true,
                app: false,
              )),
          ],
        );
        expect(await container.read(appUpdateProvider.future), isNull);
        expect(container.read(appVersionProvider.exists), isFalse);
        expect(find.byIcon(Icons.system_update_alt), findsNothing);
        expect(
          find.descendant(
            of: _nav('configuration'),
            matching: find.byType(SettingsUpdateBadge),
          ),
          findsOneWidget,
        );
        void expectNoControllerOffer() {
          expect(find.byTooltip('Dismiss this update notice'), findsNothing);
          expect(find.text('Download update'), findsNothing);
          expect(find.text('Open Google Play'), findsNothing);
        }

        expectNoControllerOffer();
        if (preview) await capture(tester, key, 'preview-server-managed');
        await tester.tap(find.byType(ServerChip));
        await tester.pumpAndSettle();
        final menu = find.byType(ServerSheetContent);
        expect(
          find.descendant(of: menu, matching: find.byType(SettingsUpdateBadge)),
          findsOneWidget,
        );
        expectNoControllerOffer();
      },
      variant: TargetPlatformVariant({
        TargetPlatform.linux,
        if (kIsWeb) TargetPlatform.android,
      }),
    );
  }

  for (final (name, size, scale, settingsKey) in [
    ('phone', const Size(375, 812), 1.0, 'music-sources-settings-button'),
    ('large-type', const Size(320, 640), 2.0, 'music-sources-settings-button'),
    ('desktop', const Size(1440, 900), 1.0, 'navigation-configuration'),
    ('landscape', const Size(812, 375), 1.0, 'music-sources-settings-button'),
    ('tablet', const Size(900, 900), 1.0, 'navigation-configuration'),
  ]) {
    testWidgets('$name puts a stable dot on the gear only', (tester) async {
      final key = GlobalKey();
      var updates = (sources: 0, devices: 0, system: false, app: false);
      final container = await _pump(
        tester,
        size: size,
        textScaler: TextScaler.linear(scale),
        reducedMotion: true,
        captureKey: key,
        extra: [settingsUpdatesProvider.overrideWith((ref) => updates)],
      );
      final settings = find.byKey(ValueKey(settingsKey));
      final gear = find.descendant(
        of: settings,
        matching: find.byIcon(Icons.settings_outlined),
      );
      final label = find.descendant(
        of: settings,
        matching: find.text('Settings'),
      );
      final dot = find.descendant(
        of: settings,
        matching: find.byKey(const ValueKey('settings-gear-dot')),
      );
      final server = find.byType(ServerChip);
      await tester.ensureVisible(settings);
      await tester.pumpAndSettle();
      final original = (
        tester.getRect(gear),
        tester.getRect(label),
        tester.getRect(server),
      );
      expect(dot, findsNothing);
      for (final (next, description) in [
        (
          (sources: 0, devices: 0, system: false, app: true),
          'App update available',
        ),
        (
          (sources: 0, devices: 1, system: false, app: false),
          'Plugin update available',
        ),
        (
          (sources: 0, devices: 0, system: true, app: false),
          'Streamer update available',
        ),
        (
          (sources: 1, devices: 1, system: true, app: false),
          'Streamer and plugin updates available',
        ),
      ]) {
        updates = next;
        container.invalidate(settingsUpdatesProvider);
        await tester.pumpAndSettle();
        expect(findTooltip('Settings, $description'), findsWidgets);
        expect(find.byIcon(Icons.system_update_alt), findsNothing);
        expect((
          tester.getRect(gear),
          tester.getRect(label),
          tester.getRect(server),
        ), original);
        expect(tester.getSize(dot), const Size.square(8));
        expect(
          tester.getCenter(dot),
          tester.getRect(gear).topRight + const Offset(-2, 2),
        );
        final decoration =
            tester.widget<DecoratedBox>(dot).decoration as BoxDecoration;
        expect(decoration.color, KalinkaColors.statusPending);
        expect(decoration.border, isNotNull);
      }
      await capture(tester, key, 'updates-$name');
      updates = (sources: 0, devices: 0, system: false, app: false);
      container.invalidate(settingsUpdatesProvider);
      await tester.pumpAndSettle();
      expect(dot, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (name, size, settingsKey) in [
    ('phone', const Size(375, 812), 'music-sources-settings-button'),
    ('desktop', const Size(1440, 900), 'navigation-configuration'),
    ('tablet', const Size(900, 900), 'navigation-configuration'),
  ]) {
    testWidgets('$name marks plugin issues on the gear and in Settings', (
      tester,
    ) async {
      final key = GlobalKey();
      var updates = (sources: 0, devices: 0, system: false, app: false);
      final container = await _pump(
        tester,
        size: size,
        reducedMotion: true,
        captureKey: key,
        extra: [settingsUpdatesProvider.overrideWith((ref) => updates)],
      );
      ModuleInfo module(
        String id,
        String title,
        ModuleState state, {
        bool enabled = true,
      }) => ModuleInfo(name: id, title: title, enabled: enabled, state: state);
      Future<void> report({
        ModuleState library = ModuleState.ready,
        ModuleState amplifier = ModuleState.ready,
        bool amplifierOn = true,
      }) async {
        container.read(modulesStateProvider.notifier).state = AsyncData(
          ModulesAndDevices(
            inputModules: [
              module('localfiles', 'My Library', library),
              module('jamendo', 'Jamendo', ModuleState.ready),
            ],
            devices: [
              module('musiccast', 'MusicCast', amplifier, enabled: amplifierOn),
              // It has no plugin page, so nothing to lead to.
              module('kalinka-renderer', 'Renderer', ModuleState.error),
            ],
          ),
        );
        await tester.pumpAndSettle();
      }

      final settings = find.byKey(ValueKey(settingsKey));
      final gear = find.descendant(
        of: settings,
        matching: find.byIcon(Icons.settings_outlined),
      );
      final mark = find.descendant(
        of: settings,
        matching: find.byKey(const ValueKey('settings-gear-issue')),
      );
      final dot = find.descendant(
        of: settings,
        matching: find.byKey(const ValueKey('settings-gear-dot')),
      );
      PluginIssue shown(Finder within) => tester
          .widget<PluginIssueMark>(
            find.descendant(
              of: within,
              matching: find.byType(PluginIssueMark),
              matchRoot: true,
            ),
          )
          .issue;

      await report();
      final original = tester.getRect(gear);
      expect(mark, findsNothing);
      await report(amplifier: ModuleState.error, amplifierOn: false);
      expect(mark, findsNothing, reason: 'a disabled plugin is no issue');
      await report(library: ModuleState.warning);
      expect(shown(mark), PluginIssue.warning);
      expect(findTooltip('Settings, Plugin warning'), findsWidgets);
      await capture(tester, key, 'issue-warning-$name');
      await report(library: ModuleState.warning, amplifier: ModuleState.error);
      expect(shown(mark), PluginIssue.error);
      expect(findTooltip('Settings, Plugin error'), findsWidgets);
      expect(tester.getRect(gear), original);
      await capture(tester, key, 'issue-error-$name');

      // An update takes the gear's one mark, and hands it back.
      updates = (sources: 0, devices: 0, system: true, app: false);
      container.invalidate(settingsUpdatesProvider);
      await tester.pumpAndSettle();
      expect(mark, findsNothing);
      expect(dot, findsOneWidget);
      updates = (sources: 1, devices: 0, system: false, app: false);
      container.invalidate(settingsUpdatesProvider);
      await tester.pumpAndSettle();
      expect(dot, findsOneWidget);

      await tester.ensureVisible(settings);
      await tester.tap(settings);
      await tester.pumpAndSettle();
      // Opening Settings rereads the modules.
      await report(library: ModuleState.warning, amplifier: ModuleState.error);
      final sources = find.byKey(const ValueKey('settings-tile-sources'));
      expect(shown(sources), PluginIssue.warning);
      expect(
        find.descendant(of: sources, matching: find.byIcon(Icons.circle)),
        findsOneWidget,
      );
      expect(
        shown(find.byKey(const ValueKey('settings-tile-devices'))),
        PluginIssue.error,
      );
      await capture(tester, key, 'issue-overview-$name');

      Finder row(String id) => find.byKey(ValueKey('settings-nav-$id'));
      Finder rowMark(String id) =>
          find.descendant(of: row(id), matching: find.byType(PluginIssueMark));
      final menu = find.byKey(const ValueKey('settings-sections'));
      Future<void> showMenu() async {
        if (menu.evaluate().isEmpty) return;
        await tester.tap(menu.last);
        await tester.pumpAndSettle();
      }

      await showMenu();
      expect(shown(row('sources')), PluginIssue.warning);
      expect(shown(row('devices')), PluginIssue.error);
      await capture(tester, key, 'issue-folded-$name');
      await tester.tap(row('sources'));
      await tester.pumpAndSettle();
      await showMenu();
      expect(rowMark('sources'), findsNothing);
      expect(shown(row('plugin-localfiles')), PluginIssue.warning);
      expect(rowMark('plugin-jamendo'), findsNothing);
      expect(shown(row('devices')), PluginIssue.error);
      await capture(tester, key, 'issue-unfolded-$name');
      await report();
      if (menu.evaluate().isEmpty) {
        expect(find.byType(PluginIssueMark), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a plugin issue stays off the gear while browsing or in kiosk', (
    tester,
  ) async {
    final container = await _pump(tester);
    container.read(modulesStateProvider.notifier).state = AsyncData(
      ModulesAndDevices(
        inputModules: [
          ModuleInfo(
            name: 'localfiles',
            title: 'My Library',
            enabled: true,
            state: ModuleState.warning,
          ),
        ],
        devices: const [],
      ),
    );
    await tester.pumpAndSettle();
    final mark = find.byKey(const ValueKey('settings-gear-issue'));
    expect(mark, findsWidgets);
    await tester.tap(_nav('source-localfiles'));
    await tester.pumpAndSettle();
    expect(mark, findsNothing);
    await tester.tap(_nav('home'));
    await tester.pumpAndSettle();
    expect(mark, findsWidgets);
    container.read(kioskProvider.notifier).enter();
    await tester.pumpAndSettle();
    expect(mark, findsNothing);
  });

  testWidgets(
    'an app update follows the Home gear and General, never browsing or kiosk',
    (tester) async {
      final offer = AppUpdate.googlePlay(20);
      final container = await _pump(
        tester,
        extra: [appUpdateProvider.overrideWithBuild((ref, _) async => offer)],
      );
      final dot = find.byKey(const ValueKey('settings-gear-dot'));
      expect(dot, findsWidgets);
      expect(find.text(offer.title), findsNothing);
      await tester.tap(_nav('source-localfiles'));
      await tester.pumpAndSettle();
      expect(dot, findsNothing);
      await tester.tap(find.byType(ServerChip));
      await tester.pumpAndSettle();
      expect(dot, findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(_nav('home'));
      await tester.pumpAndSettle();
      expect(dot, findsWidgets);
      container.read(kioskProvider.notifier).enter();
      await tester.pumpAndSettle();
      expect(container.read(settingsUpdateDescriptionProvider), isNull);
      expect(dot, findsNothing);
    },
  );

  testWidgets('the rail hides its update dot while Now Playing covers Home', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(900, 900),
      extra: updatePreviewOverrides(enabled: true),
    );
    final settings = _nav('configuration');
    final dot = find.descendant(
      of: settings,
      matching: find.byKey(const ValueKey('settings-gear-dot')),
    );
    expect(dot, findsOneWidget);
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingContent), findsOneWidget);
    expect(settings.hitTestable(), findsOneWidget);
    expect(dot, findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(dot, findsOneWidget);
  });

  testWidgets('each source keeps its own history and never changes playback', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final container = await _pump(tester);
    final queue = container.read(playQueueStateStoreProvider);
    await tester.tap(_nav('source-localfiles'));
    await tester.pumpAndSettle();
    final local = container.read(searchSessionProvider);
    expect(local.catalogPage.id, 'kalinka:localfiles:catalog:root');
    expect(
      tester.getSemantics(
        find.descendant(
          of: _nav('source-localfiles'),
          matching: find.byType(MergeSemantics),
        ),
      ),
      matchesSemantics(
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasSelectedState: true,
        isSelected: true,
        hasTapAction: true,
        label: 'My Library',
        isFocusable: true,
        hasFocusAction: true,
      ),
    );
    await tester.tap(_nav('source-tidal'));
    await tester.pumpAndSettle();
    expect(
      container.read(searchSessionProvider).catalogPage.id,
      'kalinka:tidal:catalog:root',
    );
    // A source comes back as it was left.
    await tester.tap(_nav('source-localfiles'));
    await tester.pumpAndSettle();
    expect(container.read(searchSessionProvider).visitId, local.visitId);
    // Its first page goes Home, not to the source shown before it.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(container.read(searchSessionProvider).atHome, isTrue);
    expect(container.read(playQueueStateStoreProvider), same(queue));
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  for (final size in [const Size(1440, 900), const Size(375, 812)]) {
    testWidgets(
      'Results returns to the last search without another request at $size',
      (tester) async {
        final api = _Api();
        final container = await _pump(tester, size: size, api: api);
        Future<void> navigate(String id) async {
          if (size.width < 720) {
            while (!container.read(searchSessionProvider).atHome) {
              await tester.tap(find.byTooltip('Back'));
              await tester.pumpAndSettle();
            }
            if (id == 'results') {
              await tester.tap(find.byTooltip('Back to search results'));
            } else if (id == 'source-localfiles') {
              final source = find.byKey(
                const ValueKey('home-source-localfiles'),
              );
              await tester.ensureVisible(source);
              await tester.pumpAndSettle();
              await tester.tap(source);
              await tester.pumpAndSettle();
              expect(container.read(searchSessionProvider).atHome, isFalse);
            }
          } else {
            await tester.tap(_nav(id));
          }
          await tester.pumpAndSettle();
        }

        if (size.width < 720) {
          expect(find.byType(Drawer), findsNothing);
          expect(find.byTooltip('Back to search results'), findsNothing);
        } else {
          final button = tester.widget<TextButton>(
            find.descendant(
              of: _nav('results'),
              matching: find.byType(TextButton),
            ),
          );
          expect(button.onPressed, isNull);
          expect(
            findTooltip('Search results appear after your first search'),
            findsOneWidget,
          );
        }

        await tester.tap(
          find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.label == 'Search',
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(SearchComposer),
            matching: find.byType(TextField),
          ),
          'Evening music',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        final notifier = container.read(searchSessionProvider.notifier);
        notifier.setResultsFilter(const BrowseFilterQuery(sources: ['tidal']));
        await tester.pumpAndSettle();
        final original = container.read(searchSessionProvider);
        final calls = api.searchCalls;
        expect(calls, 3);

        for (final destination in ['home', 'source-localfiles']) {
          await navigate(destination);
          expect(find.bySemanticsLabel('Back to results'), findsNothing);
          expect(find.text('RESULTS'), findsNothing);
          await navigate('results');
          final resumed = container.read(searchSessionProvider);
          expect(resumed.activeView, FindMusicView.results);
          expect(resumed.searchQuery, original.searchQuery);
          expect(resumed.results, same(original.results));
          expect(resumed.resultsFilter, original.resultsFilter);
          expect(api.searchCalls, calls);
          expect(find.byType(ResultsView).hitTestable(), findsOneWidget);
          expect(find.byType(SearchComposer), findsNothing);
        }
        // Results' first page goes Home, at every width.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(container.read(searchSessionProvider).atHome, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'phone report stays in the settings pane through typing and rotation',
    (tester) async {
      final container = await _pump(tester, size: const Size(390, 844));
      container.read(settingsOverviewRequestProvider.notifier).open();
      await tester.pumpAndSettle();

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.byKey(const ValueKey('settings-tile-support')));
      await tap(find.text('Report a problem'));
      final input = find.descendant(
        of: find.byType(SettingsPane),
        matching: find.byType(TextField),
      );
      expect(input, findsOneWidget);
      expect(find.byType(MiniPlayer).hitTestable(), findsOneWidget);
      const text = 'Playback stops\nI expected another track.';
      await tester.enterText(input, text);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      final review = find.text('Review report');
      await tester.ensureVisible(review);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(review).dy, lessThanOrEqualTo(844 - 320));
      tester.view.resetViewInsets();
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      await tap(review);
      expect(find.textContaining(text, findRichText: true), findsWidgets);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      await tap(review);
      await tap(find.text('Done'));
      expect(find.text('Export recent logs'), findsOneWidget);
      expect(find.byType(MiniPlayer).hitTestable(), findsOneWidget);
    },
  );

  testWidgets('the server menu can prepare a connection report offline', (
    tester,
  ) async {
    // The off-line shell keeps its animation running behind the sheet.
    Future<void> advance() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    final container = await _pump(tester);
    (container.read(connectionStateProvider.notifier) as SettableConnection)
        .set(ConnectionStatus.offline);
    await advance();
    await tester.tap(find.byType(ServerChip));
    await advance();
    await tester.tap(find.text('Report a problem'));
    await advance();
    expect(find.text('Connecting to a streamer'), findsOneWidget);
    expect(find.text('Download logs separately'), findsNothing);
    await tester.tap(find.text('Review report'));
    await advance();
    expect(find.textContaining('Connection · offline'), findsOneWidget);
    expect(find.textContaining('Kalinka server version'), findsNothing);
    expect(find.text('Copy report'), findsOneWidget);
  });

  testWidgets(
    'saved results remain reachable offline and clear with the search',
    (tester) async {
      final container = await _pump(tester);
      final notifier = container.read(searchSessionProvider.notifier);
      notifier.submit('Evening music');
      await tester.pumpAndSettle();
      await tester.tap(_nav('home'));
      await tester.pumpAndSettle();
      (container.read(connectionStateProvider.notifier) as SettableConnection)
          .set(ConnectionStatus.offline);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(_nav('results'));
      await tester.pump();
      expect(
        container.read(searchSessionProvider).activeView,
        FindMusicView.results,
      );
      notifier.clearSearch();
      await tester.pump();
      final button = tester.widget<TextButton>(
        find.descendant(of: _nav('results'), matching: find.byType(TextButton)),
      );
      expect(button.onPressed, isNull);
    },
  );

  for (final (size, kind, kiosk) in [
    (const Size(1440, 900), ui.PointerDeviceKind.mouse, false),
    (const Size(1024, 600), ui.PointerDeviceKind.touch, true),
  ]) {
    testWidgets('keyboard rail overlays browsing and hands back to $kind', (
      tester,
    ) async {
      final container = await _pump(
        tester,
        size: size,
        extra: [
          localDisplayKioskProvider.overrideWithValue(kiosk),
          supervisorApiProvider.overrideWithValue(null),
        ],
      );
      final rail = find.byKey(const ValueKey('navigation-rail'));
      final home = _nav('home');
      final source = _nav('source-localfiles');
      final pane = find.byType(SearchSessionView);
      final normal = tester.getSize(rail).width;
      expect(normal, size.width == 1440 ? 200 : 88);
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await press(LogicalKeyboardKey.mediaPlayPause);
      expect(tester.getSize(rail).width, normal);
      await press(LogicalKeyboardKey.tab);
      expect(focusIsOn(home), isTrue);
      expect(tester.getSize(rail).width, 200);
      final paneWithLabels = tester.getRect(pane);
      expect(paneWithLabels.left, 64);
      final homeNode = traversableFocusNodesIn(home).single;
      await press(LogicalKeyboardKey.arrowRight);
      expect(tester.getSize(rail).width, 64);
      expect(tester.getRect(pane), paneWithLabels);
      expect(traversableFocusNodesIn(home).single, same(homeNode));
      final button = find.descendant(
        of: source,
        matching: find.byType(TextButton),
      );
      expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(48));
      expect(
        tester.getSemantics(button),
        isSemantics(label: 'My Library', isButton: true),
      );
      await press(LogicalKeyboardKey.escape);
      expect(focusIsOn(home), isTrue);
      expect(tester.getSize(rail).width, 200);
      await press(LogicalKeyboardKey.arrowRight);

      final gesture = await tester.createGesture(kind: kind);
      final position = tester.getCenter(source);
      if (kind == ui.PointerDeviceKind.mouse) {
        await gesture.addPointer(location: Offset.zero);
        await gesture.moveTo(position);
        await tester.pump();
        expect(tester.getSize(rail).width, 64);
      }
      await gesture.down(position);
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 64);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        container.read(searchSessionProvider).catalogPage.id,
        'kalinka:localfiles:catalog:root',
      );
      expect(tester.getSize(rail).width, normal);
      await gesture.removePointer();
      await press(LogicalKeyboardKey.tab);
      if (focusIsOn(rail)) await press(LogicalKeyboardKey.arrowRight);
      expect(tester.getSize(rail).width, 64);
      final item = find.text('Album collection 0').hitTestable();
      final bounds = tester.getRect(item);
      final tap = await tester.startGesture(bounds.center, kind: kind);
      await tester.pump();
      expect(tester.getRect(item), bounds);
      await tap.up();
      await tester.pumpAndSettle();
      expect(
        container.read(searchSessionProvider).catalogPage.id,
        'kalinka:localfiles:catalog:albums-0',
      );
      expect(tester.getSize(rail).width, normal);
    });
  }

  for (final (size, kiosk) in [
    (const Size(1368, 769.5), true),
    (const Size(1024, 720), false),
  ]) {
    testWidgets(
      'arrows cross the Settings sidebar in both directions at $size',
      (tester) async {
        final key = GlobalKey();
        await _pump(
          tester,
          size: size,
          captureKey: key,
          extra: [localDisplayKioskProvider.overrideWithValue(kiosk)],
        );
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        final rail = find.byType(ShellNavigation);
        final sidebar = find.byKey(const ValueKey('settings-sidebar'));
        final sources = find.byKey(const ValueKey('settings-tile-sources'));
        final output = find.byKey(const ValueKey('settings-tile-output'));
        final devices = find.byKey(const ValueKey('settings-tile-devices'));
        final display = find.byKey(const ValueKey('settings-tile-display'));

        final search = find.byKey(const ValueKey('settings-search'));
        final back = find.byKey(const ValueKey('settings-back'));
        final settings = _nav('configuration');
        for (var i = 0; i < 12 && !focusIsOn(settings); i++) {
          await press(LogicalKeyboardKey.arrowDown);
        }
        expect(focusIsOn(settings), isTrue);
        await press(LogicalKeyboardKey.enter);
        expect(focusIsOn(sources), isTrue);
        await press(LogicalKeyboardKey.arrowRight);
        expect(focusIsOn(output), isTrue);
        await press(LogicalKeyboardKey.arrowUp);
        expect(focusIsOn(search), isTrue);
        await press(LogicalKeyboardKey.arrowLeft);
        expect(focusIsOn(back), isTrue);
        await press(LogicalKeyboardKey.arrowDown);
        expect(
          focusIsOn(find.byKey(const ValueKey('settings-nav-overview'))),
          isTrue,
        );
        await capture(tester, key, 'settings-selected-${size.width.toInt()}');
        await press(LogicalKeyboardKey.arrowUp);
        expect(focusIsOn(back), isTrue);
        await press(LogicalKeyboardKey.arrowRight);
        expect(focusIsOn(search), isTrue);
        await press(LogicalKeyboardKey.arrowDown);
        expect(focusIsOn(output), isTrue);
        await press(LogicalKeyboardKey.arrowDown);
        expect(focusIsOn(display), isTrue);
        await press(LogicalKeyboardKey.arrowLeft);
        expect(focusIsOn(devices), isTrue);
        expect(
          focusOutlineIn(devices, KalinkaColors.textPrimary),
          findsOneWidget,
        );
        await capture(tester, key, 'settings-content-${size.width.toInt()}');
        await press(LogicalKeyboardKey.arrowLeft);
        // The nearest row depends on how the tile subtitles wrap.
        final nav = SettingsNavigation.maybeOf(tester.element(devices))!;
        final rows = [
          for (final entry in nav.entries)
            find.byKey(ValueKey('settings-nav-${entry.name}')),
        ];
        double distance(Finder row) =>
            (tester.getCenter(row).dy - tester.getCenter(devices).dy).abs();
        rows.sort((a, b) => distance(a).compareTo(distance(b)));
        expect(focusIsOn(rows.first), isTrue);
        expect(
          focusOutlineIn(rows.first, KalinkaColors.textPrimary),
          findsOneWidget,
        );
        await capture(tester, key, 'settings-sidebar-${size.width.toInt()}');
        await press(LogicalKeyboardKey.arrowLeft);
        expect(focusIsOn(rail), isTrue);
        await press(LogicalKeyboardKey.arrowRight);
        expect(focusIsOn(sidebar), isTrue);
        await press(LogicalKeyboardKey.arrowRight);
        expect(
          FocusManager.instance.primaryFocus?.nearestScope?.debugLabel,
          'content',
        );
        expect(sources, findsOneWidget);
      },
    );
  }

  testWidgets('remote edits Date format and returns to the Settings sidebar', (
    tester,
  ) async {
    final key = GlobalKey();
    final container = await _pump(
      tester,
      size: const Size(1368, 769.5),
      captureKey: key,
      extra: [
        localDisplayKioskProvider.overrideWithValue(true),
        kioskLaunchProvider.overrideWithValue(true),
      ],
    );
    container.read(settingsOverviewRequestProvider.notifier).open();
    await tester.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    final row = find.byKey(const ValueKey('settings-nav-display'));
    final date = find.byKey(const ValueKey('display-date-format'));
    traversableFocusNodesIn(row).single.requestFocus();
    await tester.pump();
    await press(LogicalKeyboardKey.enter);
    await press(LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 7 && !focusIsOn(date); i++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    expect(focusIsOn(date), isTrue);
    await press(LogicalKeyboardKey.enter);
    expect(
      find.byType(PopupMenuItem<DisplayDateFormat>),
      findsNWidgets(DisplayDateFormat.values.length),
    );
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.arrowDown);
    await capture(tester, key, 'display-date-picker');
    await press(LogicalKeyboardKey.enter);
    expect(
      container.read(displayDateFormatProvider),
      DisplayDateFormat.monthDay,
    );
    expect(focusIsOn(date), isTrue);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(focusIsOn(find.byKey(const ValueKey('settings-sidebar'))), isTrue);
  });

  for (final section in ['expert', 'devices']) {
    testWidgets('Right from the $section sidebar row reaches a page control', (
      tester,
    ) async {
      final container = await _pump(
        tester,
        extra: [localDisplayKioskProvider.overrideWithValue(true)],
      );
      container.read(settingsOverviewRequestProvider.notifier).open();
      await tester.pumpAndSettle();
      final row = find.byKey(ValueKey('settings-nav-$section'));
      traversableFocusNodesIn(row).single.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(focusIsOn(row), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      if (section == 'expert') {
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'Text entry navigation',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(
          focusIsOn(find.byKey(const ValueKey('settings-sidebar'))),
          isTrue,
        );
      } else {
        expect(
          find.text('The catalog lists no plugins of this kind yet.'),
          findsOneWidget,
        );
        expect(
          focusIsOn(find.byKey(const ValueKey('settings-search'))),
          isTrue,
        );
      }
    });
  }

  for (final (size, wide) in [
    (const Size(1024, 600), false),
    (const Size(1368, 769.5), true),
  ]) {
    testWidgets(
      'remote arrows traverse Expert settings and return to the rail at $size',
      (tester) async {
        final key = GlobalKey();
        final container = await _pump(
          tester,
          size: size,
          captureKey: key,
          extra: [
            localDisplayKioskProvider.overrideWithValue(true),
            serverExpertFieldsProvider.overrideWithValue([
              for (var i = 0; i < 20; i++)
                FieldSpec(
                  path: 'server.enabled_$i',
                  label: 'Enabled $i',
                  widget: WidgetKind.toggle,
                  type: 'bool',
                  importance: Importance.expert,
                ),
              const FieldSpec(
                path: 'server.mode',
                label: 'Output mode',
                widget: WidgetKind.enumPills,
                enumValues: ['Mono', 'Stereo'],
                type: 'str',
                importance: Importance.expert,
              ),
            ]),
          ],
        );
        container.read(settingsOverviewRequestProvider.notifier).open();
        await tester.pumpAndSettle();
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        final row = find.byKey(
          ValueKey(wide ? 'settings-nav-expert' : 'settings-tile-expert'),
        );
        traversableFocusNodesIn(row).single.requestFocus();
        await tester.pump();
        await press(LogicalKeyboardKey.select);
        if (wide) await press(LogicalKeyboardKey.arrowRight);
        final filter = find.descendant(
          of: find.byType(ExpertSettingsScreen),
          matching: find.byType(AppKeyboardTextEntry),
        );
        expect(focusIsOn(filter), isTrue);
        final filterBottom = tester.getBottomLeft(filter).dy;
        final list = find.ancestor(
          of: find.byKey(const ValueKey('server.enabled_0')),
          matching: find.byType(CustomScrollView),
        );
        final viewport = tester.getRect(list.first);
        void expectToggle(int index) {
          final field = find.byKey(ValueKey('server.enabled_$index'));
          final toggle = find.descendant(
            of: field,
            matching: find.byType(SettingsToggle),
          );
          expect(focusIsOn(toggle), isTrue, reason: 'Focus on switch $index');
          expect(toggle.hitTestable(), findsOneWidget);
          final bounds = tester.getRect(field);
          expect(tester.getBottomLeft(filter).dy, filterBottom);
          expect(bounds.top, greaterThanOrEqualTo(filterBottom));
          expect(bounds.top, greaterThanOrEqualTo(viewport.top));
          expect(bounds.bottom, lessThanOrEqualTo(viewport.bottom));
        }

        // Move far enough in each direction to scroll under the fixed filter.
        for (var i = 0; i < 20; i++) {
          await press(LogicalKeyboardKey.arrowDown);
          expectToggle(i);
        }
        await press(LogicalKeyboardKey.arrowDown);
        await capture(tester, key, 'expert-options-${size.width.toInt()}');
        final mode = find.byKey(const ValueKey('server.mode'));
        final options = traversableFocusNodesIn(mode).toList();
        expect(options, hasLength(2));
        expect(options.last.hasPrimaryFocus, isTrue);
        await press(LogicalKeyboardKey.arrowLeft);
        expect(options.first.hasPrimaryFocus, isTrue);
        await press(LogicalKeyboardKey.arrowRight);
        expect(options.last.hasPrimaryFocus, isTrue);
        for (var i = 19; i >= 0; i--) {
          await press(LogicalKeyboardKey.arrowUp);
          expectToggle(i);
        }
        await capture(tester, key, 'expert-switch-${size.width.toInt()}');
        await press(LogicalKeyboardKey.arrowUp);
        expect(focusIsOn(filter), isTrue);
        await press(LogicalKeyboardKey.arrowDown);
        expectToggle(0);
        await press(LogicalKeyboardKey.arrowLeft);
        if (wide) {
          expect(
            focusIsOn(find.byKey(const ValueKey('settings-sidebar'))),
            isTrue,
          );
          await press(LogicalKeyboardKey.arrowLeft);
        }
        expect(focusIsOn(find.byType(ShellNavigation)), isTrue);
      },
    );
  }

  testWidgets('compact Settings keeps the direct path to the app rail', (
    tester,
  ) async {
    final key = GlobalKey();
    final container = await _pump(
      tester,
      size: const Size(1024, 600),
      captureKey: key,
      extra: [localDisplayKioskProvider.overrideWithValue(true)],
    );
    container.read(settingsOverviewRequestProvider.notifier).open();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-sidebar')), findsNothing);
    expect(
      focusIsOn(find.byKey(const ValueKey('settings-tile-sources'))),
      isTrue,
    );
    await capture(tester, key, 'settings-compact');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(focusIsOn(find.byType(ShellNavigation)), isTrue);
  });

  testWidgets('Back from Settings opens the rail without moving its rows', (
    tester,
  ) async {
    await _pump(
      tester,
      extra: [
        localDisplayKioskProvider.overrideWithValue(true),
        supervisorApiProvider.overrideWithValue(null),
        boxControlProvider.overrideWith((ref) async => _streamerBox),
      ],
    );
    final rail = find.byType(ShellNavigation);
    final settings = _nav('configuration');
    expect(_nav('changeServer'), findsNothing);
    List<Offset> iconPositions() => [
      for (final id in [
        'home',
        'results',
        'source-localfiles',
        'configuration',
        'restart',
        'powerOff',
      ])
        tester.getCenter(
          find.descendant(of: _nav(id), matching: find.byType(Icon)).first,
        ),
    ];
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    for (var i = 0; i < 12 && !focusIsOn(settings); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(focusIsOn(settings), isTrue);
    final positions = iconPositions();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final streamer = find.byKey(const ValueKey('settings-nav-server'));
    traversableFocusNodesIn(streamer).first.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<CustomScrollView>(find.byKey(const ValueKey('catalog-scroll')))
        .controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent / 2);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('server-summary')), findsOneWidget);
    final offset = scroll.offset;
    final pane = tester.getRect(find.byType(PluginCatalogScreen));
    expect(tester.getSize(rail).width, lessThan(100));
    expect(iconPositions(), positions);
    final railScroll = tester.state<ScrollableState>(
      find.descendant(of: rail, matching: find.byType(Scrollable)),
    );
    expect(railScroll.position.maxScrollExtent, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    for (var frame = 0; frame < 16; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(iconPositions(), positions, reason: 'rail icons on frame $frame');
      expect(tester.getRect(find.byType(PluginCatalogScreen)), pane);
      expect(scroll.offset, offset);
    }
    expect(focusIsOn(settings), isTrue);
    expect(tester.getSize(rail).width, greaterThan(100));
  });

  testWidgets('More keeps rail labels until the keyboard leaves its shelf', (
    tester,
  ) async {
    BoxPowerStatus? timer = const BoxPowerStatus(
      serverId: 'home-shell',
      state: 'scheduled',
      remainingSeconds: 1800,
    );
    final container = await _pump(
      tester,
      size: const Size(1024, 480),
      extra: [
        supervisorApiProvider.overrideWithValue(null),
        boxControlProvider.overrideWith((ref) async => _streamerBox),
        currentPowerOffStatusProvider.overrideWith((ref) => timer),
      ],
    );
    final rail = find.byKey(const ValueKey('navigation-rail'));
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    await press(LogicalKeyboardKey.tab);
    final more = _nav('more');
    for (var i = 0; i < 12 && !focusIsOn(more); i++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    expect(focusIsOn(more), isTrue);
    await press(LogicalKeyboardKey.enter);
    final folded = _nav('collections');
    expect(folded.hitTestable(), findsOneWidget);
    await press(LogicalKeyboardKey.arrowRight);
    expect(focusIsOn(find.byType(ShellNavigation)), isTrue);
    expect(focusIsOn(more), isFalse);
    expect(tester.getSize(rail).width, 200);
    await press(LogicalKeyboardKey.tab);
    expect(folded.hitTestable(), findsNothing);
    expect(tester.getSize(rail).width, 64);
    for (final id in [
      'configuration',
      'restart',
      if (!kIsWeb) 'changeServer',
      'powerOff',
    ]) {
      expect(_nav(id).hitTestable(), findsOneWidget, reason: id);
    }
    final power = _nav('powerOff');
    Finder onPower(Finder child) => find.descendant(of: power, matching: child);
    expect(
      onPower(find.byIcon(Icons.power_settings_new)).hitTestable(),
      findsOneWidget,
    );
    expect(onPower(find.text('30m')).hitTestable(), findsOneWidget);
    timer = const BoxPowerStatus(
      serverId: 'home-shell',
      state: 'scheduled',
      remainingSeconds: 60,
    );
    container.invalidate(currentPowerOffStatusProvider);
    await tester.pumpAndSettle();
    expect(onPower(find.text('1m')).hitTestable(), findsOneWidget);
    expect(findTooltip('Power off in 1 minute'), findsOneWidget);
    timer = null;
    container.invalidate(currentPowerOffStatusProvider);
    await tester.pumpAndSettle();
    expect(onPower(find.text('1m')), findsNothing);
    expect(
      onPower(find.byIcon(Icons.power_settings_new)).hitTestable(),
      findsOneWidget,
    );
  });

  for (final kiosk in [false, true]) {
    testWidgets(
      'Back unwinds the source then focuses its rail button (kiosk $kiosk)',
      (tester) async {
        final container = await _pump(
          tester,
          extra: [localDisplayKioskProvider.overrideWithValue(kiosk)],
        );
        final source = _nav('source-localfiles');
        traversableFocusNodesIn(source).first.requestFocus();
        await tester.pump();
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        // Arrow navigation marks an ordinary keyboard as active as well.
        await press(LogicalKeyboardKey.arrowRight);
        await press(LogicalKeyboardKey.escape);
        expect(focusIsOn(source), isTrue);
        await press(LogicalKeyboardKey.enter);
        final root = container.read(searchSessionProvider).catalogPage.id;
        expect(root, 'kalinka:localfiles:catalog:root');
        expect(
          FocusManager.instance.primaryFocus?.nearestScope?.debugLabel,
          'content',
        );
        container
            .read(searchSessionProvider.notifier)
            .openCatalog(
              id: 'kalinka:localfiles:catalog:albums-2',
              title: 'Album collection 2',
            );
        await tester.pumpAndSettle();
        await press(LogicalKeyboardKey.escape);
        expect(container.read(searchSessionProvider).catalogPage.id, root);
        expect(
          FocusManager.instance.primaryFocus?.nearestScope?.debugLabel,
          'content',
        );
        await press(LogicalKeyboardKey.escape);
        expect(focusIsOn(source), isTrue);
        expect(container.read(searchSessionProvider).catalogPage.id, root);
      },
    );
  }

  testWidgets(
    'remote opens the logs dialog from General and returns to its row',
    (tester) async {
      await _pump(
        tester,
        extra: [
          localDisplayKioskProvider.overrideWithValue(true),
          logExportProvider.overrideWithBuild(
            (_, _) => const LogExportView(
              status: LogExportStatus(
                state: LogExportState.none,
                availableSources: [LogSource.localRenderer],
              ),
            ),
          ),
        ],
      );
      Future<void> activate(Finder target) async {
        traversableFocusNodesIn(target).first.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }

      await activate(_nav('configuration'));
      expect(focusIsOn(find.byType(PluginCatalogScreen)), isTrue);
      expect(
        FocusManager.instance.primaryFocus?.nearestScope?.debugLabel,
        'content',
      );
      await activate(_nav('configuration'));
      expect(focusIsOn(find.byType(PluginCatalogScreen)), isTrue);
      final general = find.byKey(const ValueKey('settings-nav-server'));
      await activate(general);
      expect(focusIsOn(general), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(focusIsOn(general), isFalse);
      final logs = find.widgetWithText(
        SettingsActionRow,
        'Download server logs',
      );
      await tester.ensureVisible(logs);
      await tester.pumpAndSettle();
      await activate(logs);
      final panel = find.byType(LogExportDialog);
      final range = find.byType(DropdownButton<String>);
      expect(focusIsOn(range), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tester.widget<DropdownButton<String>>(range).value, 'Last 7 days');
      final row = find.widgetWithText(ListTile, 'Include local renderer logs');
      expect(traversableFocusNodesIn(row), hasLength(1));
      await activate(row);
      final toggle = find.descendant(
        of: panel,
        matching: find.byType(SettingsToggle),
      );
      expect(tester.widget<SettingsToggle>(toggle).value, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(focusIsOn(logs), isTrue);
      expect(logs, findsOneWidget);
      expect(find.byType(PluginCatalogScreen), findsOneWidget);
    },
  );

  for (final width in [375.0, 800.0, 1440.0]) {
    testWidgets(
      'direct renderer settings leave playback accessible at $width',
      (tester) async {
        final container = await _pump(
          tester,
          api: _RendererApi(),
          size: Size(width, 800),
        );
        container.read(playerViewProvider.notifier).show(PlayerView.queue);
        await tester.pumpAndSettle();
        final mini = find.byType(MiniPlayer);
        final slot = tester.getRect(mini);
        container
            .read(rendererSettingsRouteProvider.notifier)
            .open('living', 'Living Room');
        await tester.pumpAndSettle();
        final panel = find.byType(RendererSettingsScreen);
        expect(tester.getRect(panel).bottom, lessThanOrEqualTo(slot.top + 1));
        expect(tester.getRect(mini), slot);
        final output = find.descendant(
          of: mini,
          matching: find.byWidgetPredicate(
            (w) => w is RendererSwitcherButton || w is RendererSwitcherDropdown,
          ),
        );
        await tester.tap(output.hitTestable());
        await tester.pumpAndSettle();
        expect(findTooltip('Output settings').hitTestable(), findsOneWidget);
      },
    );
  }

  testWidgets(
    'settings clear playback before the platform IME and return after dismissal',
    (tester) async {
      final container = await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(3)),
        size: const Size(390, 844),
        api: _RendererApi(),
        themed: true,
        wrapNavigator: (child) => OnScreenKeyboardHost(child: child),
      );
      container
          .read(rendererSettingsRouteProvider.notifier)
          .open('living', 'Living Room');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SettingsActionRow, 'Output'));
      await tester.pumpAndSettle();
      final settings = find.byType(RendererSettingsScreen);
      final field = find.descendant(
        of: settings,
        matching: find.byType(TextField),
      );
      final mini = find.byType(MiniPlayer);
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      final top = tester.getTopLeft(settings);
      expect(mini.hitTestable(), findsOneWidget);
      await tester.tap(field);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.pump(kMiniPlayerHideDuration);
      await tester.pump();
      expect(mini.hitTestable(), findsNothing);
      expect(tester.testTextInput.isVisible, isTrue);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(settings), top);
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(844 - 320));
      tester.view.viewInsets = const FakeViewPadding(bottom: 120);
      await tester.pump();
      expect(mini.hitTestable(), findsNothing);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(mini.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(settings), top);
      await tester.tap(field);
      await tester.pump();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('the keyboard keeps the active renderer field above its keys', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      api: _RendererApi(),
      // The field starts inside the area the keyboard will cover.
      size: const Size(1024, 400),
      reducedMotion: true,
      onScreenKeyboard: true,
      extra: [localDisplayKioskProvider.overrideWithValue(true)],
    );
    container
        .read(rendererSettingsRouteProvider.notifier)
        .open('living', 'Living Room');
    await tester.pumpAndSettle();
    final output = find.descendant(
      of: find.byType(RendererSettingsScreen),
      matching: find.widgetWithText(SettingsActionRow, 'Output'),
    );
    await tester.ensureVisible(output);
    await tester.pumpAndSettle();
    await tester.tap(output);
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(RendererSettingsScreen),
      matching: find.byType(TextField),
    );
    await Scrollable.ensureVisible(tester.element(field), alignment: 1);
    await tester.pumpAndSettle();
    final original = tester.getRect(field);
    await tester.tap(field);
    await tester.pumpAndSettle();
    final panel = tester.getRect(
      find.byKey(const ValueKey('on-screen-keyboard')),
    );
    expect(original.bottom, greaterThan(panel.top));
    expect(tester.getRect(field).bottom, lessThanOrEqualTo(panel.top));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(rendererSettingsProvider('living')).staged, {
      'output.name': 'q',
    });
    expect(tester.getRect(field).bottom, lessThanOrEqualTo(panel.top));
    expect(field.hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('on-screen-keyboard')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final mouseEntry in [true, false]) {
    testWidgets(
      'opening Output settings waits for navigation (mouse: $mouseEntry)',
      (tester) async {
        await _pump(
          tester,
          api: _RendererApi(),
          extra: [localDisplayKioskProvider.overrideWithValue(true)],
        );
        final output = find
            .byWidgetPredicate(
              (w) =>
                  w is RendererSwitcherButton || w is RendererSwitcherDropdown,
            )
            .hitTestable()
            .first;
        final mouse = await tester.createGesture(
          kind: ui.PointerDeviceKind.mouse,
        );
        await mouse.addPointer();
        addTearDown(mouse.removePointer);
        Future<void> activate(Finder target) async {
          if (mouseEntry) {
            final point = tester.getCenter(target);
            await mouse.moveTo(point);
            await mouse.down(point);
            await mouse.up();
          } else {
            traversableFocusNodesIn(target).first.requestFocus();
            await tester.pump();
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          }
          await tester.pumpAndSettle();
        }

        await activate(output);
        await activate(findTooltip('Output settings'));
        final panel = find.byType(RendererSettingsScreen);
        expect(focusIsOn(panel), isTrue);
        expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        final section = find.ancestor(
          of: find.descendant(of: panel, matching: find.text('Output')),
          matching: find.byType(SettingsActionRow),
        );
        expect(
          focusIsOn(find.byKey(const ValueKey('settings-renderer-picker'))),
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(focusIsOn(section), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        final mono = find.byWidgetPredicate(
          (w) => w is SchemaFieldRenderer && w.field.label == 'Mono',
        );
        expect(focusIsOn(mono), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(
          focusIsOn(find.byKey(const ValueKey('settings-sidebar'))),
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(focusIsOn(panel), isTrue);
        expect(
          FocusManager.instance.primaryFocus?.nearestScope?.debugLabel,
          'content',
        );
        expect(
          find.byKey(const ValueKey('settings-parent')).hitTestable(),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  for (final size in [const Size(390, 844), const Size(1440, 900)]) {
    testWidgets('Only Audio output picks the output to edit at $size', (
      tester,
    ) async {
      final key = GlobalKey();
      final container = await _pump(
        tester,
        api: _SearchRendererApi(),
        size: size,
        captureKey: key,
        extra: [
          queueFeaturesProvider.overrideWith((_) async => QueueFeatures.none),
          storageVolumesProvider.overrideWithBuild((_, _) async => const []),
          rendererIdentityProvider.overrideWith(
            (_) async => const RendererIdentity(
              rendererId: 'this-device',
              instanceId: 'test',
              friendlyName: 'Test',
              softwareVersion: 'test',
              os: 'linux',
            ),
          ),
        ],
      );
      container
          .read(rendererSettingsRouteProvider.notifier)
          .open('living', 'Living Room');
      await tester.pumpAndSettle();
      final picker = find.byKey(const ValueKey('settings-renderer-picker'));
      final indicator = find.byKey(const ValueKey('settings-renderer-label'));
      expect(indicator, findsNothing);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      final outputs = find.byType(OutputSettingsList);
      expect(outputs, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      if (captures != null) {
        final context = tester.element(picker);
        await tester.runAsync(() async {
          for (final asset in ['speaker_main', 'speaker_sub']) {
            await precacheImage(
              AssetImage('assets/images/$asset.png'),
              context,
            );
          }
        });
      }
      final speakers = find.text('Speaker configuration').hitTestable();
      await tester.tap(speakers.last);
      await tester.pumpAndSettle();
      expect(picker, findsNothing);
      expect(
        find.descendant(of: indicator, matching: find.text('Living Room')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: indicator, matching: find.text('Active')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: indicator,
          matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
        ),
        findsNothing,
      );
      expect(traversableFocusNodesIn(indicator), isEmpty);
      await tester.tap(
        find.descendant(of: indicator, matching: find.text('Living Room')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(OutputSettingsList), findsNothing);
      expect(find.text('Channel mapping').hitTestable(), findsOneWidget);
      await capture(tester, key, 'speaker-indicator-${size.width.toInt()}');
    });
  }

  for (final size in [
    const Size(390, 844),
    const Size(1024, 600),
    const Size(1440, 900),
  ]) {
    testWidgets('output and Streamer settings stay separate at $size', (
      tester,
    ) async {
      final key = GlobalKey();
      final container = await _pump(
        tester,
        api: _SearchRendererApi(),
        size: size,
        captureKey: key,
        extra: [
          serverExpertFieldsProvider.overrideWithValue([
            const FieldSpec(
              path: 'server.enabled',
              label: 'Enabled',
              widget: WidgetKind.toggle,
              type: 'bool',
              importance: Importance.expert,
            ),
          ]),
        ],
      );
      container.read(settingsOverviewRequestProvider.notifier).open();
      await tester.pumpAndSettle();

      const title = 'All output settings';
      final width = size.width.toInt();
      await tester.tap(
        find.byKey(const ValueKey('settings-search')).hitTestable(),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'expert',
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Streamer'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Audio output'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Expert settings'), findsOneWidget);
      await capture(tester, key, 'expert-search-$width');
      await tester.tap(find.widgetWithText(ListTile, title));
      await tester.pumpAndSettle();
      expect(find.text('output.channel_map'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings-renderer-label')),
        findsOneWidget,
      );
      await capture(tester, key, 'output-expert-$width');

      final parent = find
          .byKey(const ValueKey('settings-parent'))
          .hitTestable();
      if (parent.evaluate().isEmpty) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(parent);
      }
      await tester.pumpAndSettle();
      final link = find.widgetWithText(SettingsActionRow, title);
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      await capture(tester, key, 'output-link-$width');
      if (width == 1024) {
        traversableFocusNodesIn(link).single.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
      } else {
        await tester.tap(
          link,
          kind: width == 390
              ? ui.PointerDeviceKind.touch
              : ui.PointerDeviceKind.mouse,
        );
      }
      await tester.pumpAndSettle();
      expect(find.text('output.channel_map'), findsOneWidget);

      // Moving to the server crosses the output's unsaved changes guard.
      final output = rendererSettingsProvider('living');
      container.read(output.notifier).stage('output.device', 'USB DAC');
      await tester.pumpAndSettle();
      final menu = find
          .byKey(const ValueKey('settings-sections'))
          .hitTestable();
      if (menu.evaluate().isNotEmpty) {
        await tester.tap(menu);
        await tester.pumpAndSettle();
      }
      final server = find.byKey(const ValueKey('settings-nav-expert')).last;
      await tester.ensureVisible(server);
      await tester.pumpAndSettle();
      await tester.tap(server);
      await tester.pumpAndSettle();
      expect(find.text('Apply your changes?'), findsOneWidget);
      await tester.tap(_dialogDiscard);
      await tester.pumpAndSettle();
      expect(find.byType(RendererSettingsScreen), findsNothing);
      expect(find.text('server.enabled'), findsOneWidget);
    });
  }

  testWidgets(
    'Search navigates from Overview into the active renderer and back to a server heading',
    (tester) async {
      final api = _SearchRendererApi();
      final key = GlobalKey();
      await _pump(
        tester,
        api: api,
        captureKey: key,
        size: const Size(1440, 900),
      );
      await tester.tap(_nav('configuration'));
      await tester.pumpAndSettle();
      final search = find
          .byKey(const ValueKey('settings-search'))
          .hitTestable();
      final query = find.byKey(const ValueKey('settings-search-query'));
      await tester.tap(search);
      await tester.pumpAndSettle();
      await tester.enterText(query, 'speaker');
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(ListTile, 'Speaker configuration'),
        findsOneWidget,
      );
      await capture(tester, key, 'search-speakers');
      await tester.enterText(query, 'speaker configuration');
      await tester.pumpAndSettle();
      expect(api.configReads, 1);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Channel mapping').hitTestable(), findsOneWidget);
      expect(find.text('Subwoofer').hitTestable(), findsNWidgets(2));
      await tester.tap(search);
      await tester.pumpAndSettle();
      await tester.enterText(query, 'Diagnostics');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Diagnostics'));
      await tester.pumpAndSettle();
      expect(find.byType(RendererSettingsScreen), findsNothing);
      expect(find.text('Download server logs').hitTestable(), findsOneWidget);
    },
  );

  group('Audio output opens', () {
    const kitchen = RendererInfo(
      rendererId: 'kitchen',
      friendlyName: 'Kitchen',
      status: 'connected',
    );
    RendererInfo living({
      String status = 'offline',
      bool compatible = true,
      bool active = true,
    }) => RendererInfo(
      rendererId: 'living',
      friendlyName: 'Living Room',
      status: status,
      compatible: compatible,
      updateAvailable: !compatible,
      active: active,
    );
    Future<(ProviderContainer, _OutputsApi)> open(
      WidgetTester tester,
      List<RendererInfo> outputs,
    ) async {
      final api = _OutputsApi(outputs);
      final container = await _pump(
        tester,
        api: api,
        extra: [
          queueFeaturesProvider.overrideWith((_) async => QueueFeatures.none),
          storageVolumesProvider.overrideWithBuild((_, _) async => const []),
          rendererIdentityProvider.overrideWith(
            (_) async => const RendererIdentity(
              rendererId: 'this-device',
              instanceId: 'test',
              friendlyName: 'Test',
              softwareVersion: 'test',
              os: 'linux',
            ),
          ),
        ],
      );
      await tester.tap(_nav('configuration'));
      await tester.pumpAndSettle();
      final audio = find.byKey(const ValueKey('settings-tile-output'));
      await tester.ensureVisible(audio);
      await tester.pumpAndSettle();
      await tester.tap(audio);
      await tester.pumpAndSettle();
      return (container, api);
    }

    String? edited(ProviderContainer container) =>
        container.read(rendererSettingsRouteProvider)?.rendererId;

    testWidgets('the active output even while it is away', (tester) async {
      final (container, _) = await open(tester, [kitchen, living()]);
      expect(edited(container), 'living');
      expect(find.text('Disconnected'), findsOneWidget);
      expect(find.text('Living Room did not answer'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings-renderer-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'Kitchen'));
      await tester.pumpAndSettle();
      expect(edited(container), 'kitchen');
      expect(find.text('Inactive'), findsOneWidget);
      expect(find.textContaining('did not answer'), findsNothing);
      expect(
        find.textContaining('Search settings for Kitchen'),
        findsOneWidget,
      );
    });

    testWidgets('an output that needs an upgrade, to upgrade it', (
      tester,
    ) async {
      final (container, api) = await open(tester, [
        living(status: 'connected', compatible: false),
      ]);
      expect(edited(container), 'living');
      expect(find.text('Needs an upgrade'), findsOneWidget);
      await tester.tap(find.widgetWithText(KalinkaButton, 'Upgrade'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(RendererUpgradeDialog),
          matching: find.widgetWithText(KalinkaButton, 'Upgrade'),
        ),
      );
      await tester.pumpAndSettle();
      expect(api.upgraded, ['living']);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('one that answers when none is active', (tester) async {
      final (container, _) = await open(tester, [
        living(active: false),
        kitchen,
      ]);
      expect(edited(container), 'kitchen');
    });

    testWidgets('nothing when there is none, and says so', (tester) async {
      final (container, _) = await open(tester, []);
      expect(edited(container), isNull);
      expect(
        container.read(toastProvider).single.message,
        'No output is connected to your server.',
      );
      await tester.pump(const Duration(seconds: 10));
    });
  });

  testWidgets(
    'Overview opens Audio output and keeps access to the other settings',
    (tester) async {
      final key = GlobalKey();
      await _pump(
        tester,
        captureKey: key,
        api: _RendererApi(),
        size: const Size(1680, 960),
        extra: [
          queueFeaturesProvider.overrideWith((_) async => QueueFeatures.none),
          storageVolumesProvider.overrideWithBuild((_, _) async => const []),
          rendererIdentityProvider.overrideWith(
            (_) async => const RendererIdentity(
              rendererId: 'this-device',
              instanceId: 'test',
              friendlyName: 'Test',
              softwareVersion: 'test',
              os: 'linux',
            ),
          ),
        ],
      );
      await tester.tap(_nav('configuration'));
      await tester.pumpAndSettle();
      await capture(tester, key, 'player');
      final audio = find.byKey(const ValueKey('settings-tile-output'));
      await tester.ensureVisible(audio);
      await tester.pumpAndSettle();
      await tester.tap(audio);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-renderer-picker')).hitTestable(),
        findsOneWidget,
      );
      final panel = find.byType(RendererSettingsScreen);
      final picker = find.byKey(const ValueKey('settings-renderer-picker'));
      expect(
        tester.getTopLeft(picker).dy - tester.getTopLeft(panel).dy,
        lessThan(110),
      );
      await capture(tester, key, 'player-audio');
      final nav = find
          .byKey(const ValueKey('settings-nav-overview'))
          .hitTestable();
      await tester.tap(nav);
      await tester.pumpAndSettle();
      expect(find.byType(RendererSettingsScreen), findsNothing);
      expect(audio.hitTestable(), findsOneWidget);
    },
  );

  for (final width in [375.0, 1440.0]) {
    testWidgets('settings selections replace each other at $width', (
      tester,
    ) async {
      await _pump(tester, api: _RendererApi(), size: Size(width, 900));
      final compact = width < 400;
      if (compact) {
        await tester.tap(find.byType(ServerChip));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(ServerSheetContent),
            matching: find.text('Settings'),
          ),
        );
      } else {
        await tester.tap(_nav('configuration'));
      }
      await tester.pumpAndSettle();
      Finder visible(String key) => find.byKey(ValueKey(key)).hitTestable();
      Future<void> select(String id) async {
        if (compact) {
          await tester.tap(visible('settings-sections'));
          await tester.pumpAndSettle();
        }
        await tester.tap(visible('settings-nav-$id'));
        await tester.pumpAndSettle();
      }

      final overview = visible('settings-tile-sources');
      if (!compact) {
        final mouse = await tester.createGesture(
          kind: ui.PointerDeviceKind.mouse,
        );
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(overview));
        await tester.pump();
        expect(
          tester.binding.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.click,
        );
        await mouse.removePointer();
      }
      await select('server');
      await select('output');
      await select('renderer-output');
      expect(find.text('Mute').hitTestable(), findsOneWidget);
      await tester.tap(visible('settings-back'));
      await tester.pumpAndSettle();
      if (compact) {
        expect(visible('settings-renderer-picker'), findsOneWidget);
        expect(find.text('Mute'), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(find.byType(RendererSettingsScreen), findsNothing);
      if (compact) {
        expect(overview, findsOneWidget);
        await select('output');
        await select('server');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(overview, findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(find.byType(PluginCatalogScreen), findsNothing);
    });

    testWidgets(
      'renderer settings own toolbar and content over Streamer at $width',
      (tester) async {
        final container = await _pump(
          tester,
          api: _RendererApi(),
          size: Size(width, 900),
        );
        if (width < 400) {
          await tester.tap(find.byType(ServerChip));
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: find.byType(ServerSheetContent),
              matching: find.text('Settings'),
            ),
          );
        } else {
          await tester.tap(_nav('configuration'));
        }
        await tester.pumpAndSettle();
        final streamer = find.byKey(const ValueKey('settings-tile-server'));
        await tester.ensureVisible(streamer);
        await tester.pumpAndSettle();
        await tester.tap(streamer);
        await tester.pumpAndSettle();
        traversableFocusNodesIn(find.byKey(const ValueKey('settings-back')))
            .first
            .requestFocus();
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.nearestScope?.debugLabel,
          'toolbar',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.nearestScope?.debugLabel,
          'content',
        );
        expect(focusIsOn(find.byType(PluginCatalogScreen)), isTrue);
        final output = find
            .byWidgetPredicate(
              (widget) =>
                  widget is RendererSwitcherButton ||
                  widget is RendererSwitcherDropdown,
            )
            .hitTestable()
            .first;
        traversableFocusNodesIn(output).single.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        final gear = findTooltip('Output settings');
        traversableFocusNodesIn(gear).first.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        final panel = find.byType(RendererSettingsScreen);
        final back = find.descendant(
          of: panel,
          matching: find.byKey(const ValueKey('settings-back')),
        );
        expect(focusIsOn(panel), isTrue);
        expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
        expect(focusIsOn(back), isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(focusIsOn(back), isTrue);
        expect(
          traversableFocusNodesIn(find.byType(PluginCatalogScreen)),
          isEmpty,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.nearestScope?.debugLabel,
          'content',
        );
        final section = find.ancestor(
          of: find.descendant(of: panel, matching: find.text('Output')),
          matching: find.byType(SettingsActionRow),
        );
        expect(
          focusIsOn(find.byKey(const ValueKey('settings-renderer-picker'))),
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        if (width == 375) {
          expect(
            focusIsOn(
              find.ancestor(
                of: find.text('Signal path'),
                matching: find.byType(SettingsSection),
              ),
            ),
            isTrue,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
        }
        expect(focusIsOn(section), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        Finder field(String label) => find.byWidgetPredicate(
          (widget) =>
              widget is SchemaFieldRenderer && widget.field.label == label,
        );
        expect(focusIsOn(field('Mono')), isTrue);
        for (final (key, label) in [
          (LogicalKeyboardKey.arrowDown, 'Mute'),
          (LogicalKeyboardKey.arrowDown, 'Normalise'),
          (LogicalKeyboardKey.arrowUp, 'Mute'),
        ]) {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          expect(focusIsOn(field(label)), isTrue);
        }
        final renderer = rendererSettingsProvider('living');
        expect(container.read(renderer).staged, isEmpty);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(container.read(renderer).staged, {'output.Mute': true});
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        if (width == 375) {
          expect(
            find.widgetWithText(SettingsActionRow, 'Output'),
            findsOneWidget,
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
        // Leaving asks what becomes of the staged edit.
        expect(find.text('Apply your changes?'), findsOneWidget);
        expect(find.textContaining('Mute'), findsWidgets);
        await tester.tap(_dialogDiscard);
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        expect(
          traversableFocusNodesIn(find.byType(PluginCatalogScreen)),
          isNotEmpty,
        );
        expect(
          focusIsOn(output),
          isTrue,
          reason: 'Back returns to the output selector',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('every way out of output settings asks about their edits', (
    tester,
  ) async {
    final container = await _pump(tester, api: _RendererApi());
    container
        .read(rendererSettingsRouteProvider.notifier)
        .open('living', 'Living Room');
    await tester.pumpAndSettle();
    final renderer = rendererSettingsProvider('living');
    container.read(renderer.notifier).stage('output.Mute', true);
    await tester.pumpAndSettle();
    final page = find.byType(RendererSettingsScreen);
    final state = tester.state(page);

    // Its own gear in the output picker leaves the page as it is.
    await tester.tap(
      find
          .byWidgetPredicate(
            (widget) =>
                widget is RendererSwitcherButton ||
                widget is RendererSwitcherDropdown,
          )
          .hitTestable()
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Output settings').hitTestable().first);
    await tester.pumpAndSettle();
    expect(find.text('Apply your changes?'), findsNothing);
    expect(tester.state(page), same(state));
    expect(container.read(renderer).staged, {'output.Mute': true});

    // Settings, asked for from Home, would take its place.
    final settings = container.read(
      musicSourcesSettingsRequestProvider.notifier,
    );
    settings.open();
    await tester.pumpAndSettle();
    expect(find.text('Apply your changes?'), findsOneWidget);
    await _stay(tester);
    expect(tester.state(page), same(state));
    expect(container.read(renderer).staged, {'output.Mute': true});
    expect(find.byType(PluginCatalogScreen), findsNothing);

    settings.open();
    await tester.pumpAndSettle();
    await tester.tap(_dialogDiscard);
    await tester.pumpAndSettle();
    expect(container.read(rendererSettingsRouteProvider), isNull);
    expect(page, findsNothing);
    expect(find.byType(PluginCatalogScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Configuration navigation honours Cancel and Discard', (
    tester,
  ) async {
    final container = await _pump(tester);
    await tester.tap(_nav('configuration'));
    await tester.pumpAndSettle();
    (container.read(settingsProvider.notifier) as _Settings).stage();
    await tester.pumpAndSettle();
    await tester.tap(_nav('home'));
    await tester.pumpAndSettle();
    expect(find.text('Apply your changes?'), findsOneWidget);
    await _stay(tester);
    expect(find.byType(PluginCatalogScreen), findsOneWidget);
    expect(container.read(settingsProvider).hasPendingChanges, isTrue);
    await tester.tap(_nav('source-localfiles'));
    await tester.pumpAndSettle();
    await tester.tap(_dialogDiscard);
    await tester.pumpAndSettle();
    expect(find.byType(PluginCatalogScreen), findsNothing);
    expect(container.read(settingsProvider).hasPendingChanges, isFalse);
    expect(
      container.read(searchSessionProvider).catalogPage.id,
      'kalinka:localfiles:catalog:root',
    );
  });

  testWidgets('player metadata navigation honours Cancel and Discard', (
    tester,
  ) async {
    final queue = queueOf(1);
    queue.trackList.single.performer = Artist(
      id: 'kalinka:localfiles:artist:someone',
      name: 'Someone',
    );
    final container = await _pump(tester, queue: SettableQueue(queue));
    final artist = find.descendant(
      of: find.byType(NowPlayingContent),
      matching: find.text('Someone'),
    );
    await tester.tap(_nav('configuration'));
    await tester.pumpAndSettle();
    (container.read(settingsProvider.notifier) as _Settings).stage();
    await tester.pumpAndSettle();

    await tester.tap(artist);
    await tester.pumpAndSettle();
    expect(find.text('Apply your changes?'), findsOneWidget);
    await _stay(tester);
    expect(find.byType(PluginCatalogScreen), findsOneWidget);
    expect(container.read(settingsProvider).hasPendingChanges, isTrue);
    expect(container.read(searchSessionProvider).catalogPage.isRoot, isTrue);

    await tester.tap(artist);
    await tester.pumpAndSettle();
    await tester.tap(_dialogDiscard);
    await tester.pumpAndSettle();
    expect(find.byType(PluginCatalogScreen), findsNothing);
    expect(container.read(settingsProvider).hasPendingChanges, isFalse);
    expect(
      container.read(searchSessionProvider).catalogPage.id,
      'kalinka:localfiles:artist:someone',
    );
    expect(container.read(playQueueStateStoreProvider), same(queue));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'open search stays bounded and retains its text across resizing',
    (tester) async {
      await _pump(tester, size: const Size(1920, 1080));
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == 'Search',
        ),
      );
      await tester.pumpAndSettle();
      final composer = find.byType(SearchComposer);
      await tester.enterText(
        find.descendant(of: composer, matching: find.byType(TextField)),
        'Evening music',
      );
      final state = tester.state(find.byType(SearchSessionView));
      for (final size in [
        const Size(900, 900),
        const Size(375, 812),
        const Size(1440, 900),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(SearchSessionView)), same(state));
        expect(find.text('Evening music'), findsOneWidget);
        final rect = tester.getRect(composer);
        final pane = tester.getRect(find.byType(SearchSessionView));
        expect(rect.width, lessThanOrEqualTo(880));
        expect(rect.left, greaterThanOrEqualTo(pane.left));
        expect(rect.right, lessThanOrEqualTo(pane.right));
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('navigation cannot silently discard collection edits', (
    tester,
  ) async {
    final container = await _pump(tester);
    final edits = container.read(collectionEditProvider.notifier);
    edits.begin();
    edits.toggleRemoval('a', (name: 'Evening', entryIds: ['1', '2']), '1');
    await tester.pumpAndSettle();
    await tester.tap(_nav('source-tidal'));
    await tester.pumpAndSettle();
    expect(find.text('Discard 1 change?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(container.read(collectionEditProvider).changes, 1);
    expect(container.read(searchSessionProvider).atHome, isTrue);
    await tester.tap(_nav('source-tidal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(container.read(collectionEditProvider).active, isFalse);
    expect(
      container.read(searchSessionProvider).catalogPage.id,
      'kalinka:tidal:catalog:root',
    );
  });

  testWidgets(
    'navigation supports keyboard traversal and activation after restart',
    (tester) async {
      final container = await _pump(tester);
      container.read(searchSessionProvider.notifier).submit('Evening music');
      await tester.pumpAndSettle();
      await tester.tap(_nav('home'));
      (container.read(restartProvider.notifier) as _Restart).complete();
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(
        find.ancestor(
          of: find.byWidget(focused.widget),
          matching: _nav('home'),
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        container.read(searchSessionProvider).activeView,
        FindMusicView.results,
      );
      expect(find.byType(SearchComposer), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('phone uses its existing server menu and guards pending edits', (
    tester,
  ) async {
    final container = await _pump(tester, size: const Size(375, 812));
    expect(find.byIcon(Icons.menu), findsNothing);
    expect(find.byType(Drawer), findsNothing);
    await tester.dragFrom(const Offset(0, 200), const Offset(250, 0));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
    await tester.tap(find.byType(ServerChip));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(ServerSheetContent),
        matching: find.text('Settings'),
      ),
    );
    await tester.pumpAndSettle();
    (container.read(settingsProvider.notifier) as _Settings).stage();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.menu), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PluginCatalogScreen), findsOneWidget);
    expect(find.text('Apply your changes?'), findsOneWidget);
    await _stay(tester);
    expect(container.read(settingsProvider).hasPendingChanges, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(_dialogDiscard);
    await tester.pumpAndSettle();
    expect(find.byType(PluginCatalogScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone source names open pages; resize retains the visit', (
    tester,
  ) async {
    final container = await _pump(tester, size: const Size(375, 812));
    await tester.ensureVisible(find.byKey(const ValueKey('home-source-tidal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-source-tidal')));
    await tester.pumpAndSettle();
    final visit = container.read(searchSessionProvider).visitId;
    final state = tester.state(find.byType(SearchSessionView));
    expect(find.byType(Drawer), findsNothing);
    expect(container.read(searchSessionProvider).visitId, visit);
    for (final size in [
      const Size(900, 900),
      const Size(1440, 900),
      const Size(375, 812),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(container.read(searchSessionProvider).visitId, visit);
      expect(tester.state(find.byType(SearchSessionView)), same(state));
      expect(find.byIcon(Icons.menu), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('an empty Home keeps its sources beside the rail', (
    tester,
  ) async {
    await _pump(tester);
    final homeState = tester.state(find.byType(SearchSessionView));
    for (final width in [900.0, 720.0, 719.0, 375.0, 1440.0]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpAndSettle();
      final rail = width >= 720;
      expect(
        find.byType(ShellNavigation),
        rail ? findsOneWidget : findsNothing,
      );
      // Nothing pinned and no collections: the sources are the way in,
      // rail or not, and there is no collections shelf to show.
      expect(find.byType(HomeSourceList), findsOneWidget);
      expect(find.byType(CollectionsSection), findsNothing);
      expect(_nav('collections'), rail ? findsOneWidget : findsNothing);
      expect(find.byType(CatalogCardsSection), findsNothing);
      expect(find.byTooltip('Open settings'), findsOneWidget);
      expect(tester.state(find.byType(SearchSessionView)), same(homeState));
      expect(find.byType(Drawer), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'unavailable sources cannot navigate and playback stays visible',
    (tester) async {
      final container = await _pump(tester);
      await container.read(catalogSourcesProvider.future);
      (container.read(connectionStateProvider.notifier) as SettableConnection)
          .set(ConnectionStatus.offline);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(_nav('source-tidal'));
      await tester.pump();
      expect(container.read(searchSessionProvider).atHome, isTrue);
      expect(find.byType(NowPlayingContent), findsOneWidget);
    },
  );

  for (final (name, size, scale) in [
    ('phone', const Size(375, 812), 1.0),
    ('small-phone', const Size(320, 640), 2.0),
    ('landscape', const Size(812, 375), 2.0),
    ('tablet', const Size(900, 900), 1.0),
    ('desktop', const Size(1440, 900), 1.0),
    ('wide', const Size(1920, 1080), 1.0),
    ('tablet-larger-text', const Size(1143, 714), 1.4),
    ('large-text', const Size(1200, 900), 3.0),
  ]) {
    testWidgets('$name navigation remains usable with reduced motion', (
      tester,
    ) async {
      final captureKey = GlobalKey();
      final container = await _pump(
        tester,
        size: size,
        textScaler: TextScaler.linear(scale),
        reducedMotion: true,
        captureKey: captureKey,
      );
      await capture(tester, captureKey, '$name-home');
      final rail = find.byKey(const ValueKey('navigation-rail'));
      if (size.width < 720 || scale > 1.5) {
        expect(rail, findsNothing);
      } else {
        expect(rail, findsOneWidget);
      }
      expect(find.byType(Drawer), findsNothing);
      expect(find.byIcon(Icons.menu), findsNothing);
      final hasRail = size.width >= 720 && scale <= 1.5;
      if (hasRail) expect(find.byType(CatalogCardsSection), findsNothing);
      // Populate the saved search while Home is shown; this case checks the
      // header shortcut and source tiles at each window/text size.
      container.read(searchSessionProvider.notifier).submit('Evening music');
      container.read(searchSessionProvider.notifier).backToCatalogsRoot();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final resultsShortcut = find.byTooltip('Back to search results');
      if (hasRail) {
        expect(resultsShortcut, findsNothing);
      } else {
        expect(resultsShortcut.hitTestable(), findsOneWidget);
        expect(tester.getSize(resultsShortcut), const Size(48, 48));
      }
      await capture(tester, captureKey, '$name-results');
      final invitation = find.byKey(const ValueKey('home-pin-hint-customise'));
      await tester.scrollUntilVisible(
        invitation,
        160,
        scrollable: find
            .descendant(
              of: find.byType(SearchSessionView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(invitation.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, captureKey, '$name-customise-banner');
      final source = hasRail
          ? _nav('source-tidal')
          : find.byKey(const ValueKey('home-source-tidal'));
      await tester.scrollUntilVisible(
        source,
        -100,
        scrollable: find
            .descendant(
              of: hasRail
                  ? find.byType(ShellNavigation)
                  : find.byType(SearchSessionView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(source.hitTestable(), findsOneWidget);
      expect(find.byType(CatalogCardsSection), findsNothing);
      expect(tester.takeException(), isNull);
      if (size.width >= 720 && size.width <= 900 || scale > 1) {
        expect(find.byType(NowPlayingContent), findsNothing);
        expect(find.byType(MiniPlayer), findsOneWidget);
      }
      await capture(tester, captureKey, name);
      await tester.tap(source);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  // The window the desktop app opens at is too short for every item: the
  // rest go behind More, from the foot up, rather than the rail scrolling.
  testWidgets('a source carries its icon and the count the server gives it', (
    tester,
  ) async {
    final drives = ModuleInfo(
      name: 'drives',
      title: 'Drives',
      icon: 'hard_drive_outlined',
      enabled: true,
      state: ModuleState.ready,
      capabilities: const [ModuleCapability.catalogs],
      builtin: true,
      count: 2,
    );
    await _pump(
      tester,
      extra: [
        catalogSourcesProvider.overrideWith(
          (ref) async => [
            for (final module in [..._modules, drives])
              (module: module, root: _catalog(module.name, module.title)),
          ],
        ),
      ],
    );
    await tester.pumpAndSettle();

    final rail = _nav('source-drives');
    expect(
      find.descendant(
        of: rail,
        matching: find.byIcon(KalinkaIcons.hardDriveOutlined),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.descendant(
          of: rail,
          matching: find.byKey(const ValueKey('navigation-count')),
        ),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _nav('source-localfiles'),
        matching: find.byKey(const ValueKey('navigation-count')),
      ),
      findsNothing,
    );
  });

  // Larger system text in a rail still 88 wide split "Collections" mid-word.
  for (final (scale, width) in [(1.0, 88.0), (1.25, 106.0), (1.5, 124.0)]) {
    testWidgets('the narrow rail keeps its names their room at ${scale}x', (
      tester,
    ) async {
      final textScaler = TextScaler.linear(scale);
      await _pump(tester, size: const Size(1143, 714), textScaler: textScaler);
      final rail = tester.getSize(
        find.byKey(const ValueKey('navigation-rail')),
      );
      // Stated, not asked of the rule under test.
      expect(rail.width, width);
      expect(kalinkaCompactRailWidth(textScaler), width);
      // Icons still over their labels, however wide it has grown.
      expect(
        tester.getCenter(find.byIcon(Icons.home_outlined)).dy,
        lessThan(tester.getCenter(find.text('Home')).dy),
      );
      // As many of the enlarged letters to a line as of the standard ones.
      final label = tester.renderObject<RenderParagraph>(
        find.descendant(of: _nav('home'), matching: find.text('Home')),
      );
      expect(
        label.constraints.maxWidth,
        scale == 1.0
            ? kKalinkaRailLabelWidth
            : greaterThanOrEqualTo(kKalinkaRailLabelWidth * scale),
      );
    });
  }

  testWidgets('a short rail folds what does not fit behind More', (
    tester,
  ) async {
    final container = await _pump(tester, size: const Size(1024, 637));
    await tester.pumpAndSettle();
    // Bundled and test fonts fit different numbers of rows at the same
    // height. Exercise the point where Collections first moves behind More.
    for (
      var height = 629.0;
      _nav('collections').evaluate().isNotEmpty && height >= 400;
      height -= 8
    ) {
      tester.view.physicalSize = Size(1024, height);
      await tester.pumpAndSettle();
    }
    final rail = find
        .descendant(
          of: find.byType(ShellNavigation),
          matching: find.byType(Scrollable),
        )
        .first;
    expect(tester.state<ScrollableState>(rail).position.maxScrollExtent, 0);
    for (final id in [
      'home',
      'results',
      'source-localfiles',
      'source-tidal',
      'source-jamendo',
      'more',
    ]) {
      expect(_nav(id).hitTestable(), findsOneWidget, reason: id);
    }
    const folded = ['collections', 'configuration', 'changeServer'];
    for (final id in folded) {
      expect(_nav(id), findsNothing, reason: id);
    }

    await tester.tap(_nav('more'));
    await tester.pumpAndSettle();
    for (final id in folded) {
      expect(_nav(id).hitTestable(), findsOneWidget, reason: id);
    }
    // Level with More, past the rail's edge.
    final shelf = find
        .ancestor(of: _nav('collections'), matching: find.byType(Material))
        .first;
    expect(
      tester.getCenter(shelf).dy,
      closeTo(tester.getCenter(_nav('more')).dy, 0.5),
    );
    expect(
      tester.getRect(shelf).left,
      greaterThan(
        tester.getRect(find.byKey(const ValueKey('navigation-rail'))).right,
      ),
    );

    await tester.tap(_nav('collections'));
    await tester.pumpAndSettle();
    expect(
      container.read(searchSessionProvider).destination,
      BrowseDestination.collections,
    );
    expect(_nav('collections'), findsNothing);
    // The destination shown is behind it.
    expect(
      find.descendant(
        of: _nav('more'),
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
