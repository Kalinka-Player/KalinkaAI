import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kalinka/data_model/data_model.dart'
    show
        RendererInfo,
        PlaybackState,
        PlayerStateType,
        DeviceVolume,
        AudioInfo,
        OutputInfo,
        SignalPath,
        SignalStep,
        TranscodedFormat;
import 'package:kalinka/data_model/presentation_schema.dart';
import 'package:kalinka/data_model/renderer_config.dart';
import 'package:kalinka/data_model/renderer_config_adapter.dart';
import 'package:kalinka/data_model/playqueue_events.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/bit_perfect_provider.dart';
import 'package:kalinka/providers/source_modules_provider.dart';

import 'support/focus.dart';

import 'package:kalinka/widgets/kalinka_back_button.dart';
import 'package:kalinka/widgets/settings_renderer.dart'
    show SchemaFieldRenderer;
import 'package:kalinka/widgets/settings_controls/settings_action_row.dart';
import 'package:kalinka/widgets/settings_controls/settings_jump_target.dart';

import 'support/home_shell.dart' show SettableQueue, homeTrack;

import 'package:kalinka/providers/wire_event_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/demo_mode.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/renderer_provider.dart';
import 'package:kalinka/providers/renderer_settings_provider.dart';
import 'package:kalinka/screens/renderer_settings_screen.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/renderer_settings_dashboard.dart';
import 'package:kalinka/widgets/expert_field_list.dart';
import 'package:kalinka/widgets/settings_controls/settings_enum_dropdown.dart';
import 'package:kalinka/widgets/speaker_routing.dart';
import 'package:kalinka/widgets/room_eq/eq_card.dart';
import 'package:kalinka/widgets/settings_controls/option_picker.dart';
import 'package:kalinka/widgets/settings_top_bar.dart';
import 'package:kalinka/widgets/demo_read_only_dialog.dart';
import 'package:kalinka/widgets/kalinka_button.dart';
import 'package:kalinka/widgets/playback_chain_diagram.dart';
import 'package:kalinka/widgets/tap_highlight.dart';
import 'package:kalinka/widgets/renderer_name_dialog.dart';
import 'package:kalinka/widgets/settings_controls/settings_readonly_card.dart';
import 'package:kalinka/widgets/settings_controls/settings_text_input.dart';
import 'package:kalinka/widgets/settings_controls/settings_slider.dart';
import 'package:kalinka/widgets/settings_controls/settings_toggle.dart';
import 'package:kalinka/widgets/settings_controls/settings_card.dart';
import 'package:kalinka/widgets/settings_controls/inline_markdown.dart';

import 'support/tooltip.dart';

/// A `/renderer/{id}/config` body shaped like the live one from a Pi renderer:
/// enum fields whose options are resolved per request, text values in both
/// directions, a per-field apply cost, and the tier the field belongs on.
///
/// `output.volume_mode` deliberately declares no tier — a renderer built before
/// the tier existed says nothing, and its fields belong on the page proper.
const _configPayload = '''
{"config_version":"0af6bb750fbe4865","sections":[
  {"path":"output","title":"Output","description":"",
   "fields":[
     {"path":"output.driver","title":"Driver","description":"","type":"enum",
      "value":"alsa","default":"alsa",
      "options":[{"value":"alsa","label":"ALSA","description":""}],
      "apply":"restart_required","read_only":false,"importance":"simple"},
     {"path":"output.device","title":"Device","description":"","type":"enum",
      "value":"default","default":"default",
      "options":[
        {"value":"default","label":"default (not present)","description":""},
        {"value":"hw:CARD=Headphones,DEV=0","label":"bcm2835 Headphones, bcm2835 Headphones \\u00b7 Direct hardware device without any conversions","description":""},
        {"value":"plughw:CARD=Headphones,DEV=0","label":"bcm2835 Headphones, bcm2835 Headphones \\u00b7 Hardware device with all software conversions","description":""},
        {"value":"hw:CARD=sndrpihifiberry,DEV=0","label":"HiFiBerry Digi+ Pro","description":"Bit-perfect S/PDIF"}],
      "apply":"interrupts_playback","read_only":false,"importance":"simple"},
     {"path":"output.volume_mode","title":"Volume control",
      "description":"How volume is applied","type":"enum",
      "value":"auto","default":"auto",
      "options":[
        {"value":"auto","label":"auto","description":""},
        {"value":"software","label":"software","description":""}],
      "apply":"instant","read_only":false},
     {"path":"output.exclusive","title":"Exclusive mode","description":"",
      "type":"bool","value":"false","default":"false","options":[],
      "apply":"instant","read_only":false,"importance":"simple"},
     {"path":"output.latency_ms","title":"Latency","description":"",
      "type":"int","value":"100","default":"100","options":[],
      "apply":"restart_required","read_only":false,"importance":"expert",
      "range":{"min":20,"max":1000,"step":10},"unit":"ms","widget":"slider"},
     {"path":"output.buffer_bytes","title":"Buffer","description":"",
      "type":"int","value":"768000","default":"768000","options":[],
      "apply":"instant","read_only":false,"importance":"expert",
      "range":{"min":64000,"max":33554432,"step":0},"unit":"bytes",
      "widget":"number"},
     {"path":"output.reset","title":"Reset","description":"","type":"trigger",
      "value":"","default":"","options":[],
      "apply":"instant","read_only":false,"importance":"simple"}
   ]},
  {"path":"clock","title":"Clock","description":"",
   "fields":[
     {"path":"clock.resync_ms","title":"Resync window","description":"",
      "type":"int","value":"20","default":"20","options":[],
      "apply":"instant","read_only":false,"importance":"expert"}
   ]}
]}
''';

/// A renderer whose name was fixed with `--name`, so the field arrives
/// read-only.
const _readonlyNamePayload = '''
{"config_version":"1","sections":[
  {"path":"renderer","title":"Renderer","description":"",
   "fields":[
     {"path":"renderer.name","title":"Name","description":"","type":"string",
      "value":"Living Room","default":"Kalinka","options":[],
      "apply":"restart_required","read_only":true,"importance":"simple"}
   ]}
]}
''';

RendererConfigSnapshot _snapshot([String body = _configPayload]) =>
    RendererConfigSnapshot.fromJson(
      Map<String, dynamic>.from(jsonDecode(body) as Map),
    );

String _firPayload({
  String value = 'off',
  String cost = 'instant',
  bool direct = false,
}) =>
    '''
{"sections":[{"path":"output","title":"Output","fields":[
  {"path":"output.direct_mode","title":"Direct output","type":"bool",
   "value":"$direct","apply":"interrupts_playback"},
  {"path":"output.rew_fir_profile","title":"REW FIR filter","type":"enum",
   "description":"Applies the selected impulse at its sample rate.","value":"$value","apply":"$cost","options":[
     {"value":"off","label":"Off"},{"value":"test.wav","label":"Test filter"}]},
  {"path":"output.volume_mode","title":"Volume control","type":"enum",
   "value":"auto","apply":"instant","options":[
     {"value":"auto","label":"Automatic"},{"value":"software","label":"Software"}]}
]}]}
''';

/// Serves the captured config and records writes; everything else throws.
class _FakeApi implements KalinkaPlayerProxy {
  _FakeApi({this.loadError, this.outcomes, this.payload = _configPayload});

  /// Thrown by [getRendererConfig] when set.
  final Object? loadError;

  /// Served by [getRendererConfig].
  String payload;

  /// Returned by [updateRendererConfig] when set; defaults to "all applied".
  final List<Map<String, dynamic>>? outcomes;

  int loadCalls = 0;
  final List<Map<String, String>> writes = [];
  final List<String> tones = [];
  String? toneRendererId;

  /// While set, a read or a write answers only once it completes.
  Completer<void>? holdLoad;
  Completer<void>? holdWrite;

  @override
  Future<RendererConfigSnapshot> getRendererConfig(String rendererId) async {
    loadCalls++;
    await holdLoad?.future;
    if (loadError != null) throw loadError!;
    return _snapshot(payload);
  }

  @override
  Future<RendererConfigResult> updateRendererConfig(
    String rendererId,
    Map<String, String> changes,
  ) async {
    writes.add(changes);
    await holdWrite?.future;
    return RendererConfigResult.fromJson({
      'config_version': 'v2',
      'effect': 'interrupts_playback',
      'outcomes':
          outcomes ??
          [
            for (final e in changes.entries)
              {'path': e.key, 'applied': true, 'value': e.value, 'error': ''},
          ],
    });
  }

