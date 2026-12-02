import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'kalinka_button.dart';
import 'keyboard/ink_focus_outline.dart';
import 'settings_controls/settings_action_row.dart';
import 'tap_highlight.dart';

enum _Speaker {
  left('L', 'Left', Icons.speaker_outlined),
  right('R', 'Right', Icons.speaker_outlined),
  sub('SUB', 'Subwoofer', Icons.surround_sound_outlined);

  const _Speaker(this.token, this.label, this.icon);
  final String token, label;
  final IconData icon;
}

/// Null slots are unused physical outputs. An unknown map can only be replaced
/// by an explicit reset, so opening the page never changes existing wiring.
List<_Speaker?>? _decode(String value) {
  final tokens = value.trim().split(RegExp(r'\s+'));
  if (tokens.length < 3 || tokens.length > 8) return null;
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
  return _Speaker.values.every(slots.contains) ? slots : null;
}

class OpenSpeakerRouting extends Intent {
  const OpenSpeakerRouting();
}

class SpeakerRoutingLink extends StatelessWidget {
  const SpeakerRoutingLink({super.key, required this.value});
  final String value;
  static const title = 'Speaker routing';

  @override
  Widget build(BuildContext context) {
    final slots = _decode(value);
    return SettingsActionRow(
      label: title,
      leading: Icons.settings_input_component_outlined,
      sublabel: slots == null
          ? 'Set up speaker outputs'
          : _Speaker.values
                .map((s) => '${s.label} → ${slots.indexOf(s) + 1}')
                .join('   ·   '),
      onTap: Actions.handler(context, const OpenSpeakerRouting()),
    );
  }
}

class SpeakerRoutingEditor extends StatefulWidget {
  const SpeakerRoutingEditor({super.key, required this.value, this.onChanged});
  final String value;
  final ValueChanged<String>? onChanged;

  @override
  State<SpeakerRoutingEditor> createState() => _SpeakerRoutingEditorState();
}

class _SpeakerRoutingEditorState extends State<SpeakerRoutingEditor> {
  _Speaker _selected = _Speaker.sub;
  bool get editable => widget.onChanged != null;

  void _stage(List<_Speaker?> slots) =>
      widget.onChanged?.call(slots.map((s) => s?.token ?? '-').join(' '));

  void _assign(_Speaker speaker, int output) {
    final slots = _decode(widget.value);
    if (!editable || slots == null || output >= slots.length) return;
    final old = slots.indexOf(speaker);
    if (old == output) return;
    slots[old] = slots[output];
    slots[output] = speaker;
    _stage(slots);
  }

