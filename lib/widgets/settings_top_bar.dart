import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/connection_settings_provider.dart';
import '../providers/connection_state_provider.dart';
import '../theme/app_theme.dart';
import 'configuration_appearance.dart';
import 'slide_in_panel.dart';
import 'settings_navigation.dart';
import 'kalinka_back_button.dart';
import 'keyboard/app_keyboard_navigation.dart';
import 'pending_changes.dart';
import 'renderer_status.dart';
import 'search/browse_toolbar_metrics.dart';

/// Back to the previous page, the current page title and a connection dot.
/// Owns the top safe inset so the header background reaches the screen edge.
///
/// Revert and Apply share the title row when they fit. On narrow panes
/// they have a row of their own, leaving navigation in place.
class SettingsTopBar extends ConsumerWidget {
  final String title;

  /// At most one icon action.
  final Widget? action;

  /// Off where the page is left another way, such as the navigation rail.
  final bool showBack;
  final VoidCallback? onBack;
  final KeyboardEntryFocus entryFocus;

  const SettingsTopBar({
    super.key,
    required this.title,
    this.action,
    this.showBack = true,
    this.onBack,
    this.entryFocus = KeyboardEntryFocus.none,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppKeyboardRegion(
    area: AppKeyboardArea.toolbar,
    entryFocus: SettingsNavigation.maybeOf(context)?.wide == true
        ? KeyboardEntryFocus.none
        : entryFocus,
    child: _buildContent(context, ref),
  );

  Widget _buildContent(BuildContext context, WidgetRef ref) {
    final (color, label) = switch (ref.watch(connectionStateProvider)) {
      ConnectionStatus.connected => (
        KalinkaColors.statusOnline,
        'Server online',
      ),
      ConnectionStatus.connecting => (
        KalinkaColors.statusPending,
        'Connecting',
      ),
      ConnectionStatus.reconnecting => (
        KalinkaColors.statusPending,
        'Reconnecting',
      ),
      ConnectionStatus.offline => (
        KalinkaColors.statusOffline,
        'Server offline',
      ),
      ConnectionStatus.none => (KalinkaColors.textMuted, 'Not connected'),
    };
    final saved = ref.watch(connectionSettingsProvider.select((s) => s.name));
    final connectionLabel = saved.isEmpty || saved == 'Unknown'
        ? label
        : '$saved, $label';
    final connectionIndicator = Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        container: true,
        label: connectionLabel,
        excludeSemantics: true,
        child: SizedBox(
          width: browseToolbarStatusWidth,
          height: 48,
          child: Center(
            child: DecoratedBox(
              key: const ValueKey('settings-connection-status'),
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: const SizedBox.square(dimension: browseToolbarDotSize),
            ),
          ),
        ),
      ),
    );
    final nav = SettingsNavigation.maybeOf(context);
    if (nav != null) {
      return _WorkspaceBar(
        title: title,
        nav: nav,
        action: action,
        connectionIndicator: connectionIndicator,
        connectionLabel: connectionLabel,
        onBack: onBack ?? () => SlideInPanel.closeOf(context),
      );
    }
    final heading = Semantics(
      header: true,
      child: Text(title, style: KalinkaTextStyles.settingsPageTitle),
    );
    final pending = PendingChangesScope.of(context);
    return Material(
      color: KalinkaColors.surfaceBase,
      child: SafeArea(
        bottom: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kKalinkaTopBarHeight),
          child: Padding(
            padding: browseToolbarPadding,
            child: IconButtonTheme(
              data: IconButtonThemeData(style: settingsIconButtonStyle),
              child: Builder(
                builder: (context) {
                  // Large type gets the full panel width instead of a narrow
                  // column between Back, About and the status indicator.
                  final stacked =
                      MediaQuery.textScalerOf(context).scale(18) > 27;
                  final gutter = ConfigurationAppearance.gutter(context);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          if (showBack)
                            KalinkaBackButton(
                              key: const ValueKey('settings-back'),
                              onPressed:
                                  onBack ?? () => SlideInPanel.closeOf(context),
                            )
                          else
                            // The title on the content's gutter.
                            SizedBox(width: gutter - 14),
                          if (stacked)
                            Expanded(
                              child: pending == null
                                  ? const SizedBox.shrink()
                                  : _PendingRoom(
                                      pending: pending,
                                      titleWidth: 0,
                                    ),
                            )
                          else ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: pending == null
                                  ? heading
                                  : _PendingRoom(
                                      pending: pending,
                                      title: heading,
                                      titleWidth: _textWidth(
                                        context,
                                        title,
                                        KalinkaTextStyles.settingsPageTitle,
                                      ),
                                    ),
                            ),
                          ],
                          if (action != null) ...[
                            const SizedBox(width: 8),
                            action!,
                          ],
                          connectionIndicator,
                        ],
                      ),
                      if (stacked)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            gutter - browseToolbarPadding.left,
                            0,
                            gutter - browseToolbarPadding.right,
                            10,
                          ),
                          child: heading,
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

double _textWidth(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width.ceilToDouble();
  painter.dispose();
  return width;
}

/// Give Revert and Apply labels when they fit alongside the title or count.
class _PendingRoom extends StatelessWidget {
  final PendingChanges pending;

  /// Null where the title has a row of its own, at large text sizes.
  final Widget? title;
  final double titleWidth;

  const _PendingRoom({
    required this.pending,
    required this.titleWidth,
    this.title,
  });

  factory _PendingRoom.summary(BuildContext context, PendingChanges pending) {
    final style = KalinkaTextStyles.trayRowSublabel.copyWith(
      color: KalinkaColors.statusPending,
    );
    return _PendingRoom(
      pending: pending,
      title: Text(pending.summary, style: style),
      titleWidth: _textWidth(context, pending.summary, style),
    );
  }

  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final labelled =
          titleWidth +
              (title == null ? 0 : _gap) +
              PendingChangesActions.labelledWidth(context) <=
          constraints.maxWidth;
      final actions = PendingChangesActions(
        changes: pending,
        labelled: labelled,
      );
      return Row(
        children: [
          if (title case final title?) ...[
            Expanded(child: title),
            const SizedBox(width: _gap),
          ] else
            const Spacer(),
          actions,
        ],
      );
    },
  );
}

