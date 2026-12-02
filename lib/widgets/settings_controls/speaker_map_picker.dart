import 'package:flutter/material.dart';

import '../../data_model/presentation_schema.dart';
import '../../theme/app_theme.dart';
import '../kalinka_button.dart';
import 'settings_enum_dropdown.dart';

/// Edits the renderer’s single channel-map value as four numbered choices.
class SpeakerMapPicker extends StatelessWidget {
  const SpeakerMapPicker({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final String value;
  final ValueChanged<String> onChanged;
  static const _speakers = {
    'L': 'Left speaker',
    'R': 'Right speaker',
    'SUB': 'Subwoofer',
  };

  @override
  Widget build(BuildContext context) {
    final slots = value.trim().split(RegExp(r'\s+'));
    if (slots.length < 3 ||
        slots.length > 8 ||
        !slots.every((s) => s == '-' || _speakers.containsKey(s)) ||
        !_speakers.keys.every(
          (s) => slots.where((slot) => slot == s).length == 1,
        )) {
      return KalinkaButton(
        label: 'Set up speaker outputs',
        variant: KalinkaButtonVariant.neutral,
        onTap: () => onChanged('L R SUB'),
      );
    }

    Widget selector(
      String label,
      int selected,
      List<OptionSpec> options,
      ValueChanged<int> pick,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: KalinkaTextStyles.trayRowSublabel),
        const SizedBox(height: 4),
        Semantics(
          label: label,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: SettingsEnumDropdown(
              options: options,
              selectedValue: '$selected',
              onChanged: (v) => pick(int.parse(v)),
            ),
          ),
        ),
      ],
    );
    final outputs = [
      for (var n = 1; n <= slots.length; n++)
        OptionSpec(value: '$n', label: 'Output $n'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        selector(
          'Device output count',
          slots.length,
          [
            for (var n = 3; n <= 8; n++)
              OptionSpec(value: '$n', label: '$n outputs'),
          ],
          (count) {
            final next = List.generate(
              count,
              (i) => i < slots.length ? slots[i] : '-',
            );
            // Preserve every assignment that still fits when the count shrinks.
            for (final speaker
                in slots.skip(count).where(_speakers.containsKey)) {
              next[next.indexOf('-')] = speaker;
            }
            onChanged(next.join(' '));
          },
        ),
        for (final speaker in _speakers.entries)
          selector(speaker.value, slots.indexOf(speaker.key) + 1, outputs, (
            output,
          ) {
            final next = [...slots];
            next[slots.indexOf(speaker.key)] = slots[output - 1];
            next[output - 1] = speaker.key;
            onChanged(next.join(' '));
          }),
      ],
    );
  }
}
