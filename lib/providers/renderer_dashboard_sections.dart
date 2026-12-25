import '../data_model/presentation_schema.dart';
import '../data_model/renderer_config.dart';
import 'renderer_settings_provider.dart';

const _devicePaths = {'output.device', 'output.driver'};
const _limitPaths = {
  'output.bit_depth',
  'output.sample_rate',
  RendererConfigField.channelCounts,
};
const _volumePaths = {
  'output.volume_mode',
  'core.output.replaygain',
  'output.session_start_volume_ceiling_percent',
  'core.output.device_module',
};

/// Navigation and the dashboard use the same partition of the renderer's
/// schema. Sections exposed inline must not also appear as separate pages.
typedef RendererDashboardSections = ({
  List<FieldSpec> subwoofer,
  Map<String, List<FieldSpec>> available,
  FieldSpec? nameField,
  List<FieldSpec> output,
  bool inlineOutput,
  List<FieldSpec> limits,
  List<FieldSpec> devices,
  List<FieldSpec> processing,
  List<FieldSpec> connected,
  Iterable<FieldSpec> volume,
  bool direct,
  Iterable<SectionSpec> extra,
});

RendererDashboardSections rendererDashboardSections(
  RendererSettingsState state,
) {
  final roomEqFields = state.roomEqFields;
  final subwoofer = [
    for (final section in state.sections)
      ...section.fields.where(
        (f) => RendererConfigField.subwooferFields.contains(f.path),
      ),
  ];
  final available = {
    for (final section in state.sections)
      section.id: section.fields
          .where(
            (f) =>
                !roomEqFields.contains(f.path) &&
                !RendererConfigField.subwooferFields.contains(f.path),
          )
          .toList(),
  };
  final nameFields = available['renderer'];
  final nameField = nameFields
      ?.where(
        (f) =>
            f.path == RendererConfigField.namePath &&
            !f.readonly &&
            f.widget == WidgetKind.text,
      )
      .firstOrNull;
  final output = available['output'] ?? const <FieldSpec>[];
  final inlineOutput = output.any(
    (f) => const {
      ..._devicePaths,
      ..._limitPaths,
      ..._volumePaths,
      'output.direct_mode',
    }.contains(f.path),
  );
  final limits = output
      .where((f) => f.readonly && _limitPaths.contains(f.path))
      .toList();
  final connected = available['core.output'] ?? const <FieldSpec>[];
  final volume = [
    ...output,
    ...connected,
  ].where((f) => _volumePaths.contains(f.path));
  // The renderer then keeps every sample out of room EQ's reach.
  final direct = state.values['output.direct_mode'] == true;
  final extra = state.sections.where(
    (s) => switch (s.id) {
      _ when s == state.conversion => false,
      'renderer' => (nameFields ?? []).any((f) => f != nameField),
      'output' => !inlineOutput && output.isNotEmpty,
      'dsd' || 'core.output' => false,
      _ => available[s.id]!.isNotEmpty,
    },
  );

  return (
    subwoofer: subwoofer,
    available: available,
    nameField: nameField,
    output: output,
    inlineOutput: inlineOutput,
    limits: limits,
    devices: output.where((f) => _devicePaths.contains(f.path)).toList(),
    processing: [
      if (inlineOutput)
        for (final f in output)
          if (f.path == 'output.direct_mode') f,
      if (inlineOutput)
        for (final f in output)
          if (!_devicePaths.contains(f.path) &&
              !limits.contains(f) &&
              !_volumePaths.contains(f.path) &&
              f.path != 'output.direct_mode')
            f,
    ],
    connected: connected.where((f) => !_volumePaths.contains(f.path)).toList(),
    volume: volume,
    direct: direct,
    extra: extra,
  );
}
