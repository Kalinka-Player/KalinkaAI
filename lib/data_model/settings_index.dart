import 'plugin_catalog.dart';
import 'presentation_schema.dart';
import 'settings_destination.dart';

/// The labels a listener can navigate to. Paths identify controls for scrolling
/// only. Never search stored settings, current values or configuration paths.
class SettingsIndex {
  bool loading = false;
  final _entries =
      <
        String,
        ({SettingsSearchResult item, String label, String own, String text})
      >{};

  void add(
    SettingsDestination section,
    String title, {
    List<String> parents = const [],
    String aliases = '',
    String? anchor,
    String? rendererPage,
    CatalogPlugin? plugin,
    bool about = false,
  }) {
    if (title.trim().isEmpty) return;
    final item = SettingsSearchResult(
      section,
      title,
      parents: parents,
      anchor: anchor,
      rendererPage: rendererPage,
      plugin: plugin,
      about: about,
    );
    _entries.putIfAbsent('${section.name}/${item.location}/$title', () {
      final label = _normalise(title);
      final own = '$label ${_normalise(aliases)}';
      return (
        item: item,
        label: label,
        own: own,
        text: '$own ${_normalise(item.location)}',
      );
    });
  }

  /// Follow the ordinary page tree, including a plugin's collection headings.
  /// A collection replaces its legacy fields and owns its status line.
  void schema(
    SettingsDestination section, {
    Iterable<SectionSpec> sections = const [],
    Iterable<FieldSpec> fields = const [],
    Iterable<CollectionSpec> collections = const [],
    List<String> parents = const [],
    CatalogPlugin? plugin,
    Set<String> hidden = const {},
    bool showTitles = true,
  }) {
    final excluded = {
      ...hidden,
      for (final collection in collections) ...[
        ...collection.replaces,
        ?collection.status,
      ],
    };
    for (final collection in collections) {
      add(
        section,
        collection.title,
        parents: parents,
        plugin: plugin,
        anchor: collection.path,
      );
    }
    var group = parents;
    for (final field in fields) {
      if (field.importance == Importance.expert ||
          excluded.contains(field.path) ||
          field.path.endsWith('.status_view')) {
        continue;
      }
      if (field.heading case final heading? when heading.isNotEmpty) {
        add(
          section,
          heading,
          parents: parents,
          plugin: plugin,
          anchor: heading,
        );
        group = [...parents, heading];
      }
      add(
        section,
        field.label,
        parents: group,
        plugin: plugin,
        anchor: field.path,
      );
    }
    for (final child in sections) {
      if (child.importance == Importance.expert ||
          (child.fields.isEmpty &&
              child.collections.isEmpty &&
              child.sections.isEmpty)) {
        continue;
      }
      final titled =
          showTitles && child.title != section.title && child.title.isNotEmpty;
      if (titled) {
        add(
          section,
          child.title,
          parents: parents,
          plugin: plugin,
          anchor: child.title,
        );
      }
      schema(
        section,
        sections: child.sections,
        fields: child.fields,
        collections: child.collections,
        parents: titled ? [...parents, child.title] : parents,
        plugin: plugin,
        hidden: excluded,
      );
    }
  }

  static String _normalise(String text) => text
      .toLowerCase()
      .replaceAll('&', ' and ')
      .replaceAll(RegExp(r'[-‐‑–]'), ' ')
      .replaceAll('wi fi', 'wifi')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  List<SettingsSearchResult> search(String input) {
    final query = _normalise(input);
    if (query.isEmpty) {
      return [
        for (final entry in _entries.values)
          if (entry.item.isSection) entry.item,
      ];
    }
    final words = query.split(' ');
    final exact = <SettingsSearchResult>[];
    final prefix = <SettingsSearchResult>[];
    final partial = <SettingsSearchResult>[];
    final related = <SettingsSearchResult>[];
    // Keep partial lookups like "gain" for ReplayGain. For a phrase each
    // word must start a word, so "old folders" cannot match "Music folders".
    bool matches(String text, String word) => words.length == 1
        ? text.contains(word)
        : text.startsWith(word) || text.contains(' $word');
    for (final (:item, :label, :own, :text) in _entries.values) {
      // "Qobuz quality" can use its parent name, while "Qobuz" on its own
      // should only return the plugin.
      if (!words.any((word) => matches(own, word)) ||
          !words.every((word) => matches(text, word))) {
        continue;
      }
      if (label == query) {
        exact.add(item);
      } else if (label.startsWith(query)) {
        prefix.add(item);
      } else if (words.every((word) => matches(label, word))) {
        partial.add(item);
      } else {
        related.add(item);
      }
    }
    return [...exact, ...prefix, ...partial, ...related];
  }
}
