import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/display_power_provider.dart';
import '../providers/display_settings_provider.dart';
import '../providers/kiosk_provider.dart';
import '../providers/level_feed_provider.dart';
import '../providers/on_screen_keyboard_provider.dart';
import '../providers/settings_provider.dart';
import '../theme/app_theme.dart';
import 'dialog_scroll_scope.dart';
import 'settings_controls/settings_card.dart';
import 'settings_controls/settings_enum_pills.dart';
import 'settings_controls/settings_row.dart';
import 'settings_controls/settings_toggle.dart';

/// Preferences for the display on which Settings was opened.
class DisplaySettingsSection extends ConsumerWidget {
  const DisplaySettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timeouts =
        ref.watch(kioskLaunchProvider) ||
        (ref.watch(localDisplayKioskProvider) &&
            ref.watch(
              settingsProvider.select(
                (s) => s.values['base_config.display.enabled'] == true,
              ),
            ));
    final settings = ref.watch(displaySettingsProvider);
    final notifier = ref.read(displaySettingsProvider.notifier);
    final power = timeouts ? ref.watch(displayPowerAvailableProvider) : null;
    final powerNote = switch (power) {
      AsyncData(value: true) => 'Backlight power-off supported.',
      AsyncData(value: false) || AsyncError() => 'Black screen only.',
      _ => 'Checking backlight…',
    };
    return SettingsCard(
      key: const ValueKey('display-settings'),
      children: [
        if (timeouts) ...[
          _MenuRow<int>(
            label: 'Return to now playing',
            help: 'After inactivity.',
            value: settings.kioskSeconds,
            choices: const [15, 30, 60, 120],
            describe: _durationLabel,
            fieldKey: const ValueKey('display-kiosk-seconds'),
            onChanged: notifier.setKioskSeconds,
          ),
          _MenuRow<int>(
            label: 'Blank screen after',
            help: 'While paused or stopped.',
            status: powerNote,
            value: settings.blankSeconds,
            choices: const [0, 300, 600, 900, 1800],
            describe: _durationLabel,
            fieldKey: const ValueKey('display-blank-seconds'),
            onChanged: notifier.setBlankSeconds,
          ),
        ],
        const _TimeFormatRow(),
        if (ref.watch(meterStylesProvider).isNotEmpty) const _NowPlayingRow(),
        _SwitchRow(
          label: 'Pixel shift',
          help: 'Shift Now Playing once a minute to reduce burn-in.',
          value: ref.watch(kioskPixelShiftProvider),
          onChanged: ref.read(kioskPixelShiftProvider.notifier).setEnabled,
        ),
        _SwitchRow(
          label: 'On-screen keyboard',
          help: 'Show a touch keyboard when typing.',
          switchKey: const ValueKey('on-screen-keyboard-setting'),
          value: ref.watch(onScreenKeyboardProvider),
          onChanged: ref.read(onScreenKeyboardProvider.notifier).setEnabled,
        ),
      ],
    );
  }
}

class _TimeFormatRow extends ConsumerWidget {
  static const _twelveHour = '12hr';
  static const _twentyFourHour = '24hr';

