import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/settings_destination.dart';
import '../providers/box_control_provider.dart';
import '../providers/plugin_issues_provider.dart';
import '../providers/renderer_preview_provider.dart';
import '../providers/renderer_provider.dart';
import '../providers/renderer_settings_provider.dart';
import '../providers/server_info_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/settings_updates_provider.dart';
import '../providers/supervisor_api.dart';
import '../theme/app_theme.dart';
import 'settings_search.dart';
import 'settings_search_anchor.dart';
import 'kalinka_back_button.dart';
import 'kalinka_bottom_sheet.dart';
import 'overlay_card.dart' show OverlayCloseButton;
import 'keyboard/app_keyboard_navigation.dart';
import 'keyboard/ink_focus_outline.dart';
import 'search/browse_toolbar_metrics.dart';
import 'plugin_issue_mark.dart';
import 'settings_update_badge.dart';
import 'slide_in_panel.dart';

export '../data_model/settings_destination.dart';

/// Line up the outside of the cards with the status dot and mirror its
/// inset under Back. Scroll views themselves still span the whole pane.
final settingsFrameInset =
    browseToolbarPadding.right +
    (browseToolbarStatusWidth - browseToolbarDotSize) / 2;

/// A page supplied by the active section. The editor owns availability,
/// selection and any guard needed before switching between its pages.
class SettingsSubpage {
  const SettingsSubpage(
    this.id,
    this.title, {
    required this.active,
    required this.open,
    this.issue,
  });
  final String id, title;
  final PluginIssue? issue;
  final bool active;
  final VoidCallback? open;
}

typedef SettingsSelection = void Function(
  SettingsDestination section, {
  SettingsSearchResult? result,
});

/// The same choices feed Overview, the persistent list and the compact menu.
/// Each editor still owns its route stack and its pending-change guard.
class SettingsWorkspace extends ConsumerWidget {
  const SettingsWorkspace({
    super.key,
    required this.current,
    this.subpages = const [],
    required this.onSelect,
    required this.child,
    this.rendererOnly = false,
    this.rendererName,
    this.rendererId,
    this.searchResult,
  });

  final SettingsDestination current;
  final List<SettingsSubpage> subpages;
  final SettingsSelection onSelect;
  final String? rendererId;
  final SettingsSearchResult? searchResult;
  final Widget child;
  final bool rendererOnly;
  final String? rendererName;

  /// Whether the server converts tracks for the output these settings show.
  bool _converts(WidgetRef ref) {
    final id = rendererId ?? ref.watch(configurableRendererProvider);
    if (id == null) return false;
    final preview = rendererPreviewProvider(id);
    if (rendererId != null) {
      final editor = ref.watch(rendererSettingsProvider(id));
      if (editor.loaded) return editor.conversion != null;
      // Settings underneath may have read it already.
      if (!ref.read(preview.exists)) {
        return current == SettingsDestination.conversion;
      }
    }
    return ref.watch(preview).value?.conversion != null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = rendererOnly
        ? (sources: 0, devices: 0, system: false, app: false)
        : ref.watch(settingsUpdatesProvider);
    final issues = rendererOnly
        ? (sources: null, devices: null)
        : ref.watch(pluginIssueSummaryProvider);
    final sections = rendererOnly
        ? null
        : ref.watch(configurationSectionsProvider);
    bool available(SettingsDestination item) {
      if (item == SettingsDestination.conversion) return _converts(ref);
      if (sections == null) return item == SettingsDestination.output;
      return switch (item) {
        SettingsDestination.queue => sections.queue.isNotEmpty,
        SettingsDestination.output =>
          rendererName != null ||
              ref.watch(rendererListProvider.select((s) => s.supported)),
        SettingsDestination.network =>
          ref.watch(supervisorApiProvider) != null &&
              ref.watch(boxControlProvider).value != null,
        SettingsDestination.drives =>
          sections.storage.isNotEmpty ||
              ref.watch(storageDevicesSupportedProvider),
        _ => true,
      };
    }

    final entries = SettingsDestination.values.where(available).toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final width =
            constraints.maxWidth - MediaQuery.paddingOf(context).horizontal;
        final rail = (width * .245).clamp(184.0, 232.0) * math.max(1.0, scale);
        final beside =
            width >= math.max(642, rail + 425 * scale) &&
            constraints.maxHeight >= 540;
        return SettingsNavigation(
          current: current,
          subpages: subpages,
          entries: entries,
          updates: update,
          issues: issues,
          onSelect: onSelect,
          sidebarWidth: beside ? rail : 0,
          rendererName: rendererName,
          rendererId: rendererId,
          searchResult: searchResult,
          child: child,
        );
      },
    );
  }
}

