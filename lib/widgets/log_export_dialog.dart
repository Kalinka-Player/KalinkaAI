import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/log_export.dart';
import '../providers/log_export_provider.dart';
import '../providers/toast_provider.dart';
import '../theme/app_theme.dart';
import '../utils/log_export_saver.dart';
import 'kalinka_button.dart';
import 'kalinka_dialog.dart';
import 'settings_controls/settings_toggle.dart';
import 'settings_controls/warning_note.dart';

const _privacyNote =
    'Logs may contain file and track names, listening times, device names '
    'and network addresses.';

/// Closing the dialog leaves the server's archive alone. Reopening it
/// shows the current progress or the download while it's still available.
class LogExportDialog extends ConsumerStatefulWidget {
  final LogExportSaver Function() saver;
  final Duration initialPeriod;

  const LogExportDialog({
    super.key,
    this.saver = platformLogExportSaver,
    this.initialPeriod = const Duration(days: 1),
  });

  @override
  ConsumerState<LogExportDialog> createState() => _LogExportDialogState();
}

class _LogExportDialogState extends ConsumerState<LogExportDialog> {
  late String _period = logExportPeriods.keys.firstWhere(
    (key) => logExportPeriods[key] == widget.initialPeriod,
    orElse: () => 'Last 24 hours',
  );
  bool _includeRenderer = false;
  late final LogExportSaver _saver = widget.saver();

  LogExportController get _controller => ref.read(logExportProvider.notifier);

  void _prepare(LogExportStatus status) => _controller.prepare(
    lookback: logExportPeriods[_period]!,
    includeLocalRenderer: _includeRenderer && status.offersLocalRenderer,
  );

  Future<void> _save({bool share = false}) async {
    final toasts = ref.read(toastProvider.notifier);
    final outcome = await _controller.save(_saver, share: share);
    final message = switch (outcome) {
      SaveOutcome.saved => 'Logs saved',
      SaveOutcome.started => 'Download started',
      _ => null,
    };
    if (message != null) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
      toasts.show(message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(logExportProvider);
    return KalinkaDialog(
      side: KalinkaDialogSide.browsing,
      title: 'Download server logs',
      showCloseButton: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [..._notes(view), ..._body(view)],
      ),
    );
  }

  List<Widget> _notes(LogExportView view) => [
    if (view.waitingForServer)
      const WarningNote(
        message: 'Waiting for server…',
        severity: WarningNoteSeverity.warning,
      ),
    if (view.interrupted)
      const WarningNote(
        message: 'The server restarted while it was collecting logs.',
        severity: WarningNoteSeverity.warning,
      ),
    if (view.actionError != null) WarningNote(message: view.actionError!),
  ];

