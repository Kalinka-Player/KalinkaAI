import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/problem_report.dart';
import 'app_state_provider.dart';
import 'app_version_provider.dart';
import 'box_control_provider.dart';
import 'connection_state_provider.dart';
import 'kiosk_provider.dart';
import 'server_info_provider.dart';
import 'server_update_provider.dart';

String _client(bool display) {
  if (kIsWeb) return 'Web browser';
  if (display) return 'On-device display (flutter-pi)';
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => 'Android',
    TargetPlatform.iOS => 'iOS',
    TargetPlatform.linux => 'Linux desktop',
    TargetPlatform.macOS => 'macOS',
    TargetPlatform.windows => 'Windows',
    TargetPlatform.fuchsia => 'Fuchsia',
  };
}

/// Reuse live playback only for a playback draft without a failure snapshot.
/// Don't start a socket or an update check to make a report.
final reportDiagnosticsProvider = Provider.autoDispose
    .family<
      ReportDiagnostics,
      ({ReportCategory category, ReportIncident? incident})
    >((ref, context) {
      final connection = ref.watch(connectionStateProvider);
      final connected = connection == ConnectionStatus.connected;
      final version = gitDescribe.isEmpty
          ? ref.watch(appVersionProvider).value?.version
          : gitDescribe;
      final info = connected
          ? ref.watch(serverInfoProvider).asData?.value
          : null;
      final updates = connected && ref.read(serverUpdateProvider.exists)
          ? ref.watch(serverUpdateProvider).asData?.value
          : null;
      final box = connected && ref.read(boxControlProvider.exists)
          ? ref.watch(boxControlProvider).asData?.value
          : null;
      return ReportDiagnostics(
        platform: _client(ref.watch(flutterPiProvider)),
        connection: connection.name,
        app: version,
        server: info?.version ?? updates?.currentVersion,
        supervisor:
            box?.info.version ?? updates?.versionOf('kalinka-supervisor'),
        incident: context.incident,
        queue:
            connected &&
                context.category == ReportCategory.playback &&
                context.incident == null &&
                ref.read(playQueueStateStoreProvider.exists)
            ? ref.watch(playQueueStateStoreProvider)
            : null,
      );
    });