class SettingsNavigation extends InheritedWidget {
  const SettingsNavigation({
    super.key,
    required this.current,
    this.subpages = const [],
    required this.entries,
    required this.updates,
    required this.issues,
    required this.onSelect,
    required this.sidebarWidth,
    required this.rendererName,
    this.rendererId,
    this.searchResult,
    required super.child,
  });
  final SettingsDestination current;
  final List<SettingsSubpage> subpages;
  final List<SettingsDestination> entries;
  final SettingsUpdates updates;
  final PluginIssueSummary issues;
  final SettingsSelection onSelect;
  final String? rendererId;
  final SettingsSearchResult? searchResult;
  final double sidebarWidth;
  final String? rendererName;
  bool get wide => sidebarWidth > 0;

  /// Leave room for six rows of Overview tiles on the 1024 × 600 display.
  bool shortLayout(BuildContext context) =>
      wide && MediaQuery.sizeOf(context).height <= 620;

  // Standalone output settings have only the output's own destinations.
  bool get hasServerSettings => entries.contains(SettingsDestination.server);
  SettingsSubpage? get activeSubpage =>
      subpages.where((page) => page.active).firstOrNull;

  Future<void> showSections(BuildContext context, String status) async {
    final open = await showKalinkaBottomSheet<VoidCallback>(
      context: context,
      dialogMaxWidth: 480,
      mayFillScreen: true,
      contentBuilder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 10, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Settings',
                      style: KalinkaFonts.display(
                        fontSize: 28,
                        fontWeight: FontWeight.w500,
                        color: KalinkaColors.frost,
                      ),
                    ),
                  ),
                ),
                OverlayCloseButton(
                  onTap: () => Navigator.pop(sheetContext),
                  label: 'Close',
                ),
              ],
            ),
          ),
          Flexible(
            child: _NavigationList(nav: this, sheetStatus: status),
          ),
        ],
      ),
    );
    if (context.mounted) open?.call();
  }

  static SettingsNavigation? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsNavigation>();

  String? updateFor(SettingsDestination item) {
    if (item == SettingsDestination.server) {
      if (updates.app && updates.system) return 'Updates available';
      if (updates.app) return 'App update available';
      if (updates.system) return 'System update available';
    }
    final count = switch (item) {
      SettingsDestination.sources => updates.sources,
      SettingsDestination.devices => updates.devices,
      _ => 0,
    };
    return count == 0
        ? null
        : '$count ${count == 1 ? 'update' : 'updates'} available';
  }

  PluginIssue? issueFor(SettingsDestination item) => switch (item) {
    SettingsDestination.sources => issues.sources,
    SettingsDestination.devices => issues.devices,
    _ => null,
  };

  String detailFor(SettingsDestination item) {
    final notes = [?issueFor(item)?.description, ?updateFor(item)];
    return notes.isEmpty ? item.detail : notes.join(' · ');
  }

  Future<void> search(BuildContext context) async {
    final dest = await showKalinkaBottomSheet<SettingsSearchResult>(
      context: context,
      dialogMaxWidth: 480,
      mayFillScreen: true,
      contentBuilder: (context) =>
          SettingsSearch(entries: entries, rendererId: rendererId),
    );
    if (context.mounted && dest != null) {
      onSelect(dest.section, result: dest);
    }
  }

  @override
  bool updateShouldNotify(SettingsNavigation oldWidget) =>
      current != oldWidget.current ||
      !listEquals(subpages, oldWidget.subpages) ||
      sidebarWidth != oldWidget.sidebarWidth ||
      updates != oldWidget.updates ||
      issues != oldWidget.issues ||
      rendererName != oldWidget.rendererName ||
      onSelect != oldWidget.onSelect ||
      rendererId != oldWidget.rendererId ||
      searchResult != oldWidget.searchResult ||
      !listEquals(entries, oldWidget.entries);
}

