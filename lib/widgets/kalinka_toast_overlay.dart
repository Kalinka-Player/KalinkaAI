import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/toast_provider.dart';
import '../theme/app_theme.dart';
import '../utils/click_cursor.dart';
import 'tap_highlight.dart';
import 'keyboard/app_keyboard_navigation.dart';
import 'mini_player.dart' show kMiniPlayerHideDuration;

/// Height of the MiniPlayer (not including SafeArea bottom inset).
const double kMiniPlayerHeight = 72.0;

/// Shared width cap for notifications in either pane or a single-pane window,
/// and for the escalation card under them.
const double kToastMaxWidth = 340;

/// Room between a tablet pane's right edge and its notifications.
const double kToastTabletGutter = 20;

// The last measured height and what it was measured for; the styles are
// constants, so the text scale and direction are all that can change it.
TextScaler? _miniPlayerHeightScaler;
TextDirection? _miniPlayerHeightDirection;
double? _miniPlayerHeight;
bool _miniPlayerFontsHeard = false;

/// Keep both metadata lines readable at the system text size. The shell and
/// queue reserve the same measured height as the bar, excluding safe insets.
double kalinkaMiniPlayerHeight(BuildContext context) {
  final textScaler = MediaQuery.textScalerOf(context);
  final textDirection = Directionality.of(context);
  if (!_miniPlayerFontsHeard) {
    _miniPlayerFontsHeard = true;
    // Fonts that arrive later, as web fonts do, measure differently.
    PaintingBinding.instance.systemFonts.addListener(
      () => _miniPlayerHeight = null,
    );
  }
  final cached = _miniPlayerHeight;
  if (cached != null &&
      textScaler == _miniPlayerHeightScaler &&
      textDirection == _miniPlayerHeightDirection) {
    return cached;
  }
  var textHeight = 0.0;
  for (final style in [
    KalinkaTextStyles.miniPlayerTitle,
    KalinkaTextStyles.miniPlayerArtist,
  ]) {
    final painter = TextPainter(
      text: TextSpan(text: 'Ag', style: style),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    textHeight += painter.height;
    painter.dispose();
  }
  _miniPlayerHeightScaler = textScaler;
  _miniPlayerHeightDirection = textDirection;
  return _miniPlayerHeight = (textHeight + 28).clamp(
    kMiniPlayerHeight,
    double.infinity,
  );
}

/// Which toasts an overlay is responsible for. The tablet layout mounts two —
/// one per half — so an answer appears where its question was asked; the phone
/// mounts one that takes everything.
enum ToastScope {
  /// Every toast (phone).
  all,

  /// Only toasts not raised inside a panel (tablet, over browsing).
  window,

  /// Only toasts raised inside a panel (tablet, over the player's pane).
  panel,
}

/// Overlay that renders themed toast notifications above the bottom dock.
///
/// On phone: toasts stack upward from just above the bottom bar, cleared by
/// [bottomOffset] (the height of whatever docks at the bottom — the mini
/// player + search pill on the main screen, or the composer on the search
/// screen). On tablet (isTablet: true): toasts appear at bottom-right of
/// whichever half [scope] assigns them to.
/// Cards are right-aligned and capped at [kToastMaxWidth], shrinking only
/// when the pane cannot fit that width plus its horizontal padding.
///
/// Taps go through to whatever is under a toast, except on a toast with an
/// action: its card takes them.
class KalinkaToastOverlay extends ConsumerWidget {
  final bool isTablet;

  /// Space to leave below the toasts on phone so they clear the bottom dock.
  final double bottomOffset;

  /// Which toasts this overlay draws; see [ToastScope].
  final ToastScope scope;

  const KalinkaToastOverlay({
    super.key,
    this.isTablet = false,
    this.bottomOffset = kMiniPlayerHeight,
    this.scope = ToastScope.all,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toasts = ref.watch(toastProvider).where(_mine).toList();
    if (toasts.isEmpty) return const SizedBox.shrink();

    final bottomInset = MediaQuery.of(context).padding.bottom;
    final bottomPadding = isTablet ? 0.0 : bottomOffset + bottomInset + 8.0;
    // A leaving toast's action is gone already, so a second tap can't rerun it.
    Widget card(ToastEntry toast) => IgnorePointer(
      ignoring: toast.action == null || toast.dismissing,
      child: _ToastCard(
        entry: toast,
        onDismiss: () => ref.read(toastProvider.notifier).dismiss(toast.id),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) => ConstrainedBox(
        constraints: BoxConstraints(
          // Hosts supply the space above their bottom dock. Standalone
          // overlays also stay within the screen's safe height.
          maxHeight: constraints.hasBoundedHeight
              ? constraints.maxHeight
              : MediaQuery.sizeOf(context).height -
                    MediaQuery.paddingOf(context).top -
                    8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final toast in toasts.reversed)
              Flexible(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    isTablet ? 0 : 16,
                    0,
                    isTablet ? 0 : 16,
                    4,
                  ),
                  child: SizedBox(
                    width: kToastMaxWidth,
                    // Queue activity keeps its content-sized pill within the cap.
                    child: toast.compact
                        ? Align(
                            alignment: Alignment.centerRight,
                            heightFactor: 1,
                            child: card(toast),
                          )
                        : card(toast),
                  ),
                ),
              ),
            SizedBox(height: bottomPadding),
          ],
        ),
      ),
    );
  }

  bool _mine(ToastEntry entry) => switch (scope) {
    ToastScope.all => true,
    ToastScope.window => !entry.inPanel,
    ToastScope.panel => entry.inPanel,
  };
}

