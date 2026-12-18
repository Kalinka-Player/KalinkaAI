import 'package:dio/dio.dart' show Dio, DioException, DioExceptionType, Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../utils/local_platform.dart' show connectionRefused;
import 'connection_settings_provider.dart';
import 'kalinka_player_api_provider.dart' show kalinkaHttpClient;

/// Where a Kalinka box's supervisor listens: beside the server on a port of
/// its own, so it still answers when the server does not.
const supervisorPort = 8001;

/// The control protocol this app speaks.
const _protocol = 1;

/// The action that sets a Raspberry Pi box up for its sound card. It takes a
/// card, so it is no [BoxAction].
const setSoundcardAction = 'set_soundcard';

/// How long a box may take to write its boot configuration for a new card;
/// the supervisor gives up after 90 seconds.
const _soundcardTimeout = Duration(seconds: 100);

/// The action that sets the box's time zone. It takes a zone, so it is no
/// [BoxAction].
const setTimezoneAction = 'set_timezone';

/// The supervisor waits up to 30 seconds for timedated and for the display to
/// restart on the new zone.
const _timezoneTimeout = Duration(seconds: 40);

/// The action that gives one of the box's connections a fixed IPv4 address,
/// or hands it back to DHCP. It takes the settings, so it is no [BoxAction].
const setIpv4Action = 'set_ipv4';

/// The action that deletes a Wi-Fi network the box has saved.
const forgetNetworkAction = 'forget_network';

/// What the box's supervisor can be asked to do, by its name in the API.
enum BoxAction {
  restartServer('restart_core'),
  reboot('reboot'),
  powerOff('poweroff');

  const BoxAction(this.wire);

  final String wire;
}

/// How a box's supervisor port answered.
enum SupervisorReach {
  answered,

  /// Nothing listens there, or something that is no supervisor: a server
  /// installed without one, or a box whose control page is turned off.
  absent,

  /// No answer in time, or the network failed on the way.
  silent,
}

/// The supervisor's `GET /info`.
class SupervisorInfo {
  final String version;
  final int protocol;
  final int minProtocol;

  /// Identity of the server on the same box; null until that server first ran.
  final String? serverId;

  /// Identity of the renderer on the same box, the id the server lists it
  /// under; null on a box without one, or a supervisor too old to say.
  final String? rendererId;

  final Set<String> actions;
  final bool supportsPowerOffTimer;
  final bool supportsPowerOffSchedule;

  const SupervisorInfo({
    required this.version,
    required this.protocol,
    required this.minProtocol,
    required this.serverId,
    this.rendererId,
    required this.actions,
    this.supportsPowerOffTimer = false,
    this.supportsPowerOffSchedule = false,
  });

  /// Whether this app and the supervisor share a protocol version.
  bool get compatible => protocol >= _protocol && minProtocol <= _protocol;

  bool offers(BoxAction action) => actions.contains(action.wire);

  /// Whether the box is a Raspberry Pi whose sound card it can set up.
  bool get setsSoundcard => actions.contains(setSoundcardAction);

  /// Whether the box can be set to another time zone.
  bool get setsTimezone => actions.contains(setTimezoneAction);

  /// Whether the box can give its connections fixed addresses.
  bool get setsAddresses => actions.contains(setIpv4Action);

  /// Whether the box lists the Wi-Fi networks it saved, and forgets them.
  bool get forgetsNetworks => actions.contains(forgetNetworkAction);

  /// Null when [json] is not a supervisor's answer.
  static SupervisorInfo? fromJson(Object? json) {
    if (json is! Map || json['name'] != 'kalinka-supervisor') return null;
    final protocol = json['protocol'];
    final minProtocol = json['min_protocol'];
    final actions = json['actions'];
    if (protocol is! int || minProtocol is! int || actions is! List) {
      return null;
    }
    String? id(Object? value) =>
        value is String && value.isNotEmpty ? value : null;
    return SupervisorInfo(
      version: json['version']?.toString() ?? '',
      protocol: protocol,
      minProtocol: minProtocol,
      serverId: id(json['server_id']),
      rendererId: id(json['renderer_id']),
      actions: actions.whereType<String>().toSet(),
      supportsPowerOffTimer: json['poweroff_timer'] == true,
      supportsPowerOffSchedule: json['poweroff_schedule'] == true,
    );
  }
}

/// The supervisor owns the sleep timer, including while this app is closed.
class BoxPowerStatus {
  final String serverId;
  final String state;
  final int? remainingSeconds;

