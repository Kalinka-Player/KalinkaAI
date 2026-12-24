import 'package:material_ui/material_ui.dart';

import 'settings_search_anchor.dart';
import '../data_model/presentation_schema.dart';
import '../data_model/renderer_config.dart';
import '../theme/app_theme.dart';
import 'kalinka_bottom_sheet.dart';
import 'kalinka_button.dart';
import 'keyboard/app_keyboard_navigation.dart';
import 'settings_controls/option_picker.dart';
import 'settings_controls/settings_action_row.dart';
import 'settings_controls/settings_binding.dart';
import 'room_eq/eq_card.dart';
import 'settings_controls/settings_help_button.dart';
import 'settings_controls/settings_jump_target.dart';
import 'settings_controls/settings_toggle.dart';
import 'tap_highlight.dart';

enum _Speaker {
  left('L', 'Left speaker'),
  right('R', 'Right speaker'),
  sub('SUB', 'Subwoofer');

  const _Speaker(this.token, this.label);
  final String token, label;
}

List<_Speaker?>? _decode(String value) {
  final tokens = value.trim().split(RegExp(r'\s+'));
  if (tokens.length < 2 || tokens.length > 8) return null;
  final slots = <_Speaker?>[];
  for (final token in tokens) {
    if (token == '-') {
      slots.add(null);
      continue;
    }
    final speaker = _Speaker.values.where((s) => s.token == token).firstOrNull;
    if (speaker == null || slots.contains(speaker)) return null;
    slots.add(speaker);
  }
  return slots.contains(_Speaker.left) &&
          slots.contains(_Speaker.right) &&
          (slots.length == 2 || slots.contains(_Speaker.sub))
      ? slots
      : null;
}

List<_Speaker?> _resize(List<_Speaker?> slots, int count) {
  final speakers = _Speaker.values.take(count);
  final next = List<_Speaker?>.generate(
    count,
    (i) => i < slots.length && speakers.contains(slots[i]) ? slots[i] : null,
  );
  for (final speaker in speakers) {
    if (!next.contains(speaker)) next[next.indexOf(null)] = speaker;
  }
  return next;
}

List<_Speaker?> _deviceLayout(
  List<_Speaker?> slots,
  List<int>? widths,
  bool subwoofer,
) {
  final min = subwoofer ? 3 : 2;
  final requested = slots.length.clamp(min, 8);
  final available = widths?.where((n) => n >= min);
  final count =
      available?.where((n) => n >= requested).firstOrNull ??
      available?.lastOrNull ??
      requested;
  return _resize(slots, count);
}

/// Null means this renderer could not report the selected PCM's widths.
List<int>? supportedSpeakerWidths(Object? value) {
  if (value is! String) return null;
  if (value.isEmpty) return const [];
  final counts = value.split(',').map((n) => int.tryParse(n.trim())).toList();
  if (counts.contains(null)) return null;
  return counts.whereType<int>().where((n) => n >= 2 && n <= 8).toList();
}

const _needsChannels = 'A subwoofer requires at least three output channels.';
const _crossoverHelp =
    'The crossover divides bass between the main speakers and the subwoofer. '
    'A high-pass filter reduces bass in the left and right speakers. A matching low-pass filter sends the average of left and right to the subwoofer. '
    'Both are fourth-order Linkwitz–Riley filters. Each rolls off at 24 dB per octave and is 6 dB down at the selected crossover frequency.';

class OpenSpeakerRouting extends Intent {
  const OpenSpeakerRouting({this.crossover = false});
  final bool crossover;
}

class SpeakerRoutingLink extends StatelessWidget {
  const SpeakerRoutingLink({super.key});

