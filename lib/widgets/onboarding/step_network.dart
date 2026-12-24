import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/box_network.dart';
import '../../providers/address_change_provider.dart';
import '../../providers/connection_settings_provider.dart';
import '../../providers/network_setup_api.dart';
import '../../providers/wifi_setup_controller.dart';
import '../../theme/app_theme.dart';
import '../../utils/click_cursor.dart';
import '../../utils/streamer_finder.dart';
import '../../utils/streamer_names.dart';
import '../kalinka_button.dart';
import '../kalinka_back_button.dart';
import '../kalinka_dialog.dart';
import 'hotspot_handoff_card.dart';
import 'setup_connections.dart';
import 'setup_discovery.dart';
import 'streamer_name_dialog.dart';
import '../network/ipv4_fields.dart';
import '../network/wifi_field.dart';
import '../settings_search_anchor.dart';
import '../wifi_country_selector.dart';

/// Network review and Wi-Fi selection used in onboarding and hotspot activation.
class NetworkSetupPanel extends ConsumerStatefulWidget {
  final Uri endpoint;
  final NetworkSetupApi? api;
  final ValueChanged<Map<String, dynamic>>? onStatus;
  final ValueChanged<bool>? onBusy;

  /// Offered once a join was accepted and the streamer is out of reach, with
  /// the player's address by name.
  final ValueChanged<Uri>? onReconnect;

  /// Told each time the streamer cannot be reached after it accepted a join,
  /// as when its hotspot has closed, with where its player will be.
  final ValueChanged<Uri>? onLost;

  /// Told once the server took a new name, so what was read of it can be read again.
  final VoidCallback? onServerRenamed;

  /// Whether [endpoint] is the connected server's streamer, so each of its
  /// connections is listed with its IP settings. Never on its setup hotspot.
  final bool editsAddresses;

  /// Looks for the streamer once it has left its hotspot; the hand-off card
  /// says how far it has got.
  final StreamerFinder? finder;
  const NetworkSetupPanel({
    super.key,
    required this.endpoint,
    this.api,
    this.onStatus,
    this.onBusy,
    this.onReconnect,
    this.onLost,
    this.onServerRenamed,
    this.finder,
    this.editsAddresses = false,
  });

  @override
  ConsumerState<NetworkSetupPanel> createState() => _NetworkSetupPanelState();
}

class _NetworkSetupPanelState extends ConsumerState<NetworkSetupPanel> {
  // Primary for what the user reads or acts on; secondary only for hints.
  static final _label = KalinkaTextStyles.trayRowLabel;
  static final _body = KalinkaFonts.sans(
    fontSize: KalinkaTypography.baseSize + 3,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.1,
    height: 1.55,
    color: KalinkaColors.textPrimary,
  );
  static final _hint = _body.copyWith(color: KalinkaColors.textSecondary);

  late final WifiSetupController _wifi = WifiSetupController(
    api:
        widget.api ?? ref.read(networkSetupApiFactoryProvider)(widget.endpoint),
    prefs: ref.read(sharedPrefsProvider),
    country: localeWifiCountry(
      WidgetsBinding.instance.platformDispatcher.locales,
    ),
    onStatus: (status) {
      _refreshConnections();
      widget.onStatus?.call(status);
    },
    onBusy: (busy) => widget.onBusy?.call(busy),
    onLost: (player) => widget.onLost?.call(player),
    onServerRenamed: () => widget.onServerRenamed?.call(),
  );
  final _form = GlobalKey<FormState>();
  final _ssid = TextEditingController(), _password = TextEditingController();
  final _ipv4 = Ipv4Draft();
  String? _ipv4Error;

  /// The last answer, kept through a read that fails.
  BoxNetwork? _boxNetwork;
  bool _manual = false, _networkChosen = false;

  Map get _setup => _wifi.setup;
  bool get _busy => _wifi.busy;
  bool get _addressUnsupported => _ipv4.fixed && !_wifi.canJoinWithFixedAddress;
  bool get _fieldsEnabled => !_wifi.sending && _setup['state'] != 1;

