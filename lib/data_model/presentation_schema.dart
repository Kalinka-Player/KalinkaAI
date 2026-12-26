// Dart mirror of `presentation_schema.py` on the backend.
//
// The backend describes the entire settings UI declaratively (pages → sections
// → fields, or pages → modules → sections → fields). The frontend only has
// to render what it receives — no re-mapping, no name-based heuristics, no
// hard-coded labels or banners.

import 'module_icons.dart';

/// Two-tier UI prominence, matching the backend.
///
/// * [simple] — appears on the structured settings page (the user-facing
///   default tabs). Reserved for mandatory or frequently changed fields.
/// * [expert] — only reachable through the about:config-style search
///   screen. The backend already prunes the page tree to SIMPLE before
///   sending; the [expert] case is mainly carried so the about:config
///   list can badge entries by tier.
///
/// Legacy values `"normal"` and `"advanced"` map to [simple] and
/// [expert] respectively, so older server builds keep working without
/// a coordinated upgrade.
enum Importance {
  simple,
  expert;

  static Importance fromName(String? s) => switch (s) {
    'expert' || 'advanced' => Importance.expert,
    _ => Importance.simple,
  };
}

/// Whether a field belongs in first-run setup, per the server's tag.
///
/// `required` means the owning module cannot work until the user supplies a
/// value — the server guarantees such a field defaults to its type's empty
/// value, so "still empty" *is* "not answered yet". `prompt` has a working
/// default but is worth asking about during setup. Everything else (and any
/// unknown or missing tag, including whole schemas from older servers) is
/// `hidden` and never appears in the wizard. Independent of [Importance]:
/// a `prompt` field may be expert-tier.
enum Setup {
  required,
  prompt,
  hidden;

  static Setup fromName(String? s) => switch (s) {
    'required' => Setup.required,
    'prompt' => Setup.prompt,
    _ => Setup.hidden,
  };
}

enum Severity {
  info,
  warning,
  danger;

  static Severity fromName(String? s) => switch (s) {
    'warning' => Severity.warning,
    'danger' => Severity.danger,
    _ => Severity.info,
  };
}

enum WidgetKind {
  text,
  richText,
  password,
  path,
  url,
  toggle,
  numberInput,
  numberSlider,
  enumPills,
  enumDropdown,
  speakerMap,
  listEditor,
  folderList;

  static WidgetKind fromName(String? s) => switch (s) {
    'rich_text' => WidgetKind.richText,
    'password' => WidgetKind.password,
    'path' => WidgetKind.path,
    'url' => WidgetKind.url,
    'toggle' => WidgetKind.toggle,
    'number_input' => WidgetKind.numberInput,
    'number_slider' => WidgetKind.numberSlider,
    'enum_pills' => WidgetKind.enumPills,
    'enum_dropdown' => WidgetKind.enumDropdown,
    'list_editor' => WidgetKind.listEditor,
    'folder_list' => WidgetKind.folderList,
    _ => WidgetKind.text,
  };
}

/// What a live one-shot choice does when rendered as a button.
enum OptionAction { primary, secondary, cancel, destructive }

/// One choice in a dynamic-options enum field.
///
/// The backend ships these in the values envelope under
/// ``enum_options[path]`` for fields whose option list depends on
/// live system state (e.g. ALSA devices). [value] is what gets PUT
/// back to the server (a stable identifier — `hw:CARD=…,DEV=…` for
/// ALSA); [label] is what the user sees in the dropdown.
///
/// [description] is an optional dim second line shown under [label]
/// when the dropdown opens its bottom sheet — used for the ALSA PCM
/// mode (e.g. "HDMI Audio Output") and tags like "auto-convert" or
/// "not connected". The collapsed trigger row never shows it, so the
/// rest-state row stays uncluttered.
class OptionSpec {
  final String value;
  final String label;
  final String? description;
  final OptionAction? action;

  const OptionSpec({
    required this.value,
    required this.label,
    this.description,
    this.action,
  });

  factory OptionSpec.fromJson(Map<String, dynamic> j) => OptionSpec(
    value: j['value'] as String,
    label: j['label'] as String,
    description: j['description'] as String?,
    action: OptionAction.values.where((a) => a.name == j['action']).firstOrNull,
  );