  @override
  Widget build(BuildContext context) {
    final binding = SettingsScope.of(context);
    final value = binding.effectiveValue(RendererConfigField.speakerMap);
    final slots = _decode(value?.toString() ?? '');
    final enabled =
        binding.effectiveValue(RendererConfigField.subwoofer) == true;
    final supportedWidths = binding.isStaged('output.device')
        ? null
        : supportedSpeakerWidths(
            binding.effectiveValue(RendererConfigField.channelCounts),
          );
    return SettingsActionRow(
      label: 'Speaker configuration',
      leading: Icons.speaker_group_outlined,
      sublabel: !enabled
          ? 'Stereo'
          : slots == null
          ? 'Speaker setup'
          : '2.1 · Subwoofer on output ${_deviceLayout(slots, supportedWidths, true).indexOf(_Speaker.sub) + 1}',
      onTap: Actions.handler(context, const OpenSpeakerRouting()),
    );
  }
}

class SpeakerSetup extends StatelessWidget {
  const SpeakerSetup({
    super.key,
    required this.fields,
    required this.binding,
    required this.saving,
    required this.crossoverKey,
  });
  final List<FieldSpec> fields;
  final SettingsBinding binding;
  final bool saving;
  final GlobalKey<SettingsJumpTargetState> crossoverKey;

  @override
  Widget build(BuildContext context) {
    final settings = {for (final f in fields) f.path: f};
    final toggle = settings[RendererConfigField.subwoofer];
    final map = settings[RendererConfigField.speakerMap];
    final cutoff = settings[RendererConfigField.crossover];
    if (toggle == null && map == null && cutoff == null) {
      return const Text('Speaker configuration is unavailable on this output.');
    }
    ValueChanged<T>? change<T>(FieldSpec f) =>
        saving || f.readonly ? null : (value) => binding.stage(f.path, value);
    final devicePending = binding.isStaged('output.device');
    final widths = devicePending
        ? null
        : supportedSpeakerWidths(
            binding.effectiveValue(RendererConfigField.channelCounts),
          );
    final mapValue =
        (binding.effectiveValue(RendererConfigField.speakerMap) ??
                map?.defaultValue ??
                '')
            .toString();
    final enabled =
        binding.effectiveValue(RendererConfigField.subwoofer) == true;
    final direct = binding.effectiveValue('output.direct_mode') == true;
    final canMap = !devicePending && !direct && widths?.isEmpty != true;
    String? subwooferRestriction() {
      if (devicePending) {
        return 'Apply the output device change to check its channels.';
      }
      if (widths != null && !widths.any((n) => n >= 3)) return _needsChannels;
      if (direct) return 'Turn off Direct output to use the subwoofer.';
      if (const {
        'native',
        'dop',
      }.contains(binding.effectiveValue('output.dsd_mode'))) {
        return 'Set DSD output to Automatic, PCM or Disabled to use the subwoofer.';
      }
      return null;
    }

    final restriction = subwooferRestriction();
    final subActive = enabled && restriction == null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >= MediaQuery.textScalerOf(context).scale(680);
        final mapping = map == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: EqCard(
                  spacing: 0,
                  action: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: _SpeakerHeading('Channel mapping'),
                  ),
                  child: SpeakerRoutingEditor(
                    value: mapValue,
                    supportedWidths: widths,
                    subwoofer: subActive,
                    onChanged: canMap ? change<String>(map) : null,
                  ),
                ),
              );
        final crossover = toggle == null && cutoff == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SettingsJumpTarget(
                  key: crossoverKey,
                  child: EqCard(
                    spacing: 0,
                    fillBody: wide && mapping != null,
                    action: toggle == null
                        ? null
                        : _SubwooferSwitch(
                            value: enabled,
                            restriction: restriction,
                            onChanged: restriction != null && !enabled
                                ? null
                                : change<bool>(toggle),
                          ),
                    child: cutoff == null
                        ? null
                        : _Crossover(
                            showDivider: toggle != null,
                            value:
                                (binding.effectiveValue(cutoff.path) as num?)
                                    ?.toInt() ??
                                80,
                            min: cutoff.constraints?.ge?.toInt() ?? 20,
                            max: cutoff.constraints?.le?.toInt() ?? 250,
                            step: cutoff.constraints?.step?.toInt() ?? 1,
                            onChanged: subActive ? change<int>(cutoff) : null,
                          ),
                  ),
                ),
              );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide && mapping != null && crossover != null)
              Table(
                columnWidths: const {
                  0: FlexColumnWidth(1.08),
                  1: FixedColumnWidth(14),
                  2: FlexColumnWidth(),
                },
                defaultVerticalAlignment:
                    TableCellVerticalAlignment.intrinsicHeight,
                children: [
                  TableRow(
                    children: [mapping, const SizedBox.shrink(), crossover],
                  ),
                ],
              )
            else ...[
              ?mapping,
              ?crossover,
            ],
          ],
        );
      },
    );
  }
}