  const _TimeFormatRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final use24Hour =
        ref.watch(use24HourClockProvider) ??
        MediaQuery.alwaysUse24HourFormatOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => SettingsRow(
        label: 'Time format',
        sublabel: 'For the Now Playing clock and other times.',
        // Beside the label only while the label keeps room to wrap by words.
        isVertical:
            constraints.maxWidth <
            300 * MediaQuery.textScalerOf(context).scale(1),
        // Equal segments as wide as the longer label, not the whole row.
        control: Align(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: 1,
          child: IntrinsicWidth(
            child: SettingsEnumPills(
              key: const ValueKey('display-time-format'),
              options: const [_twelveHour, _twentyFourHour],
              selected: use24Hour ? _twentyFourHour : _twelveHour,
              onChanged: (choice) => unawaited(
                ref
                    .read(use24HourClockProvider.notifier)
                    .set(choice == _twentyFourHour),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The cover, or the meters in one of the styles the server can feed.
class _NowPlayingRow extends ConsumerWidget {
  static const _cover = 'cover';

  const _NowPlayingRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final styles = ref.watch(meterStylesProvider);
    final chosen = ref.watch(kioskMetersProvider);
    final shown = styles.contains(chosen) ? chosen!.name : _cover;
    return _MenuRow<String>(
      label: 'Now Playing shows',
      help: 'Tap the cover, the meters or the meters button to switch.',
      value: shown,
      choices: [_cover, for (final style in styles) style.name],
      describe: (choice) =>
          MeterStyle.values.asNameMap()[choice]?.label ?? 'Cover',
      fieldKey: const ValueKey('display-now-playing'),
      onChanged: (choice) => ref
          .read(kioskMetersProvider.notifier)
          .set(MeterStyle.values.asNameMap()[choice]),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  final String label;
  final String help;
  final Key? switchKey;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SwitchRow({
    required this.label,
    required this.help,
    this.switchKey,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => SettingsRow(
    label: label,
    sublabel: help,
    control: Semantics(
      label: label,
      toggled: value,
      child: SettingsToggle(key: switchKey, value: value, onChanged: onChanged),
    ),
  );
}

/// A setting chosen from [choices] in an anchored menu, each shown as
/// [describe] puts it.
class _MenuRow<T extends Object> extends StatelessWidget {
  final String label;
  final String help;
  final String? status;
  final T value;
  final List<T> choices;
  final String Function(T) describe;
  final Key fieldKey;
  final Future<void> Function(T) onChanged;

  const _MenuRow({
    required this.label,
    required this.help,
    this.status,
    required this.value,
    required this.choices,
    required this.describe,
    required this.fieldKey,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SettingsRow(
      label: label,
      sublabel: help,
      status: status,
      control: ConstrainedBox(
        // Reserve space for the label even with large text or a saved custom
        // duration. The value may wrap inside the control on narrow screens.
        constraints: BoxConstraints(
          maxWidth: (constraints.maxWidth - 2 * kSettingsGutter - 12) * 0.6,
        ),
        child: Semantics(
          label: label,
          button: true,
          child: Material(
            color: KalinkaColors.surfaceElevated,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: const BorderSide(color: KalinkaColors.borderDefault),
            ),
            clipBehavior: Clip.antiAlias,
            child: DialogScrollScope(
              child: PopupMenuButton<T>(
                key: fieldKey,
                tooltip: label,
                initialValue: value,
                position: PopupMenuPosition.under,
                constraints: const BoxConstraints(minWidth: 168, maxWidth: 280),
                color: KalinkaColors.surfaceRaised,
                surfaceTintColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: const BorderSide(color: KalinkaColors.borderDefault),
                ),
                onSelected: (choice) => unawaited(onChanged(choice)),
                itemBuilder: (_) => [
                  for (final choice in choices)
                    PopupMenuItem<T>(
                      value: choice,
                      child: Semantics(
                        selected: choice == value,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                describe(choice),
                                style: KalinkaTextStyles.trayRowLabel,
                              ),
                            ),
                            if (choice == value) ...[
                              const SizedBox(width: 12),
                              const Icon(
                                Icons.check,
                                size: 18,
                                color: KalinkaColors.textSecondary,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: 48,
                    minWidth: 80,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            describe(value),
                            // The size of the other controls' values, as
                            // the time format's segments below.
                            style: KalinkaTextStyles.trayRowLabel.copyWith(
                              fontSize: KalinkaTypography.baseSize + 2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.keyboard_arrow_down,
                          size: 18,
                          color: KalinkaColors.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

String _durationLabel(int seconds) {
  if (seconds == 0) return 'Off';
  if (seconds % 60 == 0) return '${seconds ~/ 60} min';
  return '$seconds s';
}