  @override
  bool operator ==(Object other) =>
      other is OptionSpec &&
      other.value == value &&
      other.label == label &&
      other.description == description &&
      other.action == action;

  @override
  int get hashCode => Object.hash(value, label, description, action);
}

/// An error blocks Apply; a warning is shown beside the field and saved anyway.
enum IssueSeverity {
  error,
  warning;

  static IssueSeverity fromName(String? raw) =>
      raw == 'warning' ? IssueSeverity.warning : IssueSeverity.error;
}

/// Something the backend found wrong with a staged value. [path] is the
/// dotted field path; [index] narrows it to one item of a list field.
class ConfigIssue {
  final String path;
  final String message;
  final IssueSeverity severity;
  final int? index;

  const ConfigIssue({
    required this.path,
    required this.message,
    this.severity = IssueSeverity.error,
    this.index,
  });

  bool get isBlocking => severity == IssueSeverity.error;

  factory ConfigIssue.fromJson(Map<String, dynamic> j) => ConfigIssue(
    path: j['path'] as String? ?? '',
    message: j['message'] as String? ?? '',
    severity: IssueSeverity.fromName(j['severity'] as String?),
    index: j['index'] as int?,
  );
}

class BannerSpec {
  final String text;
  final Severity severity;
  final String? title;

  const BannerSpec({required this.text, required this.severity, this.title});

  factory BannerSpec.fromJson(Map<String, dynamic> j) => BannerSpec(
    text: j['text'] as String? ?? '',
    severity: Severity.fromName(j['severity'] as String?),
    title: j['title'] as String?,
  );
}

class Constraints {
  final double? ge;
  final double? le;
  final int? minLength;
  final int? maxLength;
  final double? step;
  final String? pattern;
  final String? unit;
  final double? sliderMin;
  final double? sliderMax;

  const Constraints({
    this.ge,
    this.le,
    this.minLength,
    this.maxLength,
    this.step,
    this.pattern,
    this.unit,
    this.sliderMin,
    this.sliderMax,
  });

  factory Constraints.fromJson(Map<String, dynamic> j) => Constraints(
    ge: (j['ge'] as num?)?.toDouble(),
    le: (j['le'] as num?)?.toDouble(),
    minLength: j['min_length'] as int?,
    maxLength: j['max_length'] as int?,
    step: (j['step'] as num?)?.toDouble(),
    pattern: j['pattern'] as String?,
    unit: j['unit'] as String?,
    sliderMin: (j['slider_min'] as num?)?.toDouble(),
    sliderMax: (j['slider_max'] as num?)?.toDouble(),
  );
}

/// What saving the field costs, as the server says it: taken in as it is
/// saved, or read once at startup, so a save needs the server restarted.
enum Apply {
  instant,
  restartRequired;

  /// Null for a name this app does not know, and for a server that does
  /// not say.
  static Apply? fromName(String? name) => switch (name) {
    'instant' => Apply.instant,
    'restart_required' => Apply.restartRequired,
    _ => null,
  };
}

/// Limits a field to when the one at [path] has one of [values].
class ActiveWhen {
  final String path;
  final List<String> values;

  const ActiveWhen(this.path, this.values);

  static ActiveWhen? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final path = raw['path'], values = raw['values'];
    if (path is! String || values is! List) return null;
    return ActiveWhen(path, [for (final v in values) v.toString()]);
  }
}

class FieldSpec {
  /// A one-shot action consumed on save, without restarting the server.
  final bool applyImmediately;
  final String path;
  final String label;
  final WidgetKind widget;
  final String type;
  final String? help;
  final String? helpDetails;
  final dynamic defaultValue;
  final bool readonly;
  // True when the value is resolved by the owning plugin at request time
  // (e.g. sub-feature status views). Implies readonly. Distinct so the
  // UI can choose to poll for changes vs. assume stability.
  final bool dynamic_;
  // The backend may have values to suggest for this open field. Flagged
  // rather than inferred from the resolved options: an empty result must
  // still show the browse control, or it would come and go.
  final bool dynamicOptions;
  final Importance importance;
  final Setup setup;

  /// What the server says a save costs; null from one that does not say.
  final Apply? apply;
  final List<String>? enumValues;
  final Constraints? constraints;

  /// Null when the field always has an effect.
  final ActiveWhen? activeWhen;

