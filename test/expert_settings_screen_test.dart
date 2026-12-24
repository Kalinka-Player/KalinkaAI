import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kalinka/data_model/presentation_schema.dart';
import 'package:kalinka/providers/settings_provider.dart';
import 'package:kalinka/widgets/expert_settings_screen.dart';
import 'package:kalinka/widgets/settings_controls/settings_enum_dropdown.dart';
import 'package:kalinka/widgets/settings_controls/settings_numeric_input.dart';
import 'package:kalinka/widgets/settings_controls/settings_text_input.dart';
import 'package:kalinka/widgets/settings_controls/settings_toggle.dart';

class _StubSettingsNotifier extends SettingsNotifier {
  final SettingsState seed;
  _StubSettingsNotifier(this.seed);
  @override
  SettingsState build() => seed;
}

PresentationSchema _schema() {
  return PresentationSchema(
    schemaVersion: 'test',
    pages: const [],
    expertFields: [
      const FieldSpec(
        path: 'base_config.output.alsa.device',
        label: 'ALSA device',
        widget: WidgetKind.enumDropdown,
        type: 'str',
        importance: Importance.simple,
        help: 'Hardware output',
      ),
      const FieldSpec(
        path: 'base_config.server.port',
        label: 'Port',
        widget: WidgetKind.numberInput,
        type: 'int',
        importance: Importance.simple,
        defaultValue: 8000,
      ),
      const FieldSpec(
        path: 'base_config.server.name',
        label: 'Streamer name',
        widget: WidgetKind.text,
        type: 'str',
        importance: Importance.simple,
        defaultValue: 'Living room',
      ),
      const FieldSpec(
        path: 'input_modules.localfiles.searcher.weight_fts',
        label: 'FTS rank weight',
        widget: WidgetKind.numberInput,
        type: 'float',
        importance: Importance.expert,
      ),
      const FieldSpec(
        path: 'input_modules.localfiles.music_folders',
        label: 'Music folders',
        widget: WidgetKind.folderList,
        type: 'list[str]',
        importance: Importance.simple,
      ),
      const FieldSpec(
        path: 'input_modules.localfiles.enricher.enabled',
        label: 'Enable enricher',
        widget: WidgetKind.toggle,
        type: 'bool',
        importance: Importance.simple,
      ),
    ],
  );
}

SettingsState _sample() => SettingsState(
  schema: _schema(),
  schemaVersion: 'test',
  values: const {
    'base_config.output.alsa.device': 'hw:CARD=foo,DEV=0',
    'base_config.server.port': 8000,
    'input_modules.localfiles.searcher.weight_fts': 0.35,
    'input_modules.localfiles.music_folders': ['/music'],
    'input_modules.localfiles.enricher.enabled': true,
  },
  enumOptions: const {
    'base_config.output.alsa.device': [
      OptionSpec(value: 'default', label: 'System default'),
      OptionSpec(value: 'hw:CARD=foo,DEV=0', label: 'Foo card'),
    ],
  },
);

