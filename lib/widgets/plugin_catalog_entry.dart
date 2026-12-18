import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'keyboard/keyboard_activation.dart';

import 'package:url_launcher/url_launcher.dart';

import '../data_model/data_model.dart' show ModuleState;
import '../data_model/plugin_catalog.dart';
import '../providers/plugin_catalog_provider.dart'
    show PluginFailure, PluginOperation;
import '../providers/plugin_state.dart';
import '../theme/app_theme.dart';
import '../utils/schema_icons.dart';
import 'failure_note.dart';
import 'module_artwork.dart';
import 'settings_controls/module_status_badge.dart';
import 'kalinka_button.dart';
import 'settings_controls/settings_toggle.dart';
import 'settings_controls/inline_markdown.dart';
import 'keyboard/app_keyboard_navigation.dart';

// Share settings typography; the catalog owns layout, not a separate type scale.
InputDecoration catalogSearchDecoration(String hint) => InputDecoration(
  hintText: hint,
  hintStyle: KalinkaTextStyles.searchPlaceholder.copyWith(
    fontSize: KalinkaTypography.baseSize + 2,
    color: KalinkaColors.textSecondary,
  ),
  prefixIcon: const Icon(
    Icons.search,
    size: 20,
    color: KalinkaColors.textMuted,
  ),
  isDense: true,
  contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
  filled: true,
  fillColor: KalinkaColors.surfaceInput,
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: KalinkaColors.borderDefault),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: KalinkaColors.accent),
  ),
);

/// What the overview and a plugin's pages do for it: open its pages, switch
/// it on or off, and the server's install, uninstall and update.
class PluginEntryActions {
  /// Stages its switch, where the settings schema has one.
  final ValueChanged<bool> onEnabledChanged;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenAbout;
  final ValueChanged<PluginOperation> onOperation;

  /// Puts away what went wrong with its last install, removal or update.
  final VoidCallback onDismissFailure;

  /// The server installs, removes and updates plugins itself.
  final bool canManage;

  const PluginEntryActions({
    required this.onEnabledChanged,
    required this.onOpenSettings,
    required this.onOpenAbout,
    required this.onOperation,
    required this.onDismissFailure,
    required this.canManage,
  });
}

/// The icon its module declares, else one for what it is.
IconData pluginIcon(CatalogPlugin plugin, PluginState state) =>
    iconNamed(state.live?.icon) ??
    switch (plugin.id) {
      'localfiles' => Icons.folder_outlined,
      'bluetooth' => Icons.bluetooth,
      'qobuz' => Icons.headphones_outlined,
      'spotify' => Icons.speaker_phone_outlined,
      'upnp' => Icons.cast,
      _ => plugin.isDevice ? Icons.speaker_outlined : Icons.music_note_outlined,
    };

/// A plugin's state as its status badge words it — READY and the rest — or
/// what the server is busy doing to it. Null for a plugin it lacks, unless
/// [notInstalled] asks for that to be said too.
ModuleStatusBadge? pluginBadge(PluginState state, {bool notInstalled = false}) {
  const key = ValueKey('plugin-badge');
  if (state.operation case final operation?) {
    return ModuleStatusBadge(
      key: key,
      inline: true,
      label: state.queued
          ? 'QUEUED'
          : switch (operation) {
              PluginOperation.install => 'INSTALLING',
              PluginOperation.uninstall => 'UNINSTALLING',
              PluginOperation.update => 'UPDATING',
            },
      color: KalinkaColors.statusPending,
    );
  }
  final live = state.live;
  if (live == null) {
    return notInstalled
        ? const ModuleStatusBadge(
            key: key,
            inline: true,
            label: 'NOT INSTALLED',
            color: KalinkaColors.textMuted,
          )
        : null;
  }
  // As it runs now; a switch waiting on the restart says so beside it.
  return ModuleStatusBadge.of(
    key: key,
    inline: true,
    !state.savedEnabled
        ? ModuleStatus.disabled
        : switch (live.state) {
            ModuleState.ready => ModuleStatus.ready,
            ModuleState.warning => ModuleStatus.warning,
            ModuleState.error => ModuleStatus.error,
            ModuleState.disabled => ModuleStatus.disabled,
          },
  );
}

