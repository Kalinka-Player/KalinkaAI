/// The renderer owns its schema and values. Every remote controlling this
/// browser sees the same DSD options through the renderer protocol.
library;

import '../generated/kalinka/renderer/v1/renderer.pb.dart' as pb;

abstract interface class ConfigurableRenderer {
  BrowserSettings get settings;
}

class BrowserSettings {
  static const rate = 'output.dsd_pcm_rate';
  static const filter = 'output.dsd_filter';
  static const gain = 'output.dsd_gain_db';

  static const _rates = {
    '1x': '44.1 or 48 kHz',
    '2x': '88.2 or 96 kHz',
    '4x': '176.4 or 192 kHz',
    '8x': '352.8 or 384 kHz',
  };
  static const _filters = {
    'auto': 'Automatic',
    '30k': '30 kHz',
    '50k': '50 kHz',
    'wide': 'Wide',
  };
  static const _levels = {'safe': 'Safe, +2.8 dB', '0': '0 dB', '6': '+6 dB'};

  final _values = <String, String>{};
  final _fields = <String, pb.ConfigField>{};
  final void Function(Map<String, String>)? _save;

  BrowserSettings.empty() : _save = null;

  BrowserSettings.dsd({
    required Set<String> rates,
    required Map<String, String> saved,
    required void Function(Map<String, String>) this._save,
  }) {
    void add(
      String path,
      String title,
      String description,
      String initial,
      Map<String, String> choices,
    ) {
      final stored = saved[path];
      _values[path] = choices.containsKey(stored) ? stored! : initial;
      _fields[path] = pb.ConfigField(
        path: path,
        title: title,
        description: description,
        type: pb.ConfigFieldType.CONFIG_FIELD_TYPE_ENUM,
        importance: pb.ConfigImportance.CONFIG_IMPORTANCE_SIMPLE,
        apply: pb.ApplyCost.APPLY_COST_INSTANT,
        defaultValue: initial,
        options: [
          for (final entry in choices.entries)
            pb.ConfigOption(value: entry.key, label: entry.value),
        ],
        helpDetails:
            'Changes take effect on the next DSD track or when you seek.',
      );
    }

    add(
      rate,
      'DSD to PCM rate',
      'Select the conversion rate. The browser may resample the result for your output.',
      rates.contains('2x') ? '2x' : '1x',
      {
        for (final key in _rates.keys)
          if (rates.contains(key)) key: _rates[key]!,
      },
    );
    add(
      filter,
      'DSD to PCM filter',
      'Automatic uses 30 kHz for DSD64 and 50 kHz for higher rates. Wide retains more ultrasonic noise.',
      'auto',
      _filters,
    );
    add(
      gain,
      'DSD to PCM level',
      'Safe adds 2.8 dB of gain. At +6 dB loud peaks can clip.',
      'safe',
      _levels,
    );
  }

  Map<String, String> get values => Map.unmodifiable(_values);
  String get _version => _fields.isEmpty
      ? '1'
      : '2-${_fields[rate]!.options.map((o) => o.value).join("-")}';

  pb.ConfigSnapshot snapshot() => pb.ConfigSnapshot(
    configVersion: _version,
    sections: [
      if (_fields.isNotEmpty)
        pb.ConfigSection(
          path: 'dsd',
          title: 'DSD',
          description: 'Conversion for this browser. Changes apply on the next DSD track or seek.',
          fields: [
            for (final field in _fields.values)
              field.deepCopy()..value = _values[field.path]!,
          ],
        ),
    ],
  );

  pb.ConfigResult update(pb.ConfigUpdate request) {
    final result = pb.ConfigResult(configVersion: _version);
    final next = {..._values};
    for (final setting in request.settings) {
      final field = _fields[setting.path];
      final valid =
          field != null && field.options.any((o) => o.value == setting.value);
      if (valid) next[setting.path] = setting.value;
      result.outcomes.add(
        pb.ConfigResult_Outcome(
          path: setting.path,
          applied: valid,
          error: valid
              ? ''
              : field == null
              ? 'unknown setting'
              : 'invalid option',
        ),
      );
    }
    if (result.outcomes.any((o) => o.applied)) {
      try {
        if (next.keys.any((key) => next[key] != _values[key])) {
          _save!(next);
          _values.addAll(next);
        }
        result.effect = pb.ApplyCost.APPLY_COST_INSTANT;
      } catch (_) {
        for (final outcome in result.outcomes.where((o) => o.applied)) {
          outcome.applied = false;
          outcome.error = 'Cannot save renderer settings in this browser';
        }
      }
    }
    for (final outcome in result.outcomes) {
      outcome.value = _values[outcome.path] ?? '';
    }
    return result;
  }
}