  /// Opens a group of its own, under this title, where a page lays its
  /// settings out in groups.
  final String? heading;

  const FieldSpec({
    this.applyImmediately = false,
    required this.path,
    required this.label,
    required this.widget,
    required this.type,
    this.help,
    this.helpDetails,
    this.defaultValue,
    this.readonly = false,
    this.dynamic_ = false,
    this.dynamicOptions = false,
    this.importance = Importance.simple,
    this.setup = Setup.hidden,
    this.apply,
    this.enumValues,
    this.constraints,
    this.activeWhen,
    this.heading,
  });

  /// Whether saving this field restarts the server: what `apply` says, or
  /// a restart from a server that does not say.
  bool get needsRestart => apply != Apply.instant;

  factory FieldSpec.fromJson(Map<String, dynamic> j) => FieldSpec(
    applyImmediately: j['apply_immediately'] == true,
    path: j['path'] as String,
    label: j['label'] as String,
    widget: WidgetKind.fromName(j['widget'] as String?),
    type: j['type'] as String,
    help: j['help'] as String?,
    helpDetails: j['help_details'] as String?,
    defaultValue: j['default'],
    readonly: j['readonly'] as bool? ?? false,
    dynamic_: j['dynamic'] as bool? ?? false,
    dynamicOptions: j['dynamic_options'] as bool? ?? false,
    importance: Importance.fromName(j['importance'] as String?),
    setup: Setup.fromName(j['setup'] as String?),
    apply: Apply.fromName(j['apply'] as String?),
    enumValues: (j['enum_values'] as List?)?.map((e) => e.toString()).toList(),
    constraints: j['constraints'] is Map
        ? Constraints.fromJson(
            (j['constraints'] as Map).cast<String, dynamic>(),
          )
        : null,
    heading: j['heading'] as String?,
  );
}

/// A JSON list of objects, each read by [fromJson]; empty where [raw] is null.
List<T> _listOf<T>(Object? raw, T Function(Map<String, dynamic>) fromJson) => [
  for (final e in (raw as List?) ?? const []) fromJson((e as Map).cast()),
];

/// One shape an entry of a collection, or a part of one, can take.
///
/// [key] is what the discriminator holds for this shape. Field and group paths
/// are relative to the entry.
class VariantSpec {
  final String key;
  final String label;
  final String? icon;
  final String? description;

  /// Fields whose values make up the card's second line.
  final List<String> summary;
  final List<FieldSpec> fields;
  final List<GroupSpec> groups;

  const VariantSpec({
    required this.key,
    required this.label,
    this.icon,
    this.description,
    this.summary = const [],
    this.fields = const [],
    this.groups = const [],
  });

  /// Every field of this shape, the ones inside its groups included.
  Iterable<FieldSpec> get allFields sync* {
    yield* fields;
    for (final group in groups) {
      yield* group.allFields;
    }
  }

  factory VariantSpec.fromJson(Map<String, dynamic> j) => VariantSpec(
    key: j['key'] as String? ?? '',
    label: j['label'] as String? ?? '',
    icon: j['icon'] as String?,
    description: j['description'] as String?,
    summary: ((j['summary'] as List?) ?? []).map((e) => e.toString()).toList(),
    fields: _listOf(j['fields'], FieldSpec.fromJson),
    groups: _listOf(j['groups'], GroupSpec.fromJson),
  );
}

/// A nested part of an entry: fields of its own, or — with [discriminator]
/// set — one of [variants], picked by writing its key there.
class GroupSpec {
  final String path;
  final String title;
  final List<FieldSpec> fields;
  final List<GroupSpec> groups;
  final String? discriminator;

  /// The variant the part takes while the entry leaves it unset.
  final String? defaultVariant;
  final List<VariantSpec> variants;

  const GroupSpec({
    required this.path,
    required this.title,
    this.fields = const [],
    this.groups = const [],
    this.discriminator,
    this.defaultVariant,
    this.variants = const [],
  });

  Iterable<FieldSpec> get allFields sync* {
    yield* fields;
    for (final group in groups) {
      yield* group.allFields;
    }
    for (final variant in variants) {
      yield* variant.allFields;
    }
  }