/// The crossover card's heading: the subwoofer switch, with why it is off
/// limits when it is.
class _SubwooferSwitch extends StatelessWidget {
  const _SubwooferSwitch({
    required this.value,
    required this.restriction,
    required this.onChanged,
  });
  final bool value;
  final String? restriction;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    return SettingsSearchAnchor(
      'Subwoofer',
      child: MergeSemantics(
        child: ListTile(
          title: Text('Subwoofer', style: KalinkaTextStyles.settingsHeading),
          subtitle: switch (restriction) {
            final text? => Text(text, style: KalinkaTextStyles.trayRowSublabel),
            null => null,
          },
          contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          enabled: change != null,
          onTap: change == null ? null : () => change(!value),
          trailing: ExcludeFocus(
            child: Semantics(
              toggled: value,
              child: SettingsToggle(
                value: value,
                onChanged: null,
                enabled: change != null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeakerHeading extends StatelessWidget {
  const _SpeakerHeading(this.title, {this.help});
  final String title;
  final String? help;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: SettingsSearchAnchor.heading(
      title,
      outset: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Flexible(child: Semantics(header: true, child: EqCard.title(title))),
          if (help case final details?)
            // The visible center of the card-title glyphs sits below the line box center.
            Padding(
              padding: EdgeInsets.only(
                top: MediaQuery.textScalerOf(context).scale(4),
              ),
              child: SettingsHelpButton(label: title, details: details),
            ),
        ],
      ),
    ),
  );
}

class SpeakerRoutingEditor extends StatelessWidget {
  const SpeakerRoutingEditor({
    super.key,
    required this.value,
    this.onChanged,
    this.supportedWidths,
    this.subwoofer = true,
  });
  final List<int>? supportedWidths;
  final bool subwoofer;
  final String value;
  final ValueChanged<String>? onChanged;

  void _stage(List<_Speaker?> slots) =>
      onChanged?.call(slots.map((s) => s?.token ?? '-').join(' '));

  void _assign(List<_Speaker?> current, _Speaker speaker, int output) {
    final slots = [...current];
    final old = slots.indexOf(speaker);
    slots[old] = slots[output];
    slots[output] = speaker;
    _stage(slots);
  }

  Future<int?> _pick(
    BuildContext context,
    List<OptionSpec> options,
    int selected,
  ) async {
    final result = await showKalinkaBottomSheet<String>(
      context: context,
      dialogMaxWidth: kKalinkaContentMaxWidth,
      contentBuilder: (_) =>
          OptionPicker(options: options, selectedValue: '$selected'),
    );
    return result == null ? null : int.parse(result);
  }

  Future<void> _chooseOutput(
    BuildContext context,
    List<_Speaker?> slots,
    _Speaker speaker,
  ) async {
    final old = slots.indexOf(speaker);
    final output = await _pick(context, [
      for (final (i, assigned) in slots.indexed)
        OptionSpec(
          value: '$i',
          label: 'Output ${i + 1}',
          description: i == old
              ? speaker.label
              : assigned == null || (!subwoofer && assigned == _Speaker.sub)
              ? 'Unused'
              : 'Swap with ${assigned.label.toLowerCase()}',
        ),
    ], old);
    if (context.mounted && output != null && output != old) {
      _assign(slots, speaker, output);
    }
  }

  Future<void> _chooseCount(BuildContext context, List<_Speaker?> slots) async {
    final count = await _pick(context, [
      for (final i in supportedWidths ?? const [2, 3, 4, 5, 6, 7, 8])
        if (!subwoofer || i >= 3) OptionSpec(value: '$i', label: '$i outputs'),
    ], slots.length);
    if (!context.mounted || count == null || count == slots.length) return;
    _stage(_resize(slots, count));
  }

  @override
  Widget build(BuildContext context) {
    final saved = _decode(value);
    if (saved == null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The current speaker assignment could not be read.',
              style: KalinkaTextStyles.trayRowLabel,
            ),
            if (onChanged != null)
              KalinkaButton(
                label: 'Use standard layout',
                variant: KalinkaButtonVariant.neutral,
                onTap: () => _stage(
                  _deviceLayout(
                    [_Speaker.left, _Speaker.right],
                    supportedWidths,
                    subwoofer,
                  ),
                ),
              ),
          ],
        ),
      );
    }
    final slots = _deviceLayout(saved, supportedWidths, subwoofer);
    final widthChoices = supportedWidths?.where((n) => !subwoofer || n >= 3);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final speaker in _Speaker.values) ...[
          if (speaker != _Speaker.left)
            const Divider(height: 1, color: KalinkaColors.borderDefault),
          _SpeakerRow(
            speaker: speaker,
            output: speaker == _Speaker.sub && !subwoofer
                ? null
                : slots.indexOf(speaker) + 1,
            choose: onChanged == null || (speaker == _Speaker.sub && !subwoofer)
                ? null
                : () => _chooseOutput(context, slots, speaker),
            swap: (other) => _assign(slots, other, slots.indexOf(speaker)),
          ),
        ],
        const Divider(height: 1, color: KalinkaColors.borderSubtle),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onChanged == null || widthChoices?.length == 1
                  ? null
                  : () => _chooseCount(context, slots),
              style: TextButton.styleFrom(
                foregroundColor: KalinkaColors.textSecondary,
                minimumSize: const Size(48, 48),
              ),
              iconAlignment: IconAlignment.end,
              icon: const Icon(Icons.expand_more, size: 16),
              label: Text('Device outputs · ${slots.length}'),
            ),
          ),
        ),
      ],
    );
  }
}