/// The whole row opens settings or About. Install and Update have their
/// own targets, separate from the information and status.
class PluginRow extends StatelessWidget {
  final CatalogPlugin plugin;
  final PluginState state;
  final String? summary;

  final PluginEntryActions actions;

  const PluginRow({
    super.key,
    required this.plugin,
    required this.state,
    required this.actions,
    this.summary,
  });

  @override
  Widget build(BuildContext context) {
    final installed = state.installed;
    final primary = _primaryFor(plugin, state, actions.canManage, brief: true);
    final badge = pluginBadge(state);
    // Group headings distinguish added plugins; rows explain any restrictions.
    final detail = installed || state.operation != null
        ? state.detail
        : plugin.bundled
        ? 'Included with Kalinka Player'
        : actions.canManage
        ? primary?.reason
        : null;
    final badges = [
      if (plugin.unofficial) const _Badge('Unofficial'),
      if (plugin.maturity == 'experimental')
        const _Badge('Experimental', warm: true),
      if (plugin.maturity == 'deprecated') const _Badge('Deprecated'),
    ];
    final open = installed ? actions.onOpenSettings : actions.onOpenAbout;
    final body = ExcludeSemantics(
      child: Row(
        children: [
          SizedBox.square(
            dimension: 32,
            child: Center(
              child: ModuleArtwork(
                icons: state.live?.icons ?? state.module?.icons ?? plugin.icons,
                size: 28,
                fallback: Icon(
                  pluginIcon(plugin, state),
                  size: 26,
                  color: KalinkaColors.textPrimary,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(plugin.name, style: KalinkaTextStyles.trayRowLabel),
                if (summary != null && summary!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    summary!,
                    key: const ValueKey('plugin-summary'),
                    style: KalinkaTextStyles.trayRowSublabel,
                    softWrap: true,
                  ),
                ],
                if (detail != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _StatusLine(
                      badge: null,
                      detail: detail,
                      detailColor: state.hasPendingChanges || state.staged
                          ? KalinkaColors.statusPendingLight
                          : installed || state.operation != null
                          ? KalinkaColors.textSecondary
                          : KalinkaColors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    final install = primary?.operation == PluginOperation.install;
    final showChevron = !install || primary?.reason != null;
    // Keep the status and arrow together if publisher tags wrap.
    final statusArrow = badge != null && primary == null;
    const arrow = ExcludeSemantics(
      child: Padding(
        padding: EdgeInsets.only(left: 6),
        child: Icon(
          Icons.chevron_right,
          key: ValueKey('plugin-chevron'),
          size: 24,
          color: KalinkaColors.accentTint,
        ),
      ),
    );
    Widget content(BuildContext context, BoxConstraints constraints) {
      final width = constraints.maxWidth - (showChevron ? 30 : 0);
      final scale = MediaQuery.textScalerOf(context);
      final buttonWidth = primary == null
          ? 0.0
          : _buttonWidth(context, primary.operation);
      final trailingWidth = math.max(width * .48, buttonWidth);
      final beside = width - trailingWidth - 56 >= scale.scale(92);
      final trailing = Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 6,
        children: [
          for (final tag in badges) ExcludeSemantics(child: tag),
          if (statusArrow)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: ExcludeSemantics(child: badge)),
                arrow,
              ],
            )
          else if (badge != null)
            ExcludeSemantics(child: badge),
          if (primary != null)
            Semantics(
              container: true,
              button: true,
              child: _actionButton(
                ValueKey(
                  install
                      ? 'plugin-install-${plugin.id}'
                      : 'plugin-row-update-${plugin.id}',
                ),
                primary,
                state,
                actions,
                variant: install
                    ? KalinkaButtonVariant.neutral
                    : KalinkaButtonVariant.accent,
                showPlus: install,
                fullWidth: width < buttonWidth,
              ),
            ),
        ],
      );
      final hasTrailing = primary != null || badge != null || badges.isNotEmpty;
      return Row(
        children: [
          Expanded(
            child: beside || !hasTrailing
                ? body
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [body, const SizedBox(height: 8), trailing],
                  ),
          ),
          if (beside && hasTrailing) ...[
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: trailingWidth + (statusArrow ? 30 : 0),
              ),
              child: trailing,
            ),
          ],
          if (showChevron && !statusArrow) arrow,
        ],
      );
    }

    return Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Install and Update each have their own accessible button.
          Semantics(
            key: ValueKey('plugin-${plugin.id}'),
            container: true,
            button: true,
            label: [
              plugin.name,
              for (final badge in badges) badge.label,
              if (badge != null) _spoken(badge.label),
              ?detail,
            ].map(_unstopped).join('. '),
            hint: installed ? 'Opens its settings' : 'Opens About',
            value: summary,
            onTap: open,
            child: InkWell(
              hoverDuration: Duration.zero,
              mouseCursor: WidgetStateMouseCursor.clickable,
              onTap: open,
              excludeFromSemantics: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: LayoutBuilder(builder: content),
              ),
            ),
          ),
          if (state.failure case final failure?)
            Padding(
              padding: const EdgeInsets.fromLTRB(60, 0, 16, 14),
              child: PluginFailureNote(
                failure: failure,
                onDismiss: actions.onDismissFailure,
              ),
            ),
        ],
      ),
    );
  }
}

