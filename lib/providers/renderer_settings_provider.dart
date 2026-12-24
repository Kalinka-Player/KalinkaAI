import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/presentation_schema.dart'
    show ConfigIssue, FieldSpec, OptionSpec, SectionSpec;
import '../data_model/renderer_config.dart';
import '../data_model/renderer_config_adapter.dart';
import 'kalinka_player_api_provider.dart';
import 'renderer_preview_provider.dart';
import 'settings_binding.dart';

/// One renderer's settings page: what the renderer reported, plus the edits
/// the user has staged but not applied.
///
/// Deliberately not folded into [settingsProvider]: these values live on the
/// renderer, are written path by path with no schema-version precondition, and
/// apply without restarting the server. Only the *rendering* is shared, via
/// [SettingsBinding].
class RendererSettingsState {
  /// The simple page — expert-tier fields are not in it.
  final List<SectionSpec> sections;

  /// Every field the renderer declared, flat and sorted by path, for the
  /// expert list.
  final List<FieldSpec> expertFields;

  /// Path → value as the renderer reported it, typed for the controls.
  final Map<String, dynamic> values;
  final Map<String, List<OptionSpec>> options;
  final Map<String, RendererApplyCost> applyCosts;
  final Map<String, dynamic> staged;

  final bool loading;
  final bool saving;

  /// Set when loading or saving failed; already phrased for the user.
  final String? error;

  /// True once a load has completed, so an empty page can be told apart from
  /// one that has not arrived yet.
  final bool loaded;
  final bool supportsFirImport, matchesFirRates;
  final FirResponseCurve? firResponse;

  const RendererSettingsState({
    this.sections = const [],
    this.expertFields = const [],
    this.values = const {},
    this.options = const {},
    this.applyCosts = const {},
    this.staged = const {},
    this.loading = false,
    this.saving = false,
    this.error,
    this.loaded = false,
    this.supportsFirImport = false,
    this.matchesFirRates = false,
    this.firResponse,
  });

  factory RendererSettingsState.fromSnapshot(RendererConfigSnapshot snapshot) {
    final view = adaptRendererConfig(snapshot);
    final fir = snapshot.sections
        .expand((s) => s.fields)
        .where((f) => f.path == RendererConfigField.rewFirProfile)
        .firstOrNull;
    return RendererSettingsState(
      supportsFirImport: fir?.supportsFirImport ?? false,
      matchesFirRates: fir?.matchesFirRates ?? false,
      firResponse: fir?.value == 'off' ? null : fir?.firResponse,
      sections: view.sections,
      expertFields: view.expertFields,
      values: view.values,
      options: view.options,
      applyCosts: view.applyCosts,
      loaded: true,
    );
  }

  /// A saved name can reach this snapshot before the renderer announces it.
  String? get configuredName => switch (values[RendererConfigField.namePath]) {
    final String name when name.isNotEmpty => name,
    _ => null,
  };

  bool get hasHeadroom =>
      values.containsKey('dsp.preamp_enabled') ||
      values.containsKey('dsp.preamp') ||
      values.containsKey('dsp.preamp_db');

  /// What the server converts for this output, a destination of its own; null
  /// from a server that does not convert.
  SectionSpec? get conversion =>
      sections.where((s) => s.id == _conversionId).firstOrNull;

  /// What the chosen option of the field at [path] is called.
  String? optionLabel(String path) => options[path]
      ?.where((o) => o.value == values[path]?.toString())
      .firstOrNull
      ?.label;

  /// [expertFields] of the output itself.
  List<FieldSpec> get outputFields => [
    for (final f in expertFields)
      if (!f.path.startsWith('$_conversionId.')) f,
  ];

  static const _conversionId = 'core.transcoder';

  bool writable(String path) =>
      expertFields.any((field) => field.path == path && !field.readonly);

  bool get hasPeq => values.containsKey('dsp.profile');
  bool get hasFir => values.containsKey(RendererConfigField.rewFirProfile);
  bool get hasRoomEq => hasPeq || hasFir || hasHeadroom;

  Set<String> get roomEqFields => hasRoomEq
      ? const {
          RendererConfigField.rewFirProfile,
          'dsp.profile',
          'dsp.enabled',
          'dsp.bypass',
          'dsp.preamp_enabled',
          'dsp.preamp',
          'dsp.preamp_db',
        }
      : const {};

  int get pendingCount => staged.length;
  bool get hasPendingChanges => staged.isNotEmpty;

  /// The worst cost among the staged fields — what applying them will cost.
  RendererApplyCost get pendingCost {
    var worst = RendererApplyCost.unknown;
    for (final path in staged.keys) {
      final cost = applyCosts[path] ?? RendererApplyCost.unknown;
      if (cost.severity > worst.severity) worst = cost;
    }
    return worst;
  }

  RendererSettingsState copyWith({
    List<SectionSpec>? sections,
    List<FieldSpec>? expertFields,
    Map<String, dynamic>? values,
    Map<String, List<OptionSpec>>? options,
    Map<String, RendererApplyCost>? applyCosts,
    Map<String, dynamic>? staged,
    bool? loading,
    bool? saving,
    String? error,
    bool clearError = false,
    bool? loaded,
  }) => RendererSettingsState(
    sections: sections ?? this.sections,
    expertFields: expertFields ?? this.expertFields,
    values: values ?? this.values,
    options: options ?? this.options,
    applyCosts: applyCosts ?? this.applyCosts,
    staged: staged ?? this.staged,
    loading: loading ?? this.loading,
    saving: saving ?? this.saving,
    error: clearError ? null : (error ?? this.error),
    loaded: loaded ?? this.loaded,
    supportsFirImport: supportsFirImport,
    matchesFirRates: matchesFirRates,
    firResponse: firResponse,
  );
}

