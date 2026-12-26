import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logger/logger.dart' show Logger;

import '../data_model/collection_entry.dart';
import '../data_model/configuration_sections.dart';
import '../data_model/presentation_schema.dart';
import '../utils/json_equality.dart';
import 'connection_settings_provider.dart';
import 'kalinka_player_api_provider.dart';
import 'settings_binding.dart';

/// How long an edit settles before the server is asked what it thinks of it.
const _validationDelay = Duration(milliseconds: 300);

final _logger = Logger();

/// Build the menu and its pages from the same server capabilities.
final configurationSectionsProvider = Provider<ConfigurationSections>((ref) {
  return ConfigurationSections(
    ref.watch(settingsProvider.select((s) => s.schema)),
  );
});

/// Settings state keyed entirely by flat dotted paths (`base_config.server.port`,
/// `input_modules.qobuz.email`, …). The backend owns the presentation schema —
/// we never regroup, relabel, or re-derive anything on the client.
class SettingsState {
  final PresentationSchema? schema;
  final String? schemaVersion;
  final Map<String, dynamic> values; // Path → server value
  // Credentials the server holds a value for. It never sends the value, so
  // these paths are absent from [values].
  final Set<String> secretsSet;
  // Per-path option lists for enum widgets whose choices are resolved
  // live by the backend (ALSA devices today). When an entry exists for
  // a field's path, the renderer uses it in preference to the schema's
  // static enum_values. Refreshed on every loadConfig — hot-plug shows
  // up on the next refresh.
  final Map<String, List<OptionSpec>> enumOptions;
  final Map<String, dynamic> stagedChanges;
  // What the server says is wrong with the staged values, by field path.
  // Replaced wholesale on every check — a fixed row just stops appearing.
  final Map<String, List<ConfigIssue>> issues;
  final bool isLoading;
  final String? error;

  const SettingsState({
    this.schema,
    this.schemaVersion,
    this.values = const {},
    this.secretsSet = const {},
    this.enumOptions = const {},
    this.stagedChanges = const {},
    this.issues = const {},
    this.isLoading = false,
    this.error,
  });

  int get pendingCount => stagedChanges.length;
  bool get hasPendingChanges => stagedChanges.isNotEmpty;

  bool isImmediateAction(String path) =>
      schema?.field(path)?.applyImmediately == true;

  /// Whether the server takes a save of [path] in as it is made: the field,
  /// or the collection, at that path says so. A path with neither restarts.
  bool appliesLive(String path) {
    final field = schema?.field(path);
    if (field != null) return !field.needsRestart;
    return schema?.collection(path)?.needsRestart == false;
  }

  /// Whether applying what is staged leaves the server running: every
  /// staged path is one the server takes in as it is saved.
  bool get onlyLiveChanges =>
      hasPendingChanges && stagedChanges.keys.every(appliesLive);

  bool get onlyImmediateChanges =>
      hasPendingChanges && stagedChanges.keys.every(isImmediateAction);

  /// Staged value if present, else the last-known server value.
  dynamic getEffective(String path) {
    if (stagedChanges.containsKey(path)) return stagedChanges[path];
    return values[path];
  }

  bool isStaged(String path) => stagedChanges.containsKey(path);

  bool hasHiddenSecret(String path) =>
      !stagedChanges.containsKey(path) && secretsSet.contains(path);

  /// Live option list for [path] if the backend resolved one this
  /// refresh, else null (caller should fall back to the schema's
  /// static enum_values).
  List<OptionSpec>? optionsFor(String path) => enumOptions[path];

  List<ConfigIssue> issuesFor(String path) => issues[path] ?? const [];

  /// True while something staged cannot be saved as written. Apply stays out
  /// of reach until it is fixed: a batch is refused whole, so sending it
  /// would spend a restart to be told the same thing.
  bool get hasBlockingIssues =>
      issues.values.any((forPath) => forPath.any((i) => i.isBlocking));