  const BoxPowerStatus({
    required this.serverId,
    required this.state,
    this.remainingSeconds,
  });

  int? get remainingMinutes => state == 'scheduled' && remainingSeconds != null
      ? (remainingSeconds! / 60).ceil()
      : null;

  String? get countdownLabel => remainingMinutes == null
      ? null
      : 'Power off in $remainingMinutes ${remainingMinutes == 1 ? 'minute' : 'minutes'}';

  static BoxPowerStatus? fromJson(Object? json) {
    if (json is! Map || json['server_id'] is! String) return null;
    final state = json['state'];
    final seconds = json['remaining_seconds'];
    if (!const [
          'on',
          'scheduled',
          'powering_off',
          'restarting',
        ].contains(state) ||
        (state == 'scheduled' && (seconds is! int || seconds < 0))) {
      return null;
    }
    return BoxPowerStatus(
      serverId: json['server_id'] as String,
      state: state as String,
      remainingSeconds: seconds is int ? seconds : null,
    );
  }
}

/// Names the box an action is for, so one that took over the address refuses
/// it: by its server where it runs one, by its renderer otherwise.
class BoxIdentity {
  final String? serverId;
  final String? rendererId;

  const BoxIdentity({this.serverId, this.rendererId});

  Map<String, String> toJson() => {
    'server_id': ?serverId,
    'renderer_id': ?rendererId,
  };

  @override
  bool operator ==(Object other) =>
      other is BoxIdentity &&
      other.serverId == serverId &&
      other.rendererId == rendererId;

  @override
  int get hashCode => Object.hash(serverId, rendererId);
}

/// One card a box can be set up for.
class SoundcardOption {
  final String name;
  final String label;

  /// The board's maker; empty for the Pi's own outputs and for no HAT.
  final String vendor;

  /// `dac`, `digital`, `amp`, `onboard` or `none`.
  final String kind;

  const SoundcardOption({
    required this.name,
    required this.label,
    this.vendor = '',
    required this.kind,
  });

  static SoundcardOption? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    final label = json['label'];
    if (name is! String || label is! String) return null;
    return SoundcardOption(
      name: name,
      label: label,
      vendor: json['vendor']?.toString() ?? '',
      kind: json['kind']?.toString() ?? '',
    );
  }
}

/// What a box knows about its sound card, from its supervisor's
/// `GET /v1/soundcard`.
class SoundcardReport {
  /// The DAC as a person would call it, or null when the box knows none.
  final String? name;

  /// The card the boot configuration sets up, else the one the firmware sets
  /// up from the HAT's ID chip, or null.
  final String? configured;

  /// The ALSA device the renderer opens the card that came up by, or null
  /// while none is up.
  final String? activePcm;

  /// The USB DACs plugged in, by name; they play with nothing set up here.
  final List<String> usb;

  /// The cards the hardware points to, most likely first.
  final List<String> suggested;

  final List<SoundcardOption> options;

  const SoundcardReport({
    this.name,
    this.configured,
    this.activePcm,
    this.usb = const [],
    this.suggested = const [],
    required this.options,
  });

  SoundcardOption? option(String? name) =>
      options.where((o) => o.name == name).firstOrNull;

  /// Null for a box that is no Raspberry Pi, or an answer that is no report.
  static SoundcardReport? fromJson(Object? json) {
    if (json is! Map || json['supported'] != true) return null;
    final options = json['options'];
    if (options is! List) return null;
    final active = json['active'];
    final usb = json['usb'];
    final suggested = json['suggested'];
    return SoundcardReport(
      name: json['name'] is String ? json['name'] as String : null,
      configured: json['configured'] is String
          ? json['configured'] as String
          : null,
      activePcm: active is Map && active['pcm'] is String
          ? active['pcm'] as String
          : null,
      usb: [
        if (usb is List)
          for (final card in usb)
            if (card is Map && card['name'] is String) card['name'] as String,
      ],
      suggested: suggested is List
          ? suggested.whereType<String>().toList()
          : const [],
      options: options.map(SoundcardOption.fromJson).nonNulls.toList(),
    );
  }
}

/// The supervisor refused an action; [message] is fit to show.
class BoxActionException implements Exception {
  final String code;
  final String message;

  const BoxActionException(this.code, this.message);

  @override
  String toString() => message;
}