/// Paints window-scoped toasts over [child], which is the whole app.
///
/// Belongs in [MaterialApp.builder], outside the navigator: mounted on a
/// screen it would be painted under every route covering that screen, and
/// those routes are where most toasts are raised from.
///
/// The tablet layout's panel-scoped overlay stays inside that panel, whose
/// bounds are the point of it and are unknown from here.
class KalinkaToastHost extends ConsumerWidget {
  final Widget child;

  const KalinkaToastHost({super.key, required this.child});

  // The Material is what the text takes its style from; without one in scope
  // MaterialApp's debug fallback strikes a yellow double underline through it.
  // A transparent one takes no taps of its own.
  static Widget _layer(Widget overlay) =>
      Material(type: MaterialType.transparency, child: overlay);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ToastClearance(
      inset: ref.watch(toastBottomInsetProvider),
      builder: (context, docked) => _build(
        context,
        ref,
        math.max(docked, MediaQuery.viewInsetsOf(context).bottom),
      ),
    );
  }

  Widget _build(BuildContext context, WidgetRef ref, double inset) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // The shell keeps clear of side insets; so do its panes.
        final padding = MediaQuery.paddingOf(context);
        final shellWidth = constraints.maxWidth - padding.horizontal;
        final isTablet = kalinkaSplitLayout(
          shellWidth,
          textScaler: MediaQuery.textScalerOf(context),
        );
        final rail = kalinkaNavigationRailWidth(
          shellWidth,
          windowHeight: MediaQuery.sizeOf(context).height,
          textScaler: MediaQuery.textScalerOf(context),
        );
        return Stack(
          children: [
            child,
            if (isTablet)
              // Bottom-right of browsing, which ends where the player's pane
              // begins.
              Positioned(
                top: padding.top + 8,
                right:
                    padding.right +
                    kalinkaPlayerPaneWidth(shellWidth) +
                    1 +
                    kToastTabletGutter,
                bottom: inset,
                child: _layer(
                  const SizedBox(
                    width: kToastMaxWidth,
                    child: KalinkaToastOverlay(
                      isTablet: true,
                      scope: ToastScope.window,
                    ),
                  ),
                ),
              )
            else
              ValueListenableBuilder(
                valueListenable: ref.watch(shellKeyboardNavigationProvider),
                builder: (context, mode, layer) => Positioned(
                  top: padding.top + 8,
                  left: rail > 0
                      ? padding.left +
                            mode.visibleWidth(
                              rail,
                              MediaQuery.textScalerOf(context),
                            )
                      : 0.0,
                  right: 0,
                  bottom: 0,
                  child: layer!,
                ),
                child: _layer(KalinkaToastOverlay(bottomOffset: inset)),
              ),
          ],
        );
      },
    );
  }
}

