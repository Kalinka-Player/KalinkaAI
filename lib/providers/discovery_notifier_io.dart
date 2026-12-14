import 'dart:async' show StreamSubscription, Timer, unawaited;
import 'dart:io'
    show
        InternetAddress,
        InternetAddressType,
        NetworkInterface,
        Platform,
        RawDatagramSocket;

import 'package:logger/logger.dart' show Logger;
import 'package:multicast_dns/multicast_dns.dart';

import 'discovery_grouping.dart';
import 'discovery_notifier_bonjour.dart';
import 'discovery_probe.dart';
import 'discovery_types.dart';

final _logger = Logger();

/// How long to wait for every A/AAAA record of a service — a multi-homed
/// server answers with one per interface, so we cannot stop at the first.
const _addressLookupTimeout = Duration(seconds: 1);

/// How long to keep listening for service announcements.
const _announcementWindow = Duration(seconds: 4);

/// Backstop for the whole scan: the announcement window plus room for one
/// last service to resolve within it.
const _scanTimeout = Duration(seconds: 7);

/// The longest a browse listens before asking again. A server whose answer
/// was lost is found by the next question.
const _browseWindowLimit = Duration(seconds: 30);

const _serviceType = '_kalinkaplayer._tcp.local';

// `multicast_dns` keeps its own copies of these private.
final _mDnsGroupIPv4 = InternetAddress('224.0.0.251');
final _mDnsGroupIPv6 = InternetAddress('FF02::FB');

/// Interfaces that accept a multicast join for the mDNS group.
///
/// `MDnsClient.start()` joins on every interface it is handed without guarding
/// the call, so one adapter that refuses takes down the whole scan — Windows
/// virtual adapters reject it with WSAENOPROTOOPT. Rehearse the joins the same
/// way, on one throwaway socket, and keep the interfaces that survive.
Future<Iterable<NetworkInterface>> _multicastCapableInterfaces(
  InternetAddressType type,
) async {
  final isIPv6 = type == InternetAddressType.IPv6;
  final group = isIPv6 ? _mDnsGroupIPv6 : _mDnsGroupIPv4;
  final interfaces = await NetworkInterface.list(
    includeLinkLocal: true,
    type: type,
    includeLoopback: true,
  );

  final usable = <NetworkInterface>[];
  final probe = await RawDatagramSocket.bind(
    isIPv6 ? InternetAddress.anyIPv6 : InternetAddress.anyIPv4,
    0,
    reuseAddress: true,
  );
  try {
    for (final interface in interfaces) {
      try {
        probe.joinMulticast(group, interface);
        usable.add(interface);
      } catch (e) {
        _logger.d('Skipping ${interface.name}: multicast join failed ($e)');
      }
    }
  } finally {
    probe.close();
  }
  return usable;
}

MDnsClient _platformClient() => MDnsClient(
  rawDatagramSocketFactory:
      (
        dynamic host,
        int port, {
        bool reuseAddress = false,
        bool reusePort = false,
        int ttl = 1,
      }) async {
        try {
          return await RawDatagramSocket.bind(
            host,
            port,
            reuseAddress: reuseAddress,
            // Windows has no SO_REUSEPORT; asking logs a native error per bind.
            reusePort: reusePort && !Platform.isWindows,
            ttl: ttl,
          );
        } catch (_) {
          // SO_REUSEPORT is not supported on some Android kernels — retry without it.
          return RawDatagramSocket.bind(
            host,
            port,
            reuseAddress: reuseAddress,
            reusePort: false,
            ttl: ttl,
          );
        }
      },
);

DiscoveryNotifier createDiscoveryNotifier() =>
    Platform.isIOS || Platform.isMacOS
    ? BonjourDiscoveryNotifier()
    : IoDiscoveryNotifier();

/// Native mDNS discovery of `_kalinkaplayer._tcp` services on the local network.
class IoDiscoveryNotifier extends DiscoveryNotifier {
  IoDiscoveryNotifier({
    this.newClient = _platformClient,
    this.probe = probeServerEndpoint,
  });

  final MDnsClient Function() newClient;
  final Future<int> Function(String, int) probe;

  MDnsClient? _client;
  Timer? _minDurationTimer;
  Timer? _timeoutTimer;
  StreamSubscription<PtrResourceRecord>? _ptrSubscription;

  /// Moves on with every start and stop, so what an earlier scan was still
  /// waiting for changes nothing when it comes.
  int _generation = 0;

