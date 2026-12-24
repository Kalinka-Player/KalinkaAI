import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data_model/log_export.dart';
import '../data_model/presentation_schema.dart' show OptionSpec;
import '../data_model/problem_report.dart';
import '../providers/connection_state_provider.dart';
import '../providers/playback_failure_provider.dart';
import '../providers/problem_report_provider.dart';
import '../theme/app_theme.dart';
import 'kalinka_button.dart';
import 'kalinka_dialog.dart';
import 'log_export_dialog.dart';
import 'settings_controls/settings_enum_dropdown.dart';
import 'settings_controls/settings_section.dart';
import 'settings_controls/settings_text_input.dart';
import 'settings_controls/settings_toggle.dart';

Future<bool> openSupportLink(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

Future<void> showProblemReport(
  BuildContext context, {
  ReportIncident? incident,
}) => showKalinkaDialog<void>(
  context: context,
  builder: (_) => ProblemReportDialog(incident: incident),
);

class ProblemReportDialog extends ConsumerStatefulWidget {
  final ReportIncident? incident;
  final Future<bool> Function(Uri) open;

  const ProblemReportDialog({
    super.key,
    this.incident,
    this.open = openSupportLink,
  });

  @override
  ConsumerState<ProblemReportDialog> createState() =>
      _ProblemReportDialogState();
}

class _ProblemReportDialogState extends ConsumerState<ProblemReportDialog> {
  late ReportCategory _category =
      widget.incident?.category ?? ReportCategory.playback;
  late String _happened = widget.incident?.description ?? '';
  String _expected = '';
  String? _selectedPeriod;
  bool _include = true;
  ProblemReport? _report;
  // The popup closes after five seconds. The same error can still be
  // reported from Settings while Play carries its badge.
  late final _playbackError = ref.read(playbackFailuresProvider.exists)
      ? ref.read(playbackFailuresProvider).incident
      : null;

  ReportIncident? get _incident {
    final incident = widget.incident ?? _playbackError;
    return incident?.category == _category ? incident : null;
  }

  String get _when {
    if (_selectedPeriod case final selected?) return selected;
    final observed = _incident?.observedAt;
    if (observed != null) {
      final age = DateTime.now().difference(observed);
      for (final entry in logExportPeriods.entries) {
        if (entry.value >= age) return entry.key;
      }
      return 'Earlier';
    }
    return 'Not sure';
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    if (report != null) {
      void edit() => setState(() => _report = null);
      return PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) edit();
        },
        child: _Review(report: report, edit: edit, open: widget.open),
      );
    }
    final diagnostics = _include
        ? ref.watch(
            reportDiagnosticsProvider((
              category: _category,
              incident: _incident,
            )),
          )
        : null;
    final when = _when;
    return KalinkaDialog(
      side: KalinkaDialogSide.browsing,
      title: 'Report a problem',
      showCloseButton: true,
      message: 'GitHub issues are public. Leave out passwords, addresses and other private details.',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          _field(
            'Category',
            SettingsEnumDropdown(
              selectedValue: _category.name,
              options: [
                for (final item in ReportCategory.values)
                  OptionSpec(value: item.name, label: item.label),
              ],
              onChanged: (name) => setState(
                () => _category = ReportCategory.values.byName(name),
              ),
            ),
          ),
          _field(
            'What happened?',
            SettingsTextInput(
              value: _happened,
              minLines: 3,
              maxLines: 6,
              hintText: 'Describe the problem and how to reproduce it.',
              onChanged: (value) => setState(() => _happened = value),
            ),
          ),
          _field(
            'What did you expect? (optional)',
            SettingsTextInput(
              value: _expected,
              minLines: 2,
              maxLines: 4,
              onChanged: (value) => setState(() => _expected = value),
            ),
          ),
          _field(
            'When did it happen?',
            SettingsEnumDropdown(
              selectedValue: when,
              options: [
                for (final label in [
                  ...logExportPeriods.keys,
                  'Earlier',
                  'Not sure',
                ])
                  OptionSpec(value: label, label: label),
              ],
              onChanged: (value) => setState(() => _selectedPeriod = value),
            ),
          ),
          Material(
            type: MaterialType.transparency,
            child: MergeSemantics(
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Include diagnostics',
                  style: KalinkaTextStyles.trayRowLabel,
                ),
                subtitle: Text(
                  _category == ReportCategory.playback
                      ? 'Review versions and playback details before opening GitHub.'
                      : 'Review versions and connection details before opening GitHub.',
                  style: KalinkaTextStyles.trayRowSublabel,
                ),
                onTap: () => setState(() => _include = !_include),
                trailing: Semantics(
                  toggled: _include,
                  child: SettingsToggle(value: _include, onChanged: null),
                ),
              ),
            ),
          ),
          KalinkaButton(
            label: 'Review report',
            enabled: _happened.trim().isNotEmpty,
            fullWidth: true,
            onTap: () => setState(() {
              _report = ProblemReport(
                category: _category,
                happened: _happened,
                expected: _expected,
                when: when,
                diagnostics: diagnostics,
              );
            }),
          ),
          if (ref.watch(connectionStateProvider) ==
              ConnectionStatus.connected) ...[
            KalinkaButton(
              label: 'Download logs separately',
              fullWidth: true,
              variant: KalinkaButtonVariant.neutral,
              size: KalinkaButtonSize.compact,
              onTap: () => showKalinkaDialog<void>(
                context: context,
                builder: (_) => LogExportDialog(
                  initialPeriod:
                      logExportPeriods[_when] ?? const Duration(minutes: 15),
                ),
              ),
            ),
            Text(
              'Logs stay out of the report. Review the ZIP privately before sharing anything from it.',
              style: KalinkaTextStyles.trayRowSublabel,
            ),
          ],
        ],
      ),
    );
  }

  Widget _field(String title, Widget input) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      ExcludeSemantics(
        child: Text(title, style: KalinkaTextStyles.trayRowLabel),
      ),
      Semantics(label: title, child: input),
    ],
  );
}