  SettingsState copyWith({
    PresentationSchema? schema,
    String? schemaVersion,
    Map<String, dynamic>? values,
    Set<String>? secretsSet,
    Map<String, List<OptionSpec>>? enumOptions,
    Map<String, dynamic>? stagedChanges,
    Map<String, List<ConfigIssue>>? issues,
    bool? isLoading,
    String? error,
  }) {
    return SettingsState(
      schema: schema ?? this.schema,
      schemaVersion: schemaVersion ?? this.schemaVersion,
      values: values ?? this.values,
      secretsSet: secretsSet ?? this.secretsSet,
      enumOptions: enumOptions ?? this.enumOptions,
      stagedChanges: stagedChanges ?? this.stagedChanges,
      issues: issues ?? this.issues,
      isLoading: isLoading ?? this.isLoading,
      error: error,
    );
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, SettingsState>(
  SettingsNotifier.new,
);

/// The server's own settings as a [SettingsBinding], so the schema widgets
/// render `/server/config` without depending on this provider directly.
class ServerSettingsBinding implements SettingsActionBinding {
  final SettingsState state;
  final SettingsNotifier notifier;

  const ServerSettingsBinding(this.state, this.notifier);

  @override
  dynamic effectiveValue(String path) => state.getEffective(path);

  @override
  bool isStaged(String path) => state.isStaged(path);

  @override
  bool hasHiddenSecret(String path) => state.hasHiddenSecret(path);

  @override
  List<OptionSpec>? optionsFor(String path) => state.optionsFor(path);

  @override
  List<ConfigIssue> issuesFor(String path) => state.issuesFor(path);

  @override
  void stage(String path, dynamic value) => notifier.stageChange(path, value);

  @override
  Future<void> refreshOptions() => notifier.refreshOptions();

  @override
  String? actionStatus(String path) {
    final next = state.schema?.pageFields
        .skipWhile((f) => f.path != path)
        .skip(1)
        .firstOrNull;
    if (next == null || !next.dynamic_ || !next.path.endsWith('.status_view')) {
      return null;
    }
    return state.values[next.path]?.toString().trim();
  }

  @override
  Future<bool> runAction(String path, OptionSpec option) =>
      notifier._runAction(path, option, state.schema);

  @override
  Future<void> refreshActions() => notifier._refreshLiveSettings();
}

class SettingsNotifier extends Notifier<SettingsState> {
  Timer? _validationTimer;
  int _loadGeneration = 0;
  bool _libraryChanged = false;
  int _liveRevision = 0;
  final _runningActions = <String>{};
  // Bumped on every check so a slow answer cannot land on top of a newer one.
  int _validationGeneration = 0;

  int _server() => ref.read(connectionSettingsProvider).serverChoice;

  /// Whether the app was pointed at another server since [server] was asked,
  /// so its answer belongs to settings no longer shown.
  bool _stale(int server) => !ref.mounted || _server() != server;

  @override
  SettingsState build() {
    // Another server's settings, staged or loaded, say nothing about this one.
    ref.watch(connectionSettingsProvider.select((s) => s.serverChoice));
    _dropLiveRead();
    _libraryChanged = false;
    _runningActions.clear();
    ref.onDispose(() => _validationTimer?.cancel());
    return const SettingsState();
  }

  /// A storage action changed a collection outside the Settings editor.
  Future<void> libraryChanged({required bool restarting}) async {
    _libraryChanged = true;
    _loadGeneration++;
    if (!restarting) await loadConfig(preserveStagedChanges: true);
  }

  Map<String, dynamic> _updatedDrafts(Map<String, dynamic> values) {
    final staged = {...state.stagedChanges};
    for (final path in state.stagedChanges.keys) {
      if (state.schema?.collection(path) == null ||
          jsonEquals(state.values[path], values[path])) {
        continue;
      }
      final old = {for (final row in entriesOf(state.values[path])) row['id']};
      final fresh = entriesOf(values[path]);
      final current = {for (final row in fresh) row['id']};
      final draft = entriesOf(staged[path]);
      final edited = {for (final row in draft) row['id']};
      final merged = [
        for (final row in draft)
          if (!old.contains(row['id']) || current.contains(row['id'])) row,
        for (final row in fresh)
          if (!old.contains(row['id']) && !edited.contains(row['id'])) row,
      ];
      if (jsonEquals(merged, fresh)) {
        staged.remove(path);
      } else {
        staged[path] = merged;
      }
    }
    return staged;
  }

  Future<void> loadConfig({bool preserveStagedChanges = false}) async {
    final server = _server();
    final generation = ++_loadGeneration;
    _dropLiveRead();
    state = state.copyWith(isLoading: true, error: null);
    try {
      final api = ref.read(kalinkaProxyProvider);
      // Fetch schema + values in parallel.
      final results = await Future.wait([
        api.getSettingsSchema(),
        api.getSettings(),
      ]);
      if (_stale(server) || generation != _loadGeneration) return;
      final schema = results[0] as PresentationSchema;
      final envelope = (results[1] as Map).cast<String, dynamic>();
      final values = (envelope['values'] as Map? ?? {}).cast<String, dynamic>();
      final secretsSet = (envelope['secrets_set'] as List? ?? const [])
          .cast<String>()
          .toSet();
      // Dynamic options: `{path: [{value, label}, …]}`. Present only for
      // fields the server resolves live (shares it found, drives plugged
      // in); absent fields fall back to the schema's static enum_values.
      final enumOptions = _optionsFromEnvelope(envelope);
      final staged = !preserveStagedChanges
          ? <String, dynamic>{}
          : _libraryChanged
          ? _updatedDrafts(values)
          : state.stagedChanges;
      final revalidate = _libraryChanged && staged.isNotEmpty;
      _libraryChanged = false;
      _validationGeneration++;

      state = state.copyWith(
        schema: schema,
        // The values endpoint reports its own schema_version; if the two
        // disagree (plugin reloaded between the two fetches), the schema's
        // version wins — UI rendering is driven by it.
        schemaVersion: schema.schemaVersion,
        values: values,
        secretsSet: secretsSet,
        enumOptions: enumOptions,
        stagedChanges: staged,
        issues: {},
        isLoading: false,
      );
      if (revalidate) _scheduleValidation();
      await _refreshServerName(values);
    } catch (e) {
      if (_stale(server) || generation != _loadGeneration) return;
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  /// Reads the suggestions again and refreshes the connection's name. What
  /// the user has staged and what the server said about it stay as they are.
  /// A read still out, an action's own included, is joined rather than raced.
  Future<void> refreshOptions() async {
    try {
      await (_liveRead ?? _refreshLiveSettings());
    } catch (_) {
      // A failed suggestions refresh leaves existing choices usable.
    }
  }

  Future<void>? _liveRead;

  /// Read actions, status and credential presence in one snapshot, keeping drafts.
  Future<void> _refreshLiveSettings() {
    late final Future<void> read;
    read = _readLiveSettings().whenComplete(() {
      if (identical(_liveRead, read)) _liveRead = null;
    });
    return _liveRead = read;
  }

  /// A read begun before a save or a full load is out of date after it.
  void _dropLiveRead() {
    _liveRevision++;
    _liveRead = null;
  }

  Future<void> _readLiveSettings() async {
    final server = _server();
    final revision = ++_liveRevision;
    final envelope = await ref.read(kalinkaProxyProvider).getSettings();
    if (_stale(server) || revision != _liveRevision || state.isLoading) {
      return;
    }
    final values = (envelope['values'] as Map? ?? {}).cast<String, dynamic>();
    final options = _optionsFromEnvelope(envelope);
    final secrets = (envelope['secrets_set'] as List?)?.cast<String>().toSet();
    final changed = {
      for (final field in state.schema?.pageFields ?? const <FieldSpec>[])
        if (field.dynamic_ &&
            !jsonEquals(values[field.path], state.values[field.path]))
          field.path: values[field.path],
    };
    if (changed.isNotEmpty ||
        !jsonEquals(options, state.enumOptions) ||
        (secrets != null && !setEquals(secrets, state.secretsSet))) {
      state = state.copyWith(
        values: {...state.values, ...changed},
        enumOptions: options,
        secretsSet: secrets,
        error: state.error,
      );
    }
    await _refreshServerName(values);
  }

  Future<void> _refreshServerName(Map<String, dynamic> values) async {
    // Only the server's confirmed value is authoritative, never a local draft
    // or a schema default. Older servers may omit the field altogether.
    final name = values['base_config.server.service_name'];
    if (name is! String || name.trim().isEmpty) return;
    try {
      await ref.read(connectionSettingsProvider.notifier).updateName(name);
    } catch (e) {
      // Remembering the label must not make a successful config read fail.
      _logger.w('Could not remember the server name', error: e);
    }
  }

  static Map<String, List<OptionSpec>> _optionsFromEnvelope(
    Map<String, dynamic> envelope,
  ) {
    final raw = (envelope['enum_options'] as Map? ?? {})
        .cast<String, dynamic>();
    final parsed = <String, List<OptionSpec>>{};
    raw.forEach((path, options) {
      if (options is List) {
        parsed[path] = options
            .whereType<Map>()
            .map((e) => OptionSpec.fromJson(e.cast<String, dynamic>()))
            .toList();
      }
    });
    return parsed;
  }

  /// Stage a change for ``path``. If the new value matches the current
  /// server-side value (i.e. the user just typed their way back to the
  /// original), the entry is *unstaged* instead — the row no longer
  /// shows the "Staged" pill and the pending-changes counter goes back
  /// down. Without this, manually reverting an edit would leave a
  /// no-op change in the staging area and dirty the apply button.
  void stageChange(String path, dynamic value) {
    if (jsonEquals(value, _stored(path))) {
      if (state.stagedChanges.containsKey(path)) unstageChange(path);
      return;
    }
    final existing = state.stagedChanges[path];
    if (jsonEquals(value, existing)) return; // No-op write
    final newStaged = Map<String, dynamic>.from(state.stagedChanges);
    newStaged[path] = value;
    state = state.copyWith(stagedChanges: newStaged);
    _scheduleValidation();
  }

  /// The server's value at [path] for telling a revert from an edit. An unset
  /// credential is empty; a held one is unknown and matches nothing.
  dynamic _stored(String path) {
    if (state.values.containsKey(path) || state.secretsSet.contains(path)) {
      return state.values[path];
    }
    return _isSecret(path) ? '' : null;
  }

  bool _isSecret(String path) =>
      state.schema?.field(path)?.widget == WidgetKind.password;

  void unstageChange(String path) {
    final newStaged = Map<String, dynamic>.from(state.stagedChanges);
    newStaged.remove(path);
    state = state.copyWith(stagedChanges: newStaged);
    _scheduleValidation();
  }

  /// Takes back every staged change under [root] except [keep]: what was
  /// entered for something that has just been switched off.
  void unstageUnder(String root, {String? keep}) {
    final kept = {
      for (final e in state.stagedChanges.entries)
        if (!e.key.startsWith(root) || e.key == keep) e.key: e.value,
    };
    if (kept.length == state.stagedChanges.length) return;
    state = state.copyWith(stagedChanges: kept);
    _scheduleValidation();
  }

  void discardAll() {
    _validationTimer?.cancel();
    _validationGeneration++;
    state = state.copyWith(stagedChanges: {}, issues: {});
  }

  void _scheduleValidation() {
    _validationTimer?.cancel();
    if (state.stagedChanges.isEmpty) {
      _validationGeneration++;
      state = state.copyWith(issues: {});
      return;
    }
    // Nothing to check against until the schema has been read.
    if (state.schemaVersion == null) return;
    _validationTimer = Timer(_validationDelay, validateStaged);
  }

  /// Ask the server what it makes of everything staged, and show its answer.
  /// The whole set goes every time, not just the field that changed: a value
  /// can be fine beside one edit and wrong beside another.
  /// The last word before a restart is spent on what is staged: runs the
  /// check now, as one may still be pending and the server may have changed
  /// its mind, and says whether the server takes all of it. It refuses a
  /// batch whole, so one refused value would cost the restart.
  Future<bool> readyToApply() async {
    final server = _server();
    await validateStaged();
    return !_stale(server) && !state.hasBlockingIssues;
  }

  Future<void> validateStaged() async {
    _validationTimer?.cancel();
    final version = state.schemaVersion;
    final staged = Map<String, dynamic>.from(state.stagedChanges);
    final generation = ++_validationGeneration;
    final server = _server();
    if (version == null || staged.isEmpty) return;
    try {
      final api = ref.read(kalinkaProxyProvider);
      final issues = await api.validateSettings(
        schemaVersion: version,
        changes: staged,
      );
      if (_stale(server) || generation != _validationGeneration) return;
      state = state.copyWith(issues: _byPath(issues));
    } catch (e) {
      // Not worth reporting: a page that cannot reach the server has bigger
      // news to show, and the save refuses on its own if the value is bad.
      _logger.d('Validating staged settings failed: $e');
      if (!_stale(server) && generation == _validationGeneration) {
        state = state.copyWith(issues: {});
      }
    }
  }

  static Map<String, List<ConfigIssue>> _byPath(List<ConfigIssue> issues) {
    final grouped = <String, List<ConfigIssue>>{};
    for (final issue in issues) {
      grouped.putIfAbsent(issue.path, () => []).add(issue);
    }
    return grouped;
  }

  /// A saved collection as the server now holds it: each credential an entry
  /// carried is taken out and kept only as set, the way a reload reports it.
  static List<Map<String, dynamic>> _withoutSecrets(
    CollectionSpec collection,
    dynamic value,
    Set<String> secrets,
  ) => [
    for (final entry in entriesOf(value))
      _entryWithoutSecrets(collection, copyEntry(entry), secrets),
  ];

  static Map<String, dynamic> _entryWithoutSecrets(
    CollectionSpec collection,
    Map<String, dynamic> entry,
    Set<String> secrets,
  ) {
    final fields = collection.variantOf(entry)?.allFields ?? const [];
    for (final field in fields) {
      if (field.widget != WidgetKind.password ||
          !entryHasPath(entry, field.path)) {
        continue;
      }
      final secret = readEntryPath(entry, field.path);
      removeEntryPath(entry, field.path);
      final at = '${collection.entryPath(entry)}.${field.path}';
      if (secret is String && secret.isNotEmpty) {
        secrets.add(at);
      } else {
        secrets.remove(at);
      }
    }
    return entry;
  }

  /// One action per field, with no optimistic copy of the one-shot value.
  Future<bool> _runAction(
    String path,
    OptionSpec option,
    PresentationSchema? schema,
  ) async {
    final server = _server();
    if (state.isLoading ||
        state.schema != schema ||
        !state.isImmediateAction(path) ||
        option.action == null ||
        !(state.optionsFor(path)?.contains(option) ?? false) ||
        !_runningActions.add(path)) {
      throw StateError('This action is unavailable.');
    }
    _dropLiveRead();
    try {
      await applyLiveSetting(path, option.value);
      if (_stale(server)) return true;
      try {
        await _refreshLiveSettings();
        return true;
      } catch (_) {
        return false;
      }
    } finally {
      if (!_stale(server)) _runningActions.remove(path);
    }
  }

  /// Save only this live field, preserving all unrelated settings drafts.
  Future<void> applyLiveSetting(String path, dynamic value) async {
    final server = _server();
    if (state.schema == null) await loadConfig(preserveStagedChanges: true);
    if (_stale(server)) throw StateError('The connected streamer changed');
    if (!state.appliesLive(path)) {
      throw StateError('This setting requires Configuration on this server');
    }
    await ref
        .read(kalinkaProxyProvider)
        .saveSettings(
          schemaVersion: state.schemaVersion!,
          changes: {path: value},
        );
    if (_stale(server)) return;
    _dropLiveRead();
    if (state.isImmediateAction(path)) return;
    final staged = {...state.stagedChanges};
    if (jsonEquals(staged[path], value)) staged.remove(path);
    state = state.copyWith(
      values: {...state.values, path: value},
      stagedChanges: staged,
    );
    _scheduleValidation();
  }

  Future<void> applyChanges({
    bool deferImmediate = false,
    bool onlyImmediate = false,
  }) async {
    if (_libraryChanged) {
      final server = _server();
      await loadConfig(preserveStagedChanges: true);
      if (_stale(server) || _libraryChanged) {
        throw StateError('Refresh My Library before saving settings.');
      }
    }
    final version = state.schemaVersion;
    if (version == null || state.stagedChanges.isEmpty) return;
    // Only what is sent here is saved; an edit staged during the round trip
    // stays pending.
    final changes = {
      for (final entry in state.stagedChanges.entries)
        if ((!deferImmediate || !state.isImmediateAction(entry.key)) &&
            (!onlyImmediate || state.isImmediateAction(entry.key)))
          entry.key: entry.value,
    };
    if (changes.isEmpty) return;
    final server = _server();
    try {
      final api = ref.read(kalinkaProxyProvider);
      final saved = await api.saveSettings(
        schemaVersion: version,
        changes: changes,
      );
      if (_stale(server)) return;
      _dropLiveRead();
      // Fold staged → values on success; a credential is kept only as set.
      final newValues = Map<String, dynamic>.from(state.values);
      final newSecrets = Set<String>.from(state.secretsSet);
      changes.forEach((path, value) {
        final collection = state.schema?.collection(path);
        if (collection != null) {
          newValues[path] = _withoutSecrets(collection, value, newSecrets);
          return;
        }
        if (!_isSecret(path)) {
          newValues[path] = value;
          return;
        }
        newValues.remove(path);
        if (value is String && value.isNotEmpty) {
          newSecrets.add(path);
        } else {
          newSecrets.remove(path);
        }
      });
      final unsent = {
        for (final e in state.stagedChanges.entries)
          if (!changes.containsKey(e.key) ||
              !jsonEquals(changes[e.key], e.value))
            e.key: e.value,
      };
      _validationGeneration++;
      state = state.copyWith(
        values: newValues,
        // The server's word where it gives one: only it knows whether a
        // saved credential outlived the change.
        secretsSet: saved ?? newSecrets,
        stagedChanges: unsent,
        issues: {},
      );
      if (unsent.isNotEmpty) _scheduleValidation();
    } on SettingsValidationException catch (e) {
      // Nothing was saved, so the staged set stands; mark the rows it is about.
      if (!_stale(server)) {
        _validationGeneration++;
        state = state.copyWith(issues: _byPath(e.issues), error: e.detail);
      }
      rethrow;
    } catch (e) {
      if (!_stale(server)) state = state.copyWith(error: 'Failed to save: $e');
      rethrow;
    }
  }
}
