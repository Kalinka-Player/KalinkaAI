import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'kalinka_player_api_provider.dart';
import 'renderer_provider.dart';
import 'renderer_settings_provider.dart';

/// The active output, while its settings can be read.
final configurableRendererProvider = Provider.autoDispose<String?>((ref) {
  final active = ref.watch(rendererListProvider.select((s) => s.active));
  return active != null && active.isConnected && active.compatible
      ? active.rendererId
      : null;
});

/// An output's settings where no editor is open for it. Read once while
/// watched, without loading into an editor or changing any staged edits.
final rendererPreviewProvider = FutureProvider.autoDispose
    .family<RendererSettingsState, String>((ref, id) async {
      final config = await ref
          .watch(kalinkaProxyProvider)
          .getRendererConfig(id);
      return RendererSettingsState.fromSnapshot(config);
    }, retry: (_, _) => null);
