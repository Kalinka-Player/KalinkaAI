import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data_model/box_network.dart';
import '../data_model/wifi_countries.dart';
import '../utils/streamer_finder.dart';
import '../utils/streamer_names.dart';
import '../widgets/wifi_country_selector.dart';
import 'network_setup_api.dart';

/// How far the streamer's look for nearby Wi-Fi networks has got.
enum WifiScan { idle, scanning, ready, failed }

/// The streamer's network setup through its supervisor's `/v1/setup`: the
/// status, read every two seconds while [start]ed, and the scans, joins,
/// renames and Wi-Fi switching sent to it.
///
/// Shared by the setup panel in onboarding and the Network page in Settings,
/// which draw what it holds. Owns [api], and closes it on [dispose].
class WifiSetupController extends ChangeNotifier {
  static const unreachable =
      'Cannot reach network setup. Check the streamer connection and try again.';

  final NetworkSetupApi api;
  final SharedPreferences _prefs;

  /// Whether the first status that allows it starts a scan, as onboarding
  /// wants; Settings scans only once its picker opens.
  final bool discovers;

  /// Told each status read, with `submitted` beside what the streamer said.
  final ValueChanged<Map<String, dynamic>>? onStatus;
  final ValueChanged<bool>? onBusy;

  /// Told each time the streamer cannot be reached after it accepted a join,
  /// with where its player will be.
  final ValueChanged<Uri>? onLost;

  /// Told once the server took a new name.
  final VoidCallback? onServerRenamed;

  WifiSetupController({
    required this.api,
    required this._prefs,
    this._country,
    this.discovers = true,
    this.onStatus,
    this.onBusy,
    this.onLost,
    this.onServerRenamed,
  });

  String? _country;
  bool _countryChosen = false;
  Timer? _timer;
  Map<String, dynamic>? _data;
  String? _message;
  bool _sending = false, _submitted = false, _succeeded = false;

  /// Set once [complete] hands a join back, until the streamer stops
  /// reporting it joined.
  bool _completed = false;
  bool _changingNetwork = false, _sendingJoin = false;
  bool _refreshing = false, _scanStarted = false, _disposed = false;
  WifiScan _scan = WifiScan.idle;
  int _revision = 0;
  String? _joining;

  /// The fixed address the last join asked for; null for an automatic one.
  String? _fixedAddress;
  late final _followRename = StreamerFinder(
    open: (page) => launchUrl(page, webOnlyWindowName: '_self'),
  );

  /// What the streamer last said; null until it first answers.
  Map<String, dynamic>? get data => _data;

  /// What to tell the person about the last step, if anything.
  String? get message => _message;
  String? get country => _country;
  WifiScan get scan => _scan;
  bool get sending => _sending;

  /// A join was accepted, and has not failed since.
  bool get submitted => _submitted;
  bool get succeeded => _succeeded;
  bool get changingNetwork => _changingNetwork;

  bool get validCountry => wifiCountries.containsKey(_country);

  String? get serverId => switch (_data?['server_id']) {
    final String id => id,
    _ => null,
  };

  Map get setup => _data?['setup'] as Map? ?? const {};
  Map get network => _data?['network'] as Map? ?? const {};
  bool get hotspot => _data?['hotspot'] == true;

  /// The networks the last scan found.
  Iterable<Map> get networks =>
      (setup['networks'] as List? ?? const []).whereType<Map>();

  /// Wi-Fi is switched on; true where the streamer does not say.
  bool get wifiEnabled => _data?['wifi_enabled'] != false;

  /// Whether this device may switch Wi-Fi off: it reaches the streamer over
  /// Ethernet, so it keeps the streamer when Wi-Fi goes.
  bool get wifiCanDisable => _data?['wifi_can_disable'] == true;

  /// Where a browser opens the player once the streamer has left its hotspot;
  /// the native app finds the streamer by discovery instead.
  Uri? get browserPlayer => kIsWeb ? playerAfterJoin(_fixedAddress) : null;

  /// Where the player is once the streamer joined: at [fixedAddress], or by
  /// name where the router gives it one.
  Uri playerAfterJoin(String? fixedAddress) {
    final byName = playerAddressByName(_data);
    return fixedAddress == null ? byName : byName.replace(host: fixedAddress);
  }

  /// Where the player of the join under way will be.
  Uri get nextPlayer => playerAfterJoin(_fixedAddress);

  /// Whether a join may carry a fixed address; a streamer that does not say so
  /// may ignore it and join by DHCP.
  bool get canJoinWithFixedAddress => setup['fixed_address'] == true;

  bool get busy =>
      _sending || setup['state'] == 1 || setup['scan_state'] == 'scanning';
  bool get scanning =>
      _scan == WifiScan.scanning || setup['scan_state'] == 'scanning';
  bool get connecting =>
      !_changingNetwork &&
      (_sendingJoin || (_submitted && !_succeeded) || setup['state'] == 1);