class _Review extends StatefulWidget {
  final ProblemReport report;
  final VoidCallback edit;
  final Future<bool> Function(Uri) open;

  const _Review({required this.report, required this.edit, required this.open});

  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  bool _busy = false;
  String? _status;

  Future<void> _copy() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await Clipboard.setData(ClipboardData(text: widget.report.text));
      _status = 'Report copied.';
    } catch (_) {
      _status =
          'Could not copy. Select the report text above to copy it manually.';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _open() async {
    if (_busy) return;
    setState(() => _busy = true);
    // Launch synchronously from the tap for browsers that block popups.
    final opened = await widget.open(widget.report.uri);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = opened
          ? 'Finish submitting on GitHub. If the form is empty, copy the report and paste it into “What happened?”.'
          : 'Could not open GitHub. Copy your report and visit github.com/Kalinka-Player/${widget.report.category.repository}/issues/new/choose';
    });
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final info = report.diagnostics;
    final open = KalinkaButton(
      label: 'Open GitHub',
      leading: const Icon(
        Icons.open_in_new,
        size: 18,
        color: KalinkaColors.textPrimary,
      ),
      fullWidth: true,
      enabled: !_busy,
      onTap: _open,
    );
    return KalinkaDialog(
      side: KalinkaDialogSide.browsing,
      title: 'Review report',
      message:
          'Opening the link shares your draft with GitHub. Sign in to submit a public issue in ${report.category.repository}.',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: KalinkaColors.surfaceInput,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText.rich(
              TextSpan(
                style: KalinkaTextStyles.dialogBody,
                children: [
                  TextSpan(
                    text: report.title,
                    style: KalinkaTextStyles.trayRowLabel,
                  ),
                  if (report.happened.trim() != report.title)
                    TextSpan(text: '\n\n${report.happened.trim()}'),
                  if (report.expected.trim().isNotEmpty) ...[
                    TextSpan(
                      text: '\n\nExpected behaviour',
                      style: KalinkaTextStyles.trayRowLabel,
                    ),
                    TextSpan(text: '\n${report.expected.trim()}'),
                  ],
                  TextSpan(
                    text: '\n\n${report.category.label} · ${report.when}',
                  ),
                ],
              ),
            ),
          ),
          if (info != null)
            SettingsSection(
              title: 'Review diagnostics',
              initiallyExpanded: true,
              showTopBorder: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: SelectableText(
                  [
                    for (final entry in info.details.entries)
                      '${entry.key} · ${entry.value}',
                    if (info.appVersion != null)
                      'App version · ${info.appVersion}',
                    if (info.serverVersion != null)
                      'Kalinka server version · ${info.serverVersion}',
                  ].join('\n'),
                  style: KalinkaTextStyles.dialogBody,
                ),
              ),
            ),
          if (report.needsPaste)
            Text(
              'This report is too long for a link. Copy it, then paste it into “What happened?” on GitHub. Only the title and version fields will open prefilled.',
              style: KalinkaTextStyles.trayRowSublabel,
            ),
          if (_status case final message?)
            Semantics(
              liveRegion: true,
              child: SelectableText(
                message,
                style: KalinkaTextStyles.trayRowSublabel,
              ),
            ),
          if (!report.needsPaste) open,
          KalinkaButton(
            label: 'Copy report',
            variant: KalinkaButtonVariant.neutral,
            fullWidth: true,
            enabled: !_busy,
            onTap: _copy,
          ),
          if (report.needsPaste) open,
          LayoutBuilder(
            builder: (context, box) {
              final stack =
                  box.maxWidth <
                  MediaQuery.textScalerOf(context).scale(14) * 17;
              return Wrap(
                spacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  KalinkaButton(
                    label: 'Edit report',
                    fullWidth: stack,
                    size: KalinkaButtonSize.compact,
                    variant: KalinkaButtonVariant.neutral,
                    onTap: widget.edit,
                  ),
                  KalinkaButton(
                    label: 'Done',
                    fullWidth: stack,
                    size: KalinkaButtonSize.compact,
                    variant: KalinkaButtonVariant.neutral,
                    onTap: () => Navigator.pop(context),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