  @override
  DiscoveryState build() {
    ref.onDispose(_stop);
    return const DiscoveryState();
  }

  /// Scan for `_kalinkaplayer._tcp` services on the local network.
  @override
  Future<void> startScan() => _scan(untilStopped: false);

  @override
  Future<void> browse() => _scan(untilStopped: true);

  Future<void> _scan({required bool untilStopped}) async {
    _stop();
    final generation = _generation;
    state = const DiscoveryState(isScanning: true);

    // Instances resolve one at a time and are grouped per Core as they do.
    final foundInstances = <ResolvedInstance>[];

    void publish() {
      if (generation != _generation) return;
      state = state.copyWith(servers: groupResolvedInstances(foundInstances));
    }

    void fail(Object e) {
      _logger.e('mDNS discovery error', error: e);
      if (generation != _generation) return;
      _stop();
      state = DiscoveryState(
        servers: groupResolvedInstances(foundInstances),
        error: e.toString(),
      );
    }

    if (untilStopped) {
      void next(Duration window) {
        final longer = window * 2;
        unawaited(
          _round(
            generation,
            foundInstances,
            window: window,
            onResolved: publish,
            onSettled: () =>
                next(longer < _browseWindowLimit ? longer : _browseWindowLimit),
            onError: fail,
          ),
        );
      }

      next(_announcementWindow);
      return;
    }

    void finish() {
      if (generation != _generation) return;
      _stop();
      state = DiscoveryState(servers: groupResolvedInstances(foundInstances));
    }

    // Servers keep re-announcing, so finishing as soon as everything
    // announced has resolved would list whichever ones answered first.
    var minDurationElapsed = false;
    var settled = false;
    // Enforce minimum 1.2 second scan duration for visual stability
    _minDurationTimer = Timer(const Duration(milliseconds: 1200), () {
      minDurationElapsed = true;
      if (settled) finish();
    });
    // Timeout: stop scanning regardless. Sits past the announcement window so
    // a service announced at the end of it still gets its resolution.
    _timeoutTimer = Timer(_scanTimeout, finish);
    await _round(
      generation,
      foundInstances,
      window: _announcementWindow,
      onResolved: publish,
      onSettled: () {
        settled = true;
        if (minDurationElapsed) finish();
      },
      onError: fail,
    );
  }

  /// Asks once, on a client of its own so nothing is answered from an earlier
  /// round's cache, and listens for [window]. The client stays up until what
  /// was announced to it has resolved: resolutions run concurrently, and a
  /// slow one (an unreachable address costs a full probe timeout) must not be
  /// cut off by a faster neighbour, nor by the window closing around it.
  /// Each round resolves afresh, so a server that came up or moved since the
  /// last is listed as it is now.
  Future<void> _round(
    int generation,
    List<ResolvedInstance> foundInstances, {
    required Duration window,
    required void Function() onResolved,
    required void Function() onSettled,
    required void Function(Object) onError,
  }) async {
    // Re-announcements within the round would otherwise resolve an instance
    // repeatedly.
    final resolving = <String>{};
    final client = newClient();
    try {
      await client.start(interfacesFactory: _multicastCapableInterfaces);
    } catch (e) {
      onError(e);
      return;
    }
    if (generation != _generation) {
      client.stop();
      return;
    }
    _client = client;

    var announcementsDone = false;
    var pendingResolutions = 0;
    void settleWhenDone() {
      if (!announcementsDone ||
          pendingResolutions > 0 ||
          generation != _generation) {
        return;
      }
      _ptrSubscription = null;
      _client = null;
      client.stop();
      onSettled();
    }

    _ptrSubscription = client
        .lookup<PtrResourceRecord>(
          ResourceRecordQuery.serverPointer(_serviceType),
          timeout: window,
        )
        .listen(
          (ptr) async {
            pendingResolutions++;
            try {
              if (await _resolveService(
                client,
                ptr,
                foundInstances,
                resolving,
              )) {
                onResolved();
              }
            } finally {
              pendingResolutions--;
              settleWhenDone();
            }
          },
          onError: (Object e) {
            _logger.e('mDNS discovery error', error: e);
          },
          onDone: () {
            announcementsDone = true;
            settleWhenDone();
          },
        );
  }

