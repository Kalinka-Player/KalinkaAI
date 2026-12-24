import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/presentation_schema.dart';
import '../providers/settings_provider.dart';
import '../providers/box_power_off_timer_provider.dart';
import 'expert_field_list.dart';

/// Hide power-off timer fields when the connected supervisor lacks that feature.
final serverExpertFieldsProvider = Provider.autoDispose<List<FieldSpec>>((ref) {
  final fields =
      ref.watch(settingsProvider.select((s) => s.schema?.expertFields)) ??
      const <FieldSpec>[];
  if (!fields.any((field) => boxPowerOffPaths.contains(field.path)) ||
      ref.watch(boxPowerOffTimerAvailableProvider)) {
    return fields;
  }
  return fields
      .where((field) => !boxPowerOffPaths.contains(field.path))
      .toList();
});

/// The server's own settings as the about:config-style flat list.
///
/// Shown from the Expert settings destination. All the rendering lives in
/// [ExpertFieldList]; this only points it at `/server/config`.
class ExpertSettingsScreen extends ConsumerWidget {
  final ScrollController? controller;
  const ExpertSettingsScreen({super.key, this.controller});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(settingsProvider);
    return ExpertFieldList(
      controller: controller,
      fields: ref.watch(serverExpertFieldsProvider),
      binding: ServerSettingsBinding(
        state,
        ref.read(settingsProvider.notifier),
      ),
    );
  }
}