/// Native keyboard/tooltip behaviour, with the same 48dp target and focus ring
/// for Back, About and other settings icon actions.
final settingsIconButtonStyle = ButtonStyle(
  animationDuration: Duration.zero,
  minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
  padding: const WidgetStatePropertyAll(EdgeInsets.all(12)),
  foregroundColor: const WidgetStatePropertyAll(KalinkaColors.textPrimary),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  ),
  side: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.focused)
        ? const BorderSide(color: KalinkaColors.textPrimary, width: 2)
        : BorderSide.none,
  ),
  overlayColor: WidgetStateProperty.resolveWith(
    (states) => states.any({WidgetState.hovered, WidgetState.pressed}.contains)
        ? KalinkaColors.surfaceOverlay
        : null,
  ),
);

class _WorkspaceBar extends StatelessWidget {
  const _WorkspaceBar({
    required this.title,
    required this.nav,
    required this.action,
    required this.connectionIndicator,
    required this.connectionLabel,
    required this.onBack,
  });
  final SettingsNavigation nav;
  final String title, connectionLabel;
  final Widget? action;
  final Widget connectionIndicator;
  final VoidCallback onBack;

  static const _backGap = 12.0;
  static const _actionGap = 12.0;

  // Only the change actions may move. Keep About, Search and the status dot
  // in place as edits are made and reverted.
  double _inlineActionSpace(BuildContext context, double width, bool nested) {
    final trailing =
        kKalinkaPillTarget +
        browseToolbarStatusWidth +
        (action == null ? 0 : kKalinkaPillTarget);
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    if (nav.wide) {
      final heading = (nested ? 260 : 150) * scale;
      return width - trailing - _actionGap - heading;
    }
    final titleWidth = _textWidth(
      context,
      title,
      KalinkaTextStyles.settingsPageTitle,
    );
    final menu = math.max(118 * scale, titleWidth + 12);
    return width - kKalinkaPillTarget - _backGap - menu - trailing;
  }