  /// Whether [ptr]'s instance resolved, and joined [foundInstances] or changed
  /// what an earlier round found for it.
  Future<bool> _resolveService(
    MDnsClient client,
    PtrResourceRecord ptr,
    List<ResolvedInstance> foundInstances,
    Set<String> resolving,
  ) async {
    // One resolution per instance a round; a new-style Core's other
    // interfaces are separate instances and must each keep their address for
    // grouping.
    if (!resolving.add(ptr.domainName)) return false;

    // Service name from the PTR domain (strip the service type suffix)
    final name = ptr.domainName.split('.').first;

    // A multi-homed server answers with one A record per interface; only the
    // ones on a network we share are reachable.
    final candidates = <String>[];
    int port = 0;
    String? version;
    String? serverId;
    String? displayName;

    try {
      // SRV record gives host and port
      await for (final SrvResourceRecord srv
          in client.lookup<SrvResourceRecord>(
            ResourceRecordQuery.service(ptr.domainName),
            timeout: const Duration(seconds: 2),
          )) {
        port = srv.port;

        // IPv4 addresses
        await for (final IPAddressResourceRecord ip
            in client.lookup<IPAddressResourceRecord>(
              ResourceRecordQuery.addressIPv4(srv.target),
              timeout: _addressLookupTimeout,
            )) {
          final address = ip.address.address;
          if (!candidates.contains(address)) candidates.add(address);
        }

        // Fallback to IPv6 if no IPv4 found
        if (candidates.isEmpty) {
          await for (final IPAddressResourceRecord ip
              in client.lookup<IPAddressResourceRecord>(
                ResourceRecordQuery.addressIPv6(srv.target),
                timeout: _addressLookupTimeout,
              )) {
            final address = ip.address.address;
            if (!candidates.contains(address)) candidates.add(address);
          }
        }
        break;
      }

      // TXT record: server_version plus the identity keys grouping runs on.
      await for (final TxtResourceRecord txt
          in client.lookup<TxtResourceRecord>(
            ResourceRecordQuery.text(ptr.domainName),
            timeout: const Duration(seconds: 2),
          )) {
        for (final entry in txt.text.split('\n')) {
          if (entry.startsWith('server_version=')) {
            version = entry.substring('server_version='.length);
          } else if (entry.startsWith('server_id=')) {
            serverId = entry.substring('server_id='.length);
          } else if (entry.startsWith('display_name=')) {
            displayName = entry.substring('display_name='.length);
          }
        }
        break;
      }
    } on StateError {
      // The client stopped under the lookups: the scan ended.
      return false;
    }

    if (candidates.isEmpty || port <= 0) {
      // Asked again if announced again.
      resolving.remove(ptr.domainName);
      return false;
    }

    // Probe every advertised address at once, so an interface we cannot
    // route to never becomes the listed entry.
    final probes = await Future.wait([
      for (final candidate in candidates) probe(candidate, port),
    ]);

    final instance = ResolvedInstance(
      instanceName: ptr.domainName,
      label: name,
      endpoints: [
        for (var i = 0; i < candidates.length; i++)
          ServerEndpoint(host: candidates[i], port: port, latencyMs: probes[i]),
      ],
      version: version,
      serverId: serverId,
      displayName: displayName,
    );
    final at = foundInstances.indexWhere(
      (i) => i.instanceName == ptr.domainName,
    );
    if (at < 0) {
      foundInstances.add(instance);
    } else if (_listsAlike(foundInstances[at], instance)) {
      // A new latency alone would reorder the list under the user's finger.
      return false;
    } else {
      foundInstances[at] = instance;
    }
    return true;
  }

  /// Whether [a] and [b] would be listed alike but for their latencies.
  static bool _listsAlike(ResolvedInstance a, ResolvedInstance b) {
    Set<String> reach(ResolvedInstance instance) => {
      for (final e in instance.endpoints)
        '${e.host}:${e.port} ${e.latencyMs < unreachableLatencyMs}',
    };
    final reachA = reach(a);
    final reachB = reach(b);
    return reachA.length == reachB.length &&
        reachA.containsAll(reachB) &&
        a.version == b.version &&
        a.serverId == b.serverId &&
        a.displayName == b.displayName;
  }

  /// Ends the scan or browse under way, keeping what it found.
  void _stop() {
    _generation++;
    _minDurationTimer?.cancel();
    _minDurationTimer = null;
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    _ptrSubscription?.cancel();
    _ptrSubscription = null;
    _client?.stop();
    _client = null;
  }

  @override
  Future<void> stopScan() async {
    _stop();
    if (ref.mounted && state.isScanning) {
      state = state.copyWith(isScanning: false);
    }
  }

  @override
  Future<void> rescan() async {
    await startScan();
  }
}
