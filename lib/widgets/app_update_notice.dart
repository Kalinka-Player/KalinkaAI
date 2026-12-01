import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/app_update_provider.dart';
import '../providers/toast_provider.dart';
import '../theme/app_theme.dart';

/// The Home notice can be put away for this release. Its action stays beside
/// the installed version in the server menu.
class AppUpdateNotice extends ConsumerWidget {
  final bool inMenu;
  const AppUpdateNotice({super.key, this.inMenu = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(appUpdateProvider).value;
    if (update == null ||
        (!inMenu && ref.watch(dismissedAppUpdateProvider) == update.id)) {
      return const SizedBox.shrink();
    }
    final action = TextButton.icon(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: KalinkaColors.textPrimary,
        visualDensity: VisualDensity.standard,
        shape: const StadiumBorder(
          side: BorderSide(color: KalinkaColors.borderDefault),
        ),
      ),
      icon: const Icon(Icons.open_in_new, size: 16),
      label: Text(update.action),
      onPressed: () async {
        final toast = ref.read(toastProvider.notifier);
        try {
          if (await launchUrl(
            update.url,
            mode: LaunchMode.externalApplication,
          )) {
            return;
          }
        } catch (_) {
          // The same recovery applies if the launcher throws or returns false.
        }
        toast.show(
          'Could not open the update. Visit kalinkaplayer.com for downloads.',
          isError: true,
        );
      },
    );
    return Align(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 640),
        margin: EdgeInsets.only(bottom: inMenu ? 0 : 12),
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        decoration: BoxDecoration(
          color: KalinkaColors.surfaceRaised,
          border: Border.all(color: KalinkaColors.borderDefault),
          borderRadius: BorderRadius.circular(14),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final title = Semantics(
              liveRegion: !inMenu,
              child: Text(update.title, style: KalinkaTextStyles.trayRowLabel),
            );
            final dismiss = IconButton(
              tooltip: 'Dismiss this update notice',
              visualDensity: VisualDensity.standard,
              onPressed: () => ref
                  .read(dismissedAppUpdateProvider.notifier)
                  .dismiss(update.id),
              icon: const Icon(Icons.close_rounded, size: 20),
            );
            if (constraints.maxWidth < 460 ||
                MediaQuery.textScalerOf(context).scale(14) > 18) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: title),
                      if (!inMenu) dismiss,
                    ],
                  ),
                  if (inMenu) const SizedBox(height: 8),
                  action,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: title),
                const SizedBox(width: 12),
                action,
                if (!inMenu) dismiss,
              ],
            );
          },
        ),
      ),
    );
  }
}