  @override
  Widget build(BuildContext context) {
    final pending = PendingChangesScope.of(context);
    final wide = nav.wide;
    final inset = EdgeInsets.only(
      left: wide ? 0 : settingsFrameInset - browseToolbarPadding.left,
      right: settingsFrameInset - browseToolbarPadding.right,
    );
    return Material(
      color: KalinkaColors.background,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.only(
            left: wide ? settingsFrameInset : browseToolbarPadding.left,
            right: browseToolbarPadding.right,
          ),
          child: IconButtonTheme(
            data: IconButtonThemeData(style: settingsIconButtonStyle),
            child: LayoutBuilder(
              builder: (context, box) {
                final nested =
                    nav.activeSubpage != null && title != nav.current.title;
                final actionRoom = pending == null
                    ? 0.0
                    : _inlineActionSpace(context, box.maxWidth, nested);
                final inline = actionRoom >= 2 * kKalinkaPillTarget;
                final labelled =
                    inline &&
                    PendingChangesActions.labelledWidth(context) <= actionRoom;
                final renderer = nav.rendererName;
                final heading = Semantics(
                  header: true,
                  child: !wide
                      ? _Breadcrumbs(
                          nav: nav,
                          title: title,
                          label: connectionLabel,
                        )
                      : nested
                      ? _SectionHeading(nav: nav, title: title)
                      : _PageTitle(title),
                );
                final search = KalinkaRoundIconButton(
                  key: const ValueKey('settings-search'),
                  icon: Icons.search,
                  label: 'Search settings',
                  onPressed: () => nav.search(context),
                );
                // A long heading can increase the
                // bar height. Keep both sets of buttons on the catalogue row.
                final height = browseToolbarHeight(
                  context,
                  compactTitle: !wide,
                );
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!wide) ...[
                          SizedBox(
                            height: height,
                            child: Center(
                              child: KalinkaBackButton(
                                key: const ValueKey('settings-back'),
                                onPressed: onBack,
                              ),
                            ),
                          ),
                          const SizedBox(width: _backGap),
                        ],
                        Expanded(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(minHeight: height),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: heading,
                            ),
                          ),
                        ),
                        SizedBox(
                          height: height,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (pending != null && inline) ...[
                                PendingChangesActions(
                                  changes: pending,
                                  labelled: labelled,
                                ),
                                if (wide) const SizedBox(width: _actionGap),
                              ],
                              ?action,
                              search,
                              connectionIndicator,
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (pending != null && !inline)
                      Padding(
                        padding: inset,
                        child: _PendingRoom.summary(context, pending),
                      ),
                    if ((nav.current == SettingsDestination.conversion ||
                            nav.current == SettingsDestination.output &&
                                nav.activeSubpage != null) &&
                        nav.rendererId != null &&
                        renderer != null)
                      Padding(
                        padding: inset.copyWith(top: 6, bottom: 8),
                        child: RendererIndicator(
                          key: const ValueKey('settings-renderer-label'),
                          rendererId: nav.rendererId!,
                          name: renderer,
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _PageTitle extends StatelessWidget {
  const _PageTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      return Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: KalinkaFonts.display(
          fontSize: box.maxWidth < 420 ? 23 : 30,
          fontWeight: FontWeight.w500,
          letterSpacing: -.6,
          height: 1.25,
          color: KalinkaColors.frost,
        ),
      );
    },
  );
}

/// The wide header links back to the main page of the selected section.
class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.nav, required this.title});
  final SettingsNavigation nav;
  final String title;
  @override
  Widget build(BuildContext context) {
    final parent = nav.current.title;
    final label = Text(
      parent,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: KalinkaTextStyles.settingsDescription,
    );
    return LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: box.maxWidth * .42,
              minHeight: 48,
            ),
            child: InkWell(
              hoverDuration: Duration.zero,
              key: const ValueKey('settings-parent'),
              borderRadius: BorderRadius.circular(8),
              mouseCursor: SystemMouseCursors.click,
              onTap: () => nav.onSelect(nav.current),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Align(
                  widthFactor: 1,
                  alignment: Alignment.centerLeft,
                  child: label,
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 5),
            child: Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: KalinkaColors.textSecondary,
            ),
          ),
          Expanded(
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: KalinkaTextStyles.settingsHeading,
            ),
          ),
        ],
      ),
    );
  }
}

class _Breadcrumbs extends StatelessWidget {
  const _Breadcrumbs({
    required this.nav,
    required this.title,
    required this.label,
  });
  final SettingsNavigation nav;
  final String title, label;

  @override
  Widget build(BuildContext context) {
    final parent = nav.current.title == title ? 'Settings' : nav.current.title;
    final trail = [
      if (parent != 'Settings') 'Settings',
      parent,
      title,
    ].join(' › ');
    final menu = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            parent,
            style: KalinkaTextStyles.trayRowSublabel.copyWith(height: 1.2),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 4),
        const Icon(
          Icons.keyboard_arrow_down_rounded,
          size: 16,
          color: KalinkaColors.textSecondary,
        ),
      ],
    );
    return Tooltip(
      message: '$trail, open settings menu',
      child: InkWell(
        hoverDuration: Duration.zero,
        key: const ValueKey('settings-sections'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => nav.showSections(
          context,
          nav.rendererName == null ? label : '${nav.rendererName} · $label',
        ),
        mouseCursor: SystemMouseCursors.click,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                menu,
                Text(
                  title,
                  style: KalinkaTextStyles.settingsPageTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
