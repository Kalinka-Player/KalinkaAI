/// How a box connection gets its IPv4 address: from the router, or fixed.
enum Ipv4Method {
  automatic('auto'),
  fixed('manual');

  const Ipv4Method(this.wire);

  final String wire;

  static Ipv4Method? fromWire(Object? wire) =>
      values.where((m) => m.wire == wire).firstOrNull;
}

/// An IPv4 address with its network's gateway and name servers, each null or
/// empty where there is none.
class Ipv4Config {
  final String? address;
  final int? prefix;
  final String? gateway;
  final List<String> dns;

  const Ipv4Config({
    this.address,
    this.prefix,
    this.gateway,
    this.dns = const [],
  });

  static Ipv4Config fromJson(Map json) => Ipv4Config(
    address: json['address'] is String ? json['address'] as String : null,
    prefix: json['prefix'] is int ? json['prefix'] as int : null,
    gateway: json['gateway'] is String ? json['gateway'] as String : null,
    dns: json['dns'] is List
        ? (json['dns'] as List).whereType<String>().toList()
        : const [],
  );
}

/// Why a fixed address cannot be sent to a streamer that does not take one.
const fixedAddressUnsupported =
    'This streamer’s software cannot join Wi-Fi with a fixed address. Choose '
    'Automatic to connect it now, or connect it by Ethernet and update it. '
    'Nothing has been sent to it.';

/// Why a join with the fixed [address] failed once Wi-Fi itself connected.
String fixedAddressFailure(String address) =>
    'The streamer could not use $address on this network. Check the address '
    'and the gateway; another device may also have the address.';

/// The supervisor's code for what is wrong with [config] as a fixed address, or
/// null, by the rules the supervisor checks it with.
String? fixedAddressProblem(Ipv4Config config) {
  final address = _hostAddress(config.address);
  final prefix = config.prefix;
  if (address == null || prefix == null || prefix < 8 || prefix > 30) {
    return 'invalid_address';
  }
  final hostBits = 0xffffffff >> prefix;
  bool onNetwork(int host) =>
      (host | hostBits) == (address | hostBits) &&
      host & hostBits != 0 &&
      host & hostBits != hostBits;
  if (!onNetwork(address)) return 'invalid_address';
  if (config.gateway != null) {
    final gateway = _hostAddress(config.gateway);
    if (gateway == null || gateway == address || !onNetwork(gateway)) {
      return 'invalid_gateway';
    }
  }
  final dns = config.dns.map(_hostAddress).toList();
  return dns.contains(null) || dns.length > 3 || dns.toSet().length < dns.length
      ? 'invalid_dns'
      : null;
}

/// [text] as an IPv4 address a machine can have, or null.
int? _hostAddress(String? text) {
  final match = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$')
      .firstMatch(text ?? '');
  if (match == null) return null;
  final parts = [for (var i = 1; i <= 4; i++) match.group(i)!];
  if (parts.any((p) => p.length > 1 && p[0] == '0' || int.parse(p) > 255)) {
    return null;
  }
  final [a, b, c, d] = parts.map(int.parse).toList();
  final reserved = a == 0 || a == 127 || a >= 224 || a == 169 && b == 254;
  return reserved ? null : (a << 24) + (b << 16) + (c << 8) + d;
}

/// The settings a box connection is saved with, or is to be given.
class Ipv4Settings {
  final Ipv4Method method;

  /// The fixed address and the rest; empty for [Ipv4Method.automatic].
  final Ipv4Config config;

  const Ipv4Settings.automatic()
    : method = Ipv4Method.automatic,
      config = const Ipv4Config();

  const Ipv4Settings.fixed(this.config) : method = Ipv4Method.fixed;

  static Ipv4Settings? fromJson(Object? json) {
    if (json is! Map) return null;
    return switch (Ipv4Method.fromWire(json['method'])) {
      Ipv4Method.automatic => const Ipv4Settings.automatic(),
      Ipv4Method.fixed => Ipv4Settings.fixed(Ipv4Config.fromJson(json)),
      null => null,
    };
  }

  /// The body of a `set_ipv4` request, less the interface and identity.
  Map<String, Object> toJson() => {
    'method': method.wire,
    if (method == Ipv4Method.fixed) ...{
      'address': ?config.address,
      'prefix': ?config.prefix,
      'gateway': ?config.gateway,
      'dns': config.dns,
    },
  };
}

/// What kind of network an interface joins.
enum BoxInterfaceKind { wired, wifi }

/// The connection a box interface has up.
class BoxConnection {
  final String name;

  /// The Wi-Fi network's name; null on Ethernet.
  final String? ssid;

  final Ipv4Settings saved;

  /// What the interface holds now.
  final Ipv4Config current;

  const BoxConnection({
    required this.name,
    this.ssid,
    required this.saved,
    required this.current,
  });
}

/// What an interface is called: its kind, with its own name where the box has
/// more than one of that kind.
String interfaceLabel(BoxInterface iface, List<BoxInterface> all) {
  final label = iface.kind == BoxInterfaceKind.wired ? 'Ethernet' : 'Wi-Fi';
  final alike = all.where((other) => other.kind == iface.kind).length;
  return alike > 1 ? '$label (${iface.name})' : label;
}

/// One of the box's Ethernet or Wi-Fi interfaces.
class BoxInterface {
  /// The interface's name on the box, such as `end0`.
  final String name;
  final BoxInterfaceKind kind;

  /// Whether something is up on it.
  final bool connected;

