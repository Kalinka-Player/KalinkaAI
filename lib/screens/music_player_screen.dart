import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import '../providers/app_state_provider.dart';
import '../providers/catalog_sources_provider.dart';
import '../providers/collections_provider.dart';
import '../providers/connection_settings_provider.dart';
import '../providers/connection_state_provider.dart';
import '../providers/demo_mode.dart';
import '../providers/kalinka_player_api_provider.dart';
import '../providers/kiosk_provider.dart';
import '../providers/networked_boxes_provider.dart';
import '../providers/onboarding_provider.dart';
import '../providers/pinned_catalogs_provider.dart';
import '../providers/pinned_server.dart';
import '../providers/playback_failure_provider.dart';
import '../providers/renderer_host_provider.dart' show rendererIdentityProvider;
import '../providers/renderer_provider.dart';
import '../providers/renderer_settings_route_provider.dart';
import '../providers/restart_provider.dart';
import '../providers/soundcard_provider.dart' show restartingBoxesProvider;
import '../providers/search_session_provider.dart';
import '../data_model/storage.dart';
import '../providers/storage_volumes_provider.dart';
import '../providers/server_address.dart';
import '../providers/server_connect.dart';
import '../providers/settings_provider.dart';
import '../providers/server_update_provider.dart';
import '../providers/shell_nav_provider.dart';
import '../providers/supervisor_api.dart';
import '../providers/toast_provider.dart';
import '../providers/upgrade_provider.dart';
import '../theme/app_theme.dart';
import '../utils/renderer_fault_text.dart';
import '../widgets/app_update_notice.dart';
import '../widgets/box_actions.dart';
import '../widgets/coach_marks_overlay.dart';
import '../widgets/discovery_screen.dart';
import '../widgets/escalation_card.dart';
import '../widgets/kalinka_button.dart';
import '../widgets/kalinka_top_bar.dart';
import '../widgets/kalinka_bottom_sheet.dart';
import '../widgets/kalinka_dialog.dart';
import '../widgets/keyboard/keyboard_presentation_scope.dart';
import '../widgets/measure_size.dart';
import '../widgets/mini_player.dart';
import '../widgets/now_playing_content.dart';
import '../widgets/playback_error_dialog.dart';
import '../widgets/player_queue_view.dart';
import '../widgets/player_sheet.dart';
import '../widgets/renderer_switcher.dart' show rendererDisplayName;
import '../widgets/search/search_session_view.dart';
import '../widgets/server_sheet.dart';
import 'onboarding_screen.dart';
import 'customise_home_screen.dart';
import 'renderer_settings_screen.dart';
import 'plugin_catalog_screen.dart';
import '../widgets/kalinka_toast_overlay.dart';
import '../widgets/sheet_anchor.dart';
import '../widgets/shell_navigation.dart';
import '../widgets/keyboard/app_keyboard_navigation.dart';

/// Shared by navigation controls and their handlers so an operation cannot
/// lose its progress panel through a different entry point.
final _serverBusyProvider = Provider<bool>(
  (ref) =>
      ref.watch(upgradeProvider).isUpgrading ||
      ref.watch(restartProvider.select((s) => s.isRestarting && !s.isDone)) ||
      ref.watch(restartingBoxesProvider).isNotEmpty,
);

class MusicPlayerScreen extends ConsumerStatefulWidget {
  const MusicPlayerScreen({super.key});

  @override
  ConsumerState<MusicPlayerScreen> createState() => _MusicPlayerScreenState();
}