/// The widest label of Install or Update by operation, scaled font size and
/// direction, which are all it depends on: three text layouts every row
/// would otherwise pay on every build. Measured again once fonts change, as
/// web fonts do when they load.
final _buttonLabelWidths = () {
  final widths = <(PluginOperation, double, TextDirection), double>{};
  PaintingBinding.instance.systemFonts.addListener(widths.clear);
  return widths;
}();

/// Reserve room for progress and failure labels as well as the idle action.
double _buttonWidth(BuildContext context, PluginOperation operation) {
  final scaler = MediaQuery.textScalerOf(context);
  final direction = Directionality.of(context);
  // KalinkaButton's compact label.
  final style = KalinkaTextStyles.trayRowLabel.copyWith(
    fontSize: KalinkaTypography.baseSize + 2,
  );
  double widthOf(String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  final label = _buttonLabelWidths.putIfAbsent(
    (operation, scaler.scale(style.fontSize!), direction),
    () {
      final (idle, busy) = operation == PluginOperation.update
          ? ('Update', 'Updating…')
          : ('Install', 'Installing…');
      final icon = operation == PluginOperation.install ? 26.0 : 0.0;
      return [
        widthOf(idle) + icon,
        widthOf(busy),
        widthOf('Failed…'),
      ].reduce(math.max);
    },
  );
  return label.ceilToDouble() + 36;
}

String _unstopped(String text) =>
    text.endsWith('.') ? text.substring(0, text.length - 1) : text;

/// A badge's word as it is said: NOT INSTALLED, "Not installed".
String _spoken(String badge) => badge[0] + badge.substring(1).toLowerCase();

/// The live status and any pending changes, wrapping where needed.
class _StatusLine extends StatelessWidget {
  final ModuleStatusBadge? badge;
  final String? detail;
  final Color detailColor;
  const _StatusLine({
    required this.badge,
    required this.detail,
    required this.detailColor,
  });

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      ?badge,
      if (detail case final text?)
        Text(
          text,
          key: const ValueKey('plugin-status'),
          style: KalinkaTextStyles.trayRowSublabel.copyWith(color: detailColor),
        ),
    ],
  );
}

/// The plugin's current state and its explanation, kept together on its page.
class PluginStatusSummary extends StatelessWidget {
  final String pluginName;
  final PluginState state;
  const PluginStatusSummary({
    super.key,
    required this.pluginName,
    required this.state,
  });

