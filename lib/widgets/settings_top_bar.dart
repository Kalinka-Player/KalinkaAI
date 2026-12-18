import 'package:flutter/material.dart';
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
/// Under a [PendingChangesScope] with changes staged, Revert and Apply come
/// ahead of the [action], named where the title leaves them room.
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
                                      titleWidth: _titleWidth(context),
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

  /// How wide the title sets on one line, for telling whether Revert and
  /// Apply have room for their names beside it.
  double _titleWidth(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(
        text: title,
        style: DefaultTextStyle.of(context).style
            .merge(KalinkaTextStyles.settingsPageTitle),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width.ceilToDouble();
    painter.dispose();
    return width;
  }
}

/// The title's line, shared with Revert and Apply: named while the title still
/// fits beside them, else the title keeps the room and they show glyphs only.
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

  @override
  Widget build(BuildContext context) {
    final pending = PendingChangesScope.of(context);
    final wide = nav.wide;
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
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
                // Keep the breadcrumb tappable when pending actions need a row.
                const backGap = 12.0;
                final actionWidth = action == null ? 0.0 : 48.0;
                final usable =
                    box.maxWidth - (wide ? 0 : 48 + backGap) - actionWidth;
                final buttons = pending == null ? 0.0 : 96.0;
                final nested =
                    nav.activeSubpage != null && title != nav.current.title;
                final titleSpace = !wide && nested ? 180 : 118;
                final actionGap = wide ? 12.0 : 0.0;
                final room = usable - 48 - browseToolbarStatusWidth - actionGap;
                final twoLines =
                    room - buttons < titleSpace * scale || scale > 1.5;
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
                      : _PageTitle(
                          title,
                          renderer: title == SettingsDestination.output.title
                              ? null
                              : renderer,
                        ),
                );
                final search = KalinkaRoundIconButton(
                  key: const ValueKey('settings-search'),
                  icon: Icons.search,
                  label: 'Search settings',
                  onPressed: () => nav.search(context),
                );
                final controls = <Widget>[
                  if (pending != null)
                    PendingChangesActions(
                      changes: pending,
                      labelled:
                          PendingChangesActions.labelledWidth(context) +
                              (twoLines ? 0 : 210 * scale) <
                          room,
                    ),
                  ?action,
                ];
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
                          const SizedBox(width: backGap),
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
                              if (!twoLines && controls.isNotEmpty) ...[
                                ...controls,
                                SizedBox(width: actionGap),
                              ],
                              search,
                              connectionIndicator,
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (twoLines && controls.isNotEmpty)
                      Wrap(alignment: WrapAlignment.end, children: controls),
                    if (nav.current == SettingsDestination.output &&
                        nav.activeSubpage != null &&
                        nav.rendererId != null &&
                        renderer != null)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          wide
                              ? 0
                              : settingsFrameInset - browseToolbarPadding.left,
                          6,
                          settingsFrameInset - browseToolbarPadding.right,
                          8,
                        ),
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
  const _PageTitle(this.title, {this.renderer});
  final String title;
  final String? renderer;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final style = KalinkaFonts.display(
        fontSize: box.maxWidth < 420 ? 23 : 30,
        fontWeight: FontWeight.w500,
        letterSpacing: -.6,
        height: 1.25,
        color: KalinkaColors.frost,
      );
      final heading = Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
      final name = renderer;
      if (name == null || name.isEmpty) return heading;

      // Reserve the entire title first. A renderer name can use spare room,
      // but must never push the title or toolbar onto another line.
      final scaler = MediaQuery.textScalerOf(context);
      final measure = TextPainter(
        text: TextSpan(text: title, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      const gap = 10.0;
      final fits =
          !measure.didExceedMaxLines &&
          measure.width + gap + scaler.scale(80) <= box.maxWidth;
      measure.dispose();
      if (!fits) return Tooltip(message: name, child: heading);

      return Row(
        children: [
          heading,
          const SizedBox(width: gap),
          Flexible(
            child: Tooltip(
              message: name,
              excludeFromSemantics: true,
              child: DefaultTextStyle(
                style: KalinkaTextStyles.trayRowSublabel.copyWith(fontSize: 15),
                child: Row(
                  key: const ValueKey('settings-renderer-label'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('('),
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Text(')'),
                  ],
                ),
              ),
            ),
          ),
        ],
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
      style: KalinkaFonts.sans(
        fontSize: 17,
        color: KalinkaColors.textSecondary,
      ),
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
              color: KalinkaColors.accentTint,
            ),
          ),
          Expanded(child: _PageTitle(title)),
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
            style: KalinkaFonts.sans(
              fontSize: 16,
              height: 1.25,
              color: KalinkaColors.textSecondary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 4),
        const Icon(
          Icons.keyboard_arrow_down_rounded,
          size: 20,
          color: KalinkaColors.accentTint,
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
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                menu,
                const SizedBox(height: 2),
                LayoutBuilder(
                  builder: (context, box) => Text(
                    title,
                    style: KalinkaFonts.display(
                      fontSize: (box.maxWidth / 10).clamp(20.0, 24.0),
                      fontWeight: FontWeight.w500,
                      letterSpacing: -.45,
                      height: 1.25,
                      color: KalinkaColors.frost,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
