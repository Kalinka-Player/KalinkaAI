import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data_model/wifi_countries.dart';
import '../../providers/connection_settings_provider.dart';
import '../../providers/network_setup_api.dart';
import '../../theme/app_theme.dart';
import '../../theme/field_decoration.dart';
import '../../utils/click_cursor.dart';
import '../../utils/streamer_finder.dart';
import '../../utils/streamer_names.dart';
import '../kalinka_button.dart';
import '../kalinka_back_button.dart';
import '../kalinka_dialog.dart';
import 'hotspot_handoff_card.dart';
import 'setup_discovery.dart';
import 'streamer_name_dialog.dart';
import '../wifi_country_selector.dart';
import '../keyboard/app_keyboard_navigation.dart';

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
  /// as when its hotspot has closed.
  final VoidCallback? onLost;

  /// Told once the server took a new name, so what was read of it can be read again.
  final VoidCallback? onServerRenamed;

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
  });

  @override
  ConsumerState<NetworkSetupPanel> createState() => _NetworkSetupPanelState();
}

class _NetworkSetupPanelState extends ConsumerState<NetworkSetupPanel> {
  static const _unreachable =
      'Cannot reach network setup. Check the streamer connection and try again.';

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

  late final NetworkSetupApi _api =
      widget.api ?? NetworkSetupApi(widget.endpoint);
  late final SharedPreferences _prefs = ref.read(sharedPrefsProvider);
  final _form = GlobalKey<FormState>();
  final _ssid = TextEditingController(), _password = TextEditingController();
  String? _country;
  bool _countryChosen = false;
  Timer? _timer;
  Map<String, dynamic>? _data;
  String? _message;
  bool _sending = false, _submitted = false, _showPassword = false;
  int _scanState = 0, _revision = 0;
  bool _refreshing = false, _scanStarted = false;
  bool _manual = false, _networkChosen = false, _succeeded = false;
  bool _changingNetwork = false;
  bool _sendingJoin = false;
  late final _followRename = StreamerFinder(
    open: (page) => launchUrl(page, webOnlyWindowName: '_self'),
  );

  bool get _validCountry => wifiCountries.containsKey(_country);

  String? get _serverId => switch (_data?['server_id']) {
    final String id => id,
    _ => null,
  };

  /// The region last chosen for this streamer, else the one it is set to.
  String? get _streamerCountry {
    final reported = _data?['wifi_country'];
    return savedWifiCountry(_prefs, _serverId) ??
        (wifiCountries.containsKey(reported) ? reported as String : null);
  }

  Map get _setup => _data?['setup'] as Map? ?? const {};
  Map get _network => _data?['network'] as Map? ?? const {};
  bool get _hotspot => _data?['hotspot'] == true;

  /// Where a browser opens the player once the streamer has left its hotspot;
  /// the native app finds the streamer by discovery instead.
  Uri? get _browserPlayer => kIsWeb ? playerAddressByName(_data) : null;
  bool get _busy =>
      _sending || _setup['state'] == 1 || _setup['scan_state'] == 'scanning';
  bool get _connecting =>
      !_changingNetwork &&
      (_sendingJoin || (_submitted && !_succeeded) || _setup['state'] == 1);
  String? get _targetSsid =>
      _setup['target_ssid'] as String? ??
      (_sendingJoin || _submitted ? _ssid.text : null);

  @override
  void initState() {
    super.initState();
    _country = localeWifiCountry(
      WidgetsBinding.instance.platformDispatcher.locales,
    );
    _refresh();
  }

  void _scheduleRefresh() {
    _timer?.cancel();
    if (mounted && !_sending && !_refreshing) {
      _timer = Timer(const Duration(seconds: 2), _refresh);
    }
  }