  @override
  Widget build(BuildContext context) {
    final badge = pluginBadge(state, notInstalled: true)!;
    final detail = state.detail;
    final message = state.live?.message;
    final hasMessage = message != null && message.trim().isNotEmpty;
    final alert = badge.label == 'ERROR' || badge.label == 'WARNING';
    return Semantics(
      container: true,
      liveRegion: alert || state.operation != null,
      label: '$pluginName status',
      child: Container(
        padding: alert && hasMessage
            ? const EdgeInsets.all(12)
            : EdgeInsets.zero,
        decoration: alert && hasMessage
            ? BoxDecoration(
                color: badge.color.withValues(alpha: .07),
                border: Border(left: BorderSide(color: badge.color, width: 2)),
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _StatusLine(
              badge: badge,
              detail: detail,
              detailColor: state.hasPendingChanges || state.staged
                  ? KalinkaColors.statusPendingLight
                  : KalinkaColors.textSecondary,
            ),
            if (hasMessage) ...[
              const SizedBox(height: 8),
              InlineMarkdown(
                text: message,
                style: KalinkaTextStyles.settingsDescription.copyWith(
                  color: KalinkaColors.textPrimary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Publisher and maturity information in the status column.
class _Badge extends StatelessWidget {
  final String label;

  /// Experimental: a caution in amber rather than a plain fact in grey.
  final bool warm;
  const _Badge(this.label, {this.warm = false});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: warm ? KalinkaColors.statusPendingSurface : null,
      border: Border.all(
        color: warm
            ? KalinkaColors.statusPending.withValues(alpha: .6)
            : KalinkaColors.textMuted.withValues(alpha: .6),
      ),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      style: KalinkaFonts.sans(
        fontSize: KalinkaTypography.baseSize,
        fontWeight: FontWeight.w500,
        color: warm
            ? KalinkaColors.statusPendingLight
            : KalinkaColors.textSecondary,
      ),
    ),
  );
}

/// A line on what the server or the catalog holds back, behind an info mark.
class PluginNote extends StatelessWidget {
  final String text;
  const PluginNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Padding(
        padding: EdgeInsets.only(top: 1),
        child: Icon(
          Icons.info_outline,
          size: 16,
          color: KalinkaColors.textMuted,
        ),
      ),
      const SizedBox(width: 7),
      Expanded(child: Text(text, style: KalinkaTextStyles.trayRowSublabel)),
    ],
  );
}

/// An action on a plugin as its button says it: under way, with how far it
/// has got, queued behind another, failed until the failure is put away, or
/// ready.
typedef _Action = ({
  PluginOperation operation,
  String label,
  String? reason,
  bool busy,
  bool failed,
});

/// Install for a plugin the server does not have, Update where it has an
/// older one, with why it is out of reach; null where neither applies.
/// [brief] leaves the version to the row's status line.
_Action? _primaryFor(
  CatalogPlugin plugin,
  PluginState state,
  bool canManage, {
  bool brief = false,
}) {
  if (!plugin.listed) return null;
  final PluginOperation operation;
  final String idle;
  String? reason;
  if (!state.installed) {
    // Comes with the server, never as a package of its own.
    if (plugin.bundled) return null;
    operation = PluginOperation.install;
    idle = 'Install';
    if (plugin.compatibility?.status == 'blocked') {
      reason = 'No release meets this server\'s requirements.';
    }
  } else if (state.update case final update?) {
    operation = PluginOperation.update;
    idle = brief ? 'Update' : 'Update to ${update.version}';
  } else {
    return null;
  }
  if (!canManage) reason = 'This server cannot install or update plugins yet.';
  return _action(operation, idle, state, reason: reason);
}

_Action _action(
  PluginOperation operation,
  String idle,
  PluginState state, {
  String? reason,
}) {
  final busy = state.operation == operation;
  final failed = !busy && state.failure?.operation == operation;
  return (
    operation: operation,
    label: busy && state.queued
        ? 'Queued'
        : busy
        ? switch (operation) {
            PluginOperation.install => 'Installing…',
            PluginOperation.update => 'Updating…',
            PluginOperation.uninstall => 'Uninstalling…',
          }
        : failed
        ? 'Failed…'
        : idle,
    reason: reason,
    busy: busy,
    failed: failed,
  );
}

/// The button for an action: greyed out with its progress filling it from
/// the left while it runs, "Failed…" in amber once it has — a tap tries
/// again — and otherwise the action itself, dimmed while another one runs.
KalinkaButton _actionButton(
  Key key,
  _Action action,
  PluginState state,
  PluginEntryActions actions, {
  KalinkaButtonVariant variant = KalinkaButtonVariant.accent,
  KalinkaButtonSize size = KalinkaButtonSize.compact,
  bool fullWidth = false,
  bool showPlus = false,
}) => KalinkaButton(
  key: key,
  label: action.label,
  size: size,
  fullWidth: fullWidth,
  leading: showPlus && !action.busy && !action.failed
      ? const Icon(Icons.add, size: 18, color: KalinkaColors.textPrimary)
      : null,
  variant: action.busy || action.failed
      ? KalinkaButtonVariant.neutral
      : variant,
  progress: action.busy ? state.progress : null,
  labelColor: action.failed
      ? KalinkaColors.statusPending
      : showPlus
      ? KalinkaColors.textPrimary
      : null,
  enabled: action.reason == null && (state.operation == null || action.busy),
  onTap: action.busy || state.operation != null
      ? null
      : () => actions.onOperation(action.operation),
);

/// What acts on an installed plugin, at the top of its configuration page:
/// its switch, and away from it Update where the server has a newer release
/// before a grey Uninstall; why any of it is out of reach, and what went
/// wrong.
class PluginControls extends StatelessWidget {
  final CatalogPlugin plugin;
  final PluginState state;
  final PluginEntryActions actions;
  const PluginControls({
    super.key,
    required this.plugin,
    required this.state,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final onChanged = state.operation == null && state.enabledPath != null
        ? actions.onEnabledChanged
        : null;
    final toggle = Semantics(
      key: ValueKey('plugin-enabled-${plugin.id}'),
      toggled: state.enabled,
      enabled: onChanged != null,
      label: '${plugin.name} enabled',
      onTap: onChanged == null ? null : () => onChanged(!state.enabled),
      child: ExcludeSemantics(
        child: KeyboardActivation(
          onActivate: onChanged == null
              ? null
              : () => onChanged(!state.enabled),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onChanged == null ? null : () => onChanged(!state.enabled),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Opacity(
                    opacity: onChanged == null ? 0.45 : 1,
                    child: IgnorePointer(
                      child: SettingsToggle(
                        value: state.enabled,
                        onChanged: null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    state.enabled ? 'Enabled' : 'Disabled',
                    style: KalinkaTextStyles.trayRowLabel,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final primary = _primaryFor(plugin, state, actions.canManage, brief: true);
    final update = primary?.operation == PluginOperation.update
        ? primary
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The buttons drop under the switch on a narrow phone.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 8,
          children: [
            toggle,
            if (plugin.listed && (update != null || !plugin.bundled))
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (update != null)
                    _actionButton(
                      ValueKey('plugin-update-${plugin.id}'),
                      update,
                      state,
                      actions,
                    ),
                  // Part of the server install, so it goes with the server.
                  if (!plugin.bundled)
                    Tooltip(
                      message: actions.canManage
                          ? 'Remove ${plugin.name} from the server'
                          : 'This server cannot remove plugins yet',
                      child: _actionButton(
                        ValueKey('plugin-uninstall-${plugin.id}'),
                        _uninstall(state, actions),
                        state,
                        actions,
                        variant: KalinkaButtonVariant.neutral,
                      ),
                    ),
                ],
              ),
          ],
        ),
        if (plugin.listed &&
            !actions.canManage &&
            (update != null || !plugin.bundled))
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: PluginNote(
              'This server cannot install, remove or update plugins yet.',
              key: ValueKey('plugin-manage-note'),
            ),
          ),
        if (state.failure case final failure?)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: PluginFailureNote(
              failure: failure,
              onDismiss: actions.onDismissFailure,
            ),
          ),
      ],
    );
  }
}

/// Install or Uninstall, at the top right of the About page, as the row
/// offers them; none for a plugin that comes with the server.
Widget? pluginAboutAction(
  CatalogPlugin plugin,
  PluginState state,
  PluginEntryActions actions,
) {
  if (!plugin.listed || plugin.bundled) return null;
  if (state.installed) {
    return Tooltip(
      message: actions.canManage
          ? 'Remove ${plugin.name} from the server'
          : 'This server cannot remove plugins yet',
      child: _actionButton(
        ValueKey('about-uninstall-${plugin.id}'),
        _uninstall(state, actions),
        state,
        actions,
        variant: KalinkaButtonVariant.neutral,
      ),
    );
  }
  return _actionButton(
    ValueKey('about-install-${plugin.id}'),
    _primaryFor(plugin, state, actions.canManage)!,
    state,
    actions,
  );
}

_Action _uninstall(PluginState state, PluginEntryActions actions) => _action(
  PluginOperation.uninstall,
  'Uninstall',
  state,
  reason: actions.canManage ? null : 'This server cannot remove plugins yet.',
);

/// The foot of the About page: Update, where the server has a newer release.
class _UpdateAction extends StatelessWidget {
  final CatalogPlugin plugin;
  final PluginState state;
  final PluginEntryActions actions;
  const _UpdateAction({
    required this.plugin,
    required this.state,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final primary = _primaryFor(plugin, state, actions.canManage);
    if (primary?.operation != PluginOperation.update) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: _actionButton(
        ValueKey('about-update-${plugin.id}'),
        primary!,
        state,
        actions,
        size: KalinkaButtonSize.normal,
        fullWidth: true,
      ),
    );
  }
}

/// Where an install, removal or update failed: the server's own words,
/// shown where it was asked for.
class PluginFailureNote extends StatelessWidget {
  final PluginFailure failure;
  final VoidCallback? onDismiss;
  const PluginFailureNote({super.key, required this.failure, this.onDismiss});

  @override
  Widget build(BuildContext context) => FailureNote(
    title: failure.title,
    message: failure.message,
    messageKey: const ValueKey('plugin-failure'),
    onDismiss: onDismiss,
    dismissKey: const ValueKey('plugin-failure-dismiss'),
  );
}

/// Everything the catalog says about a plugin, for its About page: what it
/// does, who made it, what it needs, with Install or Update at the foot.
class PluginAbout extends StatelessWidget {
  final CatalogPlugin plugin;
  final PluginState state;
  final PluginEntryActions actions;
  const PluginAbout({
    super.key,
    required this.plugin,
    required this.state,
    required this.actions,
  });
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Whether this server meets the plugin's requirements, said once, at
        // the top, with the server's reasons where it does not.
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: _CompatibilityBanner(plugin: plugin),
        ),
        if (state.failure case final failure?)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: PluginFailureNote(
              failure: failure,
              onDismiss: actions.onDismissFailure,
            ),
          ),
        if (!plugin.bundled && !actions.canManage)
          const Padding(
            key: ValueKey('about-reason'),
            padding: EdgeInsets.only(bottom: 14),
            child: PluginNote(
              'This server cannot install, remove or update plugins yet.',
            ),
          ),
        if (plugin.isDevice) ...[
          Text('HiFi control', style: KalinkaTextStyles.settingsHeading),
          const SizedBox(height: 8),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              plugin.isDevice
                  ? Icons.speaker_outlined
                  : Icons.music_note_outlined,
              size: 14,
              color: KalinkaColors.textSecondary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                plugin.isDevice
                    ? 'Amplifier and AVR controls · Does not add a music source.'
                    : 'Adds a music source · No amplifier-specific support needed',
                style: KalinkaTextStyles.trayRowSublabel,
              ),
            ),
          ],
        ),
        if (plugin.isDevice) ...[
          const SizedBox(height: 14),
          Text(
            'Controls and limitations',
            style: KalinkaTextStyles.settingsHeading,
          ),
          for (final note in plugin.deviceNotes)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(note, style: KalinkaTextStyles.trayRowSublabel),
            ),
          _ModelCoverage(plugin: plugin),
        ],
        _Facts(
          facts: [
            ('Created by', plugin.creator),
            (
              'Publisher and maturity',
              '${plugin.tierLabel} · ${plugin.maturityLabel}',
            ),
            ('License', plugin.license),
            (
              'Delivery',
              plugin.delivery == 'bundle'
                  ? 'Included with Kalinka Player'
                  : 'Independent package',
            ),
          ],
        ),
        for (final release in plugin.releases) ...[
          _Facts(
            facts: [
              (
                'Release',
                '${release.version} · ${release.channel}${release.withdrawn ? ' · Withdrawn' : ''}',
              ),
              ('Requires', _requires(release)),
              (
                'Server platforms',
                release.platforms
                    .map((p) => p == 'all' ? 'Cross-platform (all)' : p)
                    .join(', '),
              ),
              (
                'Architectures',
                release.architectures
                    .map(
                      (a) => a == 'all' ? 'Architecture-independent (all)' : a,
                    )
                    .join(', '),
              ),
            ],
          ),
          if (release.withdrawn)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Withdrawn: ${release.withdrawalReason ?? 'No reason supplied'}',
                style: KalinkaTextStyles.trayRowSublabel.copyWith(
                  color: KalinkaColors.statusPendingLight,
                ),
              ),
            ),
          if (release.packages.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'Packages and platforms',
              style: KalinkaTextStyles.settingsHeading,
            ),
            for (final package in release.packages)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(package, style: KalinkaTextStyles.trayRowSublabel),
              ),
          ],
          if (release.notes.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('Requirements', style: KalinkaTextStyles.settingsHeading),
            for (final note in release.notes)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(note, style: KalinkaTextStyles.trayRowSublabel),
              ),
          ],
          if (release.releaseNotes != null)
            Align(
              alignment: Alignment.centerLeft,
              child: _ExternalLink(
                label: 'Release notes for ${release.version}',
                uri: release.releaseNotes!,
              ),
            ),
        ],
        const SizedBox(height: 9),
        if (plugin.source != null)
          Align(
            alignment: Alignment.centerLeft,
            child: _ExternalLink(
              label: 'Source & license',
              uri: plugin.source!,
            ),
          ),
        Text(
          [
            if (!actions.canManage) 'Catalog signatures are not verified.',
            'Package dependencies and actual device support have not been checked.',
          ].join(' '),
          style: KalinkaTextStyles.trayRowSublabel,
        ),
        _UpdateAction(plugin: plugin, state: state, actions: actions),
      ],
    );
  }
}