/// What to show when the supervisor refuses with [code], for a box the app
/// calls the [noun].
String boxRefusal(String code, {String noun = 'streamer'}) => switch (code) {
  'unreachable' =>
    'The $noun did not answer. Check that it is on and connected.',
  'busy' => 'The $noun is busy with another action. Try again in a moment.',
  'shutting_down' => 'The $noun is already restarting or powering off.',
  'upgrade_in_progress' =>
    'Kalinka is being updated. Try again when the update finishes.',
  'network_change_in_progress' =>
    'The $noun is changing its network. Try again when it finishes.',
  'too_soon' => 'The server was restarted moments ago. Give it a little time.',
  'wrong_server' =>
    'A different Kalinka $noun now answers at this address. Reconnect to '
        'your server first.',
  // Asked of the streamer or of a Pi that is only an output, so neither
  // names it.
  'unknown_soundcard' => 'That sound card cannot be set up here.',
  'soundcard_failed' =>
    'Setting that sound card up failed. Try again in a moment.',
  'unknown_timezone' =>
    'The $noun does not have that time zone. Choose one from its list.',
  'invalid_address' =>
    'Enter an address on the network the subnet mask gives, other than its '
        'first and last address.',
  'invalid_gateway' =>
    'The gateway must be another address on the same network.',
  'invalid_dns' => 'Enter DNS servers as IPv4 addresses, each once.',
  'no_connection' =>
    'That connection is not up any more. Check the cable or Wi-Fi.',
  'no_change' ||
  'not_kept' => 'The $noun went back to its previous address settings.',
  'wrong_address' => 'The $noun did not answer at its new address.',
  'network_unavailable' =>
    'The $noun’s network service did not answer. Try again in a moment.',
  'network_in_use' =>
    'The $noun is connected to that network. Join another one first.',
  'unknown_network' => 'The $noun no longer has that network saved.',
  _ => 'The $noun could not do that.',
};

/// The box's supervisor on the connected server's host.
///
/// Every call throws [BoxActionException] when the box refuses or cannot be
/// reached; the message is written for the person who asked.
abstract class SupervisorApi {
  /// Null when nothing there answers as a supervisor: none is installed, it
  /// predates this API, or the box is unreachable.
  Future<SupervisorInfo?> info();

  /// Like [info], saying which of those it is when there is none.
  Future<({SupervisorReach reach, SupervisorInfo? info})> probe();

  /// The server's service state as systemd reports it, such as `active`,
  /// `activating` or `failed`; null when the box does not answer.
  Future<String?> serverState();

  /// Returns once the box has accepted [action]. [serverId] must be the one
  /// [info] reported, so a box that took over the address refuses it.
  Future<void> run(BoxAction action, {required String serverId});

  Future<BoxPowerStatus?> powerStatus();
  Future<void> schedulePowerOff(int minutes, {required String serverId});
  Future<void> cancelPowerOff({required String serverId});

  /// What the box knows about its sound card; null when it has none to set
  /// up, or does not answer.
  Future<SoundcardReport?> soundcard();

  /// Sets the box up for [card] and returns whether it now restarts to load
  /// it. Returns once the box has written its boot configuration.
  Future<bool> setSoundcard(String card, BoxIdentity identity);

  /// The zone the box is on, such as `Europe/London`; null when it names
  /// none, or does not answer.
  Future<String?> timezone();

  /// Every zone the box can be set to; null when it does not answer.
  Future<List<String>?> timezones();

  /// Sets the box to [zone] and returns the zone it is now on, which for an
  /// old name such as `Asia/Calcutta` is the one it links to.
  Future<String> setTimezone(String zone, BoxIdentity identity);

  /// The supervisor's own page, for a browser.
  Uri get page;
}

class DioSupervisorApi implements SupervisorApi {
  DioSupervisorApi(this._client);

  final Dio _client;

  @override
  Uri get page => Uri.parse(_client.options.baseUrl).resolve('/');

  @override
  Future<SupervisorInfo?> info() async => (await probe()).info;

  @override
  Future<({SupervisorReach reach, SupervisorInfo? info})> probe() async {
    try {
      final info = SupervisorInfo.fromJson((await _client.get('/info')).data);
      return (
        reach: info == null ? SupervisorReach.absent : SupervisorReach.answered,
        info: info,
      );
    } on DioException catch (e) {
      // A 5xx is a supervisor that failed, not one that is missing.
      final status = e.response?.statusCode;
      final absent =
          (status != null && status < 500) ||
          (e.type == DioExceptionType.connectionError &&
              connectionRefused(e.error));
      return (
        reach: absent ? SupervisorReach.absent : SupervisorReach.silent,
        info: null,
      );
    }
  }