  @override
  void initState() {
    super.initState();
    _wifi
      ..addListener(_changed)
      ..start();
  }

  void _changed() => setState(() {});

  /// Follows cables and leases, which the setup status does not tell apart.
  void _refreshConnections() {
    if (widget.editsAddresses && !ref.read(boxNetworkProvider).isLoading) {
      ref.invalidate(boxNetworkProvider);
    }
  }

  Future<void> _join() async {
    if (!_wifi.checkCountry('connecting')) return;
    final valid = _form.currentState!.validate();
    setState(() => _ipv4Error = _ipv4.problem);
    if (!valid || _ipv4Error != null || _addressUnsupported) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (await _wifi.join(_ssid.text, _password.text, ipv4: _ipv4.settings) &&
        mounted) {
      _password.clear();
    }
  }

  Future<void> _changeNetwork() async {
    if (!await _wifi.changeNetwork() || !mounted) return;
    setState(() {
      _networkChosen = false;
      _manual = false;
      _password.clear();
      _ssid.clear();
    });
  }

  void _chooseNetwork(String? ssid) {
    _wifi.clearMessage();
    setState(() {
      _manual = ssid == null;
      _networkChosen = true;
      _ssid.text = ssid ?? '';
      _password.clear();
    });
  }

  void _showNetworks() {
    _wifi.clearMessage();
    setState(() {
      _networkChosen = false;
      _manual = false;
      _password.clear();
    });
  }

  @override
  void dispose() {
    _wifi
      ..removeListener(_changed)
      ..dispose();
    _ssid.dispose();
    _password.dispose();
    _ipv4.dispose();
    super.dispose();
  }