/// What a release declares it needs, as one line of its facts.
String _requires(CatalogPluginRelease release) => [
  for (final version in release.versions.entries)
    '${switch (version.key) {
      'sdk' => 'SDK',
      'server' => 'Server',
      'python' => 'Python',
      _ => 'Renderer',
    }} ${version.value}',
  if (release.capabilities.isNotEmpty)
    'Capabilities: ${release.capabilities.join(', ')}',
].join(' · ');

String _bullets(Iterable<String> lines) =>
    lines.map((line) => '• $line').join('\n');

/// Whether this server meets the plugin's requirements, in the server's own
/// result: met, with the version that matches; not met, with its reasons for
/// the newest release; or not checked at all.
class _CompatibilityBanner extends StatelessWidget {
  final CatalogPlugin plugin;
  const _CompatibilityBanner({required this.plugin});

  @override
  Widget build(BuildContext context) {
    final result = plugin.compatibility;
    // Bundled delivery describes how requirements are managed, not a locally
    // inferred compatibility or installed-plugin identity check.
    final status =
        result?.status ??
        (plugin.delivery == 'bundle'
            ? 'bundle_managed'
            : plugin.releases.isEmpty
            ? 'no_releases'
            : 'unknown');
    final blocked = result?.newerBlockedRelease ?? result?.releases.firstOrNull;
    final (title, text, met) = switch (status) {
      'bundle_managed' => (
        'Managed with Kalinka Player',
        'Requirements and updates follow the server bundle. This plugin is not checked as a separate package.',
        true,
      ),
      'no_releases' => (
        'No release available',
        'No independent catalog release has been published to check.',
        true,
      ),
      'metadata_compatible' => (
        'Requirements met',
        [
          result?.latestCompatibleVersion != null
              ? 'Version ${result!.latestCompatibleVersion} (${result.channel}) matches this server.'
              : 'The declared requirements match this server.',
          if (result?.newerBlockedRelease case final newer?)
            newer.explanations.isEmpty
                ? 'Version ${newer.version} does not.'
                : 'Version ${newer.version} does not:\n${_bullets(newer.explanations)}',
        ].join('\n\n'),
        true,
      ),
      'blocked' => (
        'Requirements not met',
        blocked != null && blocked.explanations.isNotEmpty
            ? _bullets(blocked.explanations)
            : 'No ${result!.channel} release matches this server.',
        false,
      ),
      _ => (
        'Requirements not checked',
        'This server has not reported a compatibility check for this plugin.',
        false,
      ),
    };
    return _RequirementsBanner(title: title, text: text, warning: !met);
  }
}

