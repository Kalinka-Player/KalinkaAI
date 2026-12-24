import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/settings_destination.dart';

/// The renderer whose settings panel is open.
class RendererSettingsRoute {
  final String rendererId;
  final bool fromSettings;

  /// Audio output, or Audio conversion.
  final SettingsDestination destination;
  final SettingsSearchResult? searchResult;

  /// Friendly name, carried so the panel can title itself before its first
  /// config fetch lands.
  final String rendererName;

  const RendererSettingsRoute({
    required this.rendererId,
    this.fromSettings = false,
    this.destination = SettingsDestination.output,
    this.searchResult,
    required this.rendererName,
  });
}

/// Whether the renderer settings panel is open, and for which renderer.
///
/// A provider rather than a `Navigator.push`, because the panel is hosted by
/// [MusicPlayerScreen] as an overlay: on tablet it covers browsing, leaving
/// Now Playing visible, which a window-wide route cannot do. The
/// signal has to travel from the picker sheet, opened from deep inside the
/// mini player or Now Playing, up to that host.
class RendererSettingsRouteNotifier extends Notifier<RendererSettingsRoute?> {
  @override
  RendererSettingsRoute? build() => null;

  /// The page open now, read where the provider can no longer be watched.
  RendererSettingsRoute? get current => state;

  void open(
    String rendererId,
    String rendererName, {
    bool fromSettings = false,
    SettingsDestination destination = SettingsDestination.output,
    SettingsSearchResult? searchResult,
  }) {
    state = RendererSettingsRoute(
      rendererId: rendererId,
      fromSettings: fromSettings,
      destination: destination,
      searchResult: searchResult,
      rendererName: rendererName,
    );
  }

  void close() => state = null;
}

final rendererSettingsRouteProvider =
    NotifierProvider<RendererSettingsRouteNotifier, RendererSettingsRoute?>(
      RendererSettingsRouteNotifier.new,
    );