  Widget _region() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      WifiCountrySelector(
        key: const ValueKey('network-country'),
        country: _wifi.country,
        onChanged: _busy ? null : _wifi.chooseCountry,
      ),
      Text(
        'Choose the country where the streamer is used. This sets the available Wi-Fi channels.',
        style: _hint,
      ),
    ],
  );

  List<Widget> _networks() {
    final networks = _wifi.networks;
    final scanning = _wifi.scanning;
    return [
      SettingsSearchAnchor.heading(
        'Available networks',
        child: SetupDiscoveryHeader(
          title: 'Available networks',
          activityLabel: 'Finding Wi-Fi networks',
          searching: scanning,
          onScan: !_busy && _wifi.validCountry ? _wifi.startScan : null,
        ),
      ),
      const SizedBox(height: 12),
      if (scanning)
        const SetupLoadingCard(
          title: 'Finding Wi-Fi networks…',
          subtitle: 'Your streamer is checking for nearby networks.',
          loading: false,
        )
      else ...[
        if (_wifi.data?['networks_cached'] == true &&
            _wifi.scan == WifiScan.ready)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Networks found before the hotspot started. You can also enter a name manually.',
              style: _hint,
            ),
          ),
        for (final network in networks)
          ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 4,
            ),
            titleTextStyle: _label,
            subtitleTextStyle: _hint,
            leading: const Icon(Icons.wifi),
            title: Text(network['ssid'] as String? ?? ''),
            subtitle: network['security'] == 'wpa2'
                ? null
                : const Text('This network type is not supported'),
            trailing: const Icon(Icons.chevron_right),
            enabled: !_busy && network['security'] == 'wpa2',
            onTap: () => _chooseNetwork(network['ssid'] as String),
          ),
        if (_wifi.scan == WifiScan.ready && networks.isEmpty)
          Text(
            'No networks found. Scan again or enter your network name manually.',
            style: _body,
          ),
        if (_wifi.scan == WifiScan.failed)
          Text(
            'Could not find networks. Try again or enter your network name manually.',
            style: _body,
          ),
        if (!_wifi.validCountry)
          Text(
            'Choose your country below to find nearby networks.',
            style: _hint,
          ),
      ],
      const SizedBox(height: 12),
      TextButton(
        onPressed: _fieldsEnabled ? () => _chooseNetwork(null) : null,
        child: const Text('Can’t find your network? Enter SSID manually'),
      ),
    ];
  }

  Widget _credentials() => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_manual)
          WifiField(
            label: 'Network name (SSID)',
            controller: _ssid,
            validate: wifiNameProblem,
            fieldKey: 'network-ssid',
            enabled: _fieldsEnabled,
          )
        else
          ListTile(
            contentPadding: EdgeInsets.zero,
            titleTextStyle: _label,
            subtitleTextStyle: _hint,
            leading: const Icon(Icons.wifi),
            title: Text(_ssid.text),
            subtitle: const Text('Enter the password for this network.'),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: KalinkaBackButton(
            onPressed: !_busy ? _showNetworks : null,
            label: 'Back to available networks',
          ),
        ),
        WifiField(
          label: 'Wi-Fi password',
          controller: _password,
          validate: wifiPasswordProblem,
          fieldKey: 'network-password',
          password: true,
          enabled: _fieldsEnabled,
        ),
        Text('IP configuration', style: _label),
        const SizedBox(height: 8),
        Ipv4Fields(
          draft: _ipv4,
          readOnly: !_fieldsEnabled,
          onChanged: () => setState(() => _ipv4Error = null),
          unsupported: _addressUnsupported
              ? Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(fixedAddressUnsupported, style: _body),
                )
              : null,
        ),
        if (!_addressUnsupported)
          if (_ipv4Error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: _body.copyWith(color: KalinkaColors.statusError),
                ),
              ),
            )
          else if (_ipv4.warning case final warning?)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(warning, style: _hint),
            ),
        const SizedBox(height: 16),
        if (_wifi.hotspot)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(switch (kIsWeb
                ? _wifi.playerAfterJoin(_ipv4.readyAddress)
                : null) {
              final player? =>
                'Connecting closes this setup network. Then reconnect this device to your home Wi-Fi and open $player.',
              null => 'Connecting closes this setup network. Then reconnect this device to your home Wi-Fi: the app finds your streamer there.',
            }, style: _hint),
          ),
        KalinkaButton(
          fullWidth: true,
          label: _busy ? 'Please wait…' : 'Connect to Wi-Fi',
          enabled: !_busy && !_addressUnsupported,
          onTap: _join,
        ),
      ],
    ),
  );

  Widget? _names() {
    final data = _wifi.data;
    final server = data?['server_name'] as String?;
    final host = data?['host_name'] as String?;
    if (server == null && host == null) return null;
    final renamable = server != null || data?['host_name_editable'] == true;
    final enabled =
        !_wifi.sending && !_wifi.connecting && !_wifi.changingNetwork;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      titleTextStyle: _label,
      subtitleTextStyle: _hint,
      leading: const Icon(Icons.speaker_outlined),
      title: Text(server ?? '$host.local'),
      subtitle: server != null && host != null ? Text('$host.local') : null,
      trailing: renamable
          ? TextButton.icon(
              key: const ValueKey('streamer-rename'),
              style: TextButton.styleFrom(
                enabledMouseCursor: clickCursor(interactive: true),
              ),
              onPressed: enabled ? () => renameStreamer(context, _wifi) : null,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Rename'),
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final network = _wifi.network;
    final data = _wifi.data;
    final message = _wifi.message;
    final connected = network['connected'] == true;
    final names = _names();
    final currentSsid = network['kind'] == 'wifi'
        ? network['ssid'] as String?
        : null;
    final targetSsid = _wifi.targetSsid;
    if (widget.editsAddresses) {
      _boxNetwork = ref.watch(boxNetworkProvider).value ?? _boxNetwork;
    }
    final connections = !_wifi.hotspot
        ? setupConnections(_boxNetwork)
        : const <BoxInterface>[];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (data != null && connections.isNotEmpty)
            SetupConnections(
              connections: connections,
              titleStyle: _label,
              subtitleStyle: _hint,
              enabled: !_busy && !_wifi.changingNetwork,
            )
          else if (data != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              titleTextStyle: _label,
              subtitleTextStyle: _hint,
              leading: Icon(
                connected
                    ? (network['kind'] == 'wired'
                          ? Icons.settings_ethernet
                          : Icons.wifi)
                    : Icons.wifi_off,
              ),
              title: Text(
                connected
                    ? (network['kind'] == 'wired'
                          ? 'Connected by Ethernet'
                          : 'Connected by Wi-Fi')
                    : 'Network connection',
              ),
              subtitle: connected
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (currentSsid != null && currentSsid.isNotEmpty)
                          Text(currentSsid, style: _body),
                        Text('${network['address']}'),
                      ],
                    )
                  : const Text(
                      'Connect an Ethernet cable or choose Wi-Fi below.',
                    ),
            ),
          if (names != null)
            SettingsSearchAnchor.heading(
              'Local address',
              outset: const EdgeInsets.symmetric(horizontal: 8),
              child: names,
            ),
          if (message != null)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(message, style: _body),
              ),
            ),
          if (_wifi.submitted && !connected && widget.onReconnect != null)
            TextButton(
              style: TextButton.styleFrom(
                enabledMouseCursor: clickCursor(interactive: true),
              ),
              onPressed: () => widget.onReconnect!(_wifi.nextPlayer),
              child: const Text('Reconnect after changing Wi-Fi'),
            ),
          if (data == null && message == null) ...[
            const SetupDiscoveryHeader(
              title: 'Your streamer',
              activityLabel: 'Looking for your streamer',
              searching: true,
            ),
            const SizedBox(height: 12),
            const SetupLoadingCard(
              title: 'Looking for your streamer…',
              subtitle: 'Keep your streamer powered on and stay connected to its network.',
              loading: false,
            ),
          ],
          if (data?['available'] == false)
            Text(
              'This streamer does not offer Wi-Fi setup. You can keep the current connection or use Ethernet.',
              style: _body,
            ),
          if (_wifi.succeeded) ...[
            const SizedBox(height: 16),
            KalinkaButton(
              label: 'Change Wi-Fi network',
              variant: KalinkaButtonVariant.neutral,
              fullWidth: true,
              enabled: !_busy,
              onTap: _changeNetwork,
            ),
          ] else if (data?['available'] == true) ...[
            const SizedBox(height: 16),
            if (_wifi.connecting) ...[
              if (_wifi.hotspot && _wifi.submitted)
                HotspotHandoffCard(
                  ssid: targetSsid != null && targetSsid.isNotEmpty
                      ? targetSsid
                      : 'your home Wi-Fi',
                  player: _wifi.browserPlayer,
                  finder: widget.finder,
                )
              else
                SetupLoadingCard(
                  title: targetSsid != null && targetSsid.isNotEmpty
                      ? 'Connecting to $targetSsid…'
                      : 'Connecting to Wi-Fi…',
                  subtitle: 'Please wait…',
                ),
              const SizedBox(height: 16),
              KalinkaButton(
                label: 'Choose another network',
                variant: KalinkaButtonVariant.neutral,
                fullWidth: true,
                enabled: !_wifi.sending,
                onTap: _changeNetwork,
              ),
            ] else if (_wifi.changingNetwork)
              const SetupLoadingCard(
                title: 'Preparing the network list…',
                subtitle: 'Restoring settings before you choose again.',
              )
            else ...[
              if (_networkChosen) _credentials() else ..._networks(),
              const SizedBox(height: 16),
              _region(),
            ],
          ],
        ],
      ),
    );
  }
}

/// Opens the dialog that renames the streamer [wifi] sets up, saving through it.
Future<void> renameStreamer(
  BuildContext context,
  WifiSetupController wifi,
) async {
  final data = wifi.data;
  if (data == null) return;
  await showKalinkaDialog<void>(
    context: context,
    builder: (_) => StreamerNameDialog(
      serverName: data['server_name'] as String?,
      hostName: hostNameOf(data),
      hostNameEditable: data['host_name_editable'] == true,
      port: playerPortOf(data),
      save: wifi.saveNames,
    ),
  );
}