/// Follows [inset], the room toasts leave under them: up at once, so a toast
/// never covers chrome that appears, and down at the pace docked chrome
/// slides away, so it never sits on chrome that is leaving.
class ToastClearance extends StatefulWidget {
  final double inset;
  final Widget Function(BuildContext context, double inset) builder;

  const ToastClearance({super.key, required this.inset, required this.builder});

  @override
  State<ToastClearance> createState() => _ToastClearanceState();
}

class _ToastClearanceState extends State<ToastClearance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: kMiniPlayerHideDuration,
  );
  late Animation<double> _inset = AlwaysStoppedAnimation(widget.inset);

  @override
  void didUpdateWidget(ToastClearance old) {
    super.didUpdateWidget(old);
    final to = widget.inset;
    if (to == old.inset) return;
    final from = _inset.value;
    if (to >= from || MediaQuery.disableAnimationsOf(context)) {
      _ctrl.stop();
      _inset = AlwaysStoppedAnimation(to);
    } else {
      _inset = _ctrl.drive(
        Tween(
          begin: from,
          end: to,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
      );
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _ctrl,
    builder: (context, _) => widget.builder(context, _inset.value),
  );
}

// ─────────────────────────────────────────────────────────────────────────────

class _ToastCard extends StatefulWidget {
  final ToastEntry entry;

  /// Called once the entry's action has run.
  final VoidCallback onDismiss;

  const _ToastCard({required this.entry, required this.onDismiss});

  @override
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    );
    _opacity = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.4),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOut));

    // Enter animation
    _ctrl.forward();
  }

  @override
  void didUpdateWidget(_ToastCard old) {
    super.didUpdateWidget(old);
    // Trigger exit animation when the provider marks this entry as dismissing
    if (widget.entry.dismissing && !old.entry.dismissing) {
      _ctrl.reverse();
      return;
    }
    // If dismissing gets canceled (e.g. aggregated toast updated), show again.
    if (!widget.entry.dismissing && old.entry.dismissing) {
      _ctrl.forward();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isError = widget.entry.isError;
    final action = widget.entry.action;
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(
        position: _slide,
        child: Container(
          decoration: BoxDecoration(
            color: isError
                ? KalinkaColors.actionDeleteSurface
                : KalinkaColors.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isError
                  ? KalinkaColors.actionDelete
                  : KalinkaColors.borderDefault,
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 22,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // The action must not squeeze enlarged messages into a narrow
              // column. Keep it below the message when they need more room.
              final stackAction =
                  action != null &&
                  constraints.maxWidth <
                      MediaQuery.textScalerOf(context).scale(240);
              final button = action == null
                  ? null
                  : _ToastActionButton(
                      label: action.label,
                      onPressed: () {
                        action.onPressed();
                        widget.onDismiss();
                      },
                    );
              final message = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.entry.isLoading)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          KalinkaColors.accentTint,
                        ),
                      ),
                    )
                  else if (isError)
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 18,
                      color: KalinkaColors.actionDeleteLight,
                    )
                  else
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: KalinkaColors.statusOnline,
                      ),
                    ),
                  const SizedBox(width: 12),
                  // Message
                  Flexible(
                    child: SingleChildScrollView(
                      primary: false,
                      child: Text(
                        // Keep the explanation readable even when the available
                        // height requires scrolling; the action stays outside it.
                        widget.entry.message,
                        style: KalinkaTextStyles.toastText,
                      ),
                    ),
                  ),
                  if (button != null && !stackAction) ...[
                    const SizedBox(width: 6),
                    button,
                  ],
                ],
              );
              if (!stackAction) return message;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Flexible(child: message),
                  const SizedBox(height: 6),
                  button!,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Neutral text button: the toast says what went wrong, this is where to go.
class _ToastActionButton extends StatelessWidget {
  final String label;
  final VoidCallback onPressed;

  const _ToastActionButton({required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onPressed,
        mouseCursor: clickCursor(interactive: true),
        overlayColor: kalinkaOverlay,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            label,
            style: KalinkaTextStyles.toastText.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
