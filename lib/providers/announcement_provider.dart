import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/release_note.dart';
import '../utils/version_order.dart';
import 'box_control_provider.dart';
import 'connection_settings_provider.dart';
import 'demo_mode.dart';
import 'release_notes_provider.dart';

/// The release whose announcement to show now, null for none: the earliest one
/// installed that has not been closed on this device. A release is announced
/// only once it is installed, so an update skipped over still has its say.
class AnnouncementNotifier extends Notifier<ReleaseNote?> {
  /// This app is the same one whichever server it is connected to.
  static const _appSeen = 'Kalinka.announcementSeen.app';

  ServerStorageKey? _server;

  @override
  ReleaseNote? build() {
    final server = _server = ref.watch(serverStorageKeyProvider);
    if (server == null || !server.confirmed || ref.watch(demoModeProvider)) {
      return null;
    }
    _skipWhatWasInstalled(server);
    final newestFirst = ref.watch(releaseNotesProvider).value ?? const [];
    return newestFirst.where((release) {
      if (release.announcement == null) return false;
      final current = ref.watch(installedVersionProvider(release.component));
      return current != null &&
          hasReachedVersion(current, release.version) &&
          !_seen(release, server);
    }).lastOrNull;
  }

  /// Counts what a device finds installed as it joins as seen: what changed
  /// before then is no news to it.
  void _skipWhatWasInstalled(ServerStorageKey server) {
    final prefs = ref.read(sharedPrefsProvider);
    void skip(String joined, String anchor, Iterable<String> components) {
      if (prefs.getBool(joined) != true) return;
      if ((ref.watch(installedVersionProvider(anchor)) ?? '').isEmpty) return;
      for (final component in components) {
        if (ref.watch(installedVersionProvider(component))
            case final version?) {
          prefs.setString(_key(component, server), version).ignore();
        }
      }
      prefs.remove(joined).ignore();
    }

    skip(ServerStorageKey.appAnnouncementsJoined, 'app', const ['app']);
    // The server reports its packages' versions with its own.
    skip(
      server.announcementsJoined,
      'server',
      releaseComponents.where((component) => component != 'app'),
    );
  }

  String _key(String component, ServerStorageKey server) =>
      component == 'app' ? _appSeen : server.announcementSeen(component);

  bool _seen(ReleaseNote release, ServerStorageKey server) {
    final last = ref
        .read(sharedPrefsProvider)
        .getString(_key(release.component, server));
    return last != null && hasReachedVersion(last, release.version);
  }

  Future<void> close() async {
    final (release, server) = (state, _server);
    if (release == null || server == null) return;
    await ref
        .read(sharedPrefsProvider)
        .setString(_key(release.component, server), release.version);
    if (ref.mounted) ref.invalidateSelf();
  }
}

final announcementProvider =
    NotifierProvider.autoDispose<AnnouncementNotifier, ReleaseNote?>(
      AnnouncementNotifier.new,
    );