/// Keep the content in the same element when a resize swaps the sidebar for
/// breadcrumbs. It may own a text field, focus or an unapplied DSP draft.
class SettingsPane extends StatelessWidget {
  const SettingsPane({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final nav = SettingsNavigation.maybeOf(context);
    if (nav == null) return child;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
            nav.search(context),
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
            nav.search(context),
      },
      child: Material(
        color: KalinkaColors.background,
        child: SafeArea(
          top: false,
          bottom: false,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: nav.sidebarWidth,
                child: nav.wide
                    ? RepaintBoundary(child: _Sidebar(nav: nav))
                    : null,
              ),
              Expanded(
                child: SettingsSearchScope(
                  result: nav.searchResult,
                  child: child,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.nav});
  final SettingsNavigation nav;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      key: const ValueKey('settings-sidebar'),
      decoration: const BoxDecoration(
        border: Border(right: BorderSide(color: KalinkaColors.borderDefault)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SafeArea(
            bottom: false,
            child: SizedBox(
              height: browseToolbarHeight(context, compactTitle: false),
              child: AppKeyboardRegion(
                area: AppKeyboardArea.toolbar,
                entryFocus: nav.rendererName == null
                    ? KeyboardEntryFocus.none
                    : KeyboardEntryFocus.scope,
                child: Row(
                  children: [
                    SizedBox(width: browseToolbarPadding.left),
                    KalinkaBackButton(
                      key: const ValueKey('settings-back'),
                      onPressed: () => SlideInPanel.closeOf(context),
                    ),
                    const SizedBox(width: browseToolbarTitleGap),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          'Settings',
                          style: KalinkaFonts.display(
                            color: KalinkaColors.frost,
                            fontSize: nav.sidebarWidth < 200 ? 23 : 26,
                            fontWeight: FontWeight.w500,
                            height: 1.2,
                            letterSpacing: -.5,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: AppKeyboardRegion(
              area: AppKeyboardArea.sidebar,
              child: SafeArea(top: false, child: _NavigationList(nav: nav)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Both the rail and the sheet follow the same hierarchy. Only the active
/// destination contributes children, so switching parents collapses the old one.
class _NavigationList extends StatefulWidget {
  const _NavigationList({required this.nav, this.sheetStatus});
  final SettingsNavigation nav;
  final String? sheetStatus;
  @override
  State<_NavigationList> createState() => _NavigationListState();
}

class _NavigationListState extends State<_NavigationList> {
  final _rows = <String, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _showSelected();
  }

  @override
  void didUpdateWidget(_NavigationList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.nav.current != widget.nav.current ||
        oldWidget.nav.activeSubpage?.id != widget.nav.activeSubpage?.id) {
      _showSelected();
    }
  }

  void _showSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final nav = widget.nav;
      final target =
          _rows[nav.activeSubpage?.id ?? nav.current.name]?.currentContext;
      if (target == null) return;
      // Keep the list still when the selected entry is already in view.
      final scrollable = Scrollable.of(target);
      final viewport = scrollable.context.findRenderObject()! as RenderBox;
      final row = target.findRenderObject()! as RenderBox;
      final y = row.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (y < 0 || y + row.size.height > viewport.size.height) {
        scrollable.position.ensureVisible(row, alignment: .45);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final nav = widget.nav;
    final sheet = widget.sheetStatus != null;
    final compact = MediaQuery.sizeOf(context).height <= 700;
    // Keep both groups in view on a 1024 × 600 display.
    final shortRail = !sheet && nav.shortLayout(context);
    final current = nav.activeSubpage;
    Widget row(
      String id,
      String title,
      VoidCallback? open, {
      required bool selected,
      bool expanded = false,
      bool nested = false,
      String? note,
      PluginIssue? issue,
    }) {
      void select() {
        if (sheet) {
          Navigator.pop(context, open);
        } else {
          open?.call();
        }
      }

      return Padding(
        key: _rows.putIfAbsent(id, GlobalKey.new),
        padding: EdgeInsets.only(left: nested ? 20 : 0),
        child: _NavItem(
          id: id,
          title: title,
          selected: selected,
          expanded: expanded,
          sheet: sheet,
          dense: shortRail && nav.entries.length > 10,
          nested: nested,
          note: note,
          issue: issue,
          onTap: open == null ? null : select,
        ),
      );
    }

    final backEdge =
        browseToolbarPadding.left +
        (kMinInteractiveDimension - kKalinkaPillHeight) / 2;
    return SingleChildScrollView(
      primary: false,
      padding: shortRail
          ? EdgeInsets.fromLTRB(backEdge, 4, 12, 4)
          : EdgeInsets.fromLTRB(
              sheet ? 20 : backEdge,
              compact ? 8 : 16,
              12,
              16,
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, item) in nav.entries.indexed) ...[
            if (nav.hasServerSettings &&
                item.group.isNotEmpty &&
                (index == 0 || nav.entries[index - 1].group != item.group))
              Padding(
                padding: shortRail
                    ? const EdgeInsets.only(top: 8, bottom: 2)
                    : EdgeInsets.only(top: compact ? 12 : 24, bottom: 6),
                child: Text(
                  item.group.toUpperCase(),
                  style: KalinkaTextStyles.sectionHeaderMuted,
                ),
              ),
            row(
              item.name,
              item.title,
              () => nav.onSelect(item),
              selected: item == nav.current && current == null,
              expanded: item == nav.current && nav.subpages.isNotEmpty,
              note: nav.updateFor(item),
              // Once unfolded, the plugins below carry their own marks.
              issue: item == nav.current && nav.subpages.isNotEmpty
                  ? null
                  : nav.issueFor(item),
            ),
            if (item == nav.current)
              for (final page in nav.subpages)
                row(
                  page.id,
                  page.title,
                  page.open,
                  selected: page.active,
                  issue: page.issue,
                  nested: true,
                ),
          ],
          if (widget.sheetStatus case final status?)
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: Text(status, style: KalinkaTextStyles.trayRowSublabel),
            ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.id,
    required this.title,
    required this.selected,
    required this.expanded,
    required this.nested,
    required this.dense,
    required this.sheet,
    required this.onTap,
    this.note,
    this.issue,
  });
  final String id, title;
  final bool selected, expanded, nested, dense, sheet;
  final String? note;
  final PluginIssue? issue;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(8));
    final label = [
      title,
      if (issue case final issue?) nested ? issue.label : issue.description,
      ?note,
    ].join(', ');
    final accent = selected
        ? KalinkaColors.accentTint
        : KalinkaColors.textPrimary;
    final color = onTap == null ? KalinkaColors.textMuted : accent;
    return Semantics(
      container: true,
      selected: selected,
      button: true,
      enabled: onTap != null,
      expanded: expanded ? true : null,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        // Passing over the menu should light the row without opening an
        // overlay at every stop. Hold still for the update details.
        waitDuration: const Duration(milliseconds: 500),
        message: label,
        child: Material(
          color: selected ? KalinkaColors.accentSubtle : Colors.transparent,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            hoverDuration: Duration.zero,
            key: ValueKey('settings-nav-$id'),
            mouseCursor: onTap == null
                ? SystemMouseCursors.basic
                : SystemMouseCursors.click,
            hoverColor: KalinkaColors.surfaceOverlay,
            focusColor: Colors.transparent,
            onTap: onTap,
            child: Container(
              constraints: BoxConstraints(minHeight: dense ? 44 : 48),
              // Draw the marker over the outline when the selected row has focus.
              foregroundDecoration: selected
                  ? const BoxDecoration(
                      borderRadius: radius,
                      border: Border(
                        left: BorderSide(
                          width: 3,
                          color: KalinkaColors.accentTint,
                        ),
                      ),
                    )
                  : null,
              child: InkFocusOutline(
                shape: const RoundedRectangleBorder(borderRadius: radius),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    sheet ? (nested ? 12 : 4) : 16,
                    8,
                    8,
                    8,
                  ),
                  child: Row(
                    children: [
                      Flexible(
                        fit: sheet ? FlexFit.tight : FlexFit.loose,
                        child: SettingsUpdateBadge(
                          visible: note != null,
                          dotKey: ValueKey('settings-update-$id'),
                          child: Text(
                            title,
                            style: KalinkaFonts.sans(
                              fontSize: sheet ? 16 : 15,
                              fontWeight: selected
                                  ? FontWeight.w500
                                  : FontWeight.w400,
                              color: color,
                            ),
                          ),
                        ),
                      ),
                      if (issue case final issue?) ...[
                        // Clear the update dot, which overhangs the title.
                        SizedBox(width: note == null ? 6 : 12),
                        PluginIssueMark(
                          issue,
                          key: ValueKey('settings-issue-$id'),
                        ),
                      ],
                      if (expanded || sheet) ...[
                        const SizedBox(width: 6),
                        Icon(
                          expanded
                              ? Icons.keyboard_arrow_down_rounded
                              : selected
                              ? Icons.check_rounded
                              : Icons.chevron_right_rounded,
                          size: sheet ? 22 : 18,
                          // Only the sheet's check for the current page is in
                          // berry: an arrow is neutral, as across the app.
                          color: onTap == null
                              ? KalinkaColors.textMuted
                              : sheet && selected && !expanded
                              ? KalinkaColors.accentTint
                              : KalinkaColors.textSecondary,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsOverview extends ConsumerWidget {
  const SettingsOverview({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = SettingsNavigation.maybeOf(context)!;
    final active = ref.watch(
      rendererListProvider.select((s) => s.active?.friendlyName),
    );
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final control = ref.watch(supervisorApiProvider) == null
        ? null
        : ref.watch(boxControlProvider).value;
    final groups = nav.entries
        .map((e) => e.group)
        .where((g) => g.isNotEmpty)
        .toSet();
    final compact = nav.shortLayout(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        settingsFrameInset,
        compact ? 14 : 20,
        settingsFrameInset,
        32,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // Base the layout on the room left by both rails and the player.
          final paired = box.maxWidth >= 310 * scale;
          final gap = compact || box.maxWidth < 590 * scale ? 10.0 : 12.0;
          final narrowPair = (box.maxWidth - gap) / 2 < 260 * scale;

          Widget tile(SettingsDestination item, {bool stacked = false}) =>
              _OverviewTile(
                item: item,
                stacked: stacked,
                detail: switch (item) {
                  SettingsDestination.output when active != null => active,
                  SettingsDestination.power
                      when control?.offers(BoxAction.powerOff) != true =>
                    control?.offers(BoxAction.reboot) == true
                        ? 'Restart Kalinka or the streamer'
                        : 'Restart the player software',
                  _ => nav.detailFor(item),
                },
              );

          Widget section(String group) {
            final items = nav.entries.where((e) => e.group == group).toList();
            // Lead with a full-width tile for odd counts so the final row
            // is always complete, even as device capabilities change.
            final singles = paired ? items.length % 2 : items.length;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: gap,
              children: [
                Semantics(
                  header: true,
                  child: Text(group, style: KalinkaTextStyles.settingsHeading),
                ),
                for (final item in items.take(singles)) tile(item),
                for (var i = singles; i < items.length; i += 2)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: gap,
                      children: [
                        Expanded(child: tile(items[i], stacked: narrowPair)),
                        Expanded(
                          child: tile(items[i + 1], stacked: narrowPair),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: compact ? 22 : 28,
            children: [for (final group in groups) section(group)],
          );
        },
      ),
    );
  }
}

class _OverviewTile extends StatelessWidget {
  const _OverviewTile({
    required this.item,
    required this.stacked,
    required this.detail,
  });
  final SettingsDestination item;
  final String detail;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final nav = SettingsNavigation.maybeOf(context)!;
    final compact = nav.shortLayout(context);
    final icon = Icon(item.icon, size: 23, color: KalinkaColors.textSecondary);
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(item.title, style: KalinkaTextStyles.trayRowLabel),
        const SizedBox(height: 4),
        Text(detail, style: KalinkaTextStyles.trayRowSublabel),
      ],
    );
    final arrow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (nav.issueFor(item) case final issue?) ...[
          PluginIssueMark(issue, size: 18),
          const SizedBox(width: 4),
        ],
        if (nav.updateFor(item) != null)
          const Icon(Icons.circle, size: 8, color: KalinkaColors.statusPending),
        const Icon(
          Icons.chevron_right_rounded,
          color: KalinkaColors.textSecondary,
        ),
      ],
    );
    const radius = BorderRadius.all(Radius.circular(11));
    return Material(
      color: KalinkaColors.surfaceRaised,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        hoverDuration: Duration.zero,
        key: ValueKey('settings-tile-${item.name}'),
        mouseCursor: SystemMouseCursors.click,
        onTap: () => nav.onSelect(item),
        hoverColor: KalinkaColors.surfaceOverlay,
        focusColor: Colors.transparent,
        child: InkFocusOutline(
          shape: const RoundedRectangleBorder(borderRadius: radius),
          child: Container(
            constraints: BoxConstraints(
              minHeight: stacked
                  ? 108
                  : compact
                  ? 60
                  : 84,
            ),
            padding: EdgeInsets.symmetric(
              horizontal: stacked ? 12 : 16,
              vertical: stacked
                  ? 12
                  : compact
                  ? 7
                  : 16,
            ),
            child: !stacked
                ? Row(
                    children: [
                      icon,
                      const SizedBox(width: 14),
                      Expanded(child: label),
                      const SizedBox(width: 6),
                      arrow,
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [icon, const Spacer(), arrow]),
                      const SizedBox(height: 10),
                      label,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
