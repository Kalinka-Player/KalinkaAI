import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logger/logger.dart' show Logger;

import '../utils/version_order.dart';
import 'kalinka_player_api_provider.dart';

final _logger = Logger();

Uri? _releasePage(String repo, String tagPrefix, String? version) =>
    version != null && RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)
    ? Uri.https(
        'github.com',
        '/Kalinka-Player/$repo/releases/tag/$tagPrefix$version',
      )
    : null;

/// Where one separately packaged part of the player stands.
class PackageUpdate {
  final String name;

  /// What to call it on screen, in the server's words.
  final String label;

  /// Null while it is not installed.
  final String? currentVersion;
  final String? latestVersion;
  final bool updateAvailable;
  final Uri? releaseNotes;

  const PackageUpdate({
    required this.name,
    required this.label,
    this.currentVersion,
    this.latestVersion,
    this.updateAvailable = false,
    this.releaseNotes,
  });

  /// The packages of a `GET /server/update` answer. The server names them, so
  /// one this app has never heard of is shown like any other.
  static List<PackageUpdate> listFrom(Map<String, dynamic> info) {
    final listed = info['packages'];
    if (listed is! List) return _beforeTheList(info);
    return [
      for (final package in listed.cast<Map<String, dynamic>>())
        PackageUpdate(
          name: package['name'] as String,
          label: package['label'] as String,
          currentVersion: package['current_version'] as String?,
          latestVersion: package['latest_version'] as String?,
          updateAvailable: (package['update_available'] ?? false) as bool,
          releaseNotes: _webPage(package['release_url'] as String?),
        ),
    ];
  }

  static Uri? _webPage(String? url) {
    final uri = url == null ? null : Uri.tryParse(url);
    return uri != null && uri.isScheme('https') ? uri : null;
  }

  /// Servers before API 0.32 send a set of fields for each of these three.
  static List<PackageUpdate> _beforeTheList(Map<String, dynamic> info) => [
    for (final (key, label, repo, tagPrefix) in const [
      ('renderer', 'Renderer', 'KalinkaPlayer', 'kalinka-renderer-v'),
      ('supervisor', 'Supervisor', 'KalinkaPlayer', 'kalinka-supervisor-v'),
      ('web', 'Web player', 'KalinkaAI', 'v'),
    ])
      PackageUpdate(
        name: 'kalinka-$key',
        label: label,
        currentVersion: info['${key}_current_version'] as String?,
        latestVersion: info['${key}_latest_version'] as String?,
        updateAvailable: (info['${key}_update_available'] ?? false) as bool,
        releaseNotes: _releasePage(
          repo,
          tagPrefix,
          info['${key}_latest_version'] as String?,
        ),
      ),
  ];
}

/// What the server reports about an available release update.
class ServerUpdateInfo {
  final String currentVersion;
  final String? latestVersion;
  final bool updateAvailable;
  final bool upgradeSupported;

  /// What is packaged apart from the server, as the server lists it.
  final List<PackageUpdate> packages;

  const ServerUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.updateAvailable,
    required this.upgradeSupported,
    this.packages = const [],
  });

  /// True when the app should offer the upgrade.
  bool get canUpgrade =>
      updateAvailable &&
      upgradeSupported &&
      latestVersion != null &&
      latestVersion!.trim().isNotEmpty;

  /// [latestVersion] is not newer than what the server runs, by the order the
  /// server itself uses, so only packages of their own move and the server's
  /// version never changes. A build newer than
  /// the latest release, such as 5.17.0rc1 against 5.16.0, is one.
  bool get packagesOnly =>
      latestVersion == null || !isNewerVersion(latestVersion!, currentVersion);

  Iterable<PackageUpdate> get _behind =>
      packages.where((package) => package.updateAvailable);

  bool get packagesBehind => _behind.isNotEmpty;

  /// The installed version of the package called [name], if it is there.
  String? versionOf(String name) => packages
      .where((package) => package.name == name)
      .firstOrNull
      ?.currentVersion;

  /// Whether every package that was behind in [started] is installed now. dpkg
  /// reports one it is still unpacking as not installed, and so not behind.
  bool installedAll(ServerUpdateInfo started) =>
      started._behind.every((package) => versionOf(package.name) != null);

  /// Describe the versions the installer will change. Availability remains
  /// the backend's decision; the bundle target is also the upgrade API token.
  List<String> get changes => !updateAvailable
      ? const []
      : [
          if (!packagesOnly) _change('Server', currentVersion, latestVersion),
          for (final package in _behind)
            _change(
              package.label,
              package.currentVersion,
              package.latestVersion,
            ),
        ];

  /// Each part has a release of its own. Never link the unchanged server's.
  Map<String, Uri> get releaseNotes {
    if (!updateAvailable) return const {};
    final server = packagesOnly
        ? null
        : _releasePage('KalinkaPlayer', 'kalinka-v', latestVersion);
    return {
      'Server': ?server,
      for (final package in _behind) package.label: ?package.releaseNotes,
    };
  }

  static String _change(String name, String? current, String? latest) {
    if (latest == null || latest.isEmpty) return '$name update';
    if (current == null || current.isEmpty) return '$name: $latest';
    return '$name: $current → $latest';
  }
}

/// Re-fetched on every server switch: the `watch` below ties this to the proxy,
/// which is rebuilt from the connection settings. A `read` would instead pin the
/// first server's answer for the container's lifetime. Resolves to null when the
/// server predates the endpoint or the request fails — both mean "show nothing".
/// Between switches the answer is cached for the session, so Configuration
/// invalidates it on open; the banner would otherwise keep showing a verdict
/// taken before the release it is meant to announce.
final serverUpdateProvider = FutureProvider<ServerUpdateInfo?>((ref) async {
  try {
    final info = await ref.watch(kalinkaProxyProvider).getServerUpdateInfo();
    if (info == null) return null;
    return ServerUpdateInfo(
      currentVersion: (info['current_version'] ?? '') as String,
      latestVersion: info['latest_version'] as String?,
      updateAvailable: (info['update_available'] ?? false) as bool,
      upgradeSupported: (info['upgrade_supported'] ?? false) as bool,
      packages: PackageUpdate.listFrom(info),
    );
  } catch (e) {
    _logger.w('Server update check failed', error: e);
    return null;
  }
});