  @override
  Future<String?> serverState() => _statusField('core');

  Future<String?> _statusField(String key) async {
    try {
      final data = (await _client.get('/v$_protocol/status')).data;
      final value = data is Map ? data[key] : null;
      return value is String ? value : null;
    } on DioException {
      return null;
    }
  }

  @override
  Future<void> run(BoxAction action, {required String serverId}) =>
      _act(action.wire, BoxIdentity(serverId: serverId).toJson());

  @override
  Future<BoxPowerStatus?> powerStatus() async {
    try {
      return BoxPowerStatus.fromJson(
        (await _client.get('/v$_protocol/power-off')).data,
      );
    } on DioException {
      return null;
    }
  }

  @override
  Future<void> schedulePowerOff(int minutes, {required String serverId}) =>
      _act('schedule_poweroff', {'server_id': serverId, 'minutes': minutes});

  @override
  Future<void> cancelPowerOff({required String serverId}) =>
      _act('cancel_poweroff', {'server_id': serverId});

  @override
  Future<SoundcardReport?> soundcard() async {
    try {
      return SoundcardReport.fromJson(
        (await _client.get('/v$_protocol/soundcard')).data,
      );
    } on DioException {
      return null;
    }
  }

  @override
  Future<bool> setSoundcard(String card, BoxIdentity identity) async {
    final reply = await _act(setSoundcardAction, {
      ...identity.toJson(),
      'soundcard': card,
    }, receiveTimeout: _soundcardTimeout);
    return reply is Map && reply['reboot'] == true;
  }

  @override
  Future<String?> timezone() => _statusField('timezone');

  @override
  Future<List<String>?> timezones() async {
    try {
      final data = (await _client.get('/v$_protocol/timezones')).data;
      final zones = data is Map ? data['timezones'] : null;
      return zones is List ? zones.whereType<String>().toList() : null;
    } on DioException {
      return null;
    }
  }

  @override
  Future<String> setTimezone(String zone, BoxIdentity identity) async {
    final reply = await _act(setTimezoneAction, {
      ...identity.toJson(),
      'timezone': zone,
    }, receiveTimeout: _timezoneTimeout);
    final set = reply is Map ? reply['timezone'] : null;
    return set is String ? set : zone;
  }

  Future<Object?> _act(
    String action,
    Map<String, Object> body, {
    Duration? receiveTimeout,
  }) => postBoxAction(_client, action, body, receiveTimeout: receiveTimeout);
}

/// Asks the supervisor [client] reaches to carry out [action], and returns its
/// answer. Throws [BoxActionException] when it refuses or cannot be reached.
Future<Object?> postBoxAction(
  Dio client,
  String action,
  Map<String, Object> body, {
  Duration? receiveTimeout,
}) async {
  try {
    final response = await client.post(
      supervisorPath('actions/$action'),
      data: body,
      options: Options(receiveTimeout: receiveTimeout),
    );
    return response.data;
  } on DioException catch (e) {
    final response = e.response;
    if (response == null) {
      throw BoxActionException('unreachable', boxRefusal('unreachable'));
    }
    final detail = response.data is Map ? response.data['detail'] : null;
    final code = (detail is Map ? detail['code']?.toString() : null) ?? 'error';
    throw BoxActionException(code, boxRefusal(code));
  }
}

/// The supervisor's path for [resource] in the protocol this app speaks.
String supervisorPath(String resource) => '/v$_protocol/$resource';

/// The supervisor beside the connected server, or null when the server is
/// reached over TLS: that is a server on the internet, not a box on this
/// network.
final supervisorApiProvider = Provider<SupervisorApi?>((ref) {
  // A server-side rename refreshes the name; only the address matters here.
  ref.watch(connectionSettingsProvider.select((s) => s.address));
  final settings = ref.read(connectionSettingsProvider);
  if (!settings.isSet || settings.scheme != 'http') return null;
  return ref.watch(supervisorAtProvider(settings.host));
});

/// The supervisor of the box at [host], such as one that runs only a
/// renderer.
final supervisorAtProvider = Provider.family<SupervisorApi, String>(
  (ref, host) => DioSupervisorApi(
    kalinkaHttpClient(
      Uri(scheme: 'http', host: host, port: supervisorPort).toString(),
    ),
  ),
);
