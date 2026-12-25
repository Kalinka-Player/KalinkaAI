import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logger/logger.dart' show Logger;

import '../data_model/release_note.dart';
import 'app_version_provider.dart';
import 'kalinka_player_api_provider.dart';
import 'server_update_provider.dart';

final _logger = Logger();

/// The connected server's release notes, newest first. Empty when there are
/// none to show, a failed request included. Asked for again whenever
/// [serverUpdateProvider] is, and in between: a server that has just been
/// installed or upgraded reads them moments after it answers, and then hourly.
class ReleaseNotesNotifier extends AsyncNotifier<List<ReleaseNote>> {
  static const _checkedEvery = Duration(hours: 1);

  /// Doubles while there is nothing to show, up to [_checkedEvery].
  static const _firstPause = Duration(seconds: 30);

  @override
  Future<List<ReleaseNote>> build() async {
    Timer? again;
    var current = true;
    ref.onDispose(() {
      current = false;
      again?.cancel();
    });
    await ref.watch(serverUpdateProvider.future);
    if (!current) return const [];
    final api = ref.watch(kalinkaProxyProvider);

    void askAfter(Duration pause) {
      if (!current) return;
      again = Timer(pause, () async {
        final notes = await _read(api);
        if (!current) return;
        if (notes.isNotEmpty) state = AsyncData(notes);
        askAfter(
          notes.isEmpty && pause * 2 < _checkedEvery
              ? pause * 2
              : _checkedEvery,
        );
      });
    }

    final notes = await _read(api);
    askAfter(notes.isEmpty ? _firstPause : _checkedEvery);
    return notes;
  }

  static Future<List<ReleaseNote>> _read(KalinkaPlayerProxy api) async {
    try {
      return await api.getReleaseNotes();
    } catch (e) {
      _logger.w('Could not read the release notes', error: e);
      return const [];
    }
  }
}

final releaseNotesProvider =
    AsyncNotifierProvider.autoDispose<ReleaseNotesNotifier, List<ReleaseNote>>(
      ReleaseNotesNotifier.new,
    );

/// The version in use of what [ReleaseNote.component] names, null where it is
/// not installed: one of the streamer's packages, or this app. Also null while
/// another server's answer is awaited, when the last one is still at hand.
final installedVersionProvider = Provider.family<String?, String>((
  ref,
  component,
) {
  if (component == 'app') return ref.watch(appVersionProvider).value?.version;
  final answer = ref.watch(serverUpdateProvider);
  final update = answer.isReloading ? null : answer.value;
  return component == 'server'
      ? update?.currentVersion
      : update?.versionOf('kalinka-$component');
});