class _SpeakerRow extends StatelessWidget {
  const _SpeakerRow({
    required this.speaker,
    required this.output,
    required this.choose,
    required this.swap,
  });
  final _Speaker speaker;
  final int? output;
  final VoidCallback? choose;
  final ValueChanged<_Speaker> swap;

  @override
  Widget build(BuildContext context) {
    final artwork = Image.asset(
      speaker == _Speaker.sub
          ? 'assets/images/speaker_sub.png'
          : 'assets/images/speaker_main.png',
      height: 58,
      width: 60,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
    );
    final label = Text(
      speaker.label,
      style: output == null
          ? KalinkaTextStyles.trayRowLabel.copyWith(
              color: KalinkaColors.textMuted,
            )
          : KalinkaTextStyles.trayRowLabel,
    );
    final selector = Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: KalinkaColors.surfaceInput,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: KalinkaColors.borderDefault),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            output == null ? 'Disabled' : 'Output $output',
            style: output == null
                ? KalinkaTextStyles.textFieldInput.copyWith(
                    color: KalinkaColors.textMuted,
                  )
                : KalinkaTextStyles.textFieldInput,
          ),
          if (choose != null)
            const Padding(
              padding: EdgeInsets.only(left: 6),
              child: Icon(Icons.expand_more, size: 18),
            ),
        ],
      ),
    );
    final content = LayoutBuilder(
      builder: (context, constraints) {
        final inline =
            constraints.maxWidth >= MediaQuery.textScalerOf(context).scale(272);
        return Row(
          children: [
            output == null ? Opacity(opacity: .36, child: artwork) : artwork,
            const SizedBox(width: 12),
            Expanded(
              child: inline
                  ? Row(
                      children: [
                        Expanded(child: label),
                        const SizedBox(width: 8),
                        selector,
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [label, const SizedBox(height: 4), selector],
                    ),
            ),
          ],
        );
      },
    );
    Widget row(bool hovered) => Semantics(
      label: output == null
          ? '${speaker.label}, disabled'
          : '${speaker.label}, output $output',
      enabled: choose != null,
      button: choose != null,
      onTap: choose,
      excludeSemantics: true,
      child: Material(
        color: hovered ? KalinkaColors.surfaceOverlay : Colors.transparent,
        child: InkWell(
          hoverDuration: Duration.zero,
          onTap: choose,
          overlayColor: kalinkaOverlay,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: content,
          ),
        ),
      ),
    );
    if (choose == null) return row(false);
    return DragTarget<_Speaker>(
      onWillAcceptWithDetails: (details) => details.data != speaker,
      onAcceptWithDetails: (details) => swap(details.data),
      builder: (_, candidates, _) => LongPressDraggable<_Speaker>(
        data: speaker,
        feedback: Material(
          color: KalinkaColors.surfaceRaised,
          borderRadius: BorderRadius.circular(8),
          child: Padding(padding: const EdgeInsets.all(10), child: artwork),
        ),
        child: row(candidates.isNotEmpty),
      ),
    );
  }
}

