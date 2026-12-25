import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data_model/presentation_schema.dart';
import '../../providers/kalinka_player_api_provider.dart'
    show SettingsValidationException;
import '../../providers/settings_binding.dart';
import '../../theme/app_theme.dart';
import '../demo_read_only_dialog.dart';
import '../kalinka_button.dart';
import '../kalinka_dialog.dart';
import 'settings_row.dart';

/// Older servers and stores without immediate writes keep the dropdown.
Widget? settingsActionButtons({
  required SettingsBinding binding,
  required FieldSpec field,
  String? status,
  bool expert = false,
  double gutter = kSettingsGutter,
  EdgeInsetsGeometry? contentPadding,
}) {
  if (!field.applyImmediately ||
      field.needsRestart ||
      field.readonly ||
      field.widget != WidgetKind.enumDropdown ||
      binding is! SettingsActionBinding ||
      binding.isStaged(field.path)) {
    return null;
  }
  final actions = binding
      .optionsFor(field.path)
      ?.where((o) => o.value != field.defaultValue)
      .toList();
  if (actions == null ||
      actions.isEmpty ||
      actions.any((o) => o.action == null)) {
    return null;
  }
  return _ActionRow(
    key: ValueKey(field.path),
    field: field,
    binding: binding,
    actions: actions,
    status: status ?? binding.actionStatus(field.path),
    expert: expert,
    gutter: gutter,
    contentPadding: contentPadding,
  );
}

/// Live choices for one field, with status refreshed only while the action is pending.
class _ActionRow extends ConsumerStatefulWidget {
  final FieldSpec field;
  final SettingsActionBinding binding;
  final List<OptionSpec> actions;
  final String? status;
  final bool expert;
  final double gutter;
  final EdgeInsetsGeometry? contentPadding;

  const _ActionRow({
    super.key,
    required this.field,
    required this.binding,
    required this.actions,
    required this.status,
    required this.expert,
    required this.gutter,
    required this.contentPadding,
  });

  @override
  ConsumerState<_ActionRow> createState() => _ActionRowState();
}

class _ActionRowState extends ConsumerState<_ActionRow> {
  Timer? _timer;
  bool _busy = false;
  bool _refreshing = false;
  bool _retryRead = false;
  String? _error;

  bool get _pending =>
      widget.actions.any((o) => o.action == OptionAction.cancel);

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(_ActionRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status != widget.status ||
        !listEquals(widget.actions, oldWidget.actions)) {
      _error = null;
      _retryRead = false;
    }
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    if (!_busy && !_refreshing && (_pending || _retryRead)) {
      _timer ??= Timer(const Duration(seconds: 3), _refresh);
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _refresh() async {
    _timer = null;
    _refreshing = true;
    try {
      await widget.binding.refreshActions();
      if (mounted && _retryRead) setState(() => _retryRead = false);
    } catch (_) {
      if (mounted) setState(() => _retryRead = true);
    } finally {
      _refreshing = false;
      if (mounted) _schedule();
    }
  }

  Future<void> _run(OptionSpec option) async {
    if (_busy) return;
    final binding = widget.binding;
    setState(() {
      _busy = true;
      _error = null;
    });
    _schedule();
    try {
      if (await refusedAsDemo(context, ref) || !mounted) return;
      if (option.action == OptionAction.destructive) {
        final confirmed = await showKalinkaDialog<bool>(
          context: context,
          builder: (context) => KalinkaDialog(
            side: KalinkaDialogSide.browsing,
            title: '${option.label}?',
            message: option.description ?? widget.field.label,
            actions: [
              KalinkaButton(
                label: 'Cancel',
                fullWidth: true,
                variant: KalinkaButtonVariant.neutral,
                onTap: () => Navigator.pop(context, false),
              ),
              KalinkaButton(
                label: option.label,
                fullWidth: true,
                onTap: () => Navigator.pop(context, true),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
      }
      _retryRead = !await binding.runAction(widget.field.path, option);
    } on SettingsValidationException catch (error) {
      _error =
          error.issues.firstOrNull?.message ??
          'Check the settings and try again.';
    } catch (_) {
      _error = 'Could not confirm the change. Check the current status.';
      if (mounted) await _refresh();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _schedule();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.field;
    final status = widget.status ?? '';
    final code = _pending ? RegExp(r'\n`([^`\n]+)`$').firstMatch(status) : null;
    final text = code == null ? status : status.substring(0, code.start);
    final error = _retryRead
        ? 'Could not refresh the status. Retrying…'
        : _error;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final stacked =
            constraints.maxWidth <
            (widget.actions.length > 1 ? 690 : 500) * scale;
        return SettingsRow(
          label: field.label,
          parameterPath: widget.expert ? field.path : null,
          sublabel: field.help,
          helpDetails: field.helpDetails,
          status: text.isEmpty ? null : text,
          enabled: widget.binding.isActive(field),
          issues: [
            ...widget.binding.issuesFor(field.path),
            if (error != null) ConfigIssue(path: field.path, message: error),
          ],
          gutter: widget.gutter,
          contentPadding: widget.contentPadding,
          isVertical: stacked || code != null,
          splitColumns: widget.expert,
          control: Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (code != null)
                SelectableText(
                  code.group(1)!,
                  style: KalinkaTextStyles.trayRowLabel.copyWith(
                    fontSize: 24,
                    letterSpacing: 2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              for (final option in widget.actions)
                KalinkaButton(
                  label: option.label,
                  enabled: !_busy && (!_retryRead || _pending),
                  fullWidth:
                      widget.expert || constraints.maxWidth < 290 * scale,
                  variant: option.action == OptionAction.primary
                      ? KalinkaButtonVariant.accent
                      : KalinkaButtonVariant.neutral,
                  onTap: () => _run(option),
                ),
            ],
          ),
        );
      },
    );
  }
}