  @override
  Future<void> testTone(
    String channel, {
    String? device,
    String? rendererId,
  }) async {
    tones.add(channel);
    toneRendererId = rendererId;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeConnectionNotifier extends ConnectionStateNotifier {
  @override
  ConnectionStatus build() => ConnectionStatus.connected;
}

/// A fixed renderer list; the real notifier arms socket listeners.
class _StubRendererList extends RendererListNotifier {
  _StubRendererList(this.renderers);
  final List<RendererInfo> renderers;

  @override
  RendererListState build() =>
      RendererListState(renderers: renderers, loaded: true);
}

/// Apply in the top bar, there while anything is staged.
final _apply = find.byKey(const ValueKey('pending-changes-apply'));

Future<void> openSection(WidgetTester tester, String title) async {
  final row = find.descendant(
    of: find.byType(RendererSettingsDashboard),
    matching: find.text(title),
  );
  await tester.ensureVisible(row);
  await tester.tap(row);
  await tester.pumpAndSettle();
}

Future<void> _openExpert(WidgetTester tester) async {
  final menu = find.byKey(const ValueKey('settings-sections'));
  if (menu.evaluate().isNotEmpty) {
    await tester.tap(menu);
    await tester.pumpAndSettle();
  }
  final expert = find.byKey(const ValueKey('settings-nav-output-expert')).last;
  await tester.ensureVisible(expert);
  await tester.pumpAndSettle();
  await tester.tap(expert);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const rendererId = 'r-living';
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'Kalinka.host': 'localhost',
      'Kalinka.port': 8080,
      'Kalinka.name': 'Test',
    });
    prefs = await SharedPreferences.getInstance();
  });

  // Return type is intentionally inferred — Riverpod's Override type is sealed
  // and its concrete form is resolved by the package internally.
  overrides(KalinkaPlayerProxy api) => [
    playQueueEventBusProvider.overrideWith((ref) => const Stream.empty()),
    sharedPrefsProvider.overrideWithValue(prefs),
    kalinkaProxyProvider.overrideWithValue(api),
    connectionStateProvider.overrideWith(_FakeConnectionNotifier.new),
  ];

  /// Holds the settings open, as their page does.
  ProviderContainer makeContainer(KalinkaPlayerProxy api) {
    final container = ProviderContainer(overrides: overrides(api));
    addTearDown(container.dispose);
    container.listen(rendererSettingsProvider(rendererId), (_, _) {});
    return container;
  }

  // ── Adapter ───────────────────────────────────────────────────────────────

  group('adaptRendererConfig', () {
    test('maps renderer field types onto the shared schema widgets', () {
      final view = adaptRendererConfig(_snapshot());

      expect(view.sections, hasLength(1));
      expect(view.sections.single.title, 'Output');
      final widgets = {for (final f in view.expertFields) f.path: f.widget};
      expect(widgets['output.driver'], WidgetKind.enumDropdown);
      expect(widgets['output.device'], WidgetKind.enumDropdown);
      expect(widgets['output.exclusive'], WidgetKind.toggle);
      expect(widgets['clock.resync_ms'], WidgetKind.numberInput);
    });

    test('drops trigger fields, which have no control to render', () {
      final view = adaptRendererConfig(_snapshot());
      final paths = view.sections.single.fields.map((f) => f.path);
      expect(paths, isNot(contains('output.reset')));
      expect(
        view.expertFields.map((f) => f.path),
        isNot(contains('output.reset')),
      );
      expect(view.values.containsKey('output.reset'), isFalse);
    });

    test('keeps expert fields off the simple page', () {
      final view = adaptRendererConfig(_snapshot());

      expect(view.sections.single.fields.map((f) => f.path), [
        'output.driver',
        'output.device',
        'output.volume_mode',
        'output.exclusive',
      ]);
      // A section with nothing but expert fields is left out entirely.
      expect(view.sections.map((s) => s.id), isNot(contains('clock')));
    });

    test('a field that declares no tier stays on the simple page', () {
      final view = adaptRendererConfig(_snapshot());
      final volumeMode = view.sections.single.fields.firstWhere(
        (f) => f.path == 'output.volume_mode',
      );
      expect(volumeMode.importance, Importance.simple);
    });

    test('expertFields lists every field, both tiers, sorted by path', () {
      final view = adaptRendererConfig(_snapshot());

      expect(view.expertFields.map((f) => f.path), [
        'clock.resync_ms',
        'output.buffer_bytes',
        'output.device',
        'output.driver',
        'output.exclusive',
        'output.latency_ms',
        'output.volume_mode',
      ]);
      final latency = view.expertFields.firstWhere(
        (f) => f.path == 'output.latency_ms',
      );
      expect(latency.importance, Importance.expert);
    });

    test('a bounded field the renderer wants dragged becomes a slider', () {
      final view = adaptRendererConfig(_snapshot());
      final latency = view.expertFields.firstWhere(
        (f) => f.path == 'output.latency_ms',
      );

      expect(latency.widget, WidgetKind.numberSlider);
      expect(latency.constraints!.ge, 20);
      expect(latency.constraints!.le, 1000);
      expect(latency.constraints!.sliderMin, 20);
      expect(latency.constraints!.sliderMax, 1000);
      expect(latency.constraints!.step, 10);
      expect(latency.constraints!.unit, 'ms');
    });

    test('a bounded field the renderer wants typed stays a number input', () {
      final view = adaptRendererConfig(_snapshot());
      final buffer = view.expertFields.firstWhere(
        (f) => f.path == 'output.buffer_bytes',
      );

      expect(buffer.widget, WidgetKind.numberInput);
      expect(buffer.constraints!.ge, 64000);
      expect(buffer.constraints!.le, 33554432);
      expect(buffer.constraints!.unit, 'bytes');
      expect(buffer.constraints!.step, isNull, reason: '0 is "any value"');
    });

    test('a field the renderer left unbounded gets no constraints', () {
      final view = adaptRendererConfig(_snapshot());
      final resync = view.expertFields.firstWhere(
        (f) => f.path == 'clock.resync_ms',
      );

      expect(resync.widget, WidgetKind.numberInput);
      expect(resync.constraints, isNull);
    });

    test('an expert field keeps its value, options and cost', () {
      final view = adaptRendererConfig(_snapshot());
      expect(view.values['output.latency_ms'], 100);
      expect(view.values['clock.resync_ms'], 20);
      expect(
        view.applyCosts['output.latency_ms'],
        RendererApplyCost.restartRequired,
      );
    });

    test('decodes wire text into the types the controls edit', () {
      final view = adaptRendererConfig(_snapshot());
      expect(view.values['output.device'], 'default');
      expect(view.values['output.exclusive'], false);
      expect(view.values['output.latency_ms'], 100);
    });

    test('carries per-request enum options through as live options', () {
      final view = adaptRendererConfig(_snapshot());
      final options = view.options['output.device']!;
      expect(options.map((o) => o.value), [
        'default',
        'hw:CARD=Headphones,DEV=0',
        'plughw:CARD=Headphones,DEV=0',
        'hw:CARD=sndrpihifiberry,DEV=0',
      ]);
      expect(options[0].description, isNull, reason: 'empty is not a subtitle');
    });

    test('splits the detail the renderer packs into an option label', () {
      final view = adaptRendererConfig(_snapshot());
      final device = view.options['output.device']!;

      expect(device[1].label, 'bcm2835 Headphones, bcm2835 Headphones');
      expect(
        device[1].description,
        'Direct hardware device without any conversions',
      );
      expect(device[2].label, 'bcm2835 Headphones, bcm2835 Headphones');
      expect(
        device[2].description,
        'Hardware device with all software conversions',
      );
    });

    test('a description the renderer did send is left alone', () {
      final view = adaptRendererConfig(_snapshot());
      final device = view.options['output.device']!;
      expect(device[3].label, 'HiFiBerry Digi+ Pro');
      expect(device[3].description, 'Bit-perfect S/PDIF');
    });

    test('a label with no separator stays whole', () {
      final view = adaptRendererConfig(_snapshot());
      expect(view.options['output.device']![0].label, 'default (not present)');
      expect(view.options['output.driver']!.single.label, 'ALSA');
      expect(view.options['output.volume_mode']![0].label, 'auto');
    });

    test('keeps each field apply cost for the pending-changes warning', () {
      final view = adaptRendererConfig(_snapshot());
      expect(
        view.applyCosts['output.device'],
        RendererApplyCost.interruptsPlayback,
      );
      expect(
        view.applyCosts['output.driver'],
        RendererApplyCost.restartRequired,
      );
      expect(view.applyCosts['output.volume_mode'], RendererApplyCost.instant);
    });

    test('encode is the inverse of decode', () {
      expect(encodeRendererValue(false), 'false');
      expect(encodeRendererValue(true), 'true');
      expect(encodeRendererValue(100), '100');
      expect(encodeRendererValue('hw:CARD=x'), 'hw:CARD=x');
      expect(
        decodeRendererValue(
          RendererFieldType.boolean,
          encodeRendererValue(true),
        ),
        true,
      );
      expect(
        decodeRendererValue(RendererFieldType.integer, encodeRendererValue(42)),
        42,
      );
    });
  });

  // ── Provider ──────────────────────────────────────────────────────────────

  group('rendererSettingsProvider', () {
    test('load() fills the page from the renderer', () async {
      final api = _FakeApi();
      final container = makeContainer(api);
      await container
          .read(rendererSettingsProvider(rendererId).notifier)
          .load();

      final state = container.read(rendererSettingsProvider(rendererId));
      expect(api.loadCalls, 1);
      expect(state.loaded, isTrue);
      expect(state.sections, hasLength(1));
      expect(state.expertFields, hasLength(7), reason: 'both tiers, flat');
      expect(state.values['output.volume_mode'], 'auto');
      expect(state.hasPendingChanges, isFalse);
    });

    test('staging back to the stored value unstages', () async {
      final api = _FakeApi();
      final container = makeContainer(api);
      final notifier = container.read(
        rendererSettingsProvider(rendererId).notifier,
      );
      await notifier.load();

      notifier.stage('output.volume_mode', 'software');
      expect(
        container.read(rendererSettingsProvider(rendererId)).pendingCount,
        1,
      );

      notifier.stage('output.volume_mode', 'auto');
      expect(
        container.read(rendererSettingsProvider(rendererId)).pendingCount,
        0,
      );
    });

    test('pendingCost reports the worst staged cost', () async {
      final api = _FakeApi();
      final container = makeContainer(api);
      final notifier = container.read(
        rendererSettingsProvider(rendererId).notifier,
      );
      await notifier.load();

      notifier.stage('output.volume_mode', 'software');
      expect(
        container.read(rendererSettingsProvider(rendererId)).pendingCost,
        RendererApplyCost.instant,
      );

      notifier.stage('output.driver', 'wasapi');
      expect(
        container.read(rendererSettingsProvider(rendererId)).pendingCost,
        RendererApplyCost.restartRequired,
      );
    });

    test('save() writes wire text and re-reads the page', () async {
      final api = _FakeApi();
      final container = makeContainer(api);
      final notifier = container.read(
        rendererSettingsProvider(rendererId).notifier,
      );
      await notifier.load();

      notifier.stage('output.exclusive', true);
      notifier.stage('output.latency_ms', 250);
      await notifier.save();

      expect(api.writes, [
        {'output.exclusive': 'true', 'output.latency_ms': '250'},
      ]);
      expect(api.loadCalls, 2, reason: 'a change can reshape the page');
      final state = container.read(rendererSettingsProvider(rendererId));
      expect(state.hasPendingChanges, isFalse);
      expect(state.error, isNull);
    });

    test('a load under way when a save starts does not end it', () async {
      final api = _FakeApi();
      final container = makeContainer(api);
      final notifier = container.read(
        rendererSettingsProvider(rendererId).notifier,
      );
      await notifier.load();
      notifier.stage('output.exclusive', true);

      final read = api.holdLoad = Completer<void>();
      final load = notifier.load(keepStaged: true);
      api.holdLoad = null;
      final write = api.holdWrite = Completer<void>();
      final save = notifier.save();
      read.complete();
      await load;

      var state = container.read(rendererSettingsProvider(rendererId));
      expect(state.saving, isTrue);
      expect(state.loading, isFalse);
      expect(state.staged, {'output.exclusive': true});

      write.complete();
      await save;
      state = container.read(rendererSettingsProvider(rendererId));
      expect(state.saving, isFalse);
      expect(state.hasPendingChanges, isFalse);
    });

    test('a refused setting is reported and survives the reload', () async {
      final api = _FakeApi(
        outcomes: [
          {
            'path': 'output.device',
            'applied': false,
            'value': 'default',
            'error': 'device is busy',
          },
        ],
      );
      final container = makeContainer(api);
      final notifier = container.read(
        rendererSettingsProvider(rendererId).notifier,
      );
      await notifier.load();

      notifier.stage('output.device', 'hw:CARD=Headphones,DEV=0');
      await notifier.save();

      final state = container.read(rendererSettingsProvider(rendererId));
      expect(state.error, contains('device is busy'));
      expect(state.hasPendingChanges, isFalse, reason: 'the reload is truth');
    });

    test('an unreachable renderer surfaces its own message', () async {
      final api = _FakeApi(
        loadError: const RendererConfigException('That output isn’t connected'),
      );
      final container = makeContainer(api);
      await container
          .read(rendererSettingsProvider(rendererId).notifier)
          .load();

      final state = container.read(rendererSettingsProvider(rendererId));
      expect(state.error, 'That output isn’t connected');
      expect(state.sections, isEmpty);
    });
  });

  // ── Screen ────────────────────────────────────────────────────────────────

  group('RendererSettingsScreen', () {
    // The panel carries no Scaffold of its own — it is hosted inside
    // MusicPlayerScreen's, which is where Material comes from.
    Widget wrap(
      KalinkaPlayerProxy api, {
      VoidCallback? onClose,
      bool demo = false,
    }) => ProviderScope(
      overrides: [
        ...overrides(api),
        if (demo) demoModeProvider.overrideWithValue(true),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: RendererSettingsScreen(
            rendererId: rendererId,
            rendererName: 'Living Room',
            onClose: onClose,
          ),
        ),
      ),
    );

    // As [wrap], with a known renderer list for the address badge to read.
    Widget wrapWithList(KalinkaPlayerProxy api, List<RendererInfo> rows) =>
        ProviderScope(
          overrides: [
            ...overrides(api),
            rendererListProvider.overrideWith(() => _StubRendererList(rows)),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: RendererSettingsScreen(
                rendererId: rendererId,
                rendererName: 'Living Room',
              ),
            ),
          ),
        );

    testWidgets(
      'Search opens Speaker configuration and FIR from their titles',
      (tester) async {
        final config = jsonDecode(_firPayload());
        (config['sections'].first['fields'] as List).addAll([
          {
            'path': 'output.channel_map',
            'title': 'Channel map',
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
            'path': 'output.raw_value',
            'title': 'Private option',
            'type': 'string',
            'value': 'secret',
            'importance': 'expert',
          },
        ]);
        final api = _FakeApi(payload: jsonEncode(config));
        await tester.pumpWidget(wrap(api));
        await tester.pumpAndSettle();
        final search = find.byKey(const ValueKey('settings-search'));
        final input = find.byKey(const ValueKey('settings-search-query'));
        Future<void> query(String value) async {
          await tester.enterText(input, value);
          await tester.pumpAndSettle();
        }

        await tester.tap(search);
        await tester.pumpAndSettle();
        for (final term in [
          'output.direct_mode',
          'Private option',
          'output.rew_fir_profile',
          'secret',
        ]) {
          await query(term);
          expect(
            find.text('No matching settings'),
            findsOneWidget,
            reason: term,
          );
        }
        await query('device and speakers');
        expect(
          find.widgetWithText(ListTile, 'Device & speakers'),
          findsOneWidget,
        );
        await query('speaker config');
        await tester.tap(
          find.widgetWithText(ListTile, 'Speaker configuration'),
        );
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(SettingsTopBar, 'Speaker configuration'),
          findsOneWidget,
        );
        await tester.tap(search);
        await tester.pumpAndSettle();
        await query('fir convolution');
        expect(find.text('Audio output › Room EQ'), findsOneWidget);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.widgetWithText(SettingsTopBar, 'Room EQ'), findsOneWidget);
        expect(find.text('FIR Convolution').hitTestable(), findsOneWidget);
        expect(api.writes, isEmpty);
        expect(api.loadCalls, 1);
      },
    );

    testWidgets('renders the renderer page with the shared settings chrome', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(_FakeApi()));
      await tester.pumpAndSettle();

      // The selected renderer is identified by the picker, below the title.
      expect(
        find.byKey(const ValueKey('settings-renderer-picker')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(SettingsTopBar),
          matching: find.text('Audio output'),
        ),
        findsOneWidget,
      );
      expect(find.text('Output settings'), findsNothing);
      expect(find.text('Room EQ'), findsNothing);
      expect(find.text('Device & speakers'), findsOneWidget);
      expect(find.text('Device'), findsOneWidget);
      expect(find.text('Volume control'), findsOneWidget);
      // Trigger field dropped, per the adapter.
      expect(find.text('Reset'), findsNothing);
      expect(find.text('Speaker test'), findsOneWidget);
      expect(find.widgetWithText(KalinkaButton, 'Test'), findsOneWidget);
    });

    testWidgets(
      'Speaker configuration groups the stereo crossover and stages output assignments',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(375, 812);
        addTearDown(tester.view.reset);
        final config = jsonDecode(_configPayload);
        final fields = config['sections'].first['fields'] as List;
        fields.addAll([
          {
            'path': 'output.direct_mode',
            'title': 'Direct output',
            'type': 'bool',
            'value': 'false',
          },
          {
            'path': 'output.channel_counts',
            'title': 'PCM channel counts',
            'type': 'string',
            'value': '2, 3, 6, 8',
            'read_only': true,
          },
          {
            'path': 'output.subwoofer',
            'title': '2.1 speaker output',
            'type': 'bool',
            'value': 'false',
          },
          {
            'path': 'output.crossover_hz',
            'title': 'Subwoofer crossover',
            'type': 'int',
            'value': '80',
          },
          {
            'path': 'output.channel_map',
            'title': '2.1 channel map',
            'type': 'string',
            'value': '- R L - SUB -',
          },
        ]);
        fields.add({
          'path': 'dsp.profile',
          'title': 'PEQ',
          'type': 'enum',
          'value': 'off',
        });
        final api = _FakeApi(payload: jsonEncode(config));
        await tester.pumpWidget(wrap(api));
        await tester.pumpAndSettle();
        final map = find.byKey(const ValueKey('output.channel_map'));
        final group = find.ancestor(
          of: map,
          matching: find.byType(SettingsCard),
        );
        expect(
          find.descendant(of: group, matching: find.text('Device')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: group, matching: find.text('Room EQ')),
          findsNothing,
        );
        expect(find.text('Subwoofer crossover'), findsNothing);
        expect(find.text('2.1 speaker output'), findsNothing);
        double top(String label) => tester.getTopLeft(find.text(label)).dy;
        expect(top('Device'), lessThan(top('Output limits')));
        expect(top('Output limits'), lessThan(top('Speaker configuration')));
        expect(top('Speaker configuration'), lessThan(top('Direct output')));
        expect(top('Direct output'), lessThan(top('Volume')));
        expect(find.text('Sound processing'), findsOneWidget);
        Future<void> tap(Finder target) async {
          await Scrollable.ensureVisible(tester.element(target), alignment: .5);
          await tester.pumpAndSettle();
          await tester.tap(target.hitTestable());
          await tester.pumpAndSettle();
        }

        Future<void> pick(String option) => tap(
          find.descendant(
            of: find.byType(OptionPicker),
            matching: find.text(option),
          ),
        );
        await tap(find.text('Speaker configuration'));
        expect(
          find.widgetWithText(SettingsTopBar, 'Speaker configuration'),
          findsOneWidget,
        );
        expect(find.text('Renderer settings'), findsNothing);
        for (final title in ['Channel mapping', 'Crossover frequency']) {
          expect(
            find.ancestor(of: find.text(title), matching: find.byType(EqCard)),
            findsOneWidget,
          );
        }
        await tap(find.byTooltip('About Crossover frequency'));
        expect(
          find.textContaining(
            'fourth-order Linkwitz–Riley',
            findRichText: true,
          ),
          findsOneWidget,
        );
        await tap(find.text('Close'));
        expect(
          tester.getTopLeft(find.text('Channel mapping')).dy,
          lessThan(tester.getTopLeft(find.text('Crossover frequency')).dy),
        );
        final toggle = find.widgetWithText(ListTile, 'Subwoofer');
        final crossoverCard = find.ancestor(
          of: toggle,
          matching: find.byType(EqCard),
        );
        expect(
          find.descendant(
            of: crossoverCard,
            matching: find.text('Crossover frequency'),
          ),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Subwoofer, disabled'), findsOneWidget);
        expect(find.text('Disabled'), findsOneWidget);
        expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
        await tap(toggle);
        await tap(find.bySemanticsLabel('Subwoofer, output 5'));
        await pick('Output 3');
        expect(find.bySemanticsLabel('Left speaker, output 5'), findsOneWidget);
        await tap(find.text('Device outputs · 6'));
        expect(find.text('4 outputs'), findsNothing);
        await pick('8 outputs');
        await tap(find.bySemanticsLabel('Right speaker, output 2'));
        await pick('Output 8');
        await tap(toggle);
        expect(find.bySemanticsLabel('Subwoofer, disabled'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Right speaker, output 8'),
          findsOneWidget,
        );
        await tap(toggle);
        expect(find.bySemanticsLabel('Subwoofer, output 3'), findsOneWidget);
        await tap(find.byTooltip('Increase crossover frequency'));
        expect(find.text('81 Hz'), findsOneWidget);
        expect(api.writes, isEmpty);
        await tester.tap(find.byType(KalinkaBackButton));
        await tester.pumpAndSettle();
        expect(find.text('2.1 · Subwoofer on output 3'), findsOneWidget);
        await tap(find.text('Speaker configuration'));
        await tester.tap(_apply);
        await tester.pumpAndSettle();
        expect(api.writes.single, {
          'output.channel_map': '- - SUB - L - - R',
          'output.subwoofer': 'true',
          'output.crossover_hz': '81',
        });
        expect(find.bySemanticsLabel('Subwoofer, disabled'), findsOneWidget);
        await tap(toggle);
        await tap(find.text('Device outputs · 6'));
        await pick('3 outputs');
        expect(find.bySemanticsLabel('Subwoofer, output 1'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('pending-changes-revert')));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Subwoofer, disabled'), findsOneWidget);
        expect(api.writes, hasLength(1));
        tester.view.physicalSize = const Size(1000, 600);
        await tester.pumpAndSettle();
        expect(
          tester
              .getTopLeft(
                find.ancestor(
                  of: find.text('Channel mapping'),
                  matching: find.byType(EqCard),
                ),
              )
              .dy,
          tester.getTopLeft(crossoverCard).dy,
        );
        final note = find.text(
          'Bass below the crossover goes to the subwoofer.',
        );
        final bottomInset =
            tester.getBottomLeft(crossoverCard).dy -
            tester.getBottomLeft(note).dy;
        expect(bottomInset, closeTo(20, 1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'stereo-only output can swap the mains with the subwoofer disabled',
      (tester) async {
        final config = jsonDecode(_configPayload);
        (config['sections'].first['fields'] as List).addAll([
          {
            'path': 'output.channel_counts',
            'type': 'string',
            'value': '2',
            'read_only': true,
          },
          {'path': 'output.subwoofer', 'type': 'bool', 'value': 'false'},
          {'path': 'output.channel_map', 'type': 'string', 'value': 'L R SUB'},
        ]);
        final api = _FakeApi(payload: jsonEncode(config));
        await tester.pumpWidget(wrap(api));
        await tester.pumpAndSettle();
        await openSection(tester, 'Speaker configuration');
        expect(
          find.text('A subwoofer requires at least three output channels.'),
          findsOneWidget,
        );
        final subwoofer = find.widgetWithText(ListTile, 'Subwoofer');
        expect(tester.widget<ListTile>(subwoofer).enabled, isFalse);
        expect(
          tester
              .widget<SettingsToggle>(
                find.descendant(
                  of: subwoofer,
                  matching: find.byType(SettingsToggle),
                ),
              )
              .enabled,
          isFalse,
        );
        expect(find.bySemanticsLabel('Subwoofer, disabled'), findsOneWidget);
        expect(find.text('Device outputs · 2'), findsOneWidget);
        final left = find.bySemanticsLabel('Left speaker, output 1');
        await tester.ensureVisible(left);
        await tester.tap(left);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(OptionPicker),
            matching: find.text('Output 2'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.bySemanticsLabel('Right speaker, output 1'),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Left speaker, output 2'), findsOneWidget);
        await tester.tap(_apply);
        await tester.pumpAndSettle();
        expect(api.writes.single, {'output.channel_map': 'R L'});
      },
    );

    testWidgets(
      'routing by keyboard works at large text sizes in a short viewport',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(740, 360);
        addTearDown(tester.view.reset);
        var value = 'L R SUB -';
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                child: SingleChildScrollView(
                  child: StatefulBuilder(
                    builder: (_, update) => SpeakerRoutingEditor(
                      value: value,
                      onChanged: (next) => update(() => value = next),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        Future<void> activate(String label) async {
          final target = find.bySemanticsLabel(label);
          expect(await tabTo(tester, target), isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
        }

        await activate('Left speaker, output 1');
        final free = find.descendant(
          of: find.byType(OptionPicker),
          matching: find.text('Output 4'),
        );
        expect(
          await tabTo(
            tester,
            find.ancestor(of: free, matching: find.byType(OptionRow)),
          ),
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(value, '- R SUB L');
        // A long press on a speaker also swaps its jack with another speaker.
        final left = find.bySemanticsLabel('Left speaker, output 4');
        final right = find.bySemanticsLabel('Right speaker, output 2');
        await tester.ensureVisible(left);
        await tester.pumpAndSettle();
        final drag = await tester.startGesture(tester.getCenter(left));
        await tester.pump(const Duration(milliseconds: 650));
        await drag.moveTo(tester.getCenter(right));
        await tester.pump();
        await drag.up();
        await tester.pumpAndSettle();
        expect(value, '- L SUB R');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('editable rows divide the content evenly and stack on phones', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1120, 900);
      addTearDown(tester.view.reset);
      final config = jsonDecode(_configPayload);
      final fields = config['sections'].first['fields'] as List;
      fields.firstWhere((f) => f['path'] == 'output.latency_ms')['importance'] =
          'simple';
      fields.add({
        'path': 'output.status',
        'title': 'Output status',
        'description': 'Available formats',
        'type': 'string',
        'value': 'Connected',
        'read_only': true,
        'importance': 'simple',
      });
      fields.add({
        'path': 'output.fixed_choice',
        'title': 'Fixed choice',
        'type': 'enum',
        'value': 'Disabled',
        'read_only': true,
        'importance': 'simple',
      });
      await tester.pumpWidget(wrap(_FakeApi(payload: jsonEncode(config))));
      await tester.pumpAndSettle();
      final dropdown = find.descendant(
        of: find.byKey(const ValueKey('output.device')),
        matching: find.byType(SettingsEnumDropdown),
      );
      final slider = find.descendant(
        of: find.byKey(const ValueKey('output.latency_ms')),
        matching: find.byType(SettingsSlider),
      );
      final desktop = tester.getRect(dropdown);
      final audioCard = find.ancestor(
        of: dropdown,
        matching: find.byType(SettingsCard),
      );
      final rail = tester.getRect(
        find.byKey(const ValueKey('settings-sidebar')),
      );
      final dot = tester.getRect(
        find.byKey(const ValueKey('settings-connection-status')),
      );
      expect(tester.getRect(audioCard).right, dot.right);
      expect(
        tester.getCenter(audioCard).dx,
        closeTo((1120 + rail.width) / 2, 0.01),
      );
      final readOnly = find.descendant(
        of: find.byKey(const ValueKey('output.fixed_choice')),
        matching: find.byType(SettingsReadonlyCard),
      );
      expect(tester.getRect(readOnly).left, closeTo(desktop.left, .01));
      expect(tester.getRect(readOnly).width, closeTo(desktop.width, .01));
      final deviceRow = find.byKey(const ValueKey('output.device'));
      final label = find
          .ancestor(
            of: find.descendant(of: deviceRow, matching: find.text('Device')),
            matching: find.byType(Wrap),
          )
          .first;
      final labelColumn = tester.getRect(
        find.ancestor(of: label, matching: find.byType(SizedBox)).first,
      );
      expect(desktop.width, closeTo(labelColumn.width, .01));
      expect(desktop.left - labelColumn.right, closeTo(12, .01));
      final description = find.descendant(
        of: find.byKey(const ValueKey('output.status')),
        matching: find.byType(InlineMarkdown),
      );
      final descriptionBox = tester.renderObject<RenderBox>(description);
      expect(
        descriptionBox.constraints.maxWidth,
        closeTo(desktop.right - labelColumn.left, .01),
      );
      expect(tester.getRect(slider).width, closeTo(desktop.width, 0.01));
      expect(tester.getRect(slider).right, closeTo(desktop.right, 0.01));
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(tester.getSize(dropdown).width, greaterThan(300));
      expect(
        tester.getTopLeft(dropdown).dy,
        greaterThan(tester.getBottomLeft(label).dy),
      );
      expect(
        tester.getSize(slider).width,
        closeTo(tester.getSize(dropdown).width, 0.01),
      );
    });

    testWidgets(
      'browser settings keep Core controls without native features at phone width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(375, 812);
        addTearDown(tester.view.reset);
        final api = _FakeApi(
          payload: jsonEncode({
            'sections': [
              {
                'path': 'core.output',
                'title': 'Connected device',
                'fields': [
                  {
                    'path': 'core.output.device_module',
                    'title': 'Volume and power',
                    'type': 'enum',
                    'value': '',
                    'options': [
                      {'value': '', 'label': 'This renderer'},
                      {'value': 'receiver', 'label': 'Receiver'},
                    ],
                  },
                  {
                    'path': 'core.output.replaygain',
                    'title': 'ReplayGain',
                    'type': 'enum',
                    'value': 'Disabled',
                    'read_only': true,
                  },
                ],
              },
            ],
          }),
        );
        await tester.pumpWidget(
          wrapWithList(api, const [
            RendererInfo(
              rendererId: rendererId,
              friendlyName: 'Firefox on Linux',
              status: 'connected',
              kind: 'web',
            ),
          ]),
        );
        await tester.pumpAndSettle();
        expect(find.text('Inactive'), findsOneWidget);
        expect(find.text('Signal path'), findsNothing);
        for (final name in [
          'Rename',
          'DSD',
          'Room EQ',
          'Sound card',
          'Output limits',
        ]) {
          expect(find.text(name), findsNothing);
        }
        expect(find.text('Disabled'), findsOneWidget);
        expect(find.byType(SettingsEnumDropdown), findsOneWidget);
        await tester.ensureVisible(find.text('This renderer'));
        await tester.tap(find.text('This renderer'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Receiver'));
        await tester.pumpAndSettle();
        await tester.tap(_apply);
        await tester.pumpAndSettle();
        expect(api.writes, [
          {'core.output.device_module': 'receiver'},
        ]);
      },
    );

    String renamePayload(String name) {
      final config = jsonDecode(_configPayload) as Map<String, dynamic>;
      final identity =
          (jsonDecode(_readonlyNamePayload)['sections'] as List).single;
      final field = (identity['fields'] as List).single;
      field['value'] = name;
      field['read_only'] = false;
      (config['sections'] as List).add(identity);
      return jsonEncode(config);
    }

    testWidgets('Rename edits in a dialog and writes only the confirmed name', (
      tester,
    ) async {
      final api = _FakeApi(payload: renamePayload('Living Room'));
      await tester.pumpWidget(wrap(api));
      await tester.pumpAndSettle();
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(RendererSettingsScreen)),
      );
      final provider = rendererSettingsProvider(rendererId);
      scope.read(provider.notifier).stage('output.volume_mode', 'software');
      await tester.pumpAndSettle();
      await openSection(tester, 'Rename');
      expect(find.text('Rename renderer'), findsOneWidget);
      final input = find.descendant(
        of: find.byType(RendererNameDialog),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(input).controller!.text, 'Living Room');
      await tester.enterText(input, 'Temporary');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.writes, isEmpty);
      expect(scope.read(provider).staged, {'output.volume_mode': 'software'});
      await openSection(tester, 'Rename');
      expect(tester.widget<TextField>(input).controller!.text, 'Living Room');
      await tester.enterText(input, '  Studio  ');
      api.payload = renamePayload('Studio');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(api.writes, [
        {'renderer.name': 'Studio'},
      ]);
      expect(find.byType(RendererNameDialog), findsNothing);
      expect(find.text('Studio'), findsOneWidget); // Renderer picker.
      expect(find.text('Device & speakers'), findsOneWidget);
      expect(scope.read(provider).staged, {'output.volume_mode': 'software'});

      await openSection(tester, 'Rename');
      api.payload = renamePayload('Kalinka');
      await tester.enterText(input, '');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(api.writes.last, {'renderer.name': ''});
      expect(find.text('Kalinka'), findsOneWidget);
    });

    testWidgets('a refused rename keeps the dialog and draft', (tester) async {
      final api = _FakeApi(
        payload: renamePayload('Living Room'),
        outcomes: [
          {
            'path': 'renderer.name',
            'applied': false,
            'value': 'Living Room',
            'error': 'Name is locked',
          },
        ],
      );
      await tester.pumpWidget(wrap(api));
      await tester.pumpAndSettle();
      await openSection(tester, 'Rename');
      final dialog = find.byType(RendererNameDialog);
      final input = find.descendant(
        of: dialog,
        matching: find.byType(TextField),
      );
      await tester.enterText(input, 'Studio');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller!.text, 'Studio');
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('Name is locked'),
        ),
        findsOneWidget,
      );
      expect(api.writes, [
        {'renderer.name': 'Studio'},
      ]);
    });

    Future<void> pumpChain(
      WidgetTester tester,
      SettableQueue queue,
      _FakeApi api,
    ) async {
      const info = RendererInfo(
        rendererId: rendererId,
        friendlyName: 'Living Room',
        status: 'connected',
        active: true,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...overrides(api),
            rendererListProvider.overrideWith(() => _StubRendererList([info])),
            playQueueStateStoreProvider.overrideWith(() => queue),
            volumeStateProvider.overrideWithValue(DeviceVolume.empty),
            bitPerfectProvider.overrideWithValue(false),
            sourceDisplayInfoProvider.overrideWithValue(const {}),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: RendererSettingsScreen(
                rendererId: rendererId,
                rendererName: 'Living Room',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Map<String, dynamic> convertingConfig(
      String mode, {
      bool roomEq = false,
      bool? direct,
    }) {
      final config = jsonDecode(
        roomEq ? _firPayload() : _configPayload,
      ) as Map<String, dynamic>;
      if (direct != null) {
        (config['sections'].first['fields'] as List).add({
          'path': 'output.direct_mode',
          'title': 'Direct output',
          'type': 'bool',
          'value': '$direct',
        });
      }
      (config['sections'] as List).add({
        'path': 'core.transcoder',
        'title': 'Audio conversion',
        'fields': [
          {
            'path': 'core.transcoder.mode',
            'title': 'Convert tracks',
            'type': 'enum',
            'value': mode,
            'options': [
              {'value': mode, 'label': mode},
            ],
          },
          {
            'path': 'core.transcoder.dsd_filter',
            'title': 'DSD to PCM filter',
            'heading': 'DSD',
            'type': 'enum',
            'value': 'auto',
            'options': [
              {'value': 'auto', 'label': '30 or 50 kHz'},
            ],
          },
        ],
      });
      return config;
    }

    testWidgets('audio conversion is a page of Audio output above Room EQ', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final config = convertingConfig('enabled', roomEq: true);
      await tester.pumpWidget(wrap(_FakeApi(payload: jsonEncode(config))));
      await tester.pumpAndSettle();
      Finder entry(String name) => find.byKey(ValueKey('settings-nav-$name'));
      Finder row(String name) =>
          find.widgetWithText(SettingsActionRow, name).hitTestable();

      expect(
        tester.getTopLeft(entry('conversion')).dx,
        tester.getTopLeft(entry('room-eq')).dx,
      );
      for (final at in [entry, row]) {
        final (conversion, eq) = at == entry
            ? ('conversion', 'room-eq')
            : ('Audio conversion', 'Room EQ');
        expect(
          tester.getTopLeft(at(conversion)).dy,
          lessThan(tester.getTopLeft(at(eq)).dy),
        );
      }
      await tester.tap(entry('output-expert'));
      await tester.pumpAndSettle();
      expect(find.text('DSD to PCM filter'), findsNothing);
      await tester.tap(entry('output'));
      await tester.pumpAndSettle();

      await tester.tap(row('Audio conversion'));
      await tester.pumpAndSettle();
      final bar = find.byType(SettingsTopBar);
      expect(tester.widget<SettingsTopBar>(bar).title, 'Audio conversion');
      expect(
        find.descendant(of: bar, matching: find.text('Living Room')),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.text('DSD')).dy,
        inExclusiveRange(
          tester.getTopLeft(find.text('Convert tracks')).dy,
          tester.getTopLeft(find.text('DSD to PCM filter')).dy,
        ),
      );
    });

    testWidgets('Direct output shuts audio conversion and says why', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final config = convertingConfig('enabled', direct: true);
      await tester.pumpWidget(wrap(_FakeApi(payload: jsonEncode(config))));
      await tester.pumpAndSettle();
      final row = tester.widget<SettingsActionRow>(
        find.widgetWithText(SettingsActionRow, 'Audio conversion'),
      );
      expect(row.sublabel, 'Off while Direct output is on');
      expect(row.onTap, isNull);
      await tester.tap(
        find.byKey(const ValueKey('settings-nav-conversion')),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(find.byType(RendererSettingsDashboard), findsOneWidget);
    });

    testWidgets('search opens a setting inside audio conversion', (
      tester,
    ) async {
      final config = convertingConfig('enabled');
      await tester.pumpWidget(wrap(_FakeApi(payload: jsonEncode(config))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-search')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'dsd to pcm filter',
      );
      await tester.pumpAndSettle();
      expect(find.text('Audio output › Audio conversion'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(SettingsTopBar, 'Audio conversion'),
        findsOneWidget,
      );
      expect(find.text('DSD to PCM filter').hitTestable(), findsOneWidget);
    });

    for (final width in [1000.0, 1300.0, 1700.0]) {
      testWidgets('both pages share their columns, at $width', (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final config = convertingConfig('enabled');
        await tester.pumpWidget(wrap(_FakeApi(payload: jsonEncode(config))));
        await tester.pumpAndSettle();
        Rect row() => tester.getRect(find.byType(SchemaFieldRenderer).first);
        final output = row();
        await tester.tap(find.byKey(const ValueKey('settings-nav-conversion')));
        await tester.pumpAndSettle();
        expect(row().left, output.left);
        expect(row().width, output.width);
      });
    }

    testWidgets('a server that does not convert has no such page', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(wrap(_FakeApi()));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-nav-conversion')),
        findsNothing,
      );
    });

    testWidgets('on a phone, Back leads from conversion to Audio output', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final config = convertingConfig('enabled');
      await tester.pumpWidget(wrap(_FakeApi(payload: jsonEncode(config))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-sections')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-nav-conversion')));
      await tester.pumpAndSettle();
      expect(find.text('Convert tracks'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings-back')));
      await tester.pumpAndSettle();
      expect(find.byType(RendererSettingsDashboard), findsOneWidget);
    });

    testWidgets('steps of the conversion lead to their settings', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final config = jsonDecode(jsonEncode(convertingConfig('automatic')));
      (config['sections'].last['fields'] as List).addAll([
        for (final (name, title) in [
          ('format', 'Format'),
          ('sample_rate', 'Resample to'),
          ('dsd_pcm_rate', 'DSD to PCM rate'),
          ('dsd_gain_db', 'DSD to PCM level'),
        ])
          {
            'path': 'core.transcoder.$name',
            'title': title,
            'type': 'enum',
            'value': 'auto',
            'options': [
              {'value': 'auto', 'label': 'Automatic'},
            ],
            if (name == 'sample_rate' || name == 'format')
              'active_when': {
                'path': 'core.transcoder.mode',
                'values': ['enabled'],
              },
          },
      ]);
      final track = homeTrack('kalinka:localfiles:track:1');
      final playing = PlayQueueState(
        currentRendererId: rendererId,
        playbackState: PlaybackState(
          state: PlayerStateType.playing,
          currentTrack: track,
          mimeType: 'audio/x-dsf',
          transcoded: const TranscodedFormat(
            mimeType: 'audio/wav',
            audioCodec: 'pcm',
            sampleRate: 48000,
          ),
          audioInfo: AudioInfo(
            sampleFormat: 'DSD',
            sampleRate: 2822400,
            channels: 2,
            bitsPerSample: 1,
            output: OutputInfo(
              sampleFormat: 'PCM24_LE',
              sampleRate: 48000,
              bitsPerSample: 24,
              channels: 2,
              signalPath: const SignalPath(
                steps: [
                  SignalStep(kind: 'dsd_to_pcm', name: 'DSD to PCM'),
                  SignalStep(kind: 'resample', name: 'Resampling'),
                  SignalStep(kind: 'dsd_gain', name: 'DSD gain'),
                  SignalStep(kind: 'dither', name: 'Dither'),
                  SignalStep(kind: 'encode', name: 'Encoding'),
                  SignalStep(kind: 'sent', name: 'Sent to renderer'),
                  SignalStep(
                    kind: 'decode',
                    name: 'Decoded by renderer',
                    summary: 'FLAC to PCM · 48 kHz · 24-bit · Stereo',
                    bitPerfect: true,
                  ),
                  SignalStep(kind: 'float', name: '64-bit float'),
                ],
              ),
            ),
          ),
        ),
        trackList: [track],
        playbackMode: PlayQueueState.empty.playbackMode,
        seq: 1,
      );
      final queue = SettableQueue(playing);
      await pumpChain(tester, queue, _FakeApi(payload: jsonEncode(config)));
      final diagram = find.byType(PlaybackChainDiagram);
      Finder step(String name) =>
          find.descendant(of: diagram, matching: find.text(name));
      Finder link(String name) => find.ancestor(
        of: step(name),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.button == true,
        ),
      );
      List<double> gaps() {
        final y = [
          for (final name in ['Resampling', 'DSD gain', 'Dither'])
            tester.getTopLeft(step(name)).dy,
        ];
        return [y[1] - y[0], y[2] - y[1]];
      }

      expect(step('Decoded by transcoder'), findsOneWidget);
      expect(step('Decoded by renderer'), findsOneWidget);
      expect(link('Decoded by renderer'), findsNothing);
      final original = gaps();
      final buffering = PlaybackState.fromJson(playing.playbackState.toJson())
        ..state = PlayerStateType.buffering
        ..transcoded = null;
      for (final update in [
        playing.copyWith(seq: 2, playbackState: buffering),
        playing,
      ]) {
        queue.set(update);
        await tester.pump();
        expect(gaps(), original);
        expect(link('Resampling'), findsOneWidget);
        expect(link('DSD gain'), findsOneWidget);
      }

      final page = find.widgetWithText(SettingsTopBar, 'Audio conversion');
      final outlined = find.byWidgetPredicate(
        (w) => w is SettingsHighlight && w.active,
      );
      Future<void> follow(String name) async {
        await tester.ensureVisible(step(name));
        await tester.pump();
        await tester.tap(step(name));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
      }

      for (final name in ['Dither', '64-bit float']) {
        expect(link(name), findsNothing, reason: name);
      }
      for (final (name, setting) in [
        ('DSD to PCM', 'DSD to PCM rate'),
        ('Resampling', 'Resample to'),
        ('DSD gain', 'DSD to PCM level'),
        ('Encoding', 'Format'),
      ]) {
        // From Audio output, then again from the page it opened.
        for (final from in ['Audio output', 'Audio conversion']) {
          expect(find.widgetWithText(SettingsTopBar, from), findsOneWidget);
          await follow(name);
          expect(page, findsOneWidget);
          expect(
            find.descendant(of: outlined, matching: find.text(setting)),
            findsOneWidget,
            reason: '$name from $from',
          );
          expect(find.text(setting).hitTestable(), findsOneWidget);
          await tester.pump(SettingsHighlight.duration);
          await tester.pumpAndSettle();
          expect(outlined, findsNothing);
        }
        await tester.tap(find.byKey(const ValueKey('settings-nav-output')));
        await tester.pumpAndSettle();
      }

      await follow('Sent to renderer');
      await tester.pumpAndSettle();
      expect(page, findsOneWidget);
      expect(outlined, findsNothing);
      expect(link('Sent to renderer'), findsNothing);
    });

    testWidgets('all output settings stay under Audio output', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final config = jsonDecode(_configPayload);
      (config['sections'].first['fields'] as List).addAll([
        {
          'path': 'output.channel_map',
          'title': 'Channel map',
          'type': 'string',
          'value': 'L R SUB',
        },
        {'path': 'dsp.profile', 'title': 'PEQ', 'type': 'enum', 'value': 'off'},
      ]);
      await tester.pumpWidget(wrap(_FakeApi(payload: jsonEncode(config))));
      await tester.pumpAndSettle();

      Finder entry(String name) => find.byKey(ValueKey('settings-nav-$name'));
      Future<void> choose(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      expect(
        tester.getTopLeft(entry('speakers')).dx,
        greaterThan(tester.getTopLeft(entry('output')).dx),
      );
      await choose(entry('room-eq'));
      expect(find.widgetWithText(SettingsTopBar, 'Room EQ'), findsOneWidget);
      await choose(entry('speakers'));
      expect(
        find.widgetWithText(SettingsTopBar, 'Speaker configuration'),
        findsOneWidget,
      );
      await choose(find.byKey(const ValueKey('settings-parent')));
      expect(find.byType(RendererSettingsDashboard), findsOneWidget);
      expect(entry('expert'), findsNothing);
      await choose(entry('output-expert'));
      expect(entry('speakers'), findsOneWidget);
      expect(entry('room-eq'), findsOneWidget);
      expect(
        find.widgetWithText(SettingsTopBar, 'All output settings'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(SettingsTopBar, 'Living Room'),
        findsOneWidget,
      );
      await choose(entry('output'));

      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('settings-sections'));
      await choose(menu);
      await choose(entry('room-eq'));
      expect(find.widgetWithText(SettingsTopBar, 'Room EQ'), findsOneWidget);
      await choose(menu);
      expect(
        find.descendant(
          of: entry('room-eq'),
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsOneWidget,
      );
      await choose(entry('speakers'));
      expect(
        find.widgetWithText(SettingsTopBar, 'Speaker configuration'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'chain shortcuts follow reported capabilities and preserve settings on navigation',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.reset);
        final config = jsonDecode(_configPayload);
        final sections = config['sections'] as List;
        (sections.first['fields'] as List).addAll([
          {
            'path': 'output.channel_map',
            'title': 'Channel map',
            'type': 'string',
            'value': 'L R SUB',
          },
          {
            'path': 'output.crossover_hz',
            'title': 'Crossover',
            'type': 'int',
            'value': '80',
          },
        ]);
        sections.add({
          'path': 'dsd',
          'title': 'DSD',
          'fields': [
            {
              'path': 'output.dsd_pcm_rate',
              'title': 'Conversion rate',
              'type': 'enum',
              'options': [
                {'value': 'auto', 'label': 'Automatic'},
              ],
              'value': 'auto',
            },
            {
              'path': 'output.dsd_gain_db',
              'title': 'DSD level',
              'type': 'enum',
              'value': 'safe',
              'importance': 'expert',
              'options': [
                {'value': 'safe', 'label': 'Safe'},
              ],
            },
          ],
        });
        sections.add({
          'path': 'dsp',
          'title': 'DSP',
          'fields': [
            {
              'path': 'dsp.profile',
              'title': 'EQ preset',
              'type': 'enum',
              'value': 'none',
            },
            {
              'path': 'dsp.preamp',
              'title': 'Preamp',
              'type': 'enum',
              'value': 'auto',
              'options': [
                {'value': 'auto', 'label': 'Automatic'},
              ],
            },
          ],
        });
        final api = _FakeApi(payload: jsonEncode(config));
        final track = homeTrack('kalinka:localfiles:track:1');
        final queue = SettableQueue(
          PlayQueueState(
            currentRendererId: rendererId,
            playbackState: PlaybackState(
              state: PlayerStateType.playing,
              currentTrack: track,
              mimeType: 'audio/dsf',
              audioInfo: AudioInfo(
                sampleFormat: 'DSD',
                sampleRate: 2822400,
                channels: 2,
                bitsPerSample: 1,
                output: OutputInfo(
                  sampleFormat: 'PCM24_LE',
                  sampleRate: 176400,
                  bitsPerSample: 24,
                  channels: 2,
                  signalPath: const SignalPath(
                    steps: [
                      SignalStep(kind: 'dsd_to_pcm', name: 'Convert DSD'),
                      SignalStep(kind: 'dsd_gain', name: 'Conversion gain'),
                      SignalStep(
                        kind: 'channels',
                        name: 'Mono on both channels',
                      ),
                      SignalStep(
                        kind: 'channels',
                        name: '2.1 crossover',
                        summary: '80 Hz · L → 1, R → 2, Sub → 3',
                      ),
                      SignalStep(kind: 'preamp', name: 'Headroom'),
                      SignalStep(kind: 'fir', name: 'Room filter'),
                      SignalStep(kind: 'dither', name: 'Dither'),
                      SignalStep(kind: 'future_kind', name: 'Output'),
                    ],
                  ),
                ),
              ),
            ),
            trackList: [track],
            playbackMode: PlayQueueState.empty.playbackMode,
            seq: 1,
          ),
        );
        await pumpChain(tester, queue, api);
        final diagram = find.byType(PlaybackChainDiagram);
        if (diagram.evaluate().isEmpty) {
          await tester.tap(find.text('Signal path'));
          await tester.pumpAndSettle();
        }
        final links = tester.widget<PlaybackChainDiagram>(diagram).shortcutFor;
        for (final kind in [
          'source',
          'decoded',
          'channels',
          'fir',
          'dither',
          'future_kind',
          'sample_rate_change',
        ]) {
          expect(links(kind), isNull, reason: kind);
        }
        Finder button(String name) => find.descendant(
          of: diagram,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Semantics &&
                w.properties.button == true &&
                (w.properties.label ?? '').split(',').first == name,
          ),
        );
        final bass = button('2.1 crossover & bass mix');
        await tester.ensureVisible(bass);
        await tester.pumpAndSettle();
        final stageTarget = find.descendant(
          of: bass,
          matching: find.byType(TapHighlight),
        );
        final bounds = tester.getRect(stageTarget);
        final content = find.descendant(
          of: stageTarget,
          matching: find.byType(Text),
        );
        expect(content, findsWidgets);
        for (final element in content.evaluate()) {
          final text = tester.getRect(find.byWidget(element.widget));
          expect(text.left, greaterThanOrEqualTo(bounds.left + 8));
          expect(text.right, lessThanOrEqualTo(bounds.right - 8));
          expect(text.top, greaterThanOrEqualTo(bounds.top + 6));
          expect(text.bottom, lessThanOrEqualTo(bounds.bottom - 6));
        }
        await tester.tap(bass);
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(SettingsTopBar, 'Speaker configuration'),
          findsOneWidget,
        );
        expect(focusIsOn(find.byType(SettingsJumpTarget)), isTrue);
        expect(
          find.byTooltip('Increase crossover frequency').hitTestable(),
          findsOneWidget,
        );
        await tester.tap(find.byType(KalinkaBackButton));
        await tester.pumpAndSettle();
        await tester.ensureVisible(button('Convert DSD'));
        await tester.pumpAndSettle();
        await tester.tap(button('Convert DSD'));
        await tester.pumpAndSettle();
        expect(
          focusIsOn(find.byKey(const ValueKey('output.dsd_pcm_rate'))),
          isTrue,
        );
        await tester.ensureVisible(button('Output'));
        await tester.pumpAndSettle();
        traversableFocusNodesIn(button('Output')).first.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(focusIsOn(find.byKey(const ValueKey('output.device'))), isTrue);

        await tester.ensureVisible(button('Conversion gain'));
        await tester.pumpAndSettle();
        await tester.tap(button('Conversion gain'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ExpertFieldList>(find.byType(ExpertFieldList))
              .initialQuery,
          'output.dsd_gain_db',
        );
        expect(find.text('DSD level'), findsOneWidget);
        expect(find.text('Volume control'), findsNothing);
        await tester.tap(find.byType(KalinkaBackButton));
        await tester.pumpAndSettle();
        await tester.ensureVisible(button('Headroom'));
        await tester.pumpAndSettle();
        await tester.tap(button('Headroom'));
        await tester.pumpAndSettle();
        final target = find.ancestor(
          of: find.text('Headroom'),
          matching: find.byType(SettingsJumpTarget),
        );
        expect(target, findsOneWidget);
        expect(tester.getTopLeft(target).dy, greaterThanOrEqualTo(0));
        expect(tester.getBottomLeft(target).dy, lessThanOrEqualTo(844));
        expect(api.writes, isEmpty);
        await tester.pump(const Duration(seconds: 2));
      },
    );

    PlayQueueState chainSession(String id, {bool stopped = false}) {
      final track = homeTrack('kalinka:localfiles:track:1');
      final playing = PlaybackState(
        state: PlayerStateType.playing,
        currentTrack: track,
        mimeType: 'audio/flac',
        audioInfo: AudioInfo(
          sampleFormat: 'PCM24_LE',
          sampleRate: 192000,
          bitsPerSample: 24,
          channels: 2,
          output: OutputInfo(
            sampleFormat: 'PCM24_LE',
            sampleRate: 192000,
            bitsPerSample: 24,
            channels: 2,
            signalPath: const SignalPath(
              steps: [
                SignalStep(
                  kind: 'fir',
                  name: 'FIR room correction',
                  summary: '4096 taps',
                ),
                SignalStep(
                  kind: 'peq',
                  name: 'Parametric EQ',
                  summary: 'Current EQ',
                ),
                SignalStep(kind: 'preamp', name: 'Preamp', summary: '−9.10 dB'),
                SignalStep(
                  kind: 'dither',
                  name: 'Dither',
                  summary: 'TPDF at 24 bits',
                ),
              ],
            ),
          ),
        ),
      );

      return PlayQueueState(
        currentRendererId: id,
        playbackState: stopped
            ? PlaybackState(state: PlayerStateType.stopped, currentTrack: track)
            : playing,
        trackList: [track],
        playbackMode: PlayQueueState.empty.playbackMode,
        seq: 1,
      );
    }

    testWidgets(
      'Audio output search reveals the selected row in both layouts',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await pumpChain(
          tester,
          SettableQueue(chainSession(rendererId)),
          _FakeApi(),
        );
        for (final width in [1240.0, 390.0]) {
          tester.view.physicalSize = Size(width, 720);
          await tester.pumpAndSettle();
          for (final (query, target) in [
            ('Speaker test', find.text('Speaker test')),
            (
              'Output to edit',
              find.byKey(const ValueKey('settings-renderer-picker')),
            ),
            ('Signal path', find.text('Signal path')),
          ]) {
            await tester.tap(find.byKey(const ValueKey('settings-search')));
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byKey(const ValueKey('settings-search-query')),
              query,
            );
            await tester.pumpAndSettle();
            await tester.tap(find.widgetWithText(ListTile, query));
            await tester.pumpAndSettle();
            expect(target.hitTestable(), findsOneWidget, reason: query);
            expect(
              find.ancestor(
                of: target,
                matching: find.byWidgetPredicate(
                  (w) => w is SettingsHighlight && w.active,
                ),
              ),
              findsOneWidget,
              reason: query,
            );
          }
        }
      },
    );

    testWidgets(
      'the signal path shares scrolling, pins and releases with the settings',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1240, 800);
        addTearDown(tester.view.reset);
        final queue = SettableQueue(chainSession(rendererId));
        // Give the controls enough height to keep scrolling beyond the path.
        final config = jsonDecode(_configPayload);
        (config['sections'].first['fields'] as List).addAll([
          for (var i = 0; i < 6; i++)
            {
              'path': 'output.filter$i',
              'title': 'Filter $i',
              'type': 'bool',
              'value': 'false',
            },
        ]);
        await pumpChain(tester, queue, _FakeApi(payload: jsonEncode(config)));

        final view = find.byKey(const PageStorageKey('renderer-index'));
        final diagram = find.byType(PlaybackChainDiagram);
        final path = find.text('Signal path');
        final device = find.text('Device & speakers');
        final picker = find.byType(RendererSettingsPicker);
        final lastCard = find.widgetWithText(SettingsCard, 'Speaker test');
        double top(Finder item) => tester.getTopLeft(item).dy;
        double bottom(Finder item) => tester.getBottomLeft(item).dy;
        final scroll = Scrollable.of(tester.element(device)).position;
        // The scrollbar belongs to the full pane, outside the card gutters.
        final bar = tester.getRect(find.byType(SettingsTopBar));
        expect(tester.getRect(view).right, bar.right);
        expect(tester.getRect(view).left, bar.left);
        expect(
          tester.getRect(device).left,
          tester
              .getRect(
                find.descendant(
                  of: find.byType(SettingsTopBar),
                  matching: find.text('Audio output'),
                ),
              )
              .left,
        );
        expect(Scrollable.of(tester.element(path)).position, same(scroll));
        expect(top(path), top(device));

        // Leave a little space below the rail, so the final scroll brings
        // the bottom of the settings level with the end of the path.
        final railHeight = bottom(diagram) - bottom(picker);
        tester.view.physicalSize = Size(1240, top(view) + railHeight + 8);
        await tester.pumpAndSettle();
        final initial = top(path);
        final untilPinned = bottom(picker) - top(view);
        Future<void> jump(double offset) async {
          scroll.jumpTo(offset);
          await tester.pumpAndSettle();
        }

        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(path),
            scrollDelta: const Offset(0, 24),
          ),
        );
        await tester.pumpAndSettle();
        expect(top(path), initial - 24);
        expect(top(path), top(device));

        await jump(untilPinned);
        final pinned = top(path);
        expect(pinned, closeTo(initial - untilPinned, .01));
        await jump(untilPinned + 48);
        expect(top(path), pinned);
        expect(top(device), closeTo(pinned - 48, .01));
        expect(bottom(lastCard), greaterThan(bottom(diagram)));

        await jump(scroll.maxScrollExtent);
        expect(bottom(diagram), closeTo(bottom(lastCard), .01));
        expect(top(path), lessThan(pinned));
        final end = top(path);
        await jump(scroll.maxScrollExtent - 10);
        expect(top(path), closeTo(end + 10, .01));
        await jump(untilPinned + 16);
        expect(top(path), pinned);
        await tester.tap(find.text('Output'));
        await tester.pumpAndSettle();
        expect(focusIsOn(find.byKey(const ValueKey('output.device'))), isTrue);
        await tester.pump(const Duration(seconds: 2));

        // A path taller than the pane sticks too, once its end shows, and
        // scrolling back brings its top along before it sticks again.
        await jump(0);
        tester.view.physicalSize = Size(1240, top(view) + railHeight - 30);
        await tester.pumpAndSettle();
        await jump(untilPinned + 20);
        expect(top(path), closeTo(pinned - 20, .01));
        await jump(untilPinned + 60);
        expect(top(path), closeTo(pinned - 30, .01));
        expect(bottom(diagram), closeTo(bottom(view), .01));
        await jump(untilPinned + 90);
        expect(top(path), closeTo(pinned - 30, .01));
        await jump(untilPinned + 80);
        expect(top(path), closeTo(pinned - 20, .01));
        await jump(untilPinned + 40);
        expect(top(path), pinned);
        await tester.ensureVisible(find.text('Output'));
        await tester.pumpAndSettle();
        expect(find.text('Output').hitTestable(), findsOneWidget);
        await jump(scroll.maxScrollExtent);
        expect(bottom(diagram), closeTo(bottom(lastCard), .01));
      },
    );

    testWidgets(
      'Rename shares the picker highlight and follows the settings card edge',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1240, 900);
        addTearDown(tester.view.reset);
        await pumpChain(
          tester,
          SettableQueue(chainSession(rendererId)),
          _FakeApi(payload: renamePayload('Studio')),
        );
        final picker = find.byKey(const ValueKey('settings-renderer-picker'));
        final rename = find.widgetWithText(KalinkaButton, 'Rename');
        final card = find.widgetWithText(SettingsCard, 'Device');
        expect(find.descendant(of: picker, matching: rename), findsOneWidget);
        expect(find.text('Active'), findsOneWidget);
        expect(find.text('CURRENT RENDERER'), findsNothing);
        expect(find.byType(PlaybackChainDiagram), findsOneWidget);

        for (final size in [const Size(1240, 900), const Size(390, 844)]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          final highlight = tester.getRect(picker);
          final button = tester.getRect(rename);
          final frame = tester.getRect(card);
          expect(button.right, closeTo(frame.right, 0.01));
          expect(frame.left - highlight.left, 12);
          expect(highlight.right - button.right, 12);
          expect(button.top - highlight.top, 12);
          expect(highlight.bottom - button.bottom, 12);
        }

        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(tester.getRect(rename).right, tester.getRect(card).right);
        expect(
          tester.getRect(rename).top,
          greaterThan(tester.getRect(find.text('Active')).bottom),
        );
        await tester.tap(rename);
        await tester.pumpAndSettle();
        expect(find.byType(RendererNameDialog), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'playback chain follows the current renderer and keeps its endpoints while stopped',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1024, 900);
        addTearDown(tester.view.reset);
        final queue = SettableQueue(chainSession('other-renderer'));
        await pumpChain(tester, queue, _FakeApi());
        expect(find.text('Signal path'), findsNothing);
        queue.set(chainSession(rendererId));
        await tester.pumpAndSettle();
        expect(find.text('Signal path'), findsOneWidget);
        expect(find.text('Source'), findsOneWidget);
        List<Offset> markers() => find
            .descendant(
              of: find.byType(PlaybackChainDiagram),
              matching: find.byType(Icon),
            )
            .evaluate()
            .map((e) => tester.getCenter(find.byWidget(e.widget)))
            .toList();

        final rail = markers();
        expect(rail, hasLength(7));
        expect(rail.map((p) => p.dx).toSet(), hasLength(1));
        expect(
          rail.map((p) => p.dy),
          orderedEquals(rail.map((p) => p.dy).toList()..sort()),
        );
        final chainHeading = tester.getTopLeft(find.text('Signal path'));
        final settingsHeading = tester.getTopLeft(
          find.text('Device & speakers'),
        );
        expect(chainHeading.dy, settingsHeading.dy);
        expect(chainHeading.dx, greaterThan(settingsHeading.dx));

        tester.view.physicalSize = const Size(750, 900);
        await tester.pumpAndSettle();
        expect(markers(), isEmpty);
        await tester.tap(find.text('Signal path'));
        await tester.pumpAndSettle();
        final folded = markers();
        final count = folded.takeWhile((p) => p.dy == folded.first.dy).length;
        expect(count, inInclusiveRange(2, 4));
        expect(folded[count].dx, folded[count - 1].dx);
        expect(folded[count].dx, greaterThan(folded[count + 1].dx));

        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        final phone = markers();
        final frame = tester.getRect(
          find.byKey(PageStorageKey('signal-path-$rendererId')),
        );
        final diagram = tester.getRect(find.byType(PlaybackChainDiagram));
        expect(diagram.left - frame.left, 16);
        expect(frame.right - diagram.right, 16);
        expect(
          frame.right,
          tester
              .getRect(find.byKey(const ValueKey('settings-connection-status')))
              .right,
        );
        expect(
          tester
              .getRect(find.byKey(const PageStorageKey('renderer-index')))
              .right,
          390,
        );
        expect(phone[0].dx, lessThan(phone[1].dx));
        expect(phone.map((p) => p.dy).toSet(), hasLength(4));
        for (final i in [1, 3, 5]) {
          expect(phone[i].dy, phone[i - 1].dy);
          expect(phone[i].dx, phone[i + 1].dx);
          expect(phone[i].dy, lessThan(phone[i + 1].dy));
        }
        expect(phone[2].dx, greaterThan(phone[3].dx));
        expect(phone[4].dx, lessThan(phone[5].dx));

        tester.view.physicalSize = const Size(360, 800);
        await tester.pumpAndSettle();
        expect(markers().map((p) => p.dx).toSet(), hasLength(2));
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(markers().map((p) => p.dx).toSet(), hasLength(1));
        expect(tester.takeException(), isNull);

        queue.set(chainSession(rendererId, stopped: true));
        await tester.pumpAndSettle();
        expect(find.text('Signal path'), findsOneWidget);
        expect(find.text('No track playing'), findsOneWidget);
        expect(find.text('Configured output'), findsOneWidget);
        expect(find.text('FIR room correction'), findsNothing);
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        tester.view.physicalSize = const Size(1150, 900);
        await tester.pumpAndSettle();
        final idle = markers();
        expect(idle, hasLength(2));
        expect(idle.first.dx, idle.last.dx);
        expect(
          tester.getTopLeft(find.text('Signal path')).dy,
          tester.getTopLeft(find.text('Device & speakers')).dy,
        );
      },
    );

    testWidgets('the page proper shows nothing the renderer marked expert', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(_FakeApi()));
      await tester.pumpAndSettle();

      expect(find.text('Latency'), findsNothing);
      expect(find.text('CLOCK'), findsNothing);
      expect(find.text('Resync window'), findsNothing);
    });

    testWidgets('an expert-only output links directly to its settings', (
      tester,
    ) async {
      final config = jsonDecode(_configPayload);
      (config['sections'] as List).removeAt(0);
      await tester.pumpWidget(
        wrapWithList(_FakeApi(payload: jsonEncode(config)), const [
          RendererInfo(
            rendererId: rendererId,
            friendlyName: 'Studio',
            status: 'connected',
          ),
        ]),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Search settings for Studio by label or key name.'),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(SettingsActionRow, 'All output settings'),
      );
      await tester.pumpAndSettle();
      expect(find.text('clock.resync_ms'), findsOneWidget);
      expect(find.widgetWithText(SettingsTopBar, 'Studio'), findsOneWidget);
    });

    testWidgets('an output without fields offers no expert editor', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(_FakeApi(payload: '{"sections":[]}')));
      await tester.pumpAndSettle();
      expect(find.text('All output settings'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('settings-search')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'expert',
      );
      await tester.pumpAndSettle();
      expect(find.text('No matching settings'), findsOneWidget);
    });

    testWidgets('the output list is searchable by label and key', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(_FakeApi()));
      await tester.pumpAndSettle();

      await _openExpert(tester);
      await tester.pumpAndSettle();

      // Paths, not section cards — sorted, so the expert-only section leads.
      expect(find.text('clock.resync_ms'), findsOneWidget);
      expect(find.text('output.device'), findsOneWidget);
      expect(find.text('OUTPUT'), findsNothing, reason: 'flat list, no cards');
      // The speaker test belongs to the page, not the flat list.
      expect(find.widgetWithText(KalinkaButton, 'Test'), findsNothing);

      // The rest are below the fold of an 800x600 window.
      await tester.scrollUntilVisible(
        find.text('output.latency_ms'),
        200,
        scrollable: find.descendant(
          of: find.byType(ExpertFieldList),
          matching: find.byWidgetPredicate(
            (widget) => widget is Scrollable && widget.axis == Axis.vertical,
          ),
        ),
      );
      expect(find.text('output.latency_ms'), findsOneWidget);

      // A display label and a key can each narrow the same list.
      final search = find.byType(TextField).first;
      await tester.enterText(search, 'Resync window');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.text('clock.resync_ms'), findsOneWidget);
      expect(find.text('output.device'), findsNothing);
      await tester.enterText(search, 'output.device');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.text('Device'), findsOneWidget);
      expect(find.text('clock.resync_ms'), findsNothing);
    });

    testWidgets('on the demo server Apply explains instead of writing', (
      tester,
    ) async {
      final api = _FakeApi();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...overrides(api),
            demoModeProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: RendererSettingsScreen(
                rendererId: rendererId,
                rendererName: 'Living Room',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _openExpert(tester);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'buffer');
      await tester.pump(const Duration(milliseconds: 200)); // debounce
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '900000');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      await tester.tap(_apply);
      await tester.pumpAndSettle();
      expect(find.byType(DemoReadOnlyDialog), findsOneWidget);
      expect(api.writes, isEmpty);
      expect(findTooltip('Apply 1 change'), findsOneWidget);
    });

    testWidgets(
      'the expert channel map shows the active subwoofer assignment',
      (tester) async {
        final config = jsonDecode(_configPayload);
        (config['sections'].first['fields'] as List).addAll([
          {
            'path': 'output.channel_counts',
            'type': 'string',
            'read_only': true,
            'value': '4',
          },
          {'path': 'output.subwoofer', 'type': 'bool', 'value': 'true'},
          {
            'path': 'output.channel_map',
            'type': 'string',
            'value': '- SUB R L',
          },
        ]);
        await tester.pumpWidget(wrap(_FakeApi(payload: jsonEncode(config))));
        await tester.pumpAndSettle();
        await _openExpert(tester);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField).first,
          'output.channel_map',
        );
        await tester.pumpAndSettle(const Duration(milliseconds: 200));
        final summary = find.text('2.1 · Subwoofer on output 2');
        expect(summary, findsOneWidget);
        await tester.ensureVisible(summary);
        await tester.tap(summary);
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Subwoofer, output 2'), findsOneWidget);
      },
    );

    testWidgets('an expert row stages against the same renderer', (
      tester,
    ) async {
      final api = _FakeApi();
      await tester.pumpWidget(wrap(api));
      await tester.pumpAndSettle();

      await _openExpert(tester);
      await tester.pumpAndSettle();

      // Narrow to the one row, so the only other text field on screen is the
      // search box itself.
      await tester.enterText(find.byType(TextField).first, 'buffer');
      await tester.pump(const Duration(milliseconds: 200)); // debounce
      await tester.pumpAndSettle();
      expect(find.text('output.buffer_bytes'), findsOneWidget);
      expect(find.text('output.device'), findsNothing);

      await tester.enterText(find.byType(TextField).last, '900000');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(findTooltip('Apply 1 change'), findsOneWidget);

      await tester.tap(_apply);
      await tester.pumpAndSettle();
      expect(api.writes, [
        {'output.buffer_bytes': '900000'},
      ]);
    });

    testWidgets('a number outside the declared range is pulled back in', (
      tester,
    ) async {
      final api = _FakeApi();
      await tester.pumpWidget(wrap(api));
      await tester.pumpAndSettle();

      await _openExpert(tester);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'buffer');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      // Below the renderer's minimum, which it would refuse on apply.
      await tester.enterText(find.byType(TextField).last, '10');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      await tester.tap(_apply);
      await tester.pumpAndSettle();
      expect(api.writes, [
        {'output.buffer_bytes': '64000'},
      ]);
    });

    testWidgets('a slider is drawn for a knob the renderer wants dragged', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(_FakeApi()));
      await tester.pumpAndSettle();

      await _openExpert(tester);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'latency');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(find.byType(Slider), findsOneWidget);
      // The range reads in the unit the renderer named.
      expect(find.text('20 ms'), findsOneWidget);
      expect(find.text('1000 ms'), findsOneWidget);
      // Continuous underneath: the discrete mode animates the thumb toward
      // each stop and reads as lag. Stops are ours, from the declared step.
      expect(tester.widget<Slider>(find.byType(Slider)).divisions, isNull);
    });

    testWidgets('a field description reads as a second line under its label', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(_FakeApi()));
      await tester.pumpAndSettle();

      expect(find.text('Volume control'), findsOneWidget);
      expect(find.text('How volume is applied'), findsOneWidget);
    });

    testWidgets('the popup dims an option detail onto its own line', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(_FakeApi()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('default (not present)'));
      await tester.pumpAndSettle();

      // Name and detail are separate lines, not one run-on label.
      expect(
        find.text('bcm2835 Headphones, bcm2835 Headphones'),
        findsNWidgets(2),
      );
      expect(
        find.text('Direct hardware device without any conversions'),
        findsOneWidget,
      );
      expect(
        find.text('Hardware device with all software conversions'),
        findsOneWidget,
      );
      // The detail is set smaller than the name it sits under.
      final name = tester.widget<Text>(
        find.text('bcm2835 Headphones, bcm2835 Headphones').first,
      );
      final detail = tester.widget<Text>(
        find.text('Direct hardware device without any conversions'),
      );
      expect(detail.style!.fontSize, lessThan(name.style!.fontSize!));
    });

    Future<void> choose(
      WidgetTester tester,
      String current,
      String next,
    ) async {
      await tester.tap(find.text(current));
      await tester.pumpAndSettle();
      await tester.tap(find.text(next));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'auditioning FIR writes only the profile and preserves staged edits',
      (tester) async {
        final api = _FakeApi(payload: _firPayload());
        await tester.pumpWidget(wrap(api));
        await tester.pumpAndSettle();
        expect(find.text('FIR Convolution'), findsNothing);
        await choose(tester, 'Automatic', 'Software');
        await openSection(tester, 'Room EQ');
        expect(find.text('FIR Convolution'), findsOneWidget);
        expect(
          find.textContaining('selected impulse at its sample rate'),
          findsNothing,
        );
        await tester.tap(find.byTooltip('About FIR Convolution'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            'selected impulse at its sample rate',
            findRichText: true,
          ),
          findsWidgets,
        );
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(api.writes, isEmpty);

        // Each read after a write reports the active profile on the renderer.
        api.payload = _firPayload(value: 'test.wav');
        await choose(tester, 'Off', 'Test filter');
        expect(find.text('Test filter'), findsOneWidget);
        expect(findTooltip('Apply 1 change'), findsOneWidget);

        api.payload = _firPayload();
        await choose(tester, 'Test filter', 'Off');
        expect(find.text('Off'), findsOneWidget);
        await tester.tap(_apply);
        await tester.pumpAndSettle();
        expect(api.writes, [
          {'output.rew_fir_profile': 'test.wav'},
          {'output.rew_fir_profile': 'off'},
          {'output.volume_mode': 'software'},
        ]);
      },
    );

    testWidgets(
      'a refused live FIR selection displays the active profile and error',
      (tester) async {
        final api = _FakeApi(
          payload: _firPayload(),
          outcomes: [
            {
              'path': 'output.rew_fir_profile',
              'applied': false,
              'value': 'off',
              'error': 'Filter file missing',
            },
          ],
        );
        await tester.pumpWidget(wrap(api));
        await tester.pumpAndSettle();
        await openSection(tester, 'Room EQ');
        await choose(tester, 'Off', 'Test filter');
        expect(find.text('Off'), findsOneWidget);
        expect(find.textContaining('Filter file missing'), findsOneWidget);
        expect(findTooltip('Apply 1 change'), findsNothing);
      },
    );

    testWidgets(
      'an active FIR profile remains editable while parametric EQ is off',
      (tester) async {
        final config =
            jsonDecode(_firPayload(value: 'test.wav')) as Map<String, dynamic>;
        (config['sections'] as List).add({
          'path': 'dsp',
          'title': 'Room correction',
          'fields': [
            {
              'path': 'dsp.profile',
              'title': 'Room profile',
              'type': 'enum',
              'value': 'none',
              'options': [
                {'value': 'none', 'label': 'None'},
              ],
            },
            {
              'path': 'dsp.enabled',
              'title': 'Room correction',
              'type': 'bool',
              'value': 'false',
            },
          ],
        });
        final api = _FakeApi(payload: jsonEncode(config));
        await tester.pumpWidget(wrap(api));
        await tester.pumpAndSettle();
        await openSection(tester, 'Room EQ');
        expect(find.text('FIR Convolution'), findsOneWidget);
        expect(
          tester.widget<SettingsToggle>(find.byType(SettingsToggle)).value,
          isFalse,
        );
        expect(find.text('Test filter').hitTestable(), findsOneWidget);
        Rect cardBounds(String heading) => tester.getRect(
          find
              .ancestor(of: find.text(heading), matching: find.byType(Material))
              .first,
        );
        final fir = cardBounds('FIR Convolution');
        final presets = cardBounds('EQ preset');
        final firTitle = tester.getRect(find.text('FIR Convolution'));
        expect(
          firTitle.top - fir.top,
          firTitle.height <= 36
              ? closeTo((48 - firTitle.height) / 2, 1)
              : inInclusiveRange(0, 6),
        );
        final presetTitle = tester.getRect(find.text('EQ preset'));
        expect(presetTitle.top - presets.top, greaterThanOrEqualTo(12));
        expect(presetTitle.left - presets.left, 16);
        expect(presets.left, fir.left);
        expect(presets.width, fir.width);
        expect(presets.top - fir.bottom, greaterThanOrEqualTo(12));
        expect(api.writes, isEmpty);
        await tester.tap(find.text('Test filter'));
        await tester.pumpAndSettle();
        final pending = api.holdWrite = Completer<void>();
        await tester.tap(find.text('Off').hitTestable());
        await tester.pump();
        expect(api.writes.single, {'output.rew_fir_profile': 'off'});
        expect(tester.getSize(find.byType(LinearProgressIndicator)).height, 1);
        expect(cardBounds('FIR Convolution'), fir);
        expect(cardBounds('EQ preset'), presets);
        pending.complete();
        await tester.pumpAndSettle();
        expect(find.byType(LinearProgressIndicator), findsNothing);
      },
    );

    testWidgets('direct output leaves Room EQ shut and says why', (
      tester,
    ) async {
      final api = _FakeApi(payload: _firPayload(direct: true));
      await tester.pumpWidget(wrap(api));
      await tester.pumpAndSettle();
      expect(find.text('Off while Direct output is on'), findsOneWidget);
      await openSection(tester, 'Room EQ');
      await tester.pumpAndSettle();
      expect(find.text('FIR Convolution'), findsNothing);
    });

    testWidgets('demo mode blocks live FIR writes', (tester) async {
      final api = _FakeApi(payload: _firPayload());
      await tester.pumpWidget(wrap(api, demo: true));
      await tester.pumpAndSettle();
      await openSection(tester, 'Room EQ');
      await choose(tester, 'Off', 'Test filter');
      expect(find.byType(DemoReadOnlyDialog), findsOneWidget);
      expect(api.writes, isEmpty);
    });

    testWidgets('a renderer that interrupts playback keeps FIR staged', (
      tester,
    ) async {
      final api = _FakeApi(payload: _firPayload(cost: 'interrupts_playback'));
      await tester.pumpWidget(wrap(api));
      await tester.pumpAndSettle();
      await openSection(tester, 'Room EQ');
      await choose(tester, 'Off', 'Test filter');
      expect(api.writes, isEmpty);
      expect(findTooltip('Apply 1 change, playback will stop'), findsOneWidget);
    });

    testWidgets(
      'ReplayGain belongs with output volume and keeps its Core setting path',
      (tester) async {
        final config = jsonDecode(_firPayload()) as Map<String, dynamic>;
        final sections = config['sections'] as List;
        sections.insert(0, {
          'path': 'core.output',
          'title': 'Connected device',
          'fields': [
            {
              'path': 'core.output.device_module',
              'title': 'Volume and power',
              'type': 'string',
              'value': 'This renderer',
              'read_only': true,
            },
            {
              'path': 'core.output.replaygain',
              'title': 'ReplayGain',
              'type': 'enum',
              'apply': 'instant',
              'value': 'disabled',
              'options': [
                {'value': 'disabled', 'label': 'Disabled'},
                {'value': 'track', 'label': 'Track level'},
              ],
            },
          ],
        });
        final api = _FakeApi(payload: jsonEncode(config));
        await tester.pumpWidget(wrap(api));
        await tester.pumpAndSettle();
        expect(find.text('Volume and power'), findsOneWidget);
        expect(find.text('CONNECTED DEVICE'), findsNothing);
        final volumeCard = find.ancestor(
          of: find.text('Volume control'),
          matching: find.byType(SettingsCard),
        );
        expect(
          find.descendant(
            of: volumeCard,
            matching: find.text('Volume and power'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: volumeCard, matching: find.text('ReplayGain')),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(find.text('ReplayGain')).dy,
          greaterThan(tester.getTopLeft(find.text('Volume control')).dy),
        );
        await choose(tester, 'Disabled', 'Track level');
        await tester.tap(_apply);
        await tester.pumpAndSettle();
        expect(api.writes, [
          {'core.output.replaygain': 'track'},
        ]);

        // Outputs without native settings (for example a delegated output) still expose ReplayGain.
        sections.removeLast();
        final view = adaptRendererConfig(_snapshot(jsonEncode(config)));
        expect(
          view.sections.singleWhere((s) => s.id == 'output').fields.single.path,
          'core.output.replaygain',
        );
      },
    );

    testWidgets('choosing a device stages it and names the cost', (
      tester,
    ) async {
      final api = _FakeApi();
      await tester.pumpWidget(wrap(api));
      await tester.pumpAndSettle();

      // The dropdown trigger shows the current option's label.
      await tester.tap(find.text('default (not present)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('HiFiBerry Digi+ Pro'));
      await tester.pumpAndSettle();

      expect(findTooltip('Apply 1 change, playback will stop'), findsOneWidget);

      await tester.tap(_apply);
      await tester.pumpAndSettle();

      expect(api.writes, [
        {'output.device': 'hw:CARD=sndrpihifiberry,DEV=0'},
      ]);
    });

    testWidgets('leaving with a staged change asks, listing it', (
      tester,
    ) async {
      final api = _FakeApi();
      var closed = 0;
      await tester.pumpWidget(wrap(api, onClose: () => closed++));
      await tester.pumpAndSettle();
      expect(_apply, findsNothing);
      await tester.tap(find.text('default (not present)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('HiFiBerry Digi+ Pro'));
      await tester.pumpAndSettle();
      expect(_apply, findsOneWidget);
      expect(
        find.byKey(const ValueKey('pending-changes-revert')),
        findsOneWidget,
      );

      Future<void> leave() async {
        await tester.tap(find.byKey(const ValueKey('settings-back')));
        await tester.pumpAndSettle();
        expect(find.text('Apply your changes?'), findsOneWidget);
        expect(
          find.text('Applying them stops playback on this output.'),
          findsOneWidget,
        );
      }

      final list = find.byKey(const ValueKey('pending-changes-list'));
      await leave();
      expect(
        find.descendant(of: list, matching: find.textContaining('Device')),
        findsOneWidget,
      );
      // Dismissed, the page stays with its edit.
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(closed, 0);
      expect(_apply, findsOneWidget);

      await leave();
      await tester.tap(
        find.byKey(const ValueKey('pending-changes-dialog-apply')),
      );
      await tester.pumpAndSettle();
      expect(api.writes, [
        {'output.device': 'hw:CARD=sndrpihifiberry,DEV=0'},
      ]);
      expect(closed, 1);
    });

    testWidgets('Back waits for Apply and a failed refresh allows retry', (
      tester,
    ) async {
      final api = _FakeApi();
      var closed = false;
      await tester.pumpWidget(wrap(api, onClose: () => closed = true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('default (not present)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('HiFiBerry Digi+ Pro'));
      await tester.pumpAndSettle();

      final write = api.holdWrite = Completer<void>();
      final refresh = api.holdLoad = Completer<void>();
      final back = find.byKey(const ValueKey('settings-back'));
      await tester.tap(_apply);
      await tester.pump();
      expect(api.writes, hasLength(1));
      await tester.tap(back);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(closed, isFalse);

      write.complete();
      await tester.pump();
      refresh.completeError(
        const RendererConfigException('Output went offline'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Output went offline'), findsOneWidget);

      api.holdLoad = null;
      await tester.tap(back);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('pending-changes-dialog-apply')),
      );
      await tester.pumpAndSettle();
      expect(api.writes, hasLength(2));
      expect(closed, isTrue);
    });

    testWidgets('the speaker test plays both channels on this renderer', (
      tester,
    ) async {
      final api = _FakeApi();
      await tester.pumpWidget(wrap(api));
      await tester.pumpAndSettle();

      // The card sits below the fold in an 800x600 test window.
      await tester.ensureVisible(find.widgetWithText(KalinkaButton, 'Test'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(KalinkaButton, 'Test').hitTestable(),
      );
      await tester.pump();

      expect(find.text('Testing Living Room'), findsOneWidget);
      expect(api.tones, ['left']);
      expect(api.toneRendererId, rendererId);

      // The right channel follows three seconds later.
      await tester.pump(const Duration(seconds: 3));
      expect(api.tones, ['left', 'right']);

      // Never pumpAndSettle here: the dialog's speaker pulse repeats forever.
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Play again'), findsOneWidget, reason: 'run finished');
      await tester.tap(find.text('Close'));
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('the test is held back while changes are staged', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(_FakeApi()));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('auto'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('auto'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('software'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Apply your changes first'), findsOneWidget);
      expect(
        tester.widget<KalinkaButton>(find.byType(KalinkaButton)).enabled,
        isFalse,
      );
    });

    testWidgets('a renderer that cannot be reached offers a retry', (
      tester,
    ) async {
      final api = _FakeApi(
        loadError: const RendererConfigException('That output didn’t respond'),
      );
      await tester.pumpWidget(wrap(api));
      await tester.pumpAndSettle();

      expect(find.text('Couldn’t load settings'), findsOneWidget);
      expect(find.text('That output didn’t respond'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(api.loadCalls, 2);
    });

    testWidgets(
      'a renderer-specific section identifies the edited output even when another is playing',
      (tester) async {
        await tester.pumpWidget(
          wrapWithList(_FakeApi(payload: _readonlyNamePayload), const [
            RendererInfo(
              rendererId: 'kitchen',
              friendlyName: 'Kitchen',
              status: 'connected',
              active: true,
            ),
            RendererInfo(
              rendererId: rendererId,
              friendlyName: 'Living Room',
              status: 'offline',
            ),
          ]),
        );
        await tester.pumpAndSettle();
        await openSection(tester, 'Renderer');
        final indicator = find.byKey(const ValueKey('settings-renderer-label'));
        expect(
          find.descendant(of: indicator, matching: find.text('Living Room')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: indicator, matching: find.text('Disconnected')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings-renderer-picker')),
          findsNothing,
        );
      },
    );

    testWidgets('the renderer section carries host and version on its label', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapWithList(_FakeApi(payload: _readonlyNamePayload), [
          const RendererInfo(
            rendererId: rendererId,
            friendlyName: 'Living Room',
            status: 'connected',
            hostname: 'pi-living',
            softwareVersion: '1.2.3',
          ),
        ]),
      );
      await tester.pumpAndSettle();
      await openSection(tester, 'Renderer');

      final badge = find.text('pi-living · v1.2.3');
      expect(badge, findsOneWidget);
      // Under the section label, above the field card.
      final badgeTop = tester.getRect(badge).top;
      final title = find.descendant(
        of: find.byType(SettingsTopBar),
        matching: find.text('Renderer'),
      );
      expect(badgeTop, greaterThan(tester.getRect(title).top));
      expect(badgeTop, lessThan(tester.getRect(find.text('Name')).top));
    });

    testWidgets('a read-only name is grey, with no input to mistake it for', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapWithList(_FakeApi(payload: _readonlyNamePayload), const []),
      );
      await tester.pumpAndSettle();
      await openSection(tester, 'Renderer');

      expect(find.byType(SettingsTextInput), findsNothing);
      expect(find.byType(SettingsReadonlyCard), findsNothing);
      final value = tester.widget<Text>(find.text('Living Room').last);
      expect(value.data, 'Living Room');
      expect(value.style!.color, KalinkaColors.textSecondary);
    });
  });
}
