import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/app_update_provider.dart';
import '../providers/toast_provider.dart';
import '../theme/app_theme.dart';
import 'settings_controls/settings_row.dart';

/// Keep the version and its actions together even when the controls wrap.
class SoftwareUpdateRow extends ConsumerWidget {
  final String label;
  final String? details;
  final Map<String, Uri> notes;
  final String action;
  final VoidCallback onUpdate;

  const SoftwareUpdateRow({
    super.key,
    required this.label,
    this.details,
    required this.notes,
    required this.action,
    required this.onUpdate,
  });

  factory SoftwareUpdateRow.app(AppUpdate update, WidgetRef ref) =>
      SoftwareUpdateRow(
        label: update.title,
        notes: {'App': ?update.releaseNotes},
        action: update.action,
        onUpdate: () => _open(ref, update.url),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) => SettingsRow(
    label: label,
    sublabel: details,
    splitColumns: true,
    control: Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      children: [
        for (final note in notes.entries)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: KalinkaColors.textSecondary,
              minimumSize: const Size(48, 48),
              visualDensity: VisualDensity.standard,
            ),
            onPressed: () => _open(ref, note.value),
            child: Text(
              notes.length == 1 ? 'Release notes' : '${note.key} notes',
            ),
          ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: KalinkaColors.textPrimary,
            minimumSize: const Size(48, 48),
            visualDensity: VisualDensity.standard,
            side: const BorderSide(color: KalinkaColors.borderDefault),
          ),
          onPressed: onUpdate,
          child: Text(action, textAlign: TextAlign.center),
        ),
      ],
    ),
  );

  static Future<void> _open(WidgetRef ref, Uri url) async {
    final toast = ref.read(toastProvider.notifier);
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The same recovery applies if the launcher throws or returns false.
    }
    toast.show('Could not open the link.', isError: true);
  }
}