  /// Whether Ethernet has a cable in, even while it waits for an address;
  /// false too where an older supervisor does not say.
  final bool cable;

  /// What a change acts on: the connection up, or for Ethernet with nothing
  /// up, the profile it would come up with. Null where there is none, or what
  /// is up gets its address some other way.
  final BoxConnection? connection;

  const BoxInterface({
    required this.name,
    required this.kind,
    this.connected = true,
    this.cable = false,
    this.connection,
  });

  /// Stable target for the settings row even when multiple ports use the same label.
  String get addressAnchor => 'ip-address-$name';

  /// Whether its address settings can be changed now: those of a connection
  /// that is up, or of Ethernet with nothing up, which keeps them for later.
  bool get changeable =>
      connected ? connection != null : kind == BoxInterfaceKind.wired;

  static BoxInterface? fromJson(Object? json) {
    if (json is! Map || json['interface'] is! String) return null;
    final kind = switch (json['kind']) {
      'wired' => BoxInterfaceKind.wired,
      'wifi' => BoxInterfaceKind.wifi,
      _ => null,
    };
    if (kind == null) return null;
    final connection = json['connection'];
    final saved = connection is Map
        ? Ipv4Settings.fromJson(connection['ipv4'])
        : null;
    return BoxInterface(
      name: json['interface'] as String,
      kind: kind,
      // An older supervisor lists a connection only while it is up.
      connected: switch (json['connected']) {
        final bool connected => connected,
        _ => connection is Map,
      },
      cable: json['cable'] == true,
      connection: connection is Map && saved != null
          ? BoxConnection(
              name: connection['name']?.toString() ?? '',
              ssid: connection['ssid'] is String
                  ? connection['ssid'] as String
                  : null,
              saved: saved,
              current: connection['current'] is Map
                  ? Ipv4Config.fromJson(connection['current'] as Map)
                  : const Ipv4Config(),
            )
          : null,
    );
  }
}

/// The box's interfaces from its supervisor's `GET /v1/network`, Ethernet
/// first, and the state of its last address change.
class BoxNetwork {
  final List<BoxInterface> interfaces;

  /// `applying`, `confirming`, `reverting`, `kept` or `reverted`; null before
  /// the first change.
  final String? changeState;

  /// Why the last change was reverted, such as `not_confirmed`.
  final String? changeReason;

  /// The address the change is confirmed at; for an automatic one, null
  /// until DHCP gives it.
  final String? changeAddress;

  /// How long the change still waits for confirmation, while it does.
  final Duration? changeRemaining;

  const BoxNetwork({
    required this.interfaces,
    this.changeState,
    this.changeReason,
    this.changeAddress,
    this.changeRemaining,
  });

  /// Whether a change is still being tried or undone.
  bool get changing =>
      const ['applying', 'confirming', 'reverting'].contains(changeState);

  static BoxNetwork? fromJson(Object? json) {
    if (json is! Map || json['interfaces'] is! List) return null;
    final change = json['change'];
    final remaining = change is Map ? change['remaining_seconds'] : null;
    return BoxNetwork(
      interfaces: (json['interfaces'] as List)
          .map(BoxInterface.fromJson)
          .nonNulls
          .toList(),
      changeState: change is Map ? change['state']?.toString() : null,
      changeReason: change is Map && change['reason'] is String
          ? change['reason'] as String
          : null,
      changeAddress: change is Map && change['address'] is String
          ? change['address'] as String
          : null,
      changeRemaining: remaining is int ? Duration(seconds: remaining) : null,
    );
  }
}

/// How the box took new settings: on trial, or saved at once.
sealed class AddressChangeReply {
  const AddressChangeReply();

  static AddressChangeReply? fromJson(Object? json) {
    if (json is! Map) return null;
    if (json['state'] == 'kept') return const AddressSaved();
    return AddressTrial.fromJson(json);
  }
}

/// Settings Ethernet with nothing up saved straight away, for when a cable
/// goes in.
class AddressSaved extends AddressChangeReply {
  const AddressSaved();
}

/// A change the box has taken on trial: kept once confirmed at its new
/// address, which for an automatic one DHCP has yet to give.
class AddressTrial extends AddressChangeReply {
  final String token;

  /// The fixed address to confirm at; null for an automatic one.
  final String? address;

  /// How long the box waits for the confirmation, and for an automatic
  /// address for DHCP before that.
  final Duration confirmWithin;

  const AddressTrial({
    required this.token,
    this.address,
    required this.confirmWithin,
  });

  static AddressTrial? fromJson(Object? json) {
    if (json is! Map || json['token'] is! String) return null;
    final within = json['confirm_within'];
    return AddressTrial(
      token: json['token'] as String,
      address: json['address'] is String ? json['address'] as String : null,
      confirmWithin: Duration(seconds: within is int ? within : 60),
    );
  }
}

/// A Wi-Fi network the box has saved, and can join again without a password.
class SavedWifiNetwork {
  final String ssid;

  /// Whether the box is connected to it now.
  final bool inUse;

  const SavedWifiNetwork({required this.ssid, this.inUse = false});

  static List<SavedWifiNetwork>? listFromJson(Object? json) {
    if (json is! Map || json['networks'] is! List) return null;
    return [
      for (final network in json['networks'] as List)
        if (network is Map && network['ssid'] is String)
          SavedWifiNetwork(
            ssid: network['ssid'] as String,
            inUse: network['in_use'] == true,
          ),
    ];
  }
}
