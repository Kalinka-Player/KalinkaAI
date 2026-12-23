import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import 'app_update_provider.dart';
import 'settings_updates_provider.dart';

/// Opt into sample update indicators at launch. Real server operations still
/// use their own reported data. All preview state belongs to this run.
List<Override> updatePreviewOverrides({
  bool enabled = const bool.fromEnvironment('KALINKA_PREVIEW_UPDATES'),
}) {
  if (!kDebugMode || !enabled) return const [];
  return [
    appUpdateProvider.overrideWith(_PreviewAppUpdate.new),
    settingsUpdatesProvider.overrideWith(
      (ref) => (
        sources: 1,
        devices: 1,
        system: true,
        app: ref.watch(appUpdateProvider).value != null,
      ),
    ),
  ];
}

class _PreviewAppUpdate extends AppUpdateCheck {
  @override
  Future<AppUpdate?> checkForUpdate(TargetPlatform platform) async {
    if (platform == TargetPlatform.android) return AppUpdate.googlePlay(1);
    return AppUpdate(
      'preview',
      'Kalinka app 1.2.3 is available',
      'Download update',
      Uri.parse('https://kalinkaplayer.com/#get'),
      releaseNotes: Uri.https(
        'github.com',
        '/Kalinka-Player/KalinkaAI/releases',
      ),
    );
  }
}
