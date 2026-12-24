import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/presentation_schema.dart';
import 'package:kalinka/data_model/renderer_config.dart';
import 'package:kalinka/data_model/renderer_config_adapter.dart';
import 'package:kalinka/providers/renderer_settings_provider.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/expert_field_list.dart';
import 'package:kalinka/widgets/kalinka_dialog.dart';
import 'package:kalinka/widgets/settings_controls/help_markdown.dart';
import 'package:kalinka/widgets/settings_controls/option_picker.dart';
import 'package:kalinka/widgets/settings_controls/settings_binding.dart';
import 'package:kalinka/widgets/settings_renderer.dart';
import 'package:material_ui/material_ui.dart';

const _mode = 'core.transcoder.mode';
const _format = 'core.transcoder.format';

RendererSchemaView _view(String mode) => adaptRendererConfig(
  RendererConfigSnapshot.fromJson({
    'config_version': '1',
    'sections': [
      {
        'path': 'core.transcoder',
        'title': 'Transcoder',
        'fields': [
          {
            'path': _mode,
            'title': 'Transcoder',
            'type': 'enum',
            'value': mode,
            'options': [
              {'value': 'automatic', 'label': 'Automatic'},
              {'value': 'enabled', 'label': 'Enabled'},
              {'value': 'disabled', 'label': 'Disabled'},
            ],
          },
          {
            'path': _format,
            'title': 'Format',
            'help_details': '**FLAC**\n- Lossless\n\n**Ogg Vorbis**\n- Lossy',
            'type': 'enum',
            'value': 'flac',
            'options': [
              {'value': 'flac', 'label': 'FLAC'},
              {'value': 'vorbis', 'label': 'Ogg Vorbis'},
            ],
            'active_when': {
              'path': _mode,
              'values': ['enabled'],
            },
          },
        ],
      },
    ],
  }),
);

class _Page extends StatefulWidget {
  final String mode;
  final bool expert;
  const _Page(this.mode, {this.expert = false});

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  late final view = _view(widget.mode);
  final staged = <String, dynamic>{};

  @override
  Widget build(BuildContext context) {
    final binding = RendererSettingsBinding(
      RendererSettingsState(
        values: view.values,
        options: view.options,
        staged: Map.of(staged),
      ),
      (path, value) => setState(() => staged[path] = value),
    );
    return SettingsScope(
      binding: binding,
      child: widget.expert
          ? ExpertFieldList(fields: view.expertFields, binding: binding)
          : ListView(
              children: [
                for (final f in view.sections.single.fields)
                  SchemaFieldRenderer(field: f),
              ],
            ),
    );
  }
}

Future<void> _pump(WidgetTester tester, Widget page) => tester.pumpWidget(
  MaterialApp(
    theme: AppTheme.dark(),
    home: Scaffold(body: page),
  ),
);

Future<void> _choose(WidgetTester tester, String from, String to) async {
  await tester.tap(find.text(from));
  await tester.pumpAndSettle();
  await tester.tap(find.text(to).last);
  await tester.pumpAndSettle();
}

double _opacityOf(WidgetTester tester, String text) => tester
    .widget<Opacity>(
      find.ancestor(of: find.text(text), matching: find.byType(Opacity)).first,
    )
    .opacity;

void main() {
  for (final mode in ['automatic', 'disabled']) {
    testWidgets('the settings are greyed out and locked while $mode', (
      tester,
    ) async {
      await _pump(tester, _Page(mode));
      expect(_opacityOf(tester, 'FLAC'), lessThan(1));
      await tester.tap(find.text('FLAC'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(OptionPicker), findsNothing);
    });
  }

  testWidgets('choosing Enabled unlocks them before it is applied', (
    tester,
  ) async {
    await _pump(tester, const _Page('automatic'));
    await _choose(tester, 'Automatic', 'Enabled');
    expect(_opacityOf(tester, 'FLAC'), 1);
    await _choose(tester, 'FLAC', 'Ogg Vorbis');
    expect(find.text('Ogg Vorbis'), findsOneWidget);
  });

  testWidgets('a greyed-out control takes no keyboard focus', (tester) async {
    await _pump(tester, const _Page('disabled'));
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(
        focused?.findAncestorWidgetOfExactType<ExcludeFocus>()?.excluding ??
            false,
        isFalse,
      );
    }
  });

  testWidgets('the expert list greys them out too', (tester) async {
    await _pump(tester, const _Page('automatic', expert: true));
    expect(_opacityOf(tester, 'FLAC'), lessThan(1));
    expect(_opacityOf(tester, 'Automatic'), 1);
  });

  testWidgets('the help of a greyed-out setting opens, laid out in blocks', (
    tester,
  ) async {
    await _pump(tester, const _Page('automatic'));
    await tester.tap(find.byTooltip('About Format'));
    await tester.pumpAndSettle();
    final help = find.descendant(
      of: find.byType(KalinkaDialog),
      matching: find.byType(HelpMarkdown),
    );
    Finder inHelp(Finder f) => find.descendant(of: help, matching: f);
    expect(inHelp(find.text('Ogg Vorbis')), findsOneWidget);
    expect(inHelp(find.text('•')), findsNWidgets(2));
    expect(inHelp(find.textContaining('**')), findsNothing);
  });

  test('a field with no active_when is always active', () {
    const field = FieldSpec(
      path: 'a',
      label: 'A',
      widget: WidgetKind.toggle,
      type: 'boolean',
    );
    final binding = RendererSettingsBinding(
      const RendererSettingsState(),
      (_, _) {},
    );
    expect(binding.isActive(field), isTrue);
    expect(ActiveWhen.fromJson({'path': 'a'}), isNull);
  });
}