Future<void> _open(
  WidgetTester tester,
  SettingsState state, {
  Size size = const Size(900, 800),
  ScrollController? scroll,
  double scale = 1,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(() => _StubSettingsNotifier(state)),
      ],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(scale),
          ),
          child: Scaffold(
            body: ExpertSettingsScreen(
              key: const PageStorageKey('expert'),
              controller: scroll,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final width in [375.0, 900.0]) {
    testWidgets(
      'expert paths and values start in place when scrolling at width $width',
      (tester) async {
        final fields = List.generate(
          80,
          (i) => FieldSpec(
            path: 'server.field_$i',
            label: 'Field $i',
            help: 'Help for field $i',
            widget: switch (i % 3) {
              0 => WidgetKind.numberInput,
              1 => WidgetKind.text,
              _ => WidgetKind.password,
            },
            type: i % 3 == 0 ? 'int' : 'str',
            importance: Importance.expert,
            defaultValue: i % 3 == 0 ? i : 'value-$i',
          ),
        );
        final state = SettingsState(
          schema: PresentationSchema(
            schemaVersion: 'test',
            pages: const [],
            expertFields: fields,
          ),
          schemaVersion: 'test',
        );
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        String? selection;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              selection = (call.arguments as Map)['text'] as String;
            }
            return null;
          },
        );
        await _open(tester, state, size: Size(width, 800), scroll: scroll);
        // Each wheel event saves the outer offset. The next one builds a new
        // set of editors beyond the cache, before any animation could settle.
        for (var i = 0; i < 2; i++) {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: tester.getCenter(find.byType(CustomScrollView)),
              scrollDelta: const Offset(0, 1300),
            ),
          );
          await tester.pump();
        }
        expect(find.text('server.field_0'), findsNothing);
        final paths = find.textContaining('server.field_');
        expect(paths, findsWidgets);
        expect(find.byType(SelectionArea), findsOneWidget);
        expect(find.byType(SelectableText), findsNothing);
        final inner = find.descendant(
          of: find.byType(TextField),
          matching: find.byType(Scrollable),
        );
        final positions = tester
            .stateList<ScrollableState>(inner)
            .map((s) => s.position);
        expect(positions.length, greaterThan(3));
        expect(positions.map((p) => p.pixels), everyElement(0.0));
        expect(positions.any((p) => p.isScrollingNotifier.value), isFalse);
        final path = paths.hitTestable().first;
        final pathRect = tester.getRect(path);
        await tester.pumpAndSettle();
        expect(tester.getRect(path), pathRect);
        expect(scroll.offset, 2600);

        // Selecting the list should copy the paths without bringing along
        // labels, input values or the pinned search box.
        await tester.tap(path, kind: PointerDeviceKind.mouse);
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(selection, contains('server.field_'));
        expect(selection, isNot(contains('Field ')));
        expect(selection, isNot(contains('Help for field')));
        expect(selection, isNot(contains('value-')));
        expect(selection, isNot(contains('Search settings')));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  testWidgets('selecting search text leaves the filtered editors alone', (
    tester,
  ) async {
    await _open(tester, _sample());
    final search = find.byType(TextField).first;
    await tester.enterText(search, 'server');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('ALSA device'), findsNothing);
    final input = find.byType(SettingsTextInput);
    final editor = tester.widget<SettingsTextInput>(input);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester.widget<TextField>(search).controller!.selection,
      const TextSelection(baseOffset: 0, extentOffset: 6),
    );
    expect(tester.widget<SettingsTextInput>(input), same(editor));

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('ALSA device'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('arrow keys move the caret while editing an Expert value', (
    tester,
  ) async {
    await _open(tester, _sample());
    final name = find.descendant(
      of: find.byType(SettingsTextInput).first,
      matching: find.byType(TextField),
    );
    await tester.tap(name);
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(name);
    final controller = field.controller!;
    controller.selection = const TextSelection.collapsed(offset: 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(controller.selection.extentOffset, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.selection.extentOffset, 2);
    expect(field.focusNode!.hasFocus, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('wide expert fields share the right column and switches end it', (
    tester,
  ) async {
    await _open(tester, _sample());
    final input = tester.getRect(find.byType(SettingsNumericInput).first);
    final path = tester.getRect(find.text('base_config.server.port'));
    expect(input.left - path.right, greaterThanOrEqualTo(28));
    expect(input.width, inInclusiveRange(900 / 3, 900 / 2));
    expect(input.top, lessThan(path.bottom));
    expect(input.bottom, greaterThan(path.top));
    for (final control in [SettingsEnumDropdown, SettingsTextInput]) {
      final bounds = tester.getRect(find.byType(control).first);
      expect(bounds.left, closeTo(input.left, .1));
      expect(bounds.right, closeTo(input.right, .1));
    }
    final toggle = tester.getRect(find.byType(SettingsToggle));
    expect(toggle.right, closeTo(input.right, .1));
    expect(
      toggle.left,
      greaterThan(tester.getTopRight(find.text('Enable enricher')).dx),
    );
  });

  testWidgets('the focused input stacks under its path when the pane narrows', (
    tester,
  ) async {
    await _open(tester, _sample());
    final name = find.descendant(
      of: find.byType(SettingsTextInput).first,
      matching: find.byType(TextField),
    );
    await tester.showKeyboard(name);
    final field = tester.element(name);
    await tester.binding.setSurfaceSize(const Size(375, 812));
    await tester.pumpAndSettle();
    expect(tester.element(name), same(field));
    expect(tester.widget<TextField>(name).focusNode!.hasFocus, isTrue);
    final path = tester.getRect(find.text('base_config.server.name'));
    expect(tester.getTopLeft(name).dy, greaterThan(path.bottom));
    expect(tester.widget<TextField>(name).controller!.text, 'Living room');
  });

  testWidgets('expert paths and controls fit at double text size', (
    tester,
  ) async {
    await _open(tester, _sample(), size: const Size(740, 900), scale: 2);
    final input = tester.getRect(find.byType(SettingsNumericInput).first);
    expect(
      input.top,
      greaterThan(
        tester.getBottomLeft(find.text('base_config.server.port')).dy,
      ),
    );
    await tester.scrollUntilVisible(
      find.byType(SettingsToggle),
      350,
      scrollable: find.byWidgetPredicate(
        (widget) => widget is Scrollable && widget.axis == Axis.vertical,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