  Future<void> _refresh() async {
    if (!mounted || _sending || _refreshing) return;
    _refreshing = true;
    final revision = _revision;
    var discover = false;
    try {
      final data = await _api.status();
      if (!mounted || revision != _revision) return;
      setState(() {
        _data = data;
        if (!_countryChosen && !_scanStarted) {
          _country = _streamerCountry ?? _country;
        }
        final state = _setup['state'];
        if (_changingNetwork && state != 1) _changingNetwork = false;
        if (state == 3) {
          _submitted = false;
          _succeeded = false;
          _message = switch (_setup['reason']) {
            2 => 'The Wi-Fi password was not accepted. Try again.',
            3 => 'The router did not assign an address. Check the router and try again.',
            4 => 'The connection timed out. Check the network and try again.',
            6 => 'The network settings could not be saved.',
            _ => 'The streamer could not connect. Try again or use Ethernet.',
          };
        } else if (state == 2) {
          _submitted = true;
          _succeeded = true;
          _message = 'Your streamer is connected and ready to use.';
        } else if (!_submitted && !_sending && _message == _unreachable) {
          _message = null;
        }
        if (_setup['scan_state'] == 'ready') _scanState = 2;
        if (_setup['scan_state'] == 'failed') _scanState = 3;
      });
      discover =
          !_scanStarted &&
          !_succeeded &&
          !_busy &&
          !_changingNetwork &&
          data['available'] == true &&
          _validCountry;
      widget.onStatus?.call({...data, 'submitted': _submitted});
      widget.onBusy?.call(_busy);
    } catch (_) {
      if (!mounted || revision != _revision) return;
      if (!_submitted) {
        setState(() => _message = _unreachable);
      } else {
        widget.onLost?.call();
      }
    } finally {
      _refreshing = false;
      _scheduleRefresh();
    }
    if (discover && mounted) await _scan();
  }

  Future<void> _scan() async {
    final country = _country;
    if (!_validCountry) {
      setState(() => _message = 'Choose your country before scanning.');
      return;
    }
    _scanStarted = true;
    await _send(() async {
      await _api.command('open');
      if (!mounted) return;
      await _api.command('scan', {'country': country!});
      if (!mounted) return;
      _scanState = 1;
      _data = {
        ...?_data,
        'setup': {..._setup, 'scan_state': 'scanning'},
      };
      _message = null;
    });
  }

  Future<void> _join() async {
    if (!_validCountry) {
      setState(() => _message = 'Choose your country before connecting.');
      return;
    }
    if (!_form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _sendingJoin = true);
    await _send(() async {
      await _api.command('open');
      if (!mounted) return;
      await _api.command('join', {
        'ssid': _ssid.text,
        'password': _password.text,
        'country': _country!,
      });
      if (!mounted) return;
      _password.clear();
      _submitted = true;
      _succeeded = false;
      _data = {
        ...?_data,
        'setup': {..._setup, 'state': 1},
      };
      _message = _hotspot ? null : 'Connecting your streamer… This page will reconnect when it is ready.';
      widget.onStatus?.call({...?_data, 'submitted': true});
    });
    if (mounted) setState(() => _sendingJoin = false);
  }

  Future<void> _changeNetwork() async {
    await _send(() async {
      if (!_connecting) {
        await _api.command('open');
        if (!mounted) return;
      }
      await _api.command('change_network');
      if (!mounted) return;
      _submitted = false;
      _succeeded = false;
      _changingNetwork = true;
      _scanStarted = false;
      _scanState = 0;
      _networkChosen = false;
      _manual = false;
      _password.clear();
      _ssid.clear();
      _message = null;
      _data = {
        ...?_data,
        'setup': {..._setup, 'state': 1},
      };
      widget.onStatus?.call({...?_data, 'submitted': false});
    }, allowWhileJoining: true);
  }

  Future<void> _rename() async {
    final data = _data;
    if (data == null) return;
    await showKalinkaDialog<void>(
      context: context,
      builder: (_) => StreamerNameDialog(
        serverName: data['server_name'] as String?,
        hostName: hostNameOf(data),
        hostNameEditable: data['host_name_editable'] == true,
        port: playerPortOf(data),
        save: _saveNames,
      ),
    );
  }

  Future<String?> _saveNames({String? serverName, String? hostName}) async {
    try {
      if (serverName != null) {
        await _api.command('set_server_name', {'name': serverName});
        // A status read while the rename ran must not put the old name back.
        _revision++;
        if (mounted) {
          setState(() => _data = {...?_data, 'server_name': serverName});
        }
        widget.onServerRenamed?.call();
      }
      if (hostName != null) {
        final previous = hostNameOf(_data);
        await _api.command('set_host_name', {'name': hostName});
        _revision++;
        if (mounted) {
          setState(() => _data = {...?_data, 'host_name': hostName});
          _followHostName(previous, hostName);
        }
      }
      return null;
    } catch (error) {
      return switch (error is DioException
          ? error.response?.statusCode
          : null) {
        400 => 'The streamer did not accept this name. Try another.',
        503 => 'The streamer cannot take a new name now. Try again later.',
        _ => 'The streamer could not be reached. Check the connection and try again.',
      };
    }
  }

