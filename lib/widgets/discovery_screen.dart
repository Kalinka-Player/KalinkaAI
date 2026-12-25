import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../screens/setup_method_screen.dart';
import '../providers/provisioning_controller.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/connection_settings_provider.dart';
import '../providers/connection_state_provider.dart';
import '../providers/demo_mode.dart';
import '../providers/discovery_probe.dart' show unreachableLatencyMs;
import '../providers/discovery_provider.dart';
import '../providers/discovery_types.dart' show DiscoveryNotifier;
import '../providers/saved_servers.dart';
import '../providers/server_address.dart';
import '../providers/server_connect.dart';
import '../theme/app_theme.dart';
import 'kalinka_button.dart';
import 'kalinka_dialog.dart';
import 'onboarding/onboarding_step_scaffold.dart' show kSetupColumnMaxWidth;
import 'onboarding/setup_discovery.dart';
import 'server_rows.dart';
import 'sonar_animation.dart';
import 'keyboard/app_keyboard_navigation.dart';
import 'keyboard/keyboard_activation.dart';

/// Full-screen overlay for finding and connecting to Kalinka servers.
///
/// Switching servers lists the servers this app has used at once, and those
/// announced on the network as they are; first-run setup, with nothing saved
/// yet, scans first.
class DiscoveryScreen extends ConsumerStatefulWidget {
  /// Close callback for overlay mode. Null only when embedded in the setup
  /// wizard, where [onConnected] takes over and there is no cancel path.
  final VoidCallback? onClose;
  final bool allowCancel;
  final String? currentServerHost;

  /// When false, the selected server is held in memory only (no
  /// SharedPreferences write). Used by the setup wizard so an interrupted
  /// run leaves no stored server behind.
  final bool persistConnection;

  /// When set, called after a successful connect instead of closing the
  /// screen — for embedded use (setup wizard step).
  final VoidCallback? onConnected;

  /// Scans the network before listing what it found, instead of listing the
  /// servers this app has used.
  final bool scanFirst;

  const DiscoveryScreen({
    super.key,
    this.onClose,
    this.allowCancel = true,
    this.currentServerHost,
    this.persistConnection = true,
    this.onConnected,
    this.scanFirst = false,
  });

  @override
  ConsumerState<DiscoveryScreen> createState() => _DiscoveryScreenState();
}

