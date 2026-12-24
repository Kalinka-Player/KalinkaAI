import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/playback_failure_provider.dart';
import '../theme/app_theme.dart';
import 'hover_text_action.dart';
import 'kalinka_popover.dart';
import 'overlay_card.dart';
import 'problem_report_form.dart';

/// Keep Play available for retry. Only the visible transport owns the popup,
/// even when the expanded phone player covers another mounted mini player.
class PlaybackErrorAnchor extends ConsumerStatefulWidget {
  final Widget child;
  final bool visible;

  const PlaybackErrorAnchor({
    super.key,
    required this.child,
    this.visible = true,
  });

  @override
  ConsumerState<PlaybackErrorAnchor> createState() =>
      _PlaybackErrorAnchorState();
}

class _PlaybackErrorAnchorState extends ConsumerState<PlaybackErrorAnchor> {
  // Replacing the popup with the tooltip must keep keyboard focus and any
  // tap that started on Play just before the five-second timer expired.
  final _buttonKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final child = KeyedSubtree(key: _buttonKey, child: widget.child);
    final notice = ref.watch(playbackErrorNoticeProvider);
    final message = ref.watch(playbackErrorMessageProvider);
    if (message == null) return child;

    final marked = Stack(
      children: [
        child,
        const Positioned.fill(
          child: IgnorePointer(
            child: Align(
              alignment: Alignment(0.85, -0.85),
              child: DecoratedBox(
                key: ValueKey('playback-error-badge'),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: KalinkaColors.surfaceDialog,
                ),
                child: Icon(
                  Icons.error_rounded,
                  size: 20,
                  color: KalinkaColors.statusError,
                ),
              ),
            ),
          ),
        ),
      ],
    );

    if (!notice ||
        !widget.visible ||
        ModalRoute.isCurrentOf(context) == false) {
      return Tooltip(message: message, child: marked);
    }
    return _PlaybackPopup(message: message, child: marked);
  }
}

/// A portal stays in this player's route. There is no barrier or focus
/// request, so a tap on Play, Next or a different screen still works.
class _PlaybackPopup extends StatefulWidget {
  final String message;
  final Widget child;

  const _PlaybackPopup({required this.message, required this.child});

  @override
  State<_PlaybackPopup> createState() => _PlaybackPopupState();
}

class _PlaybackPopupState extends State<_PlaybackPopup> {
  final _controller = OverlayPortalController()..show();

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _controller,
    overlayChildBuilder: (context, info) {
      final anchor = MatrixUtils.transformRect(
        info.childPaintTransform,
        Offset.zero & info.childSize,
      );
      if (!anchor.isFinite ||
          !anchor.overlaps(Offset.zero & info.overlaySize)) {
        return const SizedBox.shrink();
      }
      return Positioned.fill(
        child: KalinkaPopoverSurface(
          anchor: anchor,
          maxWidth: 384,
          preferAbove: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 184),
            child: PlaybackErrorPopup(message: widget.message),
          ),
        ),
      );
    },
    child: widget.child,
  );
}

class PlaybackErrorPopup extends ConsumerWidget {
  final String message;

  const PlaybackErrorPopup({super.key, required this.message});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 10, 16),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: KalinkaColors.statusOfflineSurface,
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(
                Icons.warning_rounded,
                size: 26,
                color: KalinkaColors.statusError,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      primary: false,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Playback error',
                            style: KalinkaTextStyles.settingsPageTitle,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            message,
                            style: KalinkaTextStyles.trayRowSublabel.copyWith(
                              fontSize: 15,
                              color: KalinkaColors.textPrimary.withValues(
                                alpha: 0.78,
                              ),
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: HoverTextAction(
                      label: 'Report problem',
                      mono: false,
                      color: KalinkaColors.textSecondary,
                      hoverColor: KalinkaColors.textPrimary,
                      trailingIcon: Icons.chevron_right,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      onTap: () {
                        final incident = ref
                            .read(playbackFailuresProvider)
                            .incident;
                        showProblemReport(context, incident: incident);
                        ref.read(playbackFailuresProvider.notifier).dismiss();
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            OverlayCloseButton(
              onTap: ref.read(playbackFailuresProvider.notifier).dismiss,
              label: 'Dismiss playback error',
            ),
          ],
        ),
      ),
    );
  }
}