  /// A page opened at the old `.local` name loses the streamer with it.
  void _followHostName(String previous, String next) {
    final page = Uri.base;
    if (!kIsWeb ||
        page.host.toLowerCase() != '${previous.toLowerCase()}.local') {
      return;
    }
    setState(
      () => _message =
          'Your streamer is now $next.local. This page moves there as soon as it answers.',
    );
    _followRename.find(page.replace(host: '$next.local'), serverId: _serverId);
  }

  void _chooseNetwork(String? ssid) {
    setState(() {
      _manual = ssid == null;
      _networkChosen = true;
      _ssid.text = ssid ?? '';
      _password.clear();
      _showPassword = false;
      _message = null;
    });
  }

  void _showNetworks() {
    setState(() {
      _networkChosen = false;
      _manual = false;
      _password.clear();
      _message = null;
    });
  }

  Future<void> _send(
    Future<void> Function() action, {
    bool allowWhileJoining = false,
  }) async {
    if (_sending || _changingNetwork || (_busy && !allowWhileJoining)) return;
    _revision++;
    _timer?.cancel();
    setState(() => _sending = true);
    widget.onBusy?.call(true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'The request could not be confirmed. Check the connection or wait for another setup to finish, then retry.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        widget.onBusy?.call(_busy);
        _scheduleRefresh();
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _followRename.dispose();
    _api.dispose();
    _ssid.dispose();
    _password.dispose();
    super.dispose();
  }

  Widget _field(
    String label,
    TextEditingController controller,
    String? Function(String?) validate, {
    required String fieldKey,
    bool password = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: AppKeyboardTextEntry(
      child: TextFormField(
        key: ValueKey(fieldKey),
        controller: controller,
        enabled: !_sending && _setup['state'] != 1,
        style: kalinkaFieldText(),
        decoration: kalinkaFieldDecoration(hint: label).copyWith(
          labelText: label,
          suffixIcon: password
              ? IconButton(
                  tooltip: _showPassword ? 'Hide password' : 'Show password',
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword),
                  icon: Icon(
                    _showPassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                )
              : null,
        ),
        obscureText: password && !_showPassword,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.none,
        validator: validate,
        autofillHints: password ? const [AutofillHints.password] : null,
      ),
    ),
  );

  Widget _region() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      WifiCountrySelector(
        key: const ValueKey('network-country'),
        country: _country,
        onChanged: _busy
            ? null
            : (country) {
                setState(() {
                  _country = country;
                  _countryChosen = true;
                });
                saveWifiCountry(_prefs, _serverId, country);
                _scan();
              },
      ),
      Text(
        'Choose the country where the streamer is used. This sets the available Wi-Fi channels.',
        style: _hint,
      ),
    ],
  );

