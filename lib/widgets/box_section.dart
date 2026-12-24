import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/box_control_provider.dart';
import '../providers/kiosk_provider.dart';
import '../providers/power_off_status_provider.dart';
import '../providers/supervisor_api.dart';
import '../providers/timezone_provider.dart';
import '../providers/toast_provider.dart';
import '../theme/app_theme.dart';
import 'configuration_appearance.dart';
import 'box_actions.dart';
import 'box_power_off_timer.dart';
import 'settings_controls/settings_action_row.dart';
import 'settings_controls/settings_card.dart';
import 'timezone_row.dart';

/// The browser dashboard is unavailable on a local flutter-pi screen.
class StreamerDashboardRow extends ConsumerWidget {
  const StreamerDashboardRow._(this.page);
  final Uri page;

  static Widget? forDevice(WidgetRef ref) {
    if (ref.watch(localDisplayKioskProvider) ||
        ref.watch(boxControlProvider).value == null) {
      return null;
    }
    final api = ref.watch(supervisorApiProvider);
    return api == null ? null : StreamerDashboardRow._(api.page);
  }

  Future<void> _openDashboard(WidgetRef ref) async {
    final toast = ref.read(toastProvider.notifier);
    try {
      if (await launchUrl(page, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Reported below, as when no browser takes the link.
    }
    toast.show(
      'Could not open a browser. Visit $page instead.',
      isError: true,
      inPanel: true,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => SettingsActionRow(
    label: 'Streamer dashboard',
    sublabel:
        'Versions, memory and processor use, and reinstalling '
        'Kalinka, in the browser',
    trailing: Icons.open_in_new,
    leading: Icons.dashboard_outlined,
    onTap: () => _openDashboard(ref),
  );
}

/// This is the clock on the streamer. The screen's time format is local.
class StreamerTimezoneCard extends ConsumerWidget {
  const StreamerTimezoneCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(supervisorApiProvider) == null) {
      return const SizedBox.shrink();
    }
    final timezone = ref.watch(boxTimezoneProvider).value;
    if (timezone == null || timezone.control == null) {
      return const SizedBox.shrink();
    }
    return SettingsCard(
      children: [
        TimezoneRow(box: timezone, leading: Icons.schedule, inPanel: true),
      ],
    );
  }
}

/// Power actions apply to the entire streamer, separately from restarting Core.
class BoxSection extends ConsumerWidget {
  const BoxSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final control = ref.watch(boxControlProvider).value;
    if (control == null ||
        ref.watch(supervisorApiProvider) == null ||
        !(control.offers(BoxAction.reboot) ||
            control.offers(BoxAction.powerOff))) {
      return const SizedBox.shrink();
    }
    final configured = ConfigurationAppearance.active(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: ConfigurationAppearance.sectionPadding(context),
          child: Semantics(
            header: true,
            child: Text('Streamer', style: KalinkaTextStyles.settingsHeading),
          ),
        ),
        SettingsCard(
          children: [
            if (control.offers(BoxAction.reboot))
              SettingsActionRow(
                label: 'Restart streamer',
                sublabel:
                    'Restarts the whole player. It is back in a minute '
                    'or two',
                leading: configured ? Icons.autorenew : null,
                trailing: configured ? null : Icons.autorenew,
                onTap: () =>
                    runBoxAction(context, ref, BoxAction.reboot, inPanel: true),
              ),
            if (control.offers(BoxAction.powerOff)) ...[
              SettingsActionRow(
                label:
                    ref.watch(currentPowerOffStatusProvider)?.countdownLabel ??
                    'Power off streamer',
                sublabel:
                    'Shuts the player down safely, so it can be '
                    'unplugged',
                leading: configured ? Icons.power_settings_new : null,
                trailing: configured ? null : Icons.power_settings_new,
                onTap: () => runBoxAction(
                  context,
                  ref,
                  BoxAction.powerOff,
                  inPanel: true,
                ),
              ),
              const BoxPowerOffTimer(),
            ],
          ],
        ),
      ],
    );
  }
}
