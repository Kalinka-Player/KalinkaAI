import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/presentation_schema.dart';
import 'package:kalinka/providers/settings_provider.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/onboarding/onboarding_fields.dart';
import 'package:kalinka/widgets/settings_controls/settings_binding.dart';
import 'package:kalinka/widgets/settings_controls/settings_enum_dropdown.dart';
import 'package:kalinka/widgets/settings_renderer.dart';

import 'support/focus.dart';
import 'support/settings_fonts.dart';

const _device = 'devices.amp.device';
const _zone = 'devices.amp.zone';
const _input = 'devices.amp.input';

class _Settings extends SettingsNotifier {
  @override
  SettingsState build() => SettingsState(
    schema: PresentationSchema.fromJson({
      'schema_version': 'v1',
      'pages': [],
      'expert_fields': [
        for (final (path, label, parent) in [
          (_device, 'Receiver', null),
          (_zone, 'Zone', _device),
          (_input, 'Connected input', _zone),
        ])
          {
            'path': path,
            'label': label,
            'type': 'str',
            'widget': 'enum_dropdown',
            'options_from': parent,
            if (path == _zone) 'default': 'main',
          },
      ],
    }),
    values: const {_device: 'a', _zone: 'zone2', _input: 'line'},
    enumOptions: {
      _device: [
        OptionSpec.fromJson({
          'value': 'a',
          'label': 'Living room',
          'child_options': [
            {
              'value': 'main',
              'label': 'Main',
              'child_options': [
                {'value': 'optical', 'label': 'Optical'},
              ],
            },
            {
              'value': 'zone2',
              'label': 'Zone 2',
              'child_options': [
                {'value': 'line', 'label': 'Line in'},
              ],
            },
          ],
        }),
        OptionSpec.fromJson({
          'value': 'b',
          'label': 'Kitchen',
          'child_options': [
            {
              'value': 'main',
              'label': 'Main',
              'child_options': [
                {'value': 'hdmi', 'label': 'HDMI'},
              ],
            },
          ],
        }),
      ],
      _input: const [OptionSpec(value: 'old', label: 'Old list')],
    },
  );
}

void main() {
  setUpAll(loadSettingsFonts);

  test('switching back restores the zone that needed a fallback', () {
    final container = ProviderContainer(
      overrides: [settingsProvider.overrideWith(_Settings.new)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(settingsProvider.notifier);
    notifier.stageChange(_device, 'b');
    expect(container.read(settingsProvider).getEffective(_zone), 'main');
    notifier.stageChange(_device, 'a');
    final restored = container.read(settingsProvider);
    expect(restored.stagedChanges, isEmpty);
    expect(restored.optionsFor(_input)!.single.label, 'Line in');
    notifier.discardAll();
  });

  test('an empty list hides old choices and an absent list preserves them', () {
    final initial = _Settings().build();
    SettingsState withInputs(List<OptionSpec>? inputs) => initial.copyWith(
      enumOptions: {
        ...initial.enumOptions,
        _device: [
          OptionSpec(
            value: 'a',
            label: 'Living room',
            childOptions: [
              OptionSpec(value: 'zone2', label: 'Zone 2', childOptions: inputs),
            ],
          ),
        ],
      },
    );
    expect(withInputs(null).optionsFor(_input)!.single.label, 'Old list');
    expect(withInputs(const []).optionsFor(_input), isEmpty);
    final renamed = withInputs(const [OptionSpec(value: 'line', label: 'CD')]);
    expect(renamed.getEffective(_input), 'line');
    expect(renamed.optionsFor(_input)!.single.label, 'CD');
    expect(
      renamed.enumOptions[_device]!.single,
      isNot(withInputs(const []).enumOptions[_device]!.single),
    );
  });

  for (final (width, onboarding) in [
    (390, true),
    (1024, false),
    (1440, false),
  ]) {
    testWidgets('receiver and hidden zone follow the draft at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), 600);
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [settingsProvider.overrideWith(_Settings.new)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(settingsProvider.notifier);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, child) {
                  final state = ref.watch(settingsProvider);
                  return SettingsScope(
                    binding: ServerSettingsBinding(state, notifier),
                    child: ListView(
                      children: [
                        for (final path in [_device, _input])
                          if (onboarding)
                            OnboardingFieldRow(path: path)
                          else
                            SchemaFieldRenderer(
                              field: state.schema!.field(path)!,
                            ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SettingsEnumDropdown), findsNWidgets(2));
      expect(find.text('Line in'), findsOneWidget);
      await tester.tap(find.text('Living room'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kitchen'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('Line in'), findsNothing);
      expect(find.text('Choose an option'), findsOneWidget);
      expect(container.read(settingsProvider).getEffective(_zone), 'main');
      final trigger = find.byType(SettingsEnumDropdown).last;
      expect(await tabTo(tester, trigger), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('HDMI'), findsOneWidget);
      expect(find.text('Old list'), findsNothing);
      expect(find.text('Optical'), findsNothing);
      await tester.tap(find.text('HDMI'));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).stagedChanges, {
        _device: 'b',
        _zone: 'main',
        _input: 'hdmi',
      });
      notifier.discardAll();
      await tester.pumpAndSettle();
      expect(find.text('Living room'), findsOneWidget);
      expect(find.text('Line in'), findsOneWidget);
      notifier.stageChange(_zone, 'main');
      await tester.pumpAndSettle();
      expect(
        container.read(settingsProvider).optionsFor(_input)!.single.label,
        'Optical',
      );
    });
  }
}