  factory GroupSpec.fromJson(Map<String, dynamic> j) => GroupSpec(
    path: j['path'] as String,
    title: j['title'] as String? ?? '',
    fields: _listOf(j['fields'], FieldSpec.fromJson),
    groups: _listOf(j['groups'], GroupSpec.fromJson),
    discriminator: j['discriminator'] as String?,
    defaultVariant: j['default'] as String?,
    variants: _listOf(j['variants'], VariantSpec.fromJson),
  );
}

/// A list of records the page shows as cards, each edited in a dialog.
///
/// The value at [path] is a list of objects, each with a stable `id`, written
/// back whole. Inside an entry, suggestions are keyed `<path>.<field path>`;
/// issues and set credentials name the entry by id, `<path>.<id>.<field path>`.
class CollectionSpec {
  final String path;
  final String title;
  final String? help;

  /// Written with an entry's shape when there is more than one.
  final String? discriminator;
  final List<VariantSpec> variants;

  /// Path of the sibling field the collection follows; null puts it first.
  final String? after;

  /// Sibling fields holding part of the same value in an older shape, for
  /// apps that cannot show the collection. One that shows it hides them.
  final List<String> replaces;

  /// Path of a read-only field reporting on the entries, shown with them
  /// rather than on its own.
  final String? status;

  /// What the server says a save of the whole list costs; null from one
  /// that does not say.
  final Apply? apply;

  const CollectionSpec({
    required this.path,
    required this.title,
    this.help,
    this.discriminator,
    this.variants = const [],
    this.after,
    this.replaces = const [],
    this.status,
    this.apply,
  });

  /// Whether saving this collection restarts the server: what `apply` says,
  /// or a restart from a server that does not say.
  bool get needsRestart => apply != Apply.instant;

  factory CollectionSpec.fromJson(Map<String, dynamic> j) => CollectionSpec(
    path: j['path'] as String,
    title: j['title'] as String? ?? '',
    help: j['help'] as String?,
    discriminator: j['discriminator'] as String?,
    variants: _listOf(j['variants'], VariantSpec.fromJson),
    after: j['after'] as String?,
    replaces: ((j['replaces'] as List?) ?? [])
        .map((e) => e.toString())
        .toList(),
    status: j['status'] as String?,
    apply: Apply.fromName(j['apply'] as String?),
  );
}

class SectionSpec {
  final String id;
  final String title;
  final String? help;
  final String? icon;
  final Importance importance;
  final List<BannerSpec> banners;
  final List<FieldSpec> fields;
  final List<CollectionSpec> collections;
  final List<SectionSpec> sections;

  /// Path of the sibling field the section comes before; null puts it after
  /// all of them.
  final String? before;

  const SectionSpec({
    required this.id,
    required this.title,
    this.help,
    this.icon,
    this.importance = Importance.simple,
    this.banners = const [],
    this.fields = const [],
    this.collections = const [],
    this.sections = const [],
    this.before,
  });

  factory SectionSpec.fromJson(Map<String, dynamic> j) => SectionSpec(
    id: j['id'] as String,
    title: j['title'] as String,
    help: j['help'] as String?,
    icon: j['icon'] as String?,
    importance: Importance.fromName(j['importance'] as String?),
    banners: _listOf(j['banners'], BannerSpec.fromJson),
    fields: _listOf(j['fields'], FieldSpec.fromJson),
    collections: _listOf(j['collections'], CollectionSpec.fromJson),
    sections: _listOf(j['sections'], SectionSpec.fromJson),
    before: j['before'] as String?,
  );
}

class ModuleSpec {
  final String id;
  final String kind; // "input_module" | "device"
  final String title;
  final String? icon;
  final ModuleIcons? icons;
  final List<BannerSpec> banners;
  // Top-level scalar fields of the module's config. Backend hoists these
  // out of an auto-generated "General" section so the client renders
  // them flat under the module header rather than inside a foldable.
  final List<FieldSpec> fields;
  final List<CollectionSpec> collections;
  final List<SectionSpec> sections;

  const ModuleSpec({
    required this.id,
    required this.kind,
    required this.title,
    this.icon,
    this.icons,
    this.banners = const [],
    this.fields = const [],
    this.collections = const [],
    this.sections = const [],
  });