  List<Widget> _networks() {
    final networks = (_setup['networks'] as List? ?? const []).whereType<Map>();
    final scanning = _scanState == 1 || _setup['scan_state'] == 'scanning';
    return [
      SetupDiscoveryHeader(
        title: 'AVAILABLE NETWORKS',
        activityLabel: 'Finding Wi-Fi networks',
        searching: scanning,
        onScan: !_busy && _validCountry ? _scan : null,
      ),
      const SizedBox(height: 12),
      if (scanning)
        const SetupLoadingCard(
          title: 'Finding Wi-Fi networks…',
          subtitle: 'Your streamer is checking for nearby networks.',
          loading: false,
        )
      else ...[
        if (_data?['networks_cached'] == true && _scanState == 2)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Networks found before the hotspot started. You can also enter a name manually.',
              style: _hint,
            ),
          ),
        for (final network in networks)
          ListTile(
            contentPadding: EdgeInsets.zero,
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
        if (_scanState == 2 && networks.isEmpty)
          Text(
            'No networks found. Scan again or enter your network name manually.',
            style: _body,
          ),
        if (_scanState == 3)
          Text(
            'Could not find networks. Try again or enter your network name manually.',
            style: _body,
          ),
        if (!_validCountry)
          Text(
            'Choose your country below to find nearby networks.',
            style: _hint,
          ),
      ],
      const SizedBox(height: 12),
      TextButton(
        onPressed: !_sending && _setup['state'] != 1
            ? () => _chooseNetwork(null)
            : null,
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
          _field(
            'Network name (SSID)',
            _ssid,
            (v) =>
                v != null &&
                    v.isNotEmpty &&
                    utf8.encode(v).length <= 32 &&
                    !v.runes.any((r) => r < 32 || r == 127)
                ? null
                : 'Use a network name of 1–32 bytes.',
            fieldKey: 'network-ssid',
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
        _field(
          'Wi-Fi password',
          _password,
          (v) => v != null && RegExp(r'^[\x20-\x7e]{8,63}$').hasMatch(v)
              ? null
              : 'Use 8–63 letters, numbers, spaces or symbols.',
          fieldKey: 'network-password',
          password: true,
        ),
        if (_hotspot)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(switch (_browserPlayer) {
              final player? =>
                'Connecting closes this setup network. Then reconnect this device to your home Wi-Fi and open $player.',
              null => 'Connecting closes this setup network. Then reconnect this device to your home Wi-Fi: the app finds your streamer there.',
            }, style: _hint),
          ),
        KalinkaButton(
          fullWidth: true,
          label: _busy ? 'Please wait…' : 'Connect to Wi-Fi',
          enabled: !_busy,
          onTap: _join,
        ),
      ],
    ),
  );

  Widget? _names() {
    final server = _data?['server_name'] as String?;
    final host = _data?['host_name'] as String?;
    if (server == null && host == null) return null;
    final renamable = server != null || _data?['host_name_editable'] == true;
    final enabled = !_sending && !_connecting && !_changingNetwork;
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
              onPressed: enabled ? _rename : null,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Rename'),
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final connected = _network['connected'] == true;
    final names = _names();
    final currentSsid = _network['kind'] == 'wifi'
        ? _network['ssid'] as String?
        : null;
    final targetSsid = _targetSsid;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_data != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              titleTextStyle: _label,
              subtitleTextStyle: _hint,
              leading: Icon(
                connected
                    ? (_network['kind'] == 'wired'
                          ? Icons.settings_ethernet
                          : Icons.wifi)
                    : Icons.wifi_off,
              ),
              title: Text(
                connected
                    ? (_network['kind'] == 'wired'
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
                        Text('${_network['address']}'),
                      ],
                    )
                  : const Text(
                      'Connect an Ethernet cable or choose Wi-Fi below.',
                    ),
            ),
          ?names,
          if (_message != null)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(_message!, style: _body),
              ),
            ),
          if (_submitted && !connected && widget.onReconnect != null)
            TextButton(
              style: TextButton.styleFrom(
                enabledMouseCursor: clickCursor(interactive: true),
              ),
              onPressed: () => widget.onReconnect!(playerAddressByName(_data)),
              child: const Text('Reconnect after changing Wi-Fi'),
            ),
          if (_data == null && _message == null) ...[
            const SetupDiscoveryHeader(
              title: 'YOUR STREAMER',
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
          if (_data?['available'] == false)
            Text(
              'This streamer does not offer Wi-Fi setup. You can keep the current connection or use Ethernet.',
              style: _body,
            ),
          if (_succeeded) ...[
            const SizedBox(height: 16),
            KalinkaButton(
              label: 'Change Wi-Fi network',
              variant: KalinkaButtonVariant.neutral,
              fullWidth: true,
              enabled: !_busy,
              onTap: _changeNetwork,
            ),
          ] else if (_data?['available'] == true) ...[
            const SizedBox(height: 16),
            if (_connecting) ...[
              if (_hotspot && _submitted)
                HotspotHandoffCard(
                  ssid: targetSsid != null && targetSsid.isNotEmpty
                      ? targetSsid
                      : 'your home Wi-Fi',
                  player: _browserPlayer,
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
                enabled: !_sending,
                onTap: _changeNetwork,
              ),
            ] else if (_changingNetwork)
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
