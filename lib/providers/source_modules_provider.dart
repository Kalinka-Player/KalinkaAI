import 'package:flutter/material.dart' show Color, IconData;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import '../data_model/module_icons.dart';
import '../utils/schema_icons.dart';
import 'modules_state_provider.dart';

/// Display metadata for a single source.
class SourceDisplayInfo {
  final String name;
  final String title;
  final String abbreviation;

  /// Drawn in place of [abbreviation] where the source declares an icon this
  /// app has.
  final IconData? icon;
  final ModuleIcons? icons;
  final Color color;

  /// The server's own source, which wears no badge: it is the app itself
  /// speaking, not somewhere the music came from.
  final bool builtin;

  const SourceDisplayInfo({
    required this.name,
    required this.title,
    required this.abbreviation,
    this.icon,
    this.icons,
    required this.color,
    this.builtin = false,
  });
}

/// Backend identifier for the local-files source.
const kLocalSourceName = 'localfiles';

/// Whether [name] is the on-device/local-files source. It is attributed like
/// any other source; this only says which one comes first in a list.
bool isLocalSource(String name) => name.toLowerCase() == kLocalSourceName;

/// The source segment of an entity id, or null for an id that has none.
String? sourceOfId(String entityId) {
  try {
    return EntityId.fromString(entityId).source;
  } catch (_) {
    return null;
  }
}

/// Curated palette of muted colors for source badges on dark backgrounds.
///
/// Slots are ordered so the alphabet-position mapping in [colorForSourceName]
/// lands well-known sources on their established colours:
///   Q (Qobuz) -> slot 0 gold, J (Jamendo) -> slot 1 blue,
///   L (Localfiles) -> slot 3 neutral gray.
const _sourceColors = [
  Color(0xFFE8C87A), // gold
  Color(0xFF5B8DEF), // soft blue
  Color(0xFF4ADE80), // green
  Color(0xFFBBBBC0), // neutral gray
  Color(0xFFAB7BF5), // purple
  Color(0xFFEF8B5B), // coral
  Color(0xFF5BE8C8), // teal
  Color(0xFFE85B8D), // pink
];

/// Returns a stable badge colour for a source based on the first letter of its
/// name. Each letter maps into the palette by its position in the alphabet, so
/// a source's colour never depends on the order the backend returns modules in.
Color colorForSourceName(String name) {
  final letter = name.isNotEmpty ? name[0].toLowerCase() : '?';
  final code = letter.codeUnitAt(0) - 'a'.codeUnitAt(0);
  final index = code >= 0 && code < 26 ? code : _sourceColors.length - 1;
  return _sourceColors[index % _sourceColors.length];
}

/// Enabled input modules, refreshed with plugin installation and settings.
final sourceModulesProvider = FutureProvider<List<ModuleInfo>>((ref) async {
  final modulesAndDevices = await ref.watch(modulesStateProvider.future);
  return modulesAndDevices.inputModules.where((m) => m.enabled).toList();
});

/// Whether one of [sources] lists [capability]. Selected from
/// [sourceModulesProvider] as [sourceCountProvider] is, so a reload of the
/// listing rebuilds only what it changes.
bool watchSourcesCan(Ref ref, Set<String> sources, String capability) =>
    ref.watch(
      sourceModulesProvider.select(
        (modules) =>
            modules.value?.any(
              (module) =>
                  sources.contains(module.name) && module.can(capability),
            ) ??
            false,
      ),
    );

/// Number of enabled input sources. Returns 0 while loading.
///
/// Selects the count off [sourceModulesProvider] rather than watching the whole
/// AsyncValue: on (re)connect the future reloads (data → loading → data), and a
/// plain watch would re-notify this provider mid-build whenever a widget pulled
/// it in during that reload — `setState() called during build`. Loading states
/// carry the previous value forward, so the selected count is stable across the
/// transition and only changes when the module list actually does.
final sourceCountProvider = Provider<int>((ref) {
  return ref.watch(sourceModulesProvider.select((m) => m.value?.length ?? 0));
});

/// The enabled sources whose albums and artists open as pages. A track can
/// name an album or artist by id where its source offers no catalogue.
final browsableSourcesProvider = Provider<Set<String>>((ref) {
  final modules = ref.watch(sourceModulesProvider.select((m) => m.value));
  return {
    for (final module in modules ?? const <ModuleInfo>[])
      if (module.enabled && module.can(ModuleCapability.catalogs)) module.name,
  };
});

/// Whether any enabled source answers smart (natural-language) search; null
/// until the sources are read. Without one, mood prompts would only run as
/// name searches. Selected like [sourceCountProvider].
final smartSearchAvailableProvider = Provider<bool?>((ref) {
  return ref.watch(
    sourceModulesProvider.select(
      (m) => m.value?.any((s) => s.can(ModuleCapability.aiSearch)),
    ),
  );
});

/// The enabled sources that answer smart search, by title, as one line
/// ("Jamendo · My Library"); empty when none do or while loading.
final smartSearchSourcesProvider = Provider<String>((ref) {
  return ref.watch(
    sourceModulesProvider.select((m) {
      final titles = [
        for (final s in m.value ?? const <ModuleInfo>[])
          if (s.enabled && s.can(ModuleCapability.aiSearch)) s.title,
      ];
      return titles.join(' · ');
    }),
  );
});

/// Maps source name -> display info (title, abbreviation, color).
/// Returns empty map while loading.
///
/// Selects the module list (see [sourceCountProvider] for why) so reload
/// transitions don't trigger a rebuild-during-build.
final sourceDisplayInfoProvider = Provider<Map<String, SourceDisplayInfo>>((
  ref,
) {
  final modules = ref.watch(sourceModulesProvider.select((m) => m.value));
  if (modules == null) return {};
  final map = <String, SourceDisplayInfo>{};
  for (final m in modules) {
    map[m.name] = SourceDisplayInfo(
      name: m.name,
      title: m.title,
      abbreviation: m.title.isNotEmpty ? m.title[0].toUpperCase() : '?',
      icon: iconNamed(m.icon),
      icons: m.icons,
      color: colorForSourceName(m.name),
      builtin: m.builtin,
    );
  }
  return map;
});

/// The sources the server provides itself, as the module list declares them.
/// Empty while the list loads. Their shelves are the user's own and are laid
/// out as such, not among the catalogs to explore.
final builtinSourcesProvider = Provider<Set<String>>((ref) {
  final modules = ref.watch(sourceModulesProvider.select((m) => m.value));
  return {
    for (final m in modules ?? const <ModuleInfo>[])
      if (m.builtin) m.name,
  };
});

/// Whether [entityId] comes from a source the server keeps for the listener
/// (a collection), which is written to and so may change between reads.
bool ownedByServer(Set<String> builtinSources, String entityId) {
  final source = sourceOfId(entityId);
  return source != null && builtinSources.contains(source);
}