class _MusicPlayerScreenState extends ConsumerState<MusicPlayerScreen>
    with TickerProviderStateMixin {
  final _searchEntryKey = GlobalKey();
  AppKeyboardNavigationController get _keyboardNavigation =>
      ref.read(shellKeyboardNavigationProvider);
  final _connectionDotKey = GlobalKey();
  // The output switcher moves house across the breakpoint — mini-player on
  // phone, Now Playing header on tablet — and the two are different widgets.
  // One key serves both: the layouts are mutually exclusive, so only ever one
  // is mounted, and a resize re-parents the key to the other.
  final _outputSwitcherKey = GlobalKey();
  final _playerPaneKey = GlobalKey();
  final _browsingPaneKey = GlobalKey();
  final _homeKey = GlobalKey<SearchSessionViewState>();
  // Same trick for Configuration, so a resize moves it rather than
  // remounting it (which would reload config and drop staged edits).
  final _pluginsKey = GlobalKey<PluginCatalogScreenState>();

  /// Settings as last built, given again while its inputs stand: the
  /// shell's setState as it finishes sliding in, and as it starts out,
  /// would otherwise rebuild all of it. Its callbacks only reach this
  /// state, so they never go stale.
  PluginCatalogScreen? _plugins;

  /// The volumes last listed, and the server that listed them.
  ({ServerAddress address, List<StorageVolume> volumes})? _volumesSeen;
  final _customiseKey = GlobalKey();
  // The rail moves between the layouts: beside the panes on tablet, over the
  // phone layout's side there, so the mini-player can run under it.
  final _railKey = GlobalKey();
  final _miniPlayerExtent = ValueNotifier<double?>(null);
  // The phone mini-player's full height, border and inset included, which
  // the rail ends above; null until it is first laid out.
  bool _navigating = false;

  // Drives the mini-player sliding down out of view while the search entry
  // overlay is up (0 = shown, 1 = hidden). The keyboard is held back until
  // this completes, so the bar clears before the IME rises.
  late final AnimationController _miniPlayerHide;
  late final Animation<double> _miniPlayerReveal;
  late final Animation<Offset> _miniPlayerSlide;

  // All editable fields, including inline catalogue filters, can bring up
  // the device keyboard. Keep this independent of the main search overlay.
  KeyboardPresentationController? _keyboardPresentation;
  bool _keyboardActive = false;
  late final AnimationController _keyboardHide;
  late final Animation<double> _keyboardReveal;
  late final Animation<Offset> _keyboardSlide;

  // In-screen management overlays; menus use adaptive popup routes.
  bool _pluginsOpen = false;

  /// Configuration slides in over what it was opened from, but is switched
  /// to in place from the rail or Customise Home, as destinations are.
  bool _pluginsSlide = true;
  // True once the settings panel fully covers the content behind it (after its
  // slide-in). Used to Offstage the occluded content so it isn't painted while
  // hidden — but only after the animation, so the slide-in still shows it.
  bool _settingsCovering = false;
  bool _discoveryOpen = false;

  // The wizard connects, which fires `connected` — these keep the
  // connected-listener from stacking a second wizard or racing itself.
  bool _wizardOpen = false;
  int _setupGeneration = 0;
  bool _setupCheckBusy = false;
  bool _setupCheckDeferred = false;

  // Held while the server picker is open.
  ReconnectPause? _reconnectPause;

  // Tracks the on-screen playback-error dialog so a re-fired error (the state
  // store re-syncs on resume/reconnect) doesn't stack another copy. The token
  // identifies the latest requested dialog, so a show still waiting on its
  // post-frame callback can be cancelled.
  ModalRoute<void>? _playbackErrorRoute;
  String? _playbackErrorMessage;
  int _playbackErrorShowToken = 0;

  // Live height of the escalation card, when shown, so toasts clear it.
  double _escalationHeight = 0;

  // The phone's player sheet while it is open.
  PlayerSheetRoute? _expandedPlayer;

  /// The player's sheet is up, over the mini-player.
  bool get _sheetOpen => _expandedPlayer != null;

  double? _publishedToastInset;

  void _onEscalationMeasured(double height) {
    if (!mounted || _escalationHeight == height) return;
    setState(() => _escalationHeight = height);
  }

  /// Tell the toast host how much of the bottom edge this screen is using.
  /// Deferred to the post-frame because it is called from build, and a
  /// provider cannot be written while the tree reading it is being built.
  void _publishToastInset(double inset) {
    if (_publishedToastInset == inset) return;
    _publishedToastInset = inset;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(toastBottomInsetProvider.notifier).set(inset);
    });
  }

  @override
  void initState() {
    super.initState();

    _miniPlayerHide = AnimationController(
      vsync: this,
      duration: kMiniPlayerHideDuration,
    );
    final curved = CurvedAnimation(
      parent: _miniPlayerHide,
      curve: Curves.easeInOutCubic,
    );
    _miniPlayerReveal = Tween<double>(begin: 1, end: 0).animate(curved);
    _miniPlayerSlide = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(0, 1),
    ).animate(curved);

    _keyboardHide = AnimationController(
      vsync: this,
      duration: kMiniPlayerHideDuration,
    );
    final keyboardCurve = _keyboardHide.drive(
      CurveTween(curve: Curves.easeOutCubic),
    );
    _keyboardReveal = Tween<double>(begin: 1, end: 0).animate(keyboardCurve);
    _keyboardSlide = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(0, 1),
    ).animate(keyboardCurve);

    // Every connection — at launch, via discovery, or seeded from the
    // serving origin on web — checks whether the server itself still needs
    // setup (see _checkServerNeedsSetup). On web it is the only route in.
    ref.listenManual(connectionStateProvider, (_, next) {
      _setupGeneration++;
      if (next == ConnectionStatus.connected) {
        ref.invalidate(serverUpdateProvider);
        _checkServerNeedsSetup();
      }
      // Without a server the player has no track to show.
      if (next == ConnectionStatus.none) _closeExpandedPlayer();
    });

    if (ref.read(localDisplayKioskProvider)) {
      ref.listenManual(kioskActiveProvider, (_, active) {
        _setupGeneration++;
        if (!active &&
            ref.read(connectionStateProvider) == ConnectionStatus.connected) {
          _checkServerNeedsSetup(returningHome: true);
        }
      });
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      // A fixed-server client already has its endpoint from startup.
      if (!mounted || !ref.read(canSelectServerProvider)) return;
      // First launch: run the setup wizard. The provider marks pre-wizard
      // installs (server already stored) as complete on its own, so they
      // fall through to the regular flow below.
      if (!ref.read(onboardingStatusProvider).oobeComplete) {
        _openWizard();
        return;
      }
      // Set up but no stored server (e.g. after Disconnect): plain discovery.
      if (!ref.read(connectionSettingsProvider).isSet) _openDiscovery();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final presentation = KeyboardPresentationScope.maybeOf(context);
    if (presentation == _keyboardPresentation) return;
    _keyboardPresentation?.detach(_setKeyboardVisible);
    _keyboardPresentation = presentation;
    presentation?.attach(_setKeyboardVisible);
    _keyboardActive = presentation?.active ?? false;
    // A shell first mounted under an open keyboard starts with its bar hidden.
    _keyboardHide.value = _keyboardActive ? 1 : 0;
  }

  Future<void> _setKeyboardVisible(bool visible) async {
    if (!mounted) return;
    final media = MediaQuery.of(context);
    final tablet = kalinkaSplitLayout(
      media.size.width - media.padding.horizontal,
      textScaler: media.textScaler,
    );
    final barShowing =
        ref.read(connectionStateProvider) != ConnectionStatus.none &&
        (tablet
            ? ref.read(playerViewProvider) == PlayerView.queue
            : !ref.read(_serverBusyProvider) &&
                  !_sheetOpen &&
                  (_pluginsOpen ||
                      ref.read(rendererSettingsRouteProvider) != null ||
                      !_miniPlayerHide.isCompleted));
    setState(() => _keyboardActive = visible);
    if (media.disableAnimations ||
        (visible && _keyboardPresentation?.requiresImmediateInput == true) ||
        !TickerMode.valuesOf(context).enabled ||
        (visible && !barShowing)) {
      _keyboardHide.value = visible ? 1 : 0;
    } else {
      try {
        await (visible ? _keyboardHide.forward() : _keyboardHide.reverse())
            .orCancel;
      } on TickerCanceled {
        // A different field or keyboard dismissal superseded this transition.
      }
    }
  }

  Widget _keyboardAwareMiniPlayer(Widget child, {bool collapse = false}) {
    final sliding = ExcludeFocus(
      excluding: _keyboardActive,
      child: IgnorePointer(
        ignoring: _keyboardActive,
        child: ExcludeSemantics(
          excluding: _keyboardActive,
          child: SlideTransition(position: _keyboardSlide, child: child),
        ),
      ),
    );
    return collapse
        ? SizeTransition(
            sizeFactor: _keyboardReveal,
            alignment: Alignment.bottomCenter,
            child: sliding,
          )
        : sliding;
  }

  @override
  void reassemble() {
    super.reassemble();
    // Hot reload: Settings is built again from the new code.
    _plugins = null;
  }

  @override
  void dispose() {
    // The kiosk display replaces this screen once a server is picked. No
    // provider may change while the tree is being torn down.
    final pause = _reconnectPause;
    if (pause != null) Future.microtask(pause.release);
    _keyboardPresentation?.detach(_setKeyboardVisible);
    _keyboardHide.dispose();
    _miniPlayerHide.dispose();
    _miniPlayerExtent.dispose();
    super.dispose();
  }

  void _openWizard({bool startAtSetup = false, bool offerNetwork = true}) {
    _wizardOpen = true;
    Navigator.of(context)
        .push(
          _onboardingRoute(
            startAtSetup: startAtSetup,
            offerNetwork: offerNetwork,
          ),
        )
        .whenComplete(() => _wizardOpen = false);
  }

  /// A connected server reporting `oobe_complete: false` was never set up —
  /// a fresh server behind a stored connection, one just picked in
  /// discovery, or a setup run that was killed midway. Run the wizard's
  /// setup steps; the connection already exists, so discovery is skipped.
  Future<void> _checkServerNeedsSetup({bool returningHome = false}) async {
    if (_wizardOpen || _deferredForPicker()) return;
    if (_setupCheckBusy) {
      _setupCheckDeferred = true;
      return;
    }
    final generation = _setupGeneration;
    final address = ref.read(connectionSettingsProvider).address;
    bool current() =>
        mounted &&
        generation == _setupGeneration &&
        address == ref.read(connectionSettingsProvider).address &&
        ref.read(connectionStateProvider) == ConnectionStatus.connected &&
        !_wizardOpen &&
        !_deferredForPicker();
    setState(() => _setupCheckBusy = true);
    try {
      // Returning from Now Playing can reveal an open settings editor.
      // Fetch the wizard schema only when this display actually needs setup.
      if (returningHome) {
        final setup = await readServerSetup(ref.read(kalinkaProxyProvider));
        if (!current() || setup?.complete != false) return;
      }
      await ref
          .read(settingsProvider.notifier)
          .loadConfig(preserveStagedChanges: true);
      if (!current() || ref.read(settingsProvider).error != null) return;
      if (await leaveDemoAddressIfNotADemo(ref)) {
        showSafeToast(demoServerUnavailable, isError: true);
        return;
      }
      if (!current() ||
          (ref.read(localDisplayKioskProvider) &&
              ref.read(kioskActiveProvider))) {
        return;
      }
      final values = ref.read(settingsProvider).values;
      if (values[OnboardingStatusNotifier.serverOobeFlagPath] == false) {
        final offerNetwork = await offerNetworkSetup(ref);
        if (!current()) return;
        _openWizard(startAtSetup: true, offerNetwork: offerNetwork);
      }
    } finally {
      if (mounted) {
        setState(() => _setupCheckBusy = false);
        _runDeferredSetupCheck();
      }
    }
  }

  /// The picker connects before it closes; the server it leaves connected is
  /// checked once it has, including when it opened mid-check.
  bool _deferredForPicker() {
    if (_discoveryOpen) _setupCheckDeferred = true;
    return _discoveryOpen;
  }

  Route<void> _onboardingRoute({
    required bool startAtSetup,
    bool offerNetwork = true,
  }) {
    return PageRouteBuilder(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (_, _, _) => Material(
        type: MaterialType.transparency,
        child: OnboardingScreen(
          startAtSetup: startAtSetup,
          offerNetwork: offerNetwork,
        ),
      ),
      transitionsBuilder: (_, anim, _, child) =>
          FadeTransition(opacity: anim, child: child),
    );
  }

  // ---------------------------------------------------------------------------
  // Route & modal helpers
  // ---------------------------------------------------------------------------

  Future<void> _showServerSheet() async {
    final result = await showKalinkaBottomSheet<ServerSheetAction>(
      context: _connectionDotKey.currentContext ?? context,
      dialogMaxWidth: 380,
      contentBuilder: (_) => const ServerSheetContent(),
    );
    if (!mounted) return;
    switch (result) {
      case ServerSheetAction.openDiscovery:
        _openDiscovery();
      case ServerSheetAction.openPlugins:
        _openPlugins();
      case ServerSheetAction.powerOff:
        await _powerOffServer();
      case null:
        break;
    }
  }

  Future<void> _powerOffServer() async {
    if (!mounted) return;
    await runBoxAction(
      context,
      ref,
      BoxAction.powerOff,
      dialogSide: KalinkaDialogSide.browsing,
    );
  }

  Future<void> _openPlugins({bool slide = true}) async {
    if (!ref.read(configurationAvailableProvider)) return;
    // Settings takes the output settings' place, and their staged edits.
    final output = ref.read(rendererSettingsRouteProvider);
    if (output != null &&
        (!await RendererSettingsScreen.mayLeave(output) || !mounted)) {
      return;
    }
    ref.read(rendererSettingsRouteProvider.notifier).close();
    setState(() {
      _settingsCovering = false;
      if (!_pluginsOpen) _pluginsSlide = slide;
      _pluginsOpen = true;
    });
  }

  /// Beside the rail it is left by another destination, so it offers no
  /// Back of its own; the system back still returns where it came from.
  Widget _buildPlugins({
    required bool covered,
    required bool navigationVisible,
  }) {
    final cached = _plugins;
    return ExcludeFocus(
      excluding: covered,
      child:
          cached != null &&
              cached.handlesBack == !covered &&
              cached.showBack == !navigationVisible &&
              cached.slides == _pluginsSlide
          ? cached
          : _plugins = PluginCatalogScreen(
              key: _pluginsKey,
              handlesBack: !covered,
              showBack: !navigationVisible,
              slides: _pluginsSlide,
              onClose: () => setState(() {
                _pluginsOpen = false;
                _settingsCovering = false;
              }),
              onCoverageChanged: (covering) =>
                  setState(() => _settingsCovering = covering),
            ),
    );
  }

  void _requestHomeSearch() {
    ref.read(homeSearchRequestProvider.notifier).request();
  }

  /// While the server restarts, a box restarts for its sound card, or a
  /// plugin updates, there is nothing to go to or control.
  bool get _serverBusy => ref.watch(_serverBusyProvider);

  Widget _navigation({
    required bool extended,
    required NavigationRailMode mode,
  }) => ShellNavigation(
    extended: extended,
    mode: mode,
    configurationOpen:
        _pluginsOpen || ref.watch(rendererSettingsRouteProvider) != null,
    changeServerOpen: _discoveryOpen,
    // The picker can be left for another destination only where it could
    // be cancelled: with no server to go back to, it is the way on.
    enabled:
        !_navigating &&
        !(_discoveryOpen && !ref.watch(connectionSettingsProvider).isSet) &&
        !_serverBusy,
    onNavigate: _navigate,
    onAction: _onShellAction,
    // The phone's player is a route above the rail's shelf, so it would hide
    // it; it goes, as it does for the rest of the rail.
    onMore: _closeExpandedPlayer,
  );

  void _onShellAction(ShellAction action) {
    _closeExpandedPlayer();
    switch (action) {
      case ShellAction.restart:
        runBoxAction(
          context,
          ref,
          BoxAction.reboot,
          dialogSide: KalinkaDialogSide.browsing,
        );
      case ShellAction.changeServer:
        _openDiscovery();
      case ShellAction.powerOff:
        _powerOffServer();
    }
  }

  Future<void> _navigate(ShellDestination destination, CatalogSource? source) =>
      _navigateBrowsing(
        () {
          // Each destination comes back as it was left.
          final browsing = ref.read(searchSessionProvider.notifier);
          switch (destination) {
            case ShellDestination.home:
              browsing.showHome();
            case ShellDestination.results:
              browsing.showResults();
            case ShellDestination.source:
              if (source != null) browsing.openSource(source);
            case ShellDestination.collections:
              final plan = ref.read(collectionsShelfProvider).value?.plan;
              if (plan != null) browsing.openCollections(plan);
            case ShellDestination.configuration:
              _openPlugins(slide: false);
          }
        },
        openingConfiguration: destination == ShellDestination.configuration,
        fromRail: true,
      );

  void _openPlayerItem(BrowseItem item) => _navigateBrowsing(
    () => ref.read(searchSessionProvider.notifier).openBrowseItem(item),
  );

  /// Reveal browsing for rail destinations and the player's metadata links,
  /// using the same pending-change guards for any panel being left.
  Future<void> _navigateBrowsing(
    VoidCallback open, {
    bool openingConfiguration = false,
    bool fromRail = false,
  }) async {
    if (_navigating || ref.read(_serverBusyProvider)) return;
    // The phone's player sits beside the rail; where the rail goes shows.
    _closeExpandedPlayer();
    // Any other destination leaves the server picker as its Cancel does,
    // back to what it covered, then goes on there.
    if (_discoveryOpen) _closeDiscovery();
    if (openingConfiguration && _pluginsOpen) {
      _keyboardNavigation.focusAfterBuild(AppKeyboardArea.content);
      return;
    }
    setState(() => _navigating = true);
    try {
      if (_pluginsOpen &&
          !await (_pluginsKey.currentState?.prepareToNavigate() ??
              Future.value(false))) {
        return;
      }
      if (!mounted) return;
      if (!await RendererSettingsScreen.mayLeave(
            ref.read(rendererSettingsRouteProvider),
          ) ||
          !mounted) {
        return;
      }
      final home = _homeKey.currentState;
      if (home != null && !await home.prepareToNavigate()) return;
      if (!mounted || ref.read(_serverBusyProvider)) return;
      ref.read(homeCustomisationProvider.notifier).close();
      ref.read(rendererSettingsRouteProvider.notifier).close();
      setState(() {
        _settingsCovering = false;
        _pluginsOpen = false;
      });
      open();
      if (fromRail) {
        _keyboardNavigation.focusAfterBuild(AppKeyboardArea.content);
      }
    } finally {
      if (mounted) setState(() => _navigating = false);
    }
  }

  void _showExpandedPlayer() {
    ref.read(playerViewProvider.notifier).show(PlayerView.nowPlaying);
    final navigator = Navigator.of(context);
    final sheet = PlayerSheetRoute(
      keyboardNavigation: _keyboardNavigation,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (sheetContext) => _ExpandedPlayerSheet(
        onOpenItem: _openPlayerItem,
        // The empty queue's way out: back to Home with search up.
        onFindMusic: () {
          Navigator.of(sheetContext).pop();
          _requestHomeSearch();
        },
      ),
    );
    setState(() => _expandedPlayer = sheet);
    navigator.push(sheet).whenComplete(() {
      if (mounted && identical(_expandedPlayer, sheet)) {
        setState(() => _expandedPlayer = null);
      }
    });
  }

  void _closeExpandedPlayer() {
    final sheet = _expandedPlayer;
    if (!mounted || sheet == null || !sheet.isActive) return;
    // What the player opened goes with it, rather than left over Home.
    final navigator = Navigator.of(context);
    navigator.popUntil((route) => route == sheet || !sheet.isActive);
    if (sheet.isCurrent) navigator.pop();
  }

  /// Without [actions], only the notice: the tablet's player panel, beside
  /// Home's own disconnected state.
  Widget _buildDisconnectedState({bool actions = true}) {
    final canSelectServer = ref.watch(canSelectServerProvider);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_rounded,
              size: 48,
              color: KalinkaColors.textMuted,
            ),
            const SizedBox(height: 20),
            Text(
              'No server connected',
              style: KalinkaTextStyles.emptyQueueTitle,
              textAlign: TextAlign.center,
            ),
            if (actions) ...[
              const SizedBox(height: 8),
              Text(
                canSelectServer
                    ? 'Scan your network to find a Kalinka server and start listening.'
                    : kIsWeb
                    ? 'Reload the page to reconnect to the server.'
                    : 'Waiting for the local Kalinka server.',
                style: KalinkaTextStyles.emptyQueueSubtitle,
                textAlign: TextAlign.center,
              ),
            ],
            if (actions && canSelectServer) ...[
              const SizedBox(height: 32),
              KalinkaButton(
                label: 'Scan for servers',
                variant: KalinkaButtonVariant.accent,
                size: KalinkaButtonSize.normal,
                leading: const Icon(
                  Icons.wifi_tethering_rounded,
                  size: 16,
                  color: KalinkaColors.accentTint,
                ),
                onTap: _openDiscovery,
              ),
              const SizedBox(height: 12),
              KalinkaButton(
                label: 'Try demo server',
                variant: KalinkaButtonVariant.neutral,
                size: KalinkaButtonSize.normal,
                onTap: _tryDemo,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _tryDemo() async {
    try {
      await connectToServer(
        ref,
        name: demoServerName,
        address: demoServer(),
        persist: true,
      );
    } catch (_) {
      showSafeToast(demoServerUnavailable, isError: true);
    }
  }

  /// An output failure arrives in the server's words, which name renderers by
  /// id. Puts back the names the picker shows — see [nameRenderersIn].
  String? _namedFault(String? message) {
    if (message == null || message.isEmpty) return message;
    final ownId = ref.read(rendererIdentityProvider).value?.rendererId;
    return nameRenderersIn(message, {
      for (final r in ref.read(rendererListProvider).renderers)
        r.rendererId: rendererDisplayName(r, isSelf: r.rendererId == ownId),
    });
  }

  void _showPlaybackErrorDialog(String? message) {
    if (!mounted) return;
    // Claimed here, not in the callback: an error that clears in the same
    // frame has to cancel this pending show rather than race it.
    final token = ++_playbackErrorShowToken;
    // Defer to the next frame: the error listener fires mid-connect while the
    // provider graph is still settling, and inserting the dialog in that frame
    // rebuilds the overlay against dirty providers (setState during build).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _playbackErrorShowToken) return;
      // Only one playback-error dialog at a time. An identical error while one
      // is up (state re-sync on resume) keeps the existing dialog; a different
      // error replaces it.
      if (_playbackErrorRoute != null) {
        if (message == _playbackErrorMessage) return;
        _removePlaybackErrorRoute();
      }
      _playbackErrorMessage = message;
      ModalRoute<void>? shown;
      showKalinkaDialog<void>(
        context: context,
        builder: (dialogContext) {
          shown = ModalRoute.of<void>(dialogContext);
          _playbackErrorRoute = shown;
          return PlaybackErrorDialog(message: message);
        },
      ).whenComplete(() {
        // Closed (dismissed, skipped, or replaced). A replacement already owns
        // the fields — don't clear its state.
        if (identical(_playbackErrorRoute, shown)) {
          _playbackErrorRoute = null;
          _playbackErrorMessage = null;
        }
      });
    });
  }

  /// Takes the playback-error dialog down when the error it describes stops
  /// being true — playback recovered, or another client skipped past the
  /// failing track and the server pushed the new state.
  void _dismissPlaybackErrorDialog() {
    // Also cancels a show that is still waiting for its post-frame callback.
    _playbackErrorShowToken++;

    final route = _playbackErrorRoute;
    if (route == null) return;

    // Same-frame reasoning as the show path: removing a route rebuilds the
    // overlay, which can't happen while the provider graph is settling.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!identical(_playbackErrorRoute, route)) return;
      _removePlaybackErrorRoute();
    });
  }

  void _removePlaybackErrorRoute() {
    final route = _playbackErrorRoute;
    if (route == null) return;
    _playbackErrorRoute = null;
    _playbackErrorMessage = null;
    if (route.isActive) Navigator.of(context).removeRoute(route);
  }

  /// Opens the source that browses the server's drives, at its top.
  Future<void> _openDrives() async {
    final List<CatalogSource> sources;
    try {
      sources = await ref.read(catalogSourcesProvider.future);
    } catch (_) {
      return;
    }
    for (final source in sources) {
      if (source.root.catalog?.onStorage != true) continue;
      // At the drives themselves, even from a folder of one shown.
      if (mounted) {
        ref.read(searchSessionProvider.notifier)
          ..closeSource(source.module.name)
          ..openSource(source, restore: false);
      }
      return;
    }
  }

  @override
  Widget build(BuildContext context) => AppKeyboardNavigation(
    controller: ref.watch(shellKeyboardNavigationProvider),
    atNavigationRoot: () => _pluginsOpen
        ? _pluginsKey.currentState?.atRailRoot == true
        : _homeKey.currentState?.atRailRoot == true,
    child: AppKeyboardRegion(
      area: AppKeyboardArea.content,
      child: _buildScreen(context),
    ),
  );

  Widget _buildScreen(BuildContext context) {
    ref.listen(
      musicSourcesSettingsRequestProvider,
      (_, _) => _openPlugins(slide: !ref.read(homeCustomisationProvider)),
    );
    final customise = _buildCustomiseHome();
    // Arm the failure recorder from app start. Left to the queue rows that
    // read it, it would miss an error that lands while the queue isn't built
    // — during a search session, say.
    ref.read(playbackFailuresProvider);

    // Surface playback errors as a dialog in both phone and tablet layouts.
    // Lives here (not in MiniPlayer) because the mini player is only mounted
    // in the phone layout.
    ref.listen(
      playQueueStateStoreProvider.select(
        (s) => (
          state: s.playbackState.state,
          message: s.playbackState.message,
          // Identity of the track the error is about. Watched so a skip from
          // another client — which arrives as a plain state update — retires
          // or replaces the dialog instead of leaving it stranded.
          trackId: s.playbackState.currentTrack?.id,
        ),
      ),
      (prev, next) {
        if (next.state != PlayerStateType.error) {
          _dismissPlaybackErrorDialog();
          return;
        }
        if (prev?.state != PlayerStateType.error ||
            prev?.message != next.message ||
            prev?.trackId != next.trackId) {
          _showPlaybackErrorDialog(_namedFault(next.message));
        }
      },
    );

    // A drive plugged into the server, wherever the listener is in the app.
    ref.listen(storageVolumesProvider, (_, next) {
      final after = next.value;
      if (next.isLoading || after == null) return;
      final address = ref.read(connectionSettingsProvider).address;
      final seen = _volumesSeen;
      _volumesSeen = (address: address, volumes: after);
      // The first list from a server is not a drive plugged in; one after a
      // reconnect is compared with what was there before it.
      if (seen == null || seen.address != address) return;
      final before = seen.volumes;
      // Pages left on an unplugged drive show nothing that is there.
      final left = mountedVolumeIds(before).difference(mountedVolumeIds(after));
      if (left.isNotEmpty) {
        ref.read(searchSessionProvider.notifier).closeStorageSources();
      }
      for (final drive in newlyPlugged(before, after)) {
        final summary = drive.summary;
        ref
            .read(toastProvider.notifier)
            .show(
              '${drive.label} connected${summary == null ? '' : ' · $summary'}',
              action: ToastAction('Open', _openDrives),
            );
      }
    });

    // Slide the mini-player down when the search entry overlay opens, back up
    // when it closes. Driven here (not in the phone layout) so the animation
    // survives a tablet⇄phone rebuild.
    ref.listen(searchEntryModeProvider, (_, hidden) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _miniPlayerHide.value = hidden ? 1 : 0;
        return;
      }
      if (hidden) {
        _miniPlayerHide.forward();
      } else {
        _miniPlayerHide.reverse();
      }
    });

    return ValueListenableBuilder(
      valueListenable: _keyboardNavigation,
      builder: _buildLayout,
      child: customise,
    );
  }

  Widget _buildLayout(
    BuildContext context,
    NavigationRailMode mode,
    Widget? customise,
  ) {
    // Clear of a phone's camera cutout on its side when it is turned; the
    // canvas fills the inset.
    return ColoredBox(
      color: KalinkaColors.background,
      child: SafeArea(
        top: false,
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final windowWidth = constraints.maxWidth;
            final scaler = MediaQuery.textScalerOf(context);
            final normalWidth = kalinkaNavigationRailWidth(
              windowWidth,
              windowHeight: MediaQuery.sizeOf(context).height,
              textScaler: scaler,
            );
            final railWidth = mode.reservedWidth(normalWidth);
            final visibleRailWidth = mode.visibleWidth(normalWidth, scaler);
            final isTablet = kalinkaSplitLayout(
              windowWidth,
              textScaler: scaler,
            );
            final connected =
                ref.watch(connectionStateProvider) != ConnectionStatus.none;
            // On tablet the queue's mini-player spans the window, the rail
            // included; the rail and whatever covers the panes end above it.
            final barShowing =
                isTablet &&
                connected &&
                !_keyboardActive &&
                ref.watch(playerViewProvider) == PlayerView.queue;
            final barHeight =
                kalinkaMiniPlayerHeight(context) +
                MediaQuery.paddingOf(context).bottom;
            final railBody = railWidth > 0
                ? KeyedSubtree(
                    key: _railKey,
                    child: SizedBox(
                      key: const ValueKey('navigation-rail'),
                      width: visibleRailWidth,
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          // The rule is translucent: without a ground, what
                          // the rail comes down over shows through it.
                          color: KalinkaColors.background,
                          border: Border(
                            right: BorderSide(
                              color: KalinkaColors.borderSubtle,
                            ),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(right: 1),
                          child: _navigation(
                            // The narrow rail widens with the text, though
                            // never this far.
                            extended:
                                mode != NavigationRailMode.responsive ||
                                normalWidth >= kKalinkaWideRailWidth,
                            mode: mode,
                          ),
                        ),
                      ),
                    ),
                  )
                : null;
            final rail = isTablet && railBody != null
                ? MediaQuery.removePadding(
                    context: context,
                    removeBottom: barShowing,
                    child: railBody,
                  )
                : null;
            final showTour = _showCoachMarks;
            final panes = Expanded(
              child: ExcludeFocus(
                excluding: _discoveryOpen || _sheetOpen,
                child: Stack(
                  // Tight constraints keep the layout root a relayout boundary.
                  fit: StackFit.expand,
                  children: [
                    isTablet
                        ? _buildTabletLayout(
                            context,
                            windowWidth,
                            railWidth > 0,
                            customise,
                          )
                        : _buildPhoneLayout(
                            context,
                            railWidth > 0,
                            railWidth: railWidth,
                          ),
                    // On tablet it lives in the browsing pane instead.
                    if (!isTablet && customise != null)
                      Positioned(
                        left: railWidth,
                        right: 0,
                        top: 0,
                        // Clear of the phone's mini-player, while it shows.
                        bottom: connected && !_serverBusy && !_keyboardActive
                            ? barHeight
                            : 0,
                        child: customise,
                      ),
                  ],
                ),
              ),
            );
            // Hosted above the phone/tablet switch so an in-progress scan (and
            // its state) survives resizing across the breakpoint.
            final discovery = _discoveryOpen
                ? MediaQuery.removePadding(
                    context: context,
                    removeBottom: barShowing,
                    child: _buildDiscoveryOverlay(),
                  )
                : null;
            return Scaffold(
              backgroundColor: KalinkaColors.background,
              // The device keyboard floats over just its own rectangle. Keep
              // the catalogue and rail painted beside it; editors and dialogs
              // use the keyboard's MediaQuery inset to avoid the keys.
              resizeToAvoidBottomInset: !_keyboardActive,
              // Only the foot animates, as the browsing pane's does.
              body: TweenAnimationBuilder<double>(
                tween: Tween(end: barShowing ? barHeight : 0),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : kMiniPlayerHideDuration,
                curve: Curves.easeOutCubic,
                builder: (context, inset, _) {
                  final shell = Stack(
                    fit: StackFit.expand,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (rail != null) SizedBox(width: railWidth),
                          panes,
                        ],
                      ),

                      if (discovery != null)
                        Positioned(
                          key: const ValueKey('discovery-overlay'),
                          left: railWidth,
                          top: 0,
                          right: 0,
                          bottom: inset,
                          child: discovery,
                        ),
                      if (rail != null)
                        Positioned(left: 0, top: 0, bottom: inset, child: rail)
                      else if (railBody != null)
                        _phoneRail(
                          railBody,
                          width: visibleRailWidth,
                          miniPlayer: connected && !_serverBusy,
                          miniCovered: _sheetOpen || _discoveryOpen,
                        ),
                      if (isTablet && connected)
                        Positioned(
                          key: const ValueKey('queue-bar'),
                          left: 0,
                          right: 0,
                          bottom: 0,
                          // The bar is the player's, so its sheets open over its
                          // pane.
                          child: ExcludeFocus(
                            excluding: _sheetOpen,
                            child: SheetAnchor(
                              target: _playerPaneKey,
                              child: _keyboardAwareMiniPlayer(
                                QueueMiniPlayer(
                                  outputSwitcherKey: _outputSwitcherKey,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      ExcludeFocus(excluding: showTour, child: shell),
                      if (showTour)
                        Positioned(
                          key: const ValueKey('coach-marks'),
                          left: isTablet ? railWidth : 0,
                          top: 0,
                          right: 0,
                          bottom: 0,
                          child: _buildCoachMarks(),
                        ),
                    ],
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }

  // Swaps the queue and the search session without cross-fading them. Only the
  // incoming child is laid out ([_topmostScreenLayout] drops the outgoing one
  // immediately) so the now-playing queue never bleeds through the
  // half-transparent search view as it fades in ("flashing underneath"). The
  // incoming screen fades and lifts a touch over the near-black canvas.
  static Widget _topmostScreenLayout(
    Widget? currentChild,
    List<Widget> previousChildren,
  ) => currentChild ?? const SizedBox.shrink();

  static Widget _screenSwitcherTransition(
    Widget child,
    Animation<double> animation,
  ) => FadeTransition(
    opacity: animation,
    child: SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 0.02),
        end: Offset.zero,
      ).animate(animation),
      child: child,
    ),
  );

  /// Closing renderer settings reveals the plugin settings panel if it is open.
  Widget _buildRendererSettings(RendererSettingsRoute route) {
    return RendererSettingsScreen(
      // Keyed by the open route: a resize re-homes the panel like
      // [_pluginsKey], while switching targets rebuilds rather than reusing
      // the previous renderer's page and its staged edits.
      key: RendererSettingsScreen.keyFor(route),
      rendererId: route.rendererId,
      rendererName: route.rendererName,
      onClose: () {
        ref.read(rendererSettingsRouteProvider.notifier).close();
        setState(() => _settingsCovering = _pluginsOpen);
      },
      onCoverageChanged: (covering) =>
          setState(() => _settingsCovering = covering || _pluginsOpen),
    );
  }

  /// The mini-player spans the full width below the navigation rail.
  Widget _buildPhoneLayout(
    BuildContext context,
    bool navigationVisible, {
    double railWidth = 0,
  }) {
    final rendererSettings = ref.watch(rendererSettingsRouteProvider);
    final settingsOpen = _pluginsOpen || rendererSettings != null;
    // Without a server there is no track for the mini-player to show, and
    // nothing to control while it restarts or updates.
    final miniPlayer =
        ref.watch(connectionStateProvider) != ConnectionStatus.none &&
        !_serverBusy;
    // Clear the mini-player, and the escalation card when it is up.
    _publishToastInset(
      (miniPlayer && !_keyboardActive ? kalinkaMiniPlayerHeight(context) : 0) +
          _escalationHeight,
    );

    // Configuration and renderer panels handle their own layered Back
    // navigation; Home its own at its top level.
    return PopScope(
      canPop: !_pluginsOpen && rendererSettings == null,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(left: railWidth),
              child: SheetAnchor(
                key: _browsingPaneKey,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Visibility(
                      visible: !_settingsCovering,
                      maintainState: true,
                      maintainAnimation: true,
                      maintainSize: true,
                      // The mini-player takes the inset under it while
                      // it is there, as it does for the rail.
                      child: AnimatedBuilder(
                        animation: Listenable.merge([
                          _miniPlayerReveal,
                          _keyboardReveal,
                        ]),
                        builder: (context, child) => MediaQuery.removePadding(
                          context: context,
                          removeBottom:
                              miniPlayer &&
                              _miniPlayerReveal.value > 0 &&
                              _keyboardReveal.value > 0,
                          child: child!,
                        ),
                        child: _buildHome(
                          isTablet: false,
                          navigationVisible: navigationVisible,
                        ),
                      ),
                    ),
                    _buildEscalation(isTablet: false),
                    // Configuration and every nested page share the space
                    // above the mini-player, including its safe-area inset.
                    if (settingsOpen)
                      MediaQuery.removePadding(
                        context: context,
                        removeBottom: miniPlayer && !_keyboardActive,
                        child: ClipRect(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (_pluginsOpen)
                                _buildPlugins(
                                  covered: rendererSettings != null,
                                  navigationVisible: navigationVisible,
                                ),
                              if (rendererSettings != null)
                                _buildRendererSettings(rendererSettings),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (miniPlayer)
            _keyboardAwareMiniPlayer(
              collapse: true,
              ExcludeFocus(
                excluding: !settingsOpen && ref.watch(searchEntryModeProvider),
                child: SizeTransition(
                  sizeFactor: settingsOpen
                      ? const AlwaysStoppedAnimation(1.0)
                      : _miniPlayerReveal,
                  alignment: AlignmentDirectional.bottomStart,
                  child: SlideTransition(
                    position: settingsOpen
                        ? const AlwaysStoppedAnimation(Offset.zero)
                        : _miniPlayerSlide,
                    child: MeasureSize(
                      onChange: (size) => _miniPlayerExtent.value = size.height,
                      child: MiniPlayer(
                        onTap: _showExpandedPlayer,
                        outputSwitcherKey: _outputSwitcherKey,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The phone mini-player's slot as it is made to be, until it is measured:
  /// its height, the rule along its top and the inset under it.
  double _miniPlayerSlot() =>
      kalinkaMiniPlayerHeight(context) +
      1 +
      MediaQuery.paddingOf(context).bottom;

  /// The rail over the phone layout's side, ending above the mini-player
  /// while it shows and following it as it slides away under a search.
  Widget _phoneRail(
    Widget rail, {
    required double width,
    required bool miniPlayer,
    required bool miniCovered,
  }) {
    final estimate = _miniPlayerSlot();
    final settingsOpen =
        _pluginsOpen || ref.watch(rendererSettingsRouteProvider) != null;
    return AnimatedBuilder(
      animation: Listenable.merge([
        _miniPlayerReveal,
        _miniPlayerExtent,
        _keyboardReveal,
      ]),
      builder: (context, child) {
        final slot = _miniPlayerExtent.value ?? estimate;
        final above = !miniPlayer || miniCovered
            ? 0.0
            : slot *
                  (settingsOpen ? 1 : _miniPlayerReveal.value) *
                  _keyboardReveal.value;
        return Positioned(
          left: 0,
          top: 0,
          width: width,
          bottom: above,
          // The mini-player takes the inset under it while it is there.
          child: MediaQuery.removePadding(
            context: context,
            removeBottom: above > 0,
            child: child!,
          ),
        );
      },
      child: rail,
    );
  }

  /// Whether the one-time tour should run: first time Home's top level is
  /// up with a live connection (right after the setup wizard, or an
  /// upgrade). Never in the browser — there the local first-run flag is set
  /// from the seeded connection, so the tour would greet every new browser,
  /// whether or not the server has been set up.
  bool get _showCoachMarks {
    if (kIsWeb) return false;
    // The local first-run flag is seeded at startup. Give the server's setup
    // check first claim on focus when Home returns from the idle display.
    if (ref.watch(localDisplayKioskProvider) &&
        (ref.watch(kioskActiveProvider) || _setupCheckBusy)) {
      return false;
    }
    final onboarding = ref.watch(onboardingStatusProvider);
    return onboarding.oobeComplete &&
        !onboarding.coachMarksShown &&
        ref.watch(connectionStateProvider) == ConnectionStatus.connected &&
        // Home places its search entry once this server's pins are known.
        ref.watch(pinnedCatalogsProvider) != null &&
        !ref.watch(searchEntryModeProvider) &&
        ref.watch(
          searchSessionProvider.select(
            (s) =>
                s.activeView == FindMusicView.catalogs && s.catalogPage.isRoot,
          ),
        ) &&
        // Asked last: it ties the shell to the route, rebuilding it as the
        // server sheet opens over it, and the tour is mostly long done.
        ModalRoute.isCurrentOf(context) == true;
  }

  /// The tour itself. Shared by both layouts — only where the controls sit
  /// differs, which the keys take care of.
  Widget _buildCoachMarks() {
    // Mirror the switcher's own visibility rule: a stop with no target on
    // screen would describe a control the user hasn't got.
    final hasOutputSwitcher = ref.watch(
      rendererListProvider.select((s) => s.switcherVisible),
    );
    return CoachMarksOverlay(
      stops: [
        CoachMarkStop(
          targetKey: _searchEntryKey,
          title: 'Find music',
          body:
              'Search from here — by name, or by describing what you '
              'want, like “mellow late-night jazz”, when smart search is '
              'on. Nothing plays until you add it.',
        ),
        if (hasOutputSwitcher)
          CoachMarkStop(
            targetKey: _outputSwitcherKey,
            title: 'Choose where it plays',
            body:
                'The speaker icon switches between the outputs on your '
                'network — a speaker, another machine, this device. Its '
                'gear opens that output’s own settings.',
          ),
        CoachMarkStop(
          targetKey: _connectionDotKey,
          title: 'Your server lives here',
          body:
              'The green dot shows you’re connected. Tap it '
              'for server status, settings, and switching '
              'servers.',
        ),
      ],
      onDismiss: () =>
          ref.read(onboardingStatusProvider.notifier).markCoachMarksShown(),
    );
  }

  /// Customise Home, while nothing else is open over Home. One key in both
  /// layouts, so a resize moves it rather than remounting it.
  Widget? _buildCustomiseHome() {
    if (!ref.watch(homeCustomisationProvider) ||
        _pluginsOpen ||
        ref.watch(rendererSettingsRouteProvider) != null) {
      return null;
    }
    return SheetAnchor(
      key: _customiseKey,
      child: ClipRect(
        child: CustomiseHomeScreen(
          handlesBack: !_discoveryOpen,
          onClose: () => ref.read(homeCustomisationProvider.notifier).close(),
        ),
      ),
    );
  }

  /// Home, or what stands in for it without a server.
  Widget _buildHome({required bool isTablet, required bool navigationVisible}) {
    final disconnected =
        ref.watch(connectionStateProvider) == ConnectionStatus.none;
    final rendererSettings = ref.watch(rendererSettingsRouteProvider);
    final VoidCallback onServerTap = _showServerSheet;
    // Whatever is open over Home takes the back press instead.
    final covered =
        ref.watch(homeCustomisationProvider) ||
        _pluginsOpen ||
        _discoveryOpen ||
        rendererSettings != null;
    return AppKeyboardRegion(
      area: AppKeyboardArea.content,
      separate: true,
      child: ExcludeFocus(
        excluding: covered,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          layoutBuilder: _topmostScreenLayout,
          transitionBuilder: _screenSwitcherTransition,
          child: disconnected
              ? KeyedSubtree(
                  key: const ValueKey('disconnected'),
                  child: Column(
                    children: [
                      KalinkaTopBar(
                        onServerChipTap: onServerTap,
                        connectionKey: _connectionDotKey,
                      ),
                      Expanded(
                        child: CustomScrollView(
                          slivers: [
                            const SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.symmetric(horizontal: 16),
                                child: AppUpdateNotice(),
                              ),
                            ),
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: _buildDisconnectedState(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              : SearchSessionView(
                  key: _homeKey,
                  onServerTap: onServerTap,
                  entryKey: _searchEntryKey,
                  connectionKey: _connectionDotKey,
                  handlesBack: !covered,
                  navigationVisible: navigationVisible,
                  // The mini-player's slot, while it slides away under a search.
                  roomLent: isTablet
                      ? null
                      : Tween<double>(
                          begin: _miniPlayerSlot(),
                          end: 0,
                        ).animate(_miniPlayerReveal),
                ),
        ),
      ),
    );
  }

  /// The escalation card, floating over the foot of Home.
  Widget _buildEscalation({required bool isTablet}) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: MeasureSize(
        onChange: (size) => _onEscalationMeasured(size.height),
        // No mini-player below it on tablet, so it keeps clear of the inset.
        child: SafeArea(
          top: false,
          bottom: isTablet,
          child: EscalationCard(
            onScanForServers: _openDiscovery,
            canScan: ref.watch(canSelectServerProvider),
            isTablet: isTablet,
          ),
        ),
      ),
    );
  }

  Widget _buildDiscoveryOverlay() {
    // Consumer keeps settings churn from the overlay's own connect flow from
    // rebuilding the occluded layout below.
    return Consumer(
      builder: (context, ref, _) {
        final settings = ref.watch(connectionSettingsProvider);
        return DiscoveryScreen(
          allowCancel: settings.isSet,
          currentServerHost: settings.isSet ? settings.host : null,
          onClose: _closeDiscovery,
        );
      },
    );
  }

  /// The stored server stays as it is while another is chosen or set up,
  /// so it is not reconnected to under the picker and its routes.
  void _openDiscovery() {
    if (!ref.read(canSelectServerProvider)) return;
    _reconnectPause ??= ref
        .read(connectionStateProvider.notifier)
        .pauseReconnect();
    setState(() => _discoveryOpen = true);
  }

  void _closeDiscovery() {
    setState(() => _discoveryOpen = false);
    _reconnectPause?.release();
    _reconnectPause = null;
    _runDeferredSetupCheck();
  }

  void _runDeferredSetupCheck() {
    if (!_setupCheckDeferred || _setupCheckBusy || _discoveryOpen) return;
    _setupCheckDeferred = false;
    if (ref.read(connectionStateProvider) == ConnectionStatus.connected) {
      _checkServerNeedsSetup();
    }
  }

  Widget _buildTabletLayout(
    BuildContext context,
    double windowWidth,
    bool navigationVisible,
    Widget? customise,
  ) {
    final rendererSettings = ref.watch(rendererSettingsRouteProvider);
    final disconnected =
        ref.watch(connectionStateProvider) == ConnectionStatus.none;
    // The queue's mini-player spans the window, so browsing, and both panes'
    // toasts, end above it while it shows.
    final barShowing =
        !disconnected &&
        !_keyboardActive &&
        ref.watch(playerViewProvider) == PlayerView.queue;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final barInset = barShowing
        ? kalinkaMiniPlayerHeight(context) + safeBottom
        : 0.0;
    // Toasts stand on the bar, else on the safe inset. The escalation card
    // sits on the bar, or keeps clear of that inset itself.
    final toastFooting = (barShowing ? barInset : safeBottom) + 24;
    _publishToastInset(
      math.max(toastFooting, barInset + _escalationHeight + 24),
    );
    return PopScope(
      canPop: !_pluginsOpen && rendererSettings == null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final playerWidth = kalinkaPlayerPaneWidth(windowWidth);
          // Only the foot animates: the sides follow the window at once, so
          // sheets anchored here track a resize.
          final browsing = TweenAnimationBuilder<double>(
            tween: Tween(end: barInset),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : kMiniPlayerHideDuration,
            curve: Curves.easeOutCubic,
            builder: (context, bottom, child) => Positioned(
              left: 0,
              top: 0,
              bottom: bottom,
              width: width - playerWidth - 1,
              child: child!,
            ),
            child: MediaQuery.removePadding(
              context: context,
              removeBottom: barShowing,
              child: SizedBox.expand(
                child: RepaintBoundary(
                  child: SheetAnchor(
                    key: _browsingPaneKey,
                    child: Stack(
                      children: [
                        Visibility(
                          visible: !_settingsCovering,
                          maintainState: true,
                          maintainAnimation: true,
                          maintainSize: true,
                          child: _buildHome(
                            isTablet: true,
                            navigationVisible: navigationVisible,
                          ),
                        ),
                        _buildEscalation(isTablet: true),
                        // Within browsing, so it ends above the queue's bar.
                        if (customise != null)
                          Positioned.fill(child: customise),
                        // Management overlays share browsing's bounds,
                        // including their sheets and slide motion.
                        if (_pluginsOpen)
                          Positioned.fill(
                            child: SheetAnchor(
                              child: ClipRect(
                                child: _buildPlugins(
                                  covered: rendererSettings != null,
                                  navigationVisible: navigationVisible,
                                ),
                              ),
                            ),
                          ),
                        if (rendererSettings != null)
                          Positioned.fill(
                            child: SheetAnchor(
                              child: ClipRect(
                                child: _buildRendererSettings(rendererSettings),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          return Stack(
            children: [
              browsing,
              // The panes' divider stops short of the bar they share and
              // fades in below it.
              Positioned(
                left: width - playerWidth - 1,
                top: MediaQuery.paddingOf(context).top + kKalinkaTopBarHeight,
                bottom: 0,
                width: 1,
                // Stretched: an empty box in a column is otherwise as narrow
                // as it may be, which is nothing.
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 48,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0x00000000),
                              KalinkaColors.borderSubtle,
                            ],
                          ),
                        ),
                        child: SizedBox.expand(),
                      ),
                    ),
                    Expanded(
                      child: ColoredBox(color: KalinkaColors.borderSubtle),
                    ),
                  ],
                ),
              ),
              // The player's pane, at the window's right: Now Playing with
              // local overlays.
              // SizedBox.expand() clamps infinity to the available size on both
              // axes, giving RepaintBoundary tight constraints so it becomes a
              // Flutter relayout boundary. Without this, layout invalidations
              // (e.g. progress slider ticks) propagate up to the Row and cause
              // the browsing pane to relayout and repaint unnecessarily.
              // SheetAnchor aligns modal bottom sheets launched from this
              // panel (e.g. the output switcher) with its bounds.
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: playerWidth,
                child: SizedBox.expand(
                  child: RepaintBoundary(
                    child: SheetAnchor(
                      key: _playerPaneKey,
                      child: Stack(
                        children: [
                          // Playback stays visible and interactive while the
                          // management panels cover browsing.
                          SafeArea(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 200),
                              layoutBuilder: _topmostScreenLayout,
                              transitionBuilder: _screenSwitcherTransition,
                              child: disconnected
                                  ? KeyedSubtree(
                                      key: const ValueKey('disconnected'),
                                      child: _buildDisconnectedState(
                                        actions: false,
                                      ),
                                    )
                                  : NowPlayingContent(
                                      key: const ValueKey('player'),
                                      isTablet: true,
                                      outputSwitcherKey: _outputSwitcherKey,
                                      onFindMusic: _requestHomeSearch,
                                      onOpenItem: _openPlayerItem,
                                    ),
                            ),
                          ),
                          // Sheets opened here are anchored to this panel,
                          // so their answers belong over it too.
                          ToastClearance(
                            inset: toastFooting,
                            builder: (context, footing) => Positioned(
                              left: kToastTabletGutter,
                              right: kToastTabletGutter,
                              top: MediaQuery.paddingOf(context).top + 8,
                              // Above the floating keyboard too, as the
                              // window's toasts are.
                              bottom: math.max(
                                footing,
                                MediaQuery.viewInsetsOf(context).bottom,
                              ),
                              child: const KalinkaToastOverlay(
                                isTablet: true,
                                scope: ToastScope.panel,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Full-screen Now Playing shown as a modal sheet in the phone layout. It
/// self-dismisses once the window grows past the tablet breakpoint, where the
/// player instead lives permanently in its own pane — otherwise the sheet
/// would float on top of the tablet layout.
class _ExpandedPlayerSheet extends StatefulWidget {
  final VoidCallback onFindMusic;
  final ValueChanged<BrowseItem> onOpenItem;

  const _ExpandedPlayerSheet({
    required this.onFindMusic,
    required this.onOpenItem,
  });

  @override
  State<_ExpandedPlayerSheet> createState() => _ExpandedPlayerSheetState();
}

class _ExpandedPlayerSheetState extends State<_ExpandedPlayerSheet> {
  bool _dismissing = false;

  @override
  Widget build(BuildContext context) {
    // Dismiss exactly once when crossing into the tablet layout. Scheduling a
    // pop on every resize frame re-ran after the route was gone and threw
    // "No element" (Navigator.pop on empty history) mid-resize.
    if (!_dismissing &&
        kalinkaSplitLayout(
          // The navigator's, from above the sheet's own safe area.
          kalinkaShellWidth(Navigator.of(context).context),
          textScaler: MediaQuery.textScalerOf(context),
        )) {
      _dismissing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          Navigator.of(context).pop();
        }
      });
    }
    return SizedBox.expand(
      child: NowPlayingContent(
        showOverlayHeader: true,
        onClose: () => Navigator.of(context).pop(),
        onFindMusic: widget.onFindMusic,
        onOpenItem: widget.onOpenItem,
      ),
    );
  }
}