  List<Widget> _body(LogExportView view) {
    if (view.unsupported) {
      return const [
        WarningNote(
          message:
              'This server is too old to export its logs. Upgrade it, or '
              'read them with `journalctl -u kalinka` on the server.',
          severity: WarningNoteSeverity.warning,
        ),
      ];
    }
    final status = view.status;
    if (status == null) {
      return const [
        Padding(
          padding: EdgeInsets.all(32),
          child: Center(
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation(KalinkaColors.accent),
            ),
          ),
        ),
      ];
    }
    return [
      if (status.state == LogExportState.ready)
        for (final note in status.warnings)
          WarningNote(
            message: note.message,
            severity: WarningNoteSeverity.warning,
          ),
      switch (status.state) {
        LogExportState.preparing => _preparing(view),
        LogExportState.ready => _ready(view, status),
        LogExportState.none || LogExportState.failed => _options(view, status),
      },
    ];
  }

  Widget _options(LogExportView view, LogExportStatus status) {
    final failed = status.state == LogExportState.failed;
    final enabled = !view.busy && !view.waitingForServer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (failed && status.errorMessage != null)
          WarningNote(message: status.errorMessage!),
        Text(
          '$_privacyNote The archive expires after 30 minutes.',
          style: KalinkaTextStyles.dialogBody,
        ),
        const SizedBox(height: 16),
        Text('Time range', style: KalinkaTextStyles.trayRowLabel),
        const SizedBox(height: 8),
        DecoratedBox(
          decoration: BoxDecoration(
            color: KalinkaColors.surfaceElevated,
            border: Border.all(color: KalinkaColors.borderDefault),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Semantics(
            label: 'Time range',
            child: DropdownButton<String>(
              autofocus: true,
              isExpanded: true,
              itemHeight: null,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              borderRadius: BorderRadius.circular(10),
              dropdownColor: KalinkaColors.surfaceElevated,
              style: KalinkaTextStyles.trayRowLabel.copyWith(
                fontWeight: FontWeight.w400,
              ),
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              underline: const SizedBox.shrink(),
              value: _period,
              items: [
                for (final label in logExportPeriods.keys)
                  DropdownMenuItem(value: label, child: Text(label)),
              ],
              onChanged: !enabled
                  ? null
                  : (value) {
                      if (value != null) setState(() => _period = value);
                    },
            ),
          ),
        ),
        if (status.offersLocalRenderer) ...[
          const SizedBox(height: 8),
          Material(
            type: MaterialType.transparency,
            child: MergeSemantics(
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Include local renderer logs',
                  style: KalinkaTextStyles.trayRowLabel,
                ),
                enabled: enabled,
                onTap: enabled
                    ? () => setState(() => _includeRenderer = !_includeRenderer)
                    : null,
                trailing: ExcludeFocus(
                  child: Semantics(
                    toggled: _includeRenderer,
                    child: SettingsToggle(
                      value: _includeRenderer,
                      onChanged: null,
                      enabled: enabled,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, box) {
            // Allow 16 em for the two compact buttons and the gap between them.
            final stack =
                box.maxWidth < MediaQuery.textScalerOf(context).scale(14) * 16;
            return Wrap(
              alignment: WrapAlignment.end,
              spacing: 10,
              runSpacing: 8,
              children: [
                KalinkaButton(
                  label: 'Cancel',
                  variant: KalinkaButtonVariant.neutral,
                  size: KalinkaButtonSize.compact,
                  fullWidth: stack,
                  onTap: () => Navigator.pop(context),
                ),
                KalinkaButton(
                  label: failed ? 'Try again' : 'Prepare logs',
                  size: KalinkaButtonSize.compact,
                  fullWidth: stack,
                  enabled: enabled,
                  onTap: () => _prepare(status),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _preparing(LogExportView view) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      Text('Collecting logs…', style: KalinkaTextStyles.dialogBody),
      const _Progress(value: null),
      KalinkaButton(
        label: 'Cancel',
        variant: KalinkaButtonVariant.neutral,
        fullWidth: true,
        enabled: !view.busy,
        onTap: _controller.withdraw,
      ),
    ],
  );

  Widget _ready(LogExportView view, LogExportStatus status) {
    final download = status.download!;
    final until = TimeOfDay.fromDateTime(download.expiresAt.toLocal())
        .format(context);
    final transfer = view.transfer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Text(
          transfer == null
              ? 'Ready. Available until $until.'
              : 'Downloading ${formatByteSize(transfer.received)}…',
          style: KalinkaTextStyles.dialogBody,
        ),
        if (transfer != null)
          _Progress(value: transfer.fraction)
        else
          Text(_privacyNote, style: KalinkaTextStyles.dialogBody),
        KalinkaButton(
          label: 'Download ZIP · ${formatByteSize(download.sizeBytes)}',
          fullWidth: true,
          enabled: !view.busy,
          onTap: _save,
        ),
        if (_saver.canShare)
          KalinkaButton(
            label: 'Share',
            variant: KalinkaButtonVariant.neutral,
            fullWidth: true,
            enabled: !view.busy,
            onTap: () => _save(share: true),
          ),
        KalinkaButton(
          label: 'Discard',
          variant: KalinkaButtonVariant.neutral,
          size: KalinkaButtonSize.compact,
          fullWidth: true,
          enabled: !view.busy,
          onTap: _controller.withdraw,
        ),
      ],
    );
  }
}

/// `96 KB`, `1.4 MB` — the size a user reads on a download button.
String formatByteSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class _Progress extends StatelessWidget {
  /// Null for an indeterminate bar.
  final double? value;

  const _Progress({required this.value});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: LinearProgressIndicator(
        value: value,
        minHeight: 3,
        backgroundColor: KalinkaColors.borderSubtle,
        valueColor: const AlwaysStoppedAnimation<Color>(KalinkaColors.accent),
      ),
    );
  }
}