class _Crossover extends StatelessWidget {
  const _Crossover({
    required this.showDivider,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.onChanged,
  });
  final bool showDivider;
  final int value, min, max, step;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    final current = value.clamp(min, max);
    final increment = step > 0 ? step : 1;
    final divisions = ((max - min) / increment).ceil();
    Widget adjust(bool up) => IconButton.filledTonal(
      tooltip: up
          ? 'Increase crossover frequency'
          : 'Decrease crossover frequency',
      style: IconButton.styleFrom(
        backgroundColor: KalinkaColors.surfaceElevated,
        foregroundColor: KalinkaColors.textPrimary,
      ),
      onPressed: onChanged == null || (up ? current >= max : current <= min)
          ? null
          : () => onChanged!(
              (current + (up ? increment : -increment)).clamp(min, max),
            ),
      icon: Icon(up ? Icons.add : Icons.remove),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        spacing: 8,
        children: [
          Column(
            children: [
              if (showDivider)
                const Divider(height: 1, color: KalinkaColors.borderDefault),
              const _SpeakerHeading(
                'Crossover frequency',
                help: _crossoverHelp,
              ),
            ],
          ),
          Wrap(
            spacing: 12,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              adjust(false),
              Text(
                '$current Hz',
                style: KalinkaTextStyles.cardTitle.copyWith(
                  fontSize: 26,
                  fontWeight: FontWeight.w600,
                  color: onChanged == null
                      ? KalinkaColors.textMuted
                      : KalinkaColors.accentTint,
                ),
              ),
              adjust(true),
            ],
          ),
          Column(
            children: [
              Semantics(
                label: 'Crossover frequency',
                child: AppKeyboardSlider(
                  child: Slider(
                    value: current.toDouble(),
                    min: min.toDouble(),
                    max: max.toDouble(),
                    divisions: divisions > 0 ? divisions : null,
                    activeColor: KalinkaColors.accent,
                    inactiveColor: KalinkaColors.borderDefault,
                    thumbColor: onChanged == null
                        ? null
                        : KalinkaColors.textPrimary,
                    semanticFormatterCallback: (hz) => '${hz.round()} Hz',
                    onChanged: onChanged == null
                        ? null
                        : (v) => onChanged!(
                            (min + ((v - min) / increment).round() * increment)
                                .clamp(min, max),
                          ),
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('$min Hz', style: KalinkaTextStyles.trayRowSublabel),
                  Text('$max Hz', style: KalinkaTextStyles.trayRowSublabel),
                ],
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Bass below the crossover goes to the subwoofer.',
              style: KalinkaTextStyles.trayRowSublabel,
            ),
          ),
        ],
      ),
    );
  }
}