class _Facts extends StatelessWidget {
  final List<(String, String)> facts;
  const _Facts({required this.facts});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns =
          constraints.maxWidth >= 280 &&
              MediaQuery.textScalerOf(context)
                      .scale(KalinkaTextStyles.trayRowSublabel.fontSize!) <
                  KalinkaTextStyles.trayRowSublabel.fontSize! * 1.5
          ? 2
          : 1;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 17),
        child: Wrap(
          spacing: 20,
          runSpacing: 13,
          children: [
            for (final (label, value) in facts)
              SizedBox(
                width: (constraints.maxWidth - 20 * (columns - 1)) / columns,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: KalinkaTextStyles.trayRowSublabel),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      style: KalinkaTextStyles.trayRowSublabel.copyWith(
                        color: KalinkaColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _RequirementsBanner extends StatelessWidget {
  final String title, text;
  final bool warning;
  const _RequirementsBanner({
    required this.title,
    required this.text,
    required this.warning,
  });
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: warning
          ? KalinkaColors.statusPendingSurface
          : KalinkaColors.surfaceBase,
      border: Border.all(
        color: warning
            ? KalinkaColors.statusPending.withValues(alpha: .2)
            : KalinkaColors.borderDefault,
      ),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.info_outline,
          size: 18,
          color: warning
              ? KalinkaColors.statusPendingLight
              : KalinkaColors.textSecondary,
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: KalinkaTextStyles.trayRowLabel.copyWith(
                  color: warning
                      ? KalinkaColors.statusPendingLight
                      : KalinkaColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(text, style: KalinkaTextStyles.trayRowSublabel),
            ],
          ),
        ),
      ],
    ),
  );
}

