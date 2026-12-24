import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart' show ModuleState, ModulesAndDevices;
import 'kiosk_provider.dart';
import 'modules_state_provider.dart';
import 'plugin_state.dart';
import 'settings_provider.dart';
import 'settings_updates_provider.dart';
import 'shell_nav_provider.dart';

/// What a plugin's own page warns about, mildest first.
enum PluginIssue {
  warning('warning'),
  error('error');

  const PluginIssue(this.label);
  final String label;

  String get description => 'Plugin $label';

  static PluginIssue? worst(Iterable<PluginIssue> issues) => issues.isEmpty
      ? null
      : values[issues.map((issue) => issue.index).reduce(math.max)];
}

typedef PluginKey = ({String id, bool device});

/// The worst issue under each plugin destination.
typedef PluginIssueSummary = ({PluginIssue? sources, PluginIssue? devices});

/// Installed plugins that are switched on and report a warning or an error.
/// Built-in modules and the native renderer have no plugin page to open.
final pluginIssuesProvider = Provider.autoDispose<Map<PluginKey, PluginIssue>>((
  ref,
) {
  // While another server's modules load, or if they never do, the state still
  // carries the last server's. A plain refresh stays AsyncData.
  final modules = ref.watch(
    modulesStateProvider.select(
      (state) => switch (state) {
        AsyncData(:final value) => value,
        _ => null,
      },
    ),
  );
  if (modules == null) return const {};
  final troubled = ModulesAndDevices(
    inputModules: [
      for (final m in modules.inputModules)
        if (_issueOf(m.state) != null) m,
    ],
    devices: [
      for (final m in modules.devices)
        if (_issueOf(m.state) != null) m,
    ],
  );
  final issues = <PluginKey, PluginIssue>{};
  for (final plugin in pluginsWithInstalledModules(const [], troubled, null)) {
    // The page reads "Disabled" once the switch is saved off.
    final enabled = ref.watch(
      settingsProvider.select(
        (settings) => PluginState.of(
          plugin,
          modules: troubled,
          settings: settings,
        ).savedEnabled,
      ),
    );
    if (!enabled) continue;
    final live = lookupModule(troubled, plugin.id, plugin.moduleKind)!;
    issues[(id: plugin.id, device: plugin.isDevice)] = _issueOf(live.state)!;
  }
  return issues;
});

PluginIssue? _issueOf(ModuleState state) => switch (state) {
  ModuleState.warning => PluginIssue.warning,
  ModuleState.error => PluginIssue.error,
  ModuleState.ready || ModuleState.disabled => null,
};

final pluginIssueSummaryProvider = Provider.autoDispose<PluginIssueSummary>((
  ref,
) {
  final issues = ref.watch(pluginIssuesProvider);
  PluginIssue? worst({required bool device}) => PluginIssue.worst([
    for (final MapEntry(:key, :value) in issues.entries)
      if (key.device == device) value,
  ]);
  return (sources: worst(device: false), devices: worst(device: true));
});

/// What the Settings gear signals. A null [issue] is an available update.
typedef SettingsNotice = ({String description, PluginIssue? issue});

/// The gear has room for one mark, and an available update comes first.
final settingsNoticeProvider = Provider.autoDispose<SettingsNotice?>((ref) {
  if (ref.watch(settingsUpdateDescriptionProvider) case final updates?) {
    return (description: updates, issue: null);
  }
  if (!ref.watch(configurationAvailableProvider) ||
      ref.watch(kioskActiveProvider)) {
    return null;
  }
  final (:sources, :devices) = ref.watch(pluginIssueSummaryProvider);
  final issue = PluginIssue.worst([?sources, ?devices]);
  return issue == null ? null : (description: issue.description, issue: issue);
});
