import 'package:material_ui/material_ui.dart';

import 'plugin_catalog.dart';

/// An Audio output subpage. The Streamer expert destination always edits the server.
const outputExpertPage = (id: 'output-expert', title: 'All output settings');

enum SettingsDestination {
  overview('Overview', Icons.grid_view_rounded, '', ''),
  sources(
    'Music sources',
    Icons.library_music_outlined,
    'Listening',
    'Library and streaming services',
  ),
  queue(
    'Playback queue',
    Icons.queue_music_rounded,
    'Listening',
    'What plays when the queue ends',
  ),
  output(
    'Audio output',
    Icons.speaker_outlined,
    'Listening',
    'Renderer, speakers and Room EQ',
  ),
  conversion(
    'Audio conversion',
    Icons.sync_alt_rounded,
    'Listening',
    'Format, sample rate and DSD',
  ),
  devices(
    'HiFi control',
    Icons.speaker_group_outlined,
    'Listening',
    'Amplifiers and receivers',
  ),
  display(
    'This display',
    Icons.tv_outlined,
    'Listening',
    'Full-screen Now Playing and clock',
  ),
  server(
    'General',
    Icons.tune_rounded,
    'Streamer',
    'Streamer details, updates and diagnostics',
  ),
  network(
    'Network',
    Icons.wifi,
    'Streamer',
    'IP addresses, Wi-Fi and host name',
  ),
  drives(
    'Drives & shares',
    Icons.storage_outlined,
    'Streamer',
    'Disks and network storage',
  ),
  power(
    'Power & restart',
    Icons.power_settings_new_rounded,
    'Streamer',
    'Restart or shut down safely',
  ),
  expert(
    'Expert settings',
    Icons.data_object_rounded,
    'Streamer',
    'Find a setting by name or path',
  ),
  support(
    'Help & Support',
    Icons.help_outline_rounded,
    'Kalinka',
    'Report a problem, find help and download logs',
  );

  const SettingsDestination(this.title, this.icon, this.group, this.detail);
  final String title, group, detail;
  final IconData icon;

  /// Edited in the settings of the selected output.
  bool get ofRenderer => this == output || this == conversion;
}

/// A destination in the normal Settings UI. The optional anchor
/// identifies a rendered row or heading.
class SettingsSearchResult {
  // A Room EQ card can contain a schema row with the same label. Only the
  // card knows when the preset and the controls above it are ready.
  static String roomEqCard(String title) => 'room-eq/$title';

  final SettingsDestination section;
  final String title;
  final List<String> parents;
  final String? anchor;
  final String? rendererPage;
  final CatalogPlugin? plugin;
  final bool about;

  const SettingsSearchResult(
    this.section,
    this.title, {
    this.parents = const [],
    this.anchor,
    this.rendererPage,
    this.plugin,
    this.about = false,
  });

  bool get isSection =>
      title == section.title &&
      parents.isEmpty &&
      plugin == null &&
      rendererPage == null;
  String get location {
    if (!isSection) return [section.title, ...parents].join(' › ');
    // Show the owner of both expert editors when they appear together.
    return section == SettingsDestination.expert ? section.group : '';
  }
}