class RendererSettingsNotifier extends Notifier<RendererSettingsState> {
  RendererSettingsNotifier(this.rendererId);

  final String rendererId;

  /// Bumped per load so a slow response can't overwrite a newer one.
  int _generation = 0;

  @override
  RendererSettingsState build() => const RendererSettingsState();

  /// [keepStaged] carries edits not yet applied over to the new snapshot, for
  /// a reload the user did not ask for.
  Future<void> load({bool keepStaged = false}) async {
    final generation = ++_generation;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final snapshot = await ref
          .read(kalinkaProxyProvider)
          .getRendererConfig(rendererId);
      if (_stale(generation)) return;
      final next = RendererSettingsState.fromSnapshot(snapshot);
      state = next.copyWith(
        // A reload is the renderer's word on what is in effect; edits that
        // were never applied do not survive one the user asked for.
        staged: keepStaged ? _stillStaged(next.values) : const {},
        saving: state.saving,
      );
    } on RendererConfigException catch (e) {
      if (_stale(generation)) return;
      state = state.copyWith(loading: false, error: e.message, loaded: true);
    } catch (e) {
      if (_stale(generation)) return;
      state = state.copyWith(
        loading: false,
        error: 'Couldn’t load settings: $e',
        loaded: true,
      );
    }
  }

  /// The staged edits to fields [values] holds unchanged; applying one the
  /// renderer has since moved, like a card change's device, would undo it.
  Map<String, dynamic> _stillStaged(Map<String, dynamic> values) => {
    for (final MapEntry(:key, :value) in state.staged.entries)
      if (values.containsKey(key) &&
          values[key] == state.values[key] &&
          values[key] != value)
        key: value,
  };

  /// Record an edit. Staging back to the stored value unstages instead, so
  /// typing your way back to the original clears the pending count.
  void stage(String path, dynamic value) {
    if (value == state.values[path]) {
      if (!state.staged.containsKey(path)) return;
      final next = Map<String, dynamic>.from(state.staged)..remove(path);
      state = state.copyWith(staged: next);
      return;
    }
    if (state.staged.containsKey(path) && state.staged[path] == value) return;
    state = state.copyWith(
      staged: Map<String, dynamic>.from(state.staged)..[path] = value,
    );
  }

  void discard() {
    if (state.staged.isEmpty) return;
    state = state.copyWith(staged: const {}, clearError: true);
  }

  /// Write the staged edits, or just [immediate] for a live control.
  ///
  /// The reply carries what actually took effect, but a change can also
  /// reshape the page — a driver switch reveals different fields, the device
  /// list moves — so the renderer's next snapshot, not the reply, becomes the
  /// new page. The reply is kept only to report what it refused.
  Future<void> save({Map<String, dynamic>? immediate}) async {
    final edits = immediate ?? state.staged;
    if (edits.isEmpty || state.saving) return;
    final changes = {
      for (final entry in edits.entries)
        entry.key: encodeRendererValue(entry.value),
    };
    // A load already under way would land with the edits gone and Apply on
    // again; the save reloads once it is done.
    _generation++;
    state = state.copyWith(saving: true, loading: false, clearError: true);
    final List<RendererConfigOutcome> rejected;
    try {
      final result = await ref
          .read(kalinkaProxyProvider)
          .updateRendererConfig(rendererId, changes);
      rejected = result.rejected.toList();
    } on RendererConfigException catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(saving: false, error: e.message);
      return;
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(saving: false, error: 'Couldn’t save: $e');
      return;
    }
    if (!ref.mounted) return;
    ref.invalidate(rendererPreviewProvider(rendererId));
    await load(keepStaged: immediate != null);
    if (!ref.mounted) return;
    state = state.copyWith(
      saving: false,
      error: rejected.isEmpty ? null : _rejectionMessage(rejected),
    );
  }

  static String _rejectionMessage(List<RendererConfigOutcome> rejected) {
    final first = rejected.first;
    final detail = first.error.isEmpty
        ? 'the renderer refused it'
        : first.error;
    if (rejected.length == 1) return '${first.path}: $detail';
    return '${rejected.length} settings were refused — ${first.path}: $detail';
  }

  bool _stale(int generation) => !ref.mounted || generation != _generation;
}

/// Kept only while a page shows it, so a sound card change reloads only
/// settings on screen.
final rendererSettingsProvider = NotifierProvider.autoDispose
    .family<RendererSettingsNotifier, RendererSettingsState, String>(
      RendererSettingsNotifier.new,
    );

/// A renderer's settings as a [SettingsBinding], so the schema widgets render
/// them without knowing where they came from.
class RendererSettingsBinding implements SettingsBinding {
  final RendererSettingsState state;
  final void Function(String path, dynamic value) onEdit;

  const RendererSettingsBinding(this.state, this.onEdit);

  @override
  dynamic effectiveValue(String path) =>
      state.staged.containsKey(path) ? state.staged[path] : state.values[path];

  @override
  bool isStaged(String path) => state.staged.containsKey(path);

  /// A renderer's settings carry no credentials.
  @override
  bool hasHiddenSecret(String path) => false;

  @override
  List<OptionSpec>? optionsFor(String path) => state.options[path];

  /// A renderer answers per write; there is no dry run to ask beforehand.
  @override
  List<ConfigIssue> issuesFor(String path) => const [];

  @override
  void stage(String path, dynamic value) => onEdit(path, value);

  /// A renderer's options come with its settings and change with them.
  @override
  Future<void> refreshOptions() async {}
}