class _DiscoveryScreenState extends ConsumerState<DiscoveryScreen>
    with TickerProviderStateMixin {
  late AnimationController _fadeController;

  int? _selectedIndex;
  bool _showManualEntry = false;
  bool _isConnecting = false;
  String? _connectError;
  VoidCallback? _retry;

  final _hostController = TextEditingController();
  final _portController = TextEditingController(text: '8000');

  late final DiscoveryNotifier _discovery;

  /// Whether each saved server answered at its saved address, by
  /// [SavedServer.storageKey]; null while it is being asked.
  final _answered = <String, bool?>{};
  final _probeTimers = <Timer>{};

  /// Whether this is the page of saved and announced servers. The web build
  /// cannot browse, so it keeps the scan.
  bool get _listsServers => !widget.scanFirst && !kIsWeb;

  @override
  void initState() {
    super.initState();

    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    )..forward();

    _discovery = ref.read(discoveryProvider.notifier);
    if (_listsServers) _probeSaved();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.scanFirst ? _discovery.startScan() : _discovery.browse();
    });
  }

  @override
  void dispose() {
    _fadeController.dispose();
    _hostController.dispose();
    _portController.dispose();
    for (final timer in _probeTimers) {
      timer.cancel();
    }
    // The browse runs only while the page is open. Providers cannot change
    // while the tree unmounts.
    if (!widget.scanFirst) Future.microtask(_discovery.stopScan);
    super.dispose();
  }

  /// Asks each saved server but the one in use whether it is at its saved
  /// address, giving up after [savedServerProbeTimeout].
  void _probeSaved() {
    for (final timer in _probeTimers) {
      timer.cancel();
    }
    _probeTimers.clear();
    _answered.clear();
    final probe = ref.read(savedServerProbeProvider);
    final listing = listServers(
      saved: ref.read(savedServersProvider),
      found: const [],
      current: ref.read(connectionAsSavedProvider),
    );
    for (final row in listing.yours) {
      if (row.current) continue;
      final server = row.saved;
      final key = server.storageKey.scope;
      _answered[key] = null;
      late final Timer timer;
      void settle(bool answers) {
        timer.cancel();
        // Settled already, or asked again since.
        if (!_probeTimers.remove(timer) || !mounted) return;
        setState(() => _answered[key] = answers);
      }

      timer = Timer(savedServerProbeTimeout, () => settle(false));
      _probeTimers.add(timer);
      probe(server.address).then(
        // Another server may have the address now; one too old to say which
        // it is can only be told by the address.
        (id) => settle(server.serverId == null || id == server.serverId),
        onError: (Object _) => settle(false),
      );
    }
  }

  Future<void> _connectToServer(
    String name,
    String host,
    int port, {
    String scheme = 'http',
    String failure = 'Could not connect. Check the address and try again.',
    DiscoveredServer? found,
  }) async {
    setState(() {
      _isConnecting = true;
      _connectError = null;
      _retry = () => _connectToServer(
        name,
        host,
        port,
        scheme: scheme,
        failure: failure,
        found: found,
      );
    });

    try {
      await connectToServer(
        ref,
        name: name,
        address: (scheme: scheme, host: host, port: port),
        persist: widget.persistConnection,
        found: found,
      );

      // Success — hand off to the embedding wizard, or close discovery
      if (mounted) {
        if (widget.onConnected != null) {
          widget.onConnected!();
        } else {
          await _animateClose();
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _connectError = failure);
      }
    }
  }

  /// The address field as it has always read — a bare host means port 8000 —
  /// plus a scheme for a server behind TLS.
  static ServerAddress? _manualAddress(String input) {
    if (input.isEmpty) return null;
    if (input.contains('://')) return parseServerAddress(input);
    return parseServerAddress(input.contains(':') ? input : '$input:8000');
  }

  void _tryDemo() {
    final demo = demoServer();
    _connectToServer(
      demoServerName,
      demo.host,
      demo.port,
      scheme: demo.scheme,
      failure: demoServerUnavailable,
    );
  }

  Future<void> _animateClose() async {
    await _fadeController.reverse();
    widget.onClose?.call();
  }

  void _rescan() {
    if (!widget.scanFirst) {
      if (_listsServers) setState(_probeSaved);
      _discovery.browse();
      return;
    }
    // The new list may come back in a different order — let the
    // auto-select in _buildServerList re-pick.
    setState(() => _selectedIndex = null);
    _discovery.rescan();
  }

  @override
  Widget build(BuildContext context) {
    final discoveryState = ref.watch(discoveryProvider);
    final showGradient =
        _isConnecting || (widget.scanFirst && discoveryState.isScanning);

    final content = FadeTransition(
      opacity: _fadeController,
      child: Container(
        decoration: BoxDecoration(
          color: KalinkaColors.background,
          gradient: showGradient
              ? const RadialGradient(
                  center: Alignment(0, -0.16),
                  radius: 0.42,
                  colors: [
                    KalinkaColors.surfaceRaised,
                    KalinkaColors.background,
                  ],
                )
              : null,
        ),
        child: SafeArea(
          // The column every setup screen shares.
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kSetupColumnMaxWidth),
              child: Column(
                children: [
                  // Top bar with optional cancel
                  _buildTopBar(),
                  Expanded(
                    child: _isConnecting
                        ? _buildConnectingOverlay()
                        : _listsServers
                        ? _buildServersPage(discoveryState)
                        : discoveryState.isScanning
                        ? _buildScanningState()
                        : discoveryState.servers.isEmpty
                        ? _buildEmptyState()
                        : _buildServerList(discoveryState),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    // Overlay mode: system back animates the overlay away. The wizard embed
    // (null onClose) manages its own navigation.
    if (widget.onClose == null) return content;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _animateClose();
      },
      child: content,
    );
  }

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (!_isConnecting)
            Flexible(
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: KalinkaColors.textPrimary,
                  backgroundColor: KalinkaColors.surfaceRaised,
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  textStyle: KalinkaTextStyles.sectionHeaderMuted.copyWith(
                    fontSize: 14,
                    letterSpacing: 1,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: KalinkaColors.borderDefault),
                  ),
                ),
                icon: const Icon(
                  Icons.settings_input_antenna,
                  size: 20,
                  color: KalinkaColors.accentTint,
                ),
                label: const _SnugLabel('SET UP A STREAMER'),
                onPressed: () async {
                  final endpoint = await Navigator.of(context)
                      .push<ProvisionedEndpoint>(
                        MaterialPageRoute(
                          builder: (_) => const SetupMethodScreen(),
                        ),
                      );
                  if (mounted && endpoint != null) {
                    await _connectToServer(
                      endpoint.name,
                      endpoint.host,
                      endpoint.port,
                    );
                  } else if (mounted && !kIsWeb) {
                    _rescan();
                  }
                },
              ),
            )
          else
            const Spacer(),
          if (widget.allowCancel)
            _HoverLink(
              label: 'Cancel',
              style: KalinkaTextStyles.cancelButton,
              onTap: _animateClose,
            ),
        ],
      ),
    );
  }

  Widget _buildScanningState() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Spacer(flex: 2),
        _buildScanningArt(),
        const SizedBox(height: 32),
        Text(
          'Looking for Kalinka',
          style: KalinkaTextStyles.expandedTitle.copyWith(
            fontSize: KalinkaTypography.baseSize + 12,
            color: KalinkaColors.frost,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Scanning your local network\u2026',
          style: KalinkaTextStyles.trayRowSublabel.copyWith(
            fontSize: KalinkaTypography.baseSize + 2,
          ),
        ),
        const Spacer(flex: 3),
      ],
    );
  }

  Widget _buildScanningArt() {
    return SizedBox(
      width: 180,
      height: 180,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SonarAnimation(
            minRadius: 28,
            maxRadius: 88,
            interval: const Duration(milliseconds: 600),
            fadingFactor: 1.4,
            color: KalinkaColors.accentTint.withValues(alpha: 0.85),
            ringCount: 3,
            strokeWidth: 2.4,
          ),
          // Centre icon
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: KalinkaColors.accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.dns_outlined,
              size: 24,
              color: KalinkaColors.accentTint,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    // No mDNS in the browser — explain instead of offering a futile rescan.
    // Normally unreachable: the web UI hides every path into discovery.
    if (kIsWeb) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            'Server discovery isn\'t available in the browser.\n'
            'This player controls the server that serves this page —\n'
            'reload the page to reconnect.',
            textAlign: TextAlign.center,
            style: KalinkaTextStyles.trayRowSublabel.copyWith(
              fontSize: KalinkaTypography.baseSize + 2,
              color: KalinkaColors.textSecondary,
              height: 1.6,
            ),
          ),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(height: 80),
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: KalinkaColors.surfaceElevated,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.dns_outlined,
              size: 26,
              color: KalinkaColors.textMuted,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Nothing found',
            style: KalinkaTextStyles.cardTitle.copyWith(
              color: KalinkaColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'No Kalinka servers found on this network.\n'
            'Make sure the server is running and\nyou\'re on the same Wi-Fi.',
            textAlign: TextAlign.center,
            style: KalinkaTextStyles.trayRowSublabel.copyWith(
              fontSize: KalinkaTypography.baseSize + 2,
              color: KalinkaColors.textSecondary,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 24),
          // Scan again button
          KalinkaButton(
            label: 'Scan again',
            variant: KalinkaButtonVariant.accent,
            size: KalinkaButtonSize.normal,
            fullWidth: true,
            onTap: _rescan,
          ),
          const SizedBox(height: 12),
          KalinkaButton(
            label: 'Try demo server',
            variant: KalinkaButtonVariant.neutral,
            size: KalinkaButtonSize.normal,
            fullWidth: true,
            onTap: _tryDemo,
          ),
          const SizedBox(height: 20),
          // Separator
          Divider(color: Colors.white.withValues(alpha: 0.07), height: 1),
          const SizedBox(height: 16),
          // Manual entry section
          Text(
            'OR ENTER ADDRESS MANUALLY',
            style: KalinkaTextStyles.sectionHeaderMuted,
          ),
          const SizedBox(height: 12),
          _buildManualEntryFields(),
        ],
      ),
    );
  }

  Widget _buildServersPage(DiscoveryState discovery) {
    final listing = listServers(
      saved: ref.watch(savedServersProvider),
      found: discovery.servers,
      current: ref.watch(connectionAsSavedProvider),
    );
    final connected =
        ref.watch(connectionStateProvider) == ConnectionStatus.connected;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Choose a server',
            style: KalinkaTextStyles.expandedTitle.copyWith(
              fontSize: KalinkaTypography.baseSize + 12,
              color: KalinkaColors.frost,
            ),
          ),
          if (listing.yours.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('YOUR SERVERS', style: KalinkaTextStyles.sectionHeaderMuted),
            const SizedBox(height: 12),
            ServerCard(
              rows: [
                for (final row in listing.yours)
                  _buildSavedRow(row, connected: connected),
              ],
            ),
          ],
          const SizedBox(height: 12),
          SetupDiscoveryHeader(
            title: 'NEW ON THIS NETWORK',
            activityLabel: 'Looking for servers',
            searching: discovery.isScanning,
            onScan: _rescan,
          ),
          if (listing.fresh.isEmpty)
            Text(
              discovery.isScanning
                  ? 'Servers on this network appear here as they announce '
                        'themselves.'
                  : 'No other servers found on this network.',
              style: KalinkaTextStyles.trayRowSublabel.copyWith(
                fontSize: KalinkaTypography.baseSize + 2,
                height: 1.5,
              ),
            )
          else
            ServerCard(
              rows: [
                for (final server in listing.fresh) _buildFoundRow(server),
              ],
            ),
          const SizedBox(height: 28),
          Text('ADD BY ADDRESS', style: KalinkaTextStyles.sectionHeaderMuted),
          const SizedBox(height: 12),
          _buildManualEntryFields(),
          const SizedBox(height: 24),
          Center(
            child: _HoverLink(
              label: 'Try demo server',
              style: _footerLinkStyle,
              onTap: _tryDemo,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSavedRow(ListedServer row, {required bool connected}) {
    final server = row.saved;
    if (row.current) {
      return ServerRow(
        key: ValueKey(server.storageKey.scope),
        name: server.name,
        details: [
          ServerReachLine(
            address: displayServerAddress(server.address),
            reach: connected ? ServerReach.online : ServerReach.offline,
            onlineLabel: 'Connected',
          ),
        ],
        trailing: const CurrentServerPill(),
      );
    }
    final address = _savedTarget(row);
    return ServerRow(
      key: ValueKey(server.storageKey.scope),
      name: server.name,
      details: [
        ServerReachLine(
          address: displayServerAddress(address),
          reach: _reach(row),
        ),
      ],
      onTap: () => _connectToServer(
        server.name,
        address.host,
        address.port,
        scheme: address.scheme,
        found: row.announced,
      ),
      confirmForget: () => _confirmForget(server),
      onForget: () => ref.read(savedServersProvider.notifier).forget(server),
    );
  }

  Widget _buildFoundRow(DiscoveredServer server) {
    final version = server.version;
    return ServerRow(
      key: ValueKey(
        'found:${server.serverId ?? '${server.host}:${server.port}'}',
      ),
      name: server.name,
      details: [
        ServerRow.detail(
          '${server.host} · '
          '${server.latencyMs > 0 ? '${server.latencyMs}ms' : 'Latency Unknown'}',
        ),
        ServerRow.detail(
          version != null && version.isNotEmpty
              ? 'v$version'
              : 'Version unknown',
          color: KalinkaColors.textMuted,
        ),
      ],
      trailing: ServerSignalBars(server.signalStrength),
      onTap: () => _connectToServer(
        server.name,
        server.host,
        server.port,
        found: server,
      ),
    );
  }

  /// Whether the probe of its saved address or this network's announcement
  /// heard from the server.
  ServerReach _reach(ListedServer row) {
    final announced = row.announced;
    final answered = _answered[row.saved.storageKey.scope];
    if (answered == true ||
        (announced != null && announced.latencyMs < unreachableLatencyMs)) {
      return ServerReach.online;
    }
    return _answered.containsKey(row.saved.storageKey.scope) && answered == null
        ? ServerReach.checking
        : ServerReach.offline;
  }

  /// Its saved address, unless that has not answered and the server is
  /// announced at another, as after a new lease. A server behind TLS keeps
  /// the address it was given.
  ServerAddress _savedTarget(ListedServer row) {
    final saved = row.saved.address;
    final announced = row.announced;
    if (announced == null ||
        saved.scheme != 'http' ||
        _answered[row.saved.storageKey.scope] == true ||
        announced.latencyMs >= unreachableLatencyMs) {
      return saved;
    }
    return (scheme: 'http', host: announced.host, port: announced.port);
  }

  Future<bool> _confirmForget(SavedServer server) async {
    final forget = await showKalinkaDialog<bool>(
      context: context,
      builder: (dialog) => KalinkaDialog(
        side: KalinkaDialogSide.full,
        icon: Icons.delete_outline_rounded,
        iconColor: KalinkaColors.actionDelete,
        title: 'Forget ${server.name}?',
        message:
            'Its pins and what else this app keeps for it go with it. The '
            'server itself is not changed.',
        actions: [
          KalinkaButton(
            label: 'Cancel',
            variant: KalinkaButtonVariant.neutral,
            fullWidth: true,
            onTap: () => Navigator.pop(dialog, false),
          ),
          KalinkaButton(
            label: 'Forget',
            fullWidth: true,
            onTap: () => Navigator.pop(dialog, true),
          ),
        ],
      ),
    );
    return forget == true;
  }

  /// Any of the server's endpoints may be the connected address — grouping
  /// lists a multi-homed Core under its fastest one, not necessarily ours.
  bool _isCurrent(DiscoveredServer server) {
    final current = widget.currentServerHost;
    return current != null && server.reachableAt(current);
  }

  Widget _buildServerList(DiscoveryState discoveryState) {
    final servers = discoveryState.servers;
    final serverCount = servers.length;

    // Auto-select first non-current server if nothing selected yet
    if (_selectedIndex == null) {
      final firstIdx = servers.indexWhere((s) => !_isCurrent(s));
      if (firstIdx >= 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _selectedIndex = firstIdx);
        });
      }
    }

    return Column(
      children: [
        const SizedBox(height: 32),
        Text(
          'Looking for Kalinka',
          style: KalinkaTextStyles.expandedTitle.copyWith(
            fontSize: KalinkaTypography.baseSize + 12,
            color: KalinkaColors.frost,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '$serverCount server${serverCount == 1 ? '' : 's'} '
          'found on your network',
          style: KalinkaTextStyles.trayRowSublabel.copyWith(
            fontSize: KalinkaTypography.baseSize + 2,
          ),
        ),
        const SizedBox(height: 24),
        // Server list — settings-style adjacent rows in a single card
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Container(
            decoration: BoxDecoration(
              color: KalinkaColors.surfaceRaised,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: KalinkaColors.borderDefault),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (int i = 0; i < servers.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: Colors.white.withValues(alpha: 0.07),
                      indent: 0,
                      endIndent: 0,
                    ),
                  _buildServerRow(
                    servers[i],
                    i,
                    _selectedIndex == i && !_isCurrent(servers[i]),
                    _isCurrent(servers[i]),
                  ),
                ],
              ],
            ),
          ),
        ),
        const Spacer(),
        // Rescan + Connect, mirroring the wizard footer's neutral/accent pair.
        // A found list can still be missing a server whose announcement was
        // dropped, and the wizard embed has no other way back into scanning.
        if (!_showManualEntry) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                KalinkaButton(
                  label: 'Rescan',
                  variant: KalinkaButtonVariant.neutral,
                  size: KalinkaButtonSize.normal,
                  leading: const Icon(
                    Icons.refresh_rounded,
                    size: 16,
                    color: KalinkaColors.textSecondary,
                  ),
                  onTap: _rescan,
                ),
                const SizedBox(width: 12),
                Expanded(child: _buildConnectButton(servers)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 24,
              runSpacing: 8,
              children: [
                _HoverLink(
                  label: 'Enter Address Manually',
                  style: _footerLinkStyle,
                  onTap: () => setState(() => _showManualEntry = true),
                ),
                _HoverLink(
                  label: 'Try Demo Server',
                  style: _footerLinkStyle,
                  onTap: _tryDemo,
                ),
              ],
            ),
          ),
        ],
        if (_showManualEntry) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: _buildManualEntryFields(),
          ),
        ],
      ],
    );
  }

  static final _footerLinkStyle = KalinkaTextStyles.trayRowSublabel.copyWith(
    fontSize: KalinkaTypography.baseSize + 2,
    decoration: TextDecoration.underline,
  );

  Widget _buildServerRow(
    DiscoveredServer server,
    int index,
    bool isSelected,
    bool isCurrent,
  ) {
    final latencyLabel = server.latencyMs > 0
        ? '${server.latencyMs}ms'
        : 'Latency Unknown';
    final version = server.version;
    final versionLabel = (version != null && version.isNotEmpty)
        ? 'v$version'
        : 'Version unknown';

    final select = isCurrent
        ? null
        : () => setState(() {
            _selectedIndex = index;
            _showManualEntry = false;
          });
    return KeyboardActivation(
      onActivate: select,
      child: GestureDetector(
        onTap: select,
        behavior: HitTestBehavior.opaque,
        child: Stack(
          children: [
            // Row content
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.fromLTRB(13, 13, 15, 13),
              color: isSelected
                  ? KalinkaColors.surfaceElevated
                  : Colors.transparent,
              child: Row(
                children: [
                  // Icon tile
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: KalinkaColors.surfaceOverlay,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.dns_outlined,
                      size: 18,
                      color: KalinkaColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Name + details
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          server.name,
                          style: KalinkaTextStyles.trayRowLabel.copyWith(
                            fontSize: KalinkaTypography.baseSize + 3,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${server.host} \u00b7 $latencyLabel',
                          style: KalinkaTextStyles.trayRowSublabel.copyWith(
                            fontSize: KalinkaTypography.baseSize + 2,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          versionLabel,
                          style: KalinkaTextStyles.trayRowSublabel.copyWith(
                            fontSize: KalinkaTypography.baseSize + 2,
                            color: KalinkaColors.textMuted,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (isCurrent)
                    const CurrentServerPill()
                  else
                    ServerSignalBars(server.signalStrength),
                ],
              ),
            ),
            // Top-half accent selection bar
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: Align(
                alignment: Alignment.topCenter,
                child: FractionallySizedBox(
                  heightFactor: 0.5,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 2,
                    color: isSelected
                        ? KalinkaColors.accent
                        : Colors.transparent,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConnectButton(List<DiscoveredServer> servers) {
    final hasSelection =
        _selectedIndex != null && _selectedIndex! < servers.length;
    final selected = hasSelection ? servers[_selectedIndex!] : null;

    return KalinkaButton(
      label: hasSelection ? 'Connect to ${selected!.name}' : 'Select a server',
      variant: KalinkaButtonVariant.accent,
      size: KalinkaButtonSize.normal,
      fullWidth: true,
      enabled: hasSelection,
      onTap: hasSelection
          ? () => _connectToServer(
              selected!.name,
              selected.host,
              selected.port,
              found: selected,
            )
          : null,
    );
  }

  Widget _buildManualEntryFields() {
    return Row(
      children: [
        // Host field
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: KalinkaColors.surfaceInput,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: KalinkaColors.borderDefault),
            ),
            child: AppKeyboardTextEntry(
              child: TextField(
                controller: _hostController,
                style: KalinkaTextStyles.searchBarInput.copyWith(
                  fontSize: KalinkaTypography.baseSize + 2,
                ),
                decoration: InputDecoration(
                  hintText: '192.168.50.85:8000',
                  hintStyle: KalinkaTextStyles.searchPlaceholder.copyWith(
                    fontSize: KalinkaTypography.baseSize + 2,
                    color: KalinkaColors.textSecondary,
                  ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  isDense: true,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        // Connect button
        KalinkaButton(
          label: 'Connect',
          variant: KalinkaButtonVariant.accent,
          size: KalinkaButtonSize.compact,
          onTap: () {
            final address = _manualAddress(_hostController.text.trim());
            if (address == null) return;
            _connectToServer(
              'Kalinka Server',
              address.host,
              address.port,
              scheme: address.scheme,
            );
          },
        ),
      ],
    );
  }

  Widget _buildConnectingOverlay() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Spinner
          SizedBox(
            width: 48,
            height: 48,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: const AlwaysStoppedAnimation(KalinkaColors.accent),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Connecting\u2026',
            style: KalinkaTextStyles.expandedTitle.copyWith(
              fontSize: KalinkaTypography.baseSize + 8,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Reaching ${ref.read(connectionSettingsProvider).host}',
            style: KalinkaTextStyles.trayRowSublabel.copyWith(
              fontSize: KalinkaTypography.baseSize + 2,
            ),
          ),
          if (_connectError != null) ...[
            const SizedBox(height: 24),
            Text(
              _connectError!,
              textAlign: TextAlign.center,
              style: KalinkaTextStyles.trayRowSublabel.copyWith(
                color: KalinkaColors.statusOffline,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                KalinkaButton(
                  label: 'Try again',
                  variant: KalinkaButtonVariant.neutral,
                  size: KalinkaButtonSize.compact,
                  onTap: () => _retry?.call(),
                ),
                const SizedBox(width: 12),
                TextButton(
                  onPressed: () => setState(() {
                    _isConnecting = false;
                    _connectError = null;
                  }),
                  child: Text('Cancel', style: KalinkaTextStyles.cancelButton),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// [text] on one line, shrunk by up to a tenth where that is enough to fit,
/// as beside Cancel on a 320dp phone. Past that it wraps, so large system
/// text stays large.
class _SnugLabel extends StatelessWidget {
  final String text;

  const _SnugLabel(this.text);

  @override
  Widget build(BuildContext context) {
    var style = DefaultTextStyle.of(context).style;
    if (MediaQuery.boldTextOf(context)) {
      style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final label = Text(text);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final width = painter.width;
        painter.dispose();
        if (width <= constraints.maxWidth ||
            width * 0.9 > constraints.maxWidth) {
          return label;
        }
        return FittedBox(fit: BoxFit.scaleDown, child: label);
      },
    );
  }
}

/// Text link that answers the pointer: brightens and lifts onto a faint
/// surface under the mouse, and shows the click cursor. Without it "Cancel"
/// and "Enter Address Manually" read as captions rather than controls.
class _HoverLink extends StatefulWidget {
  final String label;
  final TextStyle style;
  final VoidCallback onTap;

  const _HoverLink({
    required this.label,
    required this.style,
    required this.onTap,
  });

  @override
  State<_HoverLink> createState() => _HoverLinkState();
}

class _HoverLinkState extends State<_HoverLink> {
  bool _hovered = false;

  void _setHover(bool value) {
    if (value != _hovered) setState(() => _hovered = value);
  }

  @override
  Widget build(BuildContext context) {
    final color = _hovered
        ? KalinkaColors.textPrimary
        : KalinkaColors.textSecondary;

    return Semantics(
      label: widget.label,
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => _setHover(true),
        onExit: (_) => _setHover(false),
        child: KeyboardActivation(
          onActivate: widget.onTap,
          borderRadius: BorderRadius.circular(8),
          child: GestureDetector(
            onTap: widget.onTap,
            behavior: HitTestBehavior.opaque,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: _hovered
                    ? KalinkaColors.surfaceElevated
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                widget.label,
                style: widget.style.copyWith(
                  color: color,
                  decorationColor: color,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