  @override
  Widget build(BuildContext context) {
    final slots = _decode(widget.value);
    if (slots == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'The current speaker assignment could not be read.',
            style: KalinkaTextStyles.trayRowLabel,
          ),
          if (editable)
            KalinkaButton(
              label: 'Use standard 2.1 layout',
              variant: KalinkaButtonVariant.neutral,
              onTap: () => _stage([..._Speaker.values]),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          editable
              ? 'Tap a speaker, then its output. You can also press and hold a speaker to drag it.'
              : 'These speakers are connected to the numbered outputs below.',
          style: KalinkaTextStyles.trayRowLabel,
        ),
        const SizedBox(height: 14),
        _TileLayout(
          maxColumns: 3,
          minimumWidth: 94,
          children: [
            for (final speaker in _Speaker.values)
              _speakerTile(speaker, slots.indexOf(speaker) + 1),
          ],
        ),
        const SizedBox(height: 24),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text('Device outputs', style: KalinkaTextStyles.cardTitle),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Remove an output',
                  icon: const Icon(Icons.remove),
                  onPressed: !editable || slots.length <= 3
                      ? null
                      : () {
                          final next = [...slots];
                          final removed = next.removeLast();
                          if (removed != null) {
                            next[next.indexOf(null)] = removed;
                          }
                          _stage(next);
                        },
                ),
                Semantics(
                  label: '${slots.length} device outputs',
                  excludeSemantics: true,
                  child: Text(
                    '${slots.length}',
                    style: KalinkaTextStyles.trayRowLabel,
                  ),
                ),
                IconButton(
                  tooltip: 'Add an output',
                  icon: const Icon(Icons.add),
                  onPressed: !editable || slots.length >= 8
                      ? null
                      : () => _stage([...slots, null]),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        _TileLayout(
          maxColumns: 4,
          minimumWidth: 100,
          children: [
            for (final (i, assigned) in slots.indexed)
              DragTarget<_Speaker>(
                onWillAcceptWithDetails: (details) =>
                    editable && details.data != assigned,
                onAcceptWithDetails: (details) => _assign(details.data, i),
                builder: (context, hovering, _) {
                  final selected = editable && assigned == _selected;
                  final name = assigned?.label ?? 'Unused';
                  return _RoutingTile(
                    label: 'Output ${i + 1}, $name',
                    hint: editable && !selected
                        ? 'Assign ${_selected.label}'
                        : null,
                    selected: selected,
                    highlighted: hovering.isNotEmpty,
                    onTap: editable ? () => _assign(_selected, i) : null,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              assigned == null
                                  ? Icons.radio_button_unchecked
                                  : Icons.adjust,
                              size: 16,
                              color: selected
                                  ? KalinkaColors.accentTint
                                  : KalinkaColors.textMuted,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Output ${i + 1}',
                                textAlign: TextAlign.center,
                                style: KalinkaTextStyles.trayRowSublabel,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          name,
                          textAlign: TextAlign.center,
                          style: KalinkaTextStyles.trayRowLabel,
                        ),
                      ],
                    ),
                  );
                },
              ),
          ],
        ),
        if (editable) ...[
          const SizedBox(height: 14),
          Text(
            'Choosing an occupied output swaps the speakers. Unused outputs stay silent.',
            style: KalinkaTextStyles.trayRowSublabel,
          ),
        ],
      ],
    );
  }

  Widget _speakerTile(_Speaker speaker, int output) {
    final selected = editable && speaker == _selected;
    final tile = _RoutingTile(
      label: '${speaker.label}, output $output',
      hint: editable ? 'Select speaker' : null,
      selected: selected,
      onTap: editable ? () => setState(() => _selected = speaker) : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: double.infinity,
                child: Icon(
                  speaker.icon,
                  size: 30,
                  color: selected
                      ? KalinkaColors.accentTint
                      : KalinkaColors.textSecondary,
                ),
              ),
              if (selected)
                const PositionedDirectional(
                  end: 0,
                  top: 0,
                  child: Icon(
                    Icons.check_circle,
                    size: 16,
                    color: KalinkaColors.accentTint,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            speaker.label,
            textAlign: TextAlign.center,
            style: KalinkaTextStyles.trayRowLabel,
          ),
          Text(
            'Output $output',
            textAlign: TextAlign.center,
            style: KalinkaTextStyles.trayRowSublabel,
          ),
        ],
      ),
    );
    if (!editable) return tile;
    return LongPressDraggable<_Speaker>(
      data: speaker,
      onDragStarted: () => setState(() => _selected = speaker),
      feedback: Material(
        color: KalinkaColors.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        elevation: 6,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(speaker.icon, color: KalinkaColors.accentTint),
              const SizedBox(width: 8),
              Text(speaker.label, style: KalinkaTextStyles.trayRowLabel),
            ],
          ),
        ),
      ),
      child: tile,
    );
  }
}

class _RoutingTile extends StatelessWidget {
  const _RoutingTile({
    required this.label,
    this.hint,
    required this.selected,
    this.highlighted = false,
    required this.onTap,
    required this.child,
  });
  final String label;
  final String? hint;
  final bool selected, highlighted;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(
        color: highlighted
            ? KalinkaColors.textPrimary
            : selected
            ? KalinkaColors.accentTint
            : KalinkaColors.borderDefault,
        width: selected || highlighted ? 2 : 1,
      ),
    );
    return Semantics(
      label: label,
      hint: hint,
      selected: selected,
      button: onTap != null,
      child: Material(
        color: KalinkaColors.surfaceElevated,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          overlayColor: kalinkaOverlay,
          child: InkFocusOutline(
            shape: shape,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: ExcludeSemantics(child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keep the speaker and output banks readable in a split pane or at large text sizes.
class _TileLayout extends StatelessWidget {
  const _TileLayout({
    required this.maxColumns,
    required this.minimumWidth,
    required this.children,
  });
  final int maxColumns;
  final double minimumWidth;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 8.0;
      final min =
          minimumWidth * MediaQuery.textScalerOf(context).scale(16) / 16;
      final columns = ((constraints.maxWidth + gap) / (min + gap))
          .floor()
          .clamp(1, math.min(maxColumns, children.length));
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}