  /// The network being joined, while one is.
  String? get targetSsid =>
      setup['target_ssid'] as String? ??
      (_sendingJoin || _submitted ? _joining : null);

  /// The region last chosen for this streamer, else the one it is set to.
  String? get _streamerCountry {
    final reported = _data?['wifi_country'];
    return savedWifiCountry(_prefs, serverId) ??
        (wifiCountries.containsKey(reported) ? reported as String : null);
  }

  void start() => _refresh();

  void clearMessage() {
    if (_message == null) return;
    _message = null;
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _scheduleRefresh() {
    _timer?.cancel();
    if (!_disposed && !_sending && !_refreshing) {
      _timer = Timer(const Duration(seconds: 2), _refresh);
    }
  }

  Future<void> _refresh() async {
    if (_disposed || _sending || _refreshing) return;
    _refreshing = true;
    final revision = _revision;
    var discover = false;
    try {
      final data = await api.status();
      if (_disposed || revision != _revision) return;
      _data = data;
      if (!_countryChosen && !_scanStarted) {
        _country = _streamerCountry ?? _country;
      }
      final state = setup['state'];
      if (_changingNetwork && state != 1) _changingNetwork = false;
      if (state != 2) _completed = false;
      if (state == 3) {
        _submitted = false;
        _succeeded = false;
        _message = switch ((_fixedAddress, setup['reason'])) {
          (final address?, 3) => fixedAddressFailure(address),
          (_, final reason) => joinFailure(reason),
        };
      } else if (state == 2) {
        if (!_completed) {
          _submitted = true;
          _succeeded = true;
          _message = 'Your streamer is connected and ready to use.';
        }
      } else if (!_submitted && !_sending && _message == unreachable) {
        _message = null;
      }
      if (setup['scan_state'] == 'ready') _scan = WifiScan.ready;
      if (setup['scan_state'] == 'failed') _scan = WifiScan.failed;
      _changed();
      discover =
          discovers &&
          !_scanStarted &&
          !_succeeded &&
          !busy &&
          !_changingNetwork &&
          data['available'] == true &&
          validCountry;
      onStatus?.call({...data, 'submitted': _submitted});
      onBusy?.call(busy);
    } catch (_) {
      if (_disposed || revision != _revision) return;
      if (!_submitted) {
        _message = unreachable;
        _changed();
      } else {
        onLost?.call(nextPlayer);
      }
    } finally {
      _refreshing = false;
      _scheduleRefresh();
    }
    if (discover && !_disposed) await startScan();
  }

  /// Says why nothing can be [doing] without a country, as false; true when
  /// there is one.
  bool checkCountry(String doing) {
    if (validCountry) return true;
    _message = 'Choose your country before $doing.';
    _changed();
    return false;
  }

  /// Takes [country] for this streamer, and looks for networks under it.
  Future<void> chooseCountry(String country) {
    _country = country;
    _countryChosen = true;
    _changed();
    saveWifiCountry(_prefs, serverId, country);
    return startScan();
  }

  Future<void> startScan() async {
    final country = _country;
    if (!checkCountry('scanning')) return;
    _scanStarted = true;
    await _send(() async {
      await api.command('open');
      if (_disposed) return;
      await api.command('scan', {'country': country!});
      if (_disposed) return;
      _scan = WifiScan.scanning;
      _data = {
        ...?_data,
        'setup': {...setup, 'scan_state': 'scanning'},
      };
      _message = null;
    });
  }

  /// Joins [ssid]; true once the streamer accepted it and started joining. A
  /// fixed address in [ipv4] is sent only to a streamer that takes one; any
  /// other gets nothing, not even the password.
  Future<bool> join(
    String ssid,
    String password, {
    Ipv4Settings ipv4 = const Ipv4Settings.automatic(),
  }) async {
    if (!checkCountry('connecting')) return false;
    final fixed = ipv4.method == Ipv4Method.fixed;
    if (fixed && !canJoinWithFixedAddress) {
      _message = fixedAddressUnsupported;
      _changed();
      return false;
    }
    _fixedAddress = fixed ? ipv4.config.address : null;
    _joining = ssid;
    _sendingJoin = true;
    _changed();
    final accepted = await _send(() async {
      await api.command('open');
      if (_disposed) return;
      await api.command('join', {
        'ssid': ssid,
        'password': password,
        'country': _country!,
        if (fixed) 'ipv4': ipv4.toJson(),
      });
      if (_disposed) return;
      _submitted = true;
      _succeeded = false;
      _data = {
        ...?_data,
        'setup': {...setup, 'state': 1},
      };
      _message = hotspot ? null : 'Connecting your streamer… This page will reconnect when it is ready.';
      onStatus?.call({...?_data, 'submitted': true});
    });
    _sendingJoin = false;
    _changed();
    return accepted;
  }

  /// Hands a join that succeeded back to the streamer, which otherwise holds
  /// its network for this device for minutes, refusing a scan or another join.
  Future<void> complete() async {
    if (_disposed || !_succeeded) return;
    _completed = true;
    _succeeded = false;
    _submitted = false;
    _message = null;
    _changed();
    try {
      await api.command('complete');
    } on Exception {
      // The streamer lets the join go by itself in the end.
    }
  }

  /// Gives up the network joined or being joined, so another can be chosen;
  /// true once the streamer is putting its settings back.
  Future<bool> changeNetwork() => _send(() async {
    if (!connecting) {
      await api.command('open');
      if (_disposed) return;
    }
    await api.command('change_network');
    if (_disposed) return;
    _submitted = false;
    _succeeded = false;
    _changingNetwork = true;
    _scanStarted = false;
    _scan = WifiScan.idle;
    _joining = null;
    _message = null;
    _data = {
      ...?_data,
      'setup': {...setup, 'state': 1},
    };
    onStatus?.call({...?_data, 'submitted': false});
  }, allowWhileJoining: true);

  /// Switches Wi-Fi on, or off with [serverId] naming the server, as the
  /// streamer accepts only from a device that keeps it over Ethernet. Returns
  /// why it did not, or null.
  Future<String?> switchWifi(bool on) async {
    if (_sending) return 'Wait for the streamer to finish, then try again.';
    _sending = true;
    _revision++;
    _timer?.cancel();
    _changed();
    try {
      await api.command(on ? 'enable_wifi' : 'disable_wifi', {
        if (!on && serverId != null) 'server_id': serverId!,
      });
      _data = {...?_data, 'wifi_enabled': on};
      return null;
    } on DioException catch (e) {
      return switch (_code(e)) {
        'ethernet_required' =>
          'Wi-Fi stays on: this device reaches the streamer over Wi-Fi. '
              'Connect to it over Ethernet to switch Wi-Fi off.',
        'radio_hard_blocked' =>
          'A switch on the streamer turns its Wi-Fi off. Turn it on there.',
        'busy' => 'The streamer is changing its network. Try again shortly.',
        _ => 'The streamer could not switch Wi-Fi. Try again.',
      };
    } finally {
      _sending = false;
      _changed();
      _scheduleRefresh();
    }
  }

  static String? _code(DioException e) => switch (e.response?.data) {
    {'error': final String code} => code,
    {'detail': {'code': final String code}} => code,
    _ => null,
  };

  /// Saves the names given, and returns why the streamer refused, or null.
  Future<String?> saveNames({String? serverName, String? hostName}) async {
    try {
      if (serverName != null) {
        await api.command('set_server_name', {'name': serverName});
        // A status read while the rename ran must not put the old name back.
        _revision++;
        _data = {...?_data, 'server_name': serverName};
        _changed();
        onServerRenamed?.call();
      }
      if (hostName != null) {
        final previous = hostNameOf(_data);
        await api.command('set_host_name', {'name': hostName});
        _revision++;
        _data = {...?_data, 'host_name': hostName};
        _changed();
        _followHostName(previous, hostName);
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
    if (_disposed ||
        !kIsWeb ||
        page.host.toLowerCase() != '${previous.toLowerCase()}.local') {
      return;
    }
    _message =
        'Your streamer is now $next.local. This page moves there as soon as it answers.';
    _changed();
    _followRename.find(page.replace(host: '$next.local'), serverId: serverId);
  }

  Future<bool> _send(
    Future<void> Function() action, {
    bool allowWhileJoining = false,
  }) async {
    if (_sending || _changingNetwork || (busy && !allowWhileJoining)) {
      return false;
    }
    _revision++;
    _timer?.cancel();
    _sending = true;
    _changed();
    onBusy?.call(true);
    var done = false;
    try {
      await action();
      done = !_disposed;
    } catch (_) {
      _message = 'The request could not be confirmed. Check the connection or wait for another setup to finish, then retry.';
    } finally {
      if (!_disposed) {
        _sending = false;
        _changed();
        onBusy?.call(busy);
        _scheduleRefresh();
      }
    }
    return done;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _followRename.dispose();
    api.dispose();
    super.dispose();
  }
}

/// What is wrong with [name] as a Wi-Fi network's name, or null.
String? wifiNameProblem(String? name) =>
    name != null &&
        name.isNotEmpty &&
        utf8.encode(name).length <= 32 &&
        !name.runes.any((r) => r < 32 || r == 127)
    ? null
    : 'Use a network name of 1–32 bytes.';

/// What is wrong with [password] as a WPA2 password, or null.
String? wifiPasswordProblem(String? password) =>
    password != null && RegExp(r'^[\x20-\x7e]{8,63}$').hasMatch(password)
    ? null
    : 'Use 8–63 letters, numbers, spaces or symbols.';

/// Why the streamer could not join a network, from the `reason` it reports.
String joinFailure(Object? reason) => switch (reason) {
  2 => 'The Wi-Fi password was not accepted. Try again.',
  3 => 'The router did not assign an address. Check the router and try again.',
  4 => 'The connection timed out. Check the network and try again.',
  6 => 'The network settings could not be saved.',
  _ => 'The streamer could not connect. Try again or use Ethernet.',
};