  factory ModuleSpec.fromJson(Map<String, dynamic> j) => ModuleSpec(
    id: j['id'] as String,
    kind: j['kind'] as String,
    title: j['title'] as String,
    icon: j['icon'] as String?,
    icons: ModuleIcons.tryParse(j['icons']),
    banners: _listOf(j['banners'], BannerSpec.fromJson),
    fields: _listOf(j['fields'], FieldSpec.fromJson),
    collections: _listOf(j['collections'], CollectionSpec.fromJson),
    sections: _listOf(j['sections'], SectionSpec.fromJson),
  );

  /// Every field in the module, its sections' included.
  Iterable<FieldSpec> get allFields sync* {
    yield* fields;
    yield* _fieldsWithin(sections);
  }

  /// Every collection in the module, its sections' included.
  Iterable<CollectionSpec> get allCollections sync* {
    yield* collections;
    yield* _collectionsWithin(sections);
  }

  Iterable<String> get settingPaths sync* {
    yield* fields.map((f) => f.path);
    yield* allCollections.map((c) => c.path);
    Iterable<String> within(List<SectionSpec> sections) sync* {
      for (final section in sections) {
        yield* section.fields.map((f) => f.path);
        yield* within(section.sections);
      }
    }

    yield* within(sections);
  }

  /// The collection shown in place of the field at [path], or null.
  CollectionSpec? collectionReplacing(String path) =>
      allCollections.where((c) => c.replaces.contains(path)).firstOrNull;

  /// The module's own on/off field, which its header shows as a switch.
  FieldSpec? get enabledField =>
      fields.where((f) => f.path.endsWith('.enabled')).firstOrNull;
}

Iterable<FieldSpec> _fieldsWithin(List<SectionSpec> sections) sync* {
  for (final section in sections) {
    yield* section.fields;
    yield* _fieldsWithin(section.sections);
  }
}

Iterable<CollectionSpec> _collectionsWithin(List<SectionSpec> sections) sync* {
  for (final section in sections) {
    yield* section.collections;
    yield* _collectionsWithin(section.sections);
  }
}

class PageSpec {
  final String id;
  final String title;
  final String? icon;
  final List<BannerSpec> banners;
  final List<SectionSpec> sections;
  final List<ModuleSpec> modules;

  const PageSpec({
    required this.id,
    required this.title,
    this.icon,
    this.banners = const [],
    this.sections = const [],
    this.modules = const [],
  });

  factory PageSpec.fromJson(Map<String, dynamic> j) => PageSpec(
    id: j['id'] as String,
    title: j['title'] as String,
    icon: j['icon'] as String?,
    banners: _listOf(j['banners'], BannerSpec.fromJson),
    sections: _listOf(j['sections'], SectionSpec.fromJson),
    modules: _listOf(j['modules'], ModuleSpec.fromJson),
  );
}

class PresentationSchema {
  final String schemaVersion;
  // Hierarchical SIMPLE view: pages → modules → sections → fields. The
  // backend has already pruned EXPERT-tier content from this tree.
  final List<PageSpec> pages;
  // Flat list of every settable field across the whole config tree,
  // sorted by dotted path. Backs the about:config-style search screen
  // and includes both tiers so a single search surfaces everything.
  final List<FieldSpec> expertFields;

  const PresentationSchema({
    required this.schemaVersion,
    required this.pages,
    this.expertFields = const [],
  });

  /// Fields in display order, including live status omitted from the expert list.
  Iterable<FieldSpec> get pageFields sync* {
    for (final page in pages) {
      yield* _fieldsWithin(page.sections);
      for (final module in page.modules) {
        yield* module.allFields;
      }
    }
  }

  /// The settable field at [path], or null when this schema has none.
  FieldSpec? field(String path) => expertFields
      .followedBy(pageFields)
      .where((f) => f.path == path)
      .firstOrNull;

  /// The collection at [path], or null when this schema has none.
  CollectionSpec? collection(String path) {
    Iterable<CollectionSpec> all() sync* {
      for (final page in pages) {
        yield* _collectionsWithin(page.sections);
        for (final module in page.modules) {
          yield* module.allCollections;
        }
      }
    }

    return all().where((c) => c.path == path).firstOrNull;
  }

  factory PresentationSchema.fromJson(Map<String, dynamic> j) =>
      PresentationSchema(
        schemaVersion: j['schema_version'] as String,
        pages: _listOf(j['pages'], PageSpec.fromJson),
        expertFields: _listOf(j['expert_fields'], FieldSpec.fromJson),
      );
}
