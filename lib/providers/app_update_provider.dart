import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import '../utils/local_platform.dart';
import '../utils/version_order.dart';
import 'app_version_provider.dart';
import 'connection_settings_provider.dart';
import 'kiosk_provider.dart';
import 'playback_time_provider.dart';

const _repo = 'Kalinka-Player/KalinkaAI';
const _package = 'org.kalinka.kalinka';
const _play = MethodChannel('org.kalinka.kalinka/play_updates');

class AppUpdate {
  final String id;
  final String title;
  final String action;
  final Uri url;

  const AppUpdate(this.id, this.title, this.action, this.url);

  factory AppUpdate.googlePlay(int code) => AppUpdate(
    'play-$code',
    'Kalinka app update available',
    'Open Google Play',
    Uri.https('play.google.com', '/store/apps/details', {'id': _package}),
  );
}

/// Match the website's download for this release and platform. A tag can
/// exist before its installer has finished uploading.
AppUpdate? publishedAppUpdate(
  Object? release,
  TargetPlatform platform,
  PackageInfo installed,
) {
  if (release is! Map ||
      release['draft'] != false ||
      release['prerelease'] != false) {
    return null;
  }
  final tag = release['tag_name'];
  if (tag is! String || !RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag)) return null;
  final version = tag.substring(1);
  if (!isNewerVersion(version, installed.version)) return null;

  final filenames = switch (platform) {
    TargetPlatform.linux => (
      'kalinka-$version-linux-x64.tar.gz',
      'kalinka-linux-x64.tar.gz',
    ),
    TargetPlatform.windows => (
      'kalinka-$version-windows-x64-setup.exe',
      'kalinka-windows-x64-setup.exe',
    ),
    TargetPlatform.macOS => (
      'kalinka-$version-macos-beta.dmg',
      'kalinka-macos-beta.dmg',
    ),
    TargetPlatform.android => (
      'kalinka-$version.apk',
      'kalinka-android-universal.apk',
    ),
    _ => null,
  };
  if (filenames == null) return null;
  final (name, alias) = filenames;
  final assets = release['assets'];
  if (assets is! List) return null;
  final uploaded = assets
      .whereType<Map>()
      .where((a) => a['state'] == 'uploaded')
      .map((a) => a['name']);
  final file = [name, alias].where(uploaded.contains).firstOrNull;
  if (file == null) return null;
  final obtainium =
      platform == TargetPlatform.android &&
      const {
        'dev.imranr.obtainium',
        'dev.imranr.obtainium.fdroid',
      }.contains(installed.installerStore);
  return AppUpdate(
    tag,
    'Kalinka app $version is available',
    obtainium ? 'Open Obtainium' : 'Download update',
    obtainium
        ? Uri.parse('obtainium://add/https://github.com/$_repo')
        : Uri.https('github.com', '/$_repo/releases/download/$tag/$file'),
  );
}

class AppUpdateCheck extends AsyncNotifier<AppUpdate?> {
  @override
  FutureOr<AppUpdate?> build() {
    final platform = defaultTargetPlatform;
    if (kIsWeb ||
        ref.watch(flutterPiProvider) ||
        !const {
          TargetPlatform.android,
          TargetPlatform.windows,
          TargetPlatform.linux,
          TargetPlatform.macOS,
        }.contains(platform) ||
        (platform == TargetPlatform.linux && !isLinuxX64)) {
      return null;
    }
    return checkForUpdate(platform);
  }

  /// The debug preview substitutes a release after the same platform checks.
  @protected
  Future<AppUpdate?> checkForUpdate(TargetPlatform platform) async {
    final ref = this.ref;
    final previous = state.value;
    Duration? nextCheck;
    try {
      final installed = await ref.watch(appVersionProvider.future);
      if (!ref.mounted ||
          installed.version.isEmpty ||
          (platform == TargetPlatform.android &&
              installed.packageName != _package)) {
        return null;
      }
      nextCheck = const Duration(hours: 6);
      if (platform == TargetPlatform.android) {
        // The Play bundle has this channel even if Android no longer reports
        // who installed it (for example, after restoring a backup).
        try {
          final code = await _play
              .invokeMethod<int>('availableVersionCode')
              .timeout(const Duration(seconds: 10));
          return code == null ? null : AppUpdate.googlePlay(code);
        } on MissingPluginException {
          // The independent APK has no Play SDK. A Play-managed install
          // should never be offered the independently signed download.
          if (!ref.mounted ||
              installed.installerStore == 'com.android.vending') {
            return null;
          }
        }
      }

      final client = http.Client();
      try {
        final response = await client
            .get(
              Uri.https('api.github.com', '/repos/$_repo/releases/latest'),
              headers: {
                'Accept': 'application/vnd.github+json',
                'User-Agent': 'Kalinka/${installed.version}',
              },
            )
            .timeout(const Duration(seconds: 10));
        if (response.statusCode == 404) return null;
        if (response.statusCode != 200) {
          throw http.ClientException(
            'Release check returned ${response.statusCode}',
          );
        }
        return publishedAppUpdate(
          jsonDecode(response.body),
          platform,
          installed,
        );
      } finally {
        client.close();
      }
    } catch (_) {
      // A failed check cannot retract a previously confirmed release.
      nextCheck = const Duration(minutes: 30);
      return previous;
    } finally {
      if (ref.mounted && nextCheck != null) _refreshWhenDue(ref, nextCheck);
    }
  }

  static void _refreshWhenDue(Ref ref, Duration delay) {
    final timer = Timer(delay, () {
      if (ref.read(appLifecycleProvider) == AppLifecycleState.resumed) {
        ref.invalidateSelf();
      }
    });
    ref.onDispose(timer.cancel);
    ref.listen(appLifecycleProvider, (_, state) {
      if (state == AppLifecycleState.resumed && !timer.isActive) {
        ref.invalidateSelf();
      }
    });
  }
}

final appUpdateProvider = AsyncNotifierProvider<AppUpdateCheck, AppUpdate?>(
  AppUpdateCheck.new,
  retry: (_, _) => null,
);

class DismissedAppUpdate extends Notifier<String?> {
  static const _key = 'Kalinka.client.dismissedAppUpdate';
  @override
  String? build() => ref.watch(sharedPrefsProvider).getString(_key);

  Future<void> dismiss(String id) async {
    state = id;
    await ref.read(sharedPrefsProvider).setString(_key, id);
  }
}

final dismissedAppUpdateProvider =
    NotifierProvider<DismissedAppUpdate, String?>(DismissedAppUpdate.new);