class _ModelCoverage extends StatefulWidget {
  final CatalogPlugin plugin;
  const _ModelCoverage({required this.plugin});
  @override
  State<_ModelCoverage> createState() => _ModelCoverageState();
}

class _ModelCoverageState extends State<_ModelCoverage> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final models = widget.plugin.models
        .where((s) => s.toLowerCase().contains(_query.toLowerCase()))
        .toList();
    final families = widget.plugin.families
        .where((s) => s.toLowerCase().contains(_query.toLowerCase()))
        .toList();
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: KalinkaColors.surfaceBase,
        border: Border.all(color: KalinkaColors.borderDefault),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Will it work with my device?',
            style: KalinkaTextStyles.settingsHeading,
          ),
          const SizedBox(height: 10),
          AppKeyboardTextEntry(
            child: TextField(
              key: ValueKey('model-search-${widget.plugin.id}'),
              style: KalinkaTextStyles.textFieldInput,
              decoration: catalogSearchDecoration('Search a model or family'),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _query.isNotEmpty && models.isEmpty && families.isEmpty
                ? 'No catalog match · Not verified'
                : 'Check your exact model',
            style: KalinkaTextStyles.trayRowLabel.copyWith(
              color: KalinkaColors.statusPendingLight,
            ),
          ),
          const SizedBox(height: 8),
          Text('Supported models', style: KalinkaTextStyles.trayRowSublabel),
          Text(
            models.isEmpty
                ? (widget.plugin.models.isEmpty
                      ? 'No exact models listed; see family coverage.'
                      : 'No matching model listed.')
                : models.join(', '),
            style: KalinkaTextStyles.trayRowSublabel,
          ),
          const SizedBox(height: 8),
          Text('Supported families', style: KalinkaTextStyles.trayRowSublabel),
          Text(
            families.isEmpty
                ? (widget.plugin.families.isEmpty
                      ? 'No family-wide claim.'
                      : 'No matching family listed.')
                : families.join(', '),
            style: KalinkaTextStyles.trayRowSublabel,
          ),
          const SizedBox(height: 10),
          Text(
            'Catalog declarations only · No connected-device check in this preview.',
            style: KalinkaTextStyles.trayRowSublabel,
          ),
        ],
      ),
    );
  }
}

class _ExternalLink extends StatelessWidget {
  final String label;
  final Uri uri;
  const _ExternalLink({required this.label, required this.uri});
  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: KalinkaColors.textSecondary,
      minimumSize: const Size(48, 48),
      padding: EdgeInsets.zero,
      textStyle: KalinkaTextStyles.trayRowSublabel,
    ),
    onPressed: () async {
      try {
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          throw StateError('No browser');
        }
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('Could not open this link.')),
          );
        }
      }
    },
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(label)),
        const SizedBox(width: 8),
        const Icon(Icons.open_in_new, size: 14),
      ],
    ),
  );
}
