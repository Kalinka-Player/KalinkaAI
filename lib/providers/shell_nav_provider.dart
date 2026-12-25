import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/settings_destination.dart';
import 'connection_state_provider.dart';

/// What the player shows: the playing track, or the queue around it.
enum PlayerView { nowPlaying, queue }

class PlayerViewNotifier extends Notifier<PlayerView> {
  @override
  PlayerView build() => PlayerView.nowPlaying;

  void show(PlayerView view) => state = view;
}

final playerViewProvider = NotifierProvider<PlayerViewNotifier, PlayerView>(
  PlayerViewNotifier.new,
);

/// Ticks when something outside Home asks it to lift its search overlay, such
/// as the empty queue's "Find music".
class HomeSearchRequest extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

final homeSearchRequestProvider = NotifierProvider<HomeSearchRequest, int>(
  HomeSearchRequest.new,
);

/// Opens a settings page through the player shell, keeping
/// settings in the tablet panel and preserving Home's scroll position.
class SettingsRequest extends Notifier<int> {
  @override
  int build() => 0;

  void open() => state++;
}

final musicSourcesSettingsRequestProvider =
    NotifierProvider<SettingsRequest, int>(SettingsRequest.new);

/// General Settings entries open Overview. Source-specific shortcuts still
/// go straight to Music sources.
final settingsOverviewRequestProvider = NotifierProvider<SettingsRequest, int>(
  SettingsRequest.new,
);

/// Opens the settings page or plugin it is given, by the same route.
class SettingsPageRequest extends Notifier<SettingsSearchResult?> {
  @override
  SettingsSearchResult? build() => null;

  void open(SettingsSearchResult page) => state = page;

  @override
  bool updateShouldNotify(
    SettingsSearchResult? previous,
    SettingsSearchResult? next,
  ) => true;
}

final settingsPageRequestProvider =
    NotifierProvider<SettingsPageRequest, SettingsSearchResult?>(
      SettingsPageRequest.new,
    );

/// Whether Configuration can be opened: only with a server answering, so its
/// ways in go while the connection is down.
final configurationAvailableProvider = Provider<bool>(
  (ref) => ref.watch(connectionStateProvider) == ConnectionStatus.connected,
);

/// Hosted by the player shell so tablet customisation stays in browsing.
class HomeCustomisationNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void open() => state = true;
  void close() => state = false;
}

final homeCustomisationProvider =
    NotifierProvider<HomeCustomisationNotifier, bool>(
      HomeCustomisationNotifier.new,
    );
