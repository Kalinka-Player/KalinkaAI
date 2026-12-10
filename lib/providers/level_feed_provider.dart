import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../generated/kalinka/renderer/v1/renderer.pb.dart' as pb;
import 'connection_settings_provider.dart';
import 'display_settings_provider.dart' show MeterStyle;
import 'connection_state_provider.dart';
import 'kalinka_player_api_provider.dart';
import 'server_address.dart';
import 'ws_connect.dart' show connectWs;

/// What the connected server relays of what plays (API 0.29): its levels,
/// and their spectrum.
typedef MeterSupport = ({bool levels, bool spectrum});

const MeterSupport noMeterSupport = (levels: false, spectrum: false);

/// [MeterSupport] as the `meter` block of `/server/version` declares it.
/// Asked again on each reconnect and kept meanwhile.
final meterSupportProvider = FutureProvider<MeterSupport>((ref) async {
  ref.watch(connectionSettingsProvider.select((settings) => settings.address));
  refetchOnReconnect(ref);
  if (ref.read(connectionStateProvider) != ConnectionStatus.connected) {
    return noMeterSupport;
  }
  final meter = (await ref
      .read(kalinkaProxyProvider)
      .getServerVersion())['meter'];
  if (meter is! Map || meter['levels'] != true) return noMeterSupport;
  return (levels: true, spectrum: meter['spectrum'] == true);
}, retry: (_, _) => null);

/// The meter styles the connected server can feed, in the order a tap steps
/// through them: none where it relays no levels.
final meterStylesProvider = Provider<List<MeterStyle>>((ref) {
  final support = ref.watch(
    meterSupportProvider.select((support) => support.value ?? noMeterSupport),
  );
  if (!support.levels) return const [];
  return [
    for (final style in MeterStyle.values)
      if (support.spectrum || !style.wantsSpectrum) style,
  ];
});

/// The levels of what plays from `/meter/ws`, with their spectrum if
/// `spectrum`.
///
/// Held only while a meter is on screen: the renderer measures for as long
/// as anyone listens here, and stops when the last one leaves. It takes the
/// spectrum only while someone asks for it.
final levelFeedProvider = Provider.autoDispose.family<LevelFeed, bool>((
  ref,
  spectrum,
) {
  final address = ref.watch(
    connectionSettingsProvider.select((settings) => settings.address),
  );
  final feed = LevelFeed(meterSocketUri(address, spectrum: spectrum));
  ref.onDispose(feed.close);
  return feed;
});

/// Where [address] serves the levels, asking for the [spectrum] too: null
/// without an address.
Uri? meterSocketUri(ServerAddress address, {required bool spectrum}) =>
    address.host.isEmpty || address.port <= 0
    ? null
    : Uri(
        scheme: address.scheme == 'https' ? 'wss' : 'ws',
        host: address.host,
        port: address.port,
        path: 'meter/ws',
        query: spectrum ? 'spectrum=1' : null,
      );

/// One socket to `/meter/ws`, opened again after a drop for as long as it is
/// held.
///
/// The server sends `{"metering": bool, "spectrum": bool}` as text when it
/// starts and whenever the output changes, and each batch of levels as a
/// binary `Levels` message. Batches go straight to the [listen]ers, not through a provider,
/// so twenty-five a second rebuild nothing.
class LevelFeed {
  static const _heartbeat = Duration(seconds: 15);
  static const _connectTimeout = Duration(seconds: 5);
  static const _retryAfter = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
  ];

  final Uri? _uri;
  final WebSocketChannel Function(Uri uri) _connect;

  /// Whether the output playing measures its levels: null until the server
  /// says.
  final metering = ValueNotifier<bool?>(null);

  /// Whether it measures their spectrum too: null until the server says.
  final spectrum = ValueNotifier<bool?>(null);

  final _listeners = <void Function(pb.Levels levels)>[];
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _retry;
  int _failures = 0;
  bool _closed = false;

  LevelFeed(this._uri, {WebSocketChannel Function(Uri uri)? connect})
    : _connect =
          connect ?? ((uri) => connectWs(uri, pingInterval: _heartbeat)) {
    _open();
  }

  /// Calls [onLevels] with each batch until the returned function is called.
  VoidCallback listen(void Function(pb.Levels levels) onLevels) {
    _listeners.add(onLevels);
    return () => _listeners.remove(onLevels);
  }

  @visibleForTesting
  void receive(Object? message) {
    if (message is String) {
      final status = jsonDecode(message);
      if (status is Map && status['metering'] is bool) {
        metering.value = status['metering'] as bool;
        // A server before the spectrum says nothing of it.
        spectrum.value = status['spectrum'] == true;
      }
      return;
    }
    if (message is! List<int>) return;
    final levels = pb.Levels.fromBuffer(
      message is Uint8List ? message : Uint8List.fromList(message),
    );
    for (final listener in List.of(_listeners)) {
      listener(levels);
    }
  }

  Future<void> _open() async {
    final uri = _uri;
    if (uri == null || _closed) return;
    final channel = _connect(uri);
    _channel = channel;
    try {
      await channel.ready.timeout(_connectTimeout);
    } on Object {
      channel.sink.close();
      _reopenLater();
      return;
    }
    if (_closed || _channel != channel) {
      channel.sink.close();
      return;
    }
    _failures = 0;
    _subscription = channel.stream.listen(
      receive,
      onError: (Object _) {},
      onDone: () {
        if (_channel == channel) _reopenLater();
      },
      cancelOnError: false,
    );
  }

  void _reopenLater() {
    if (_closed) return;
    _subscription?.cancel();
    _subscription = null;
    _channel = null;
    metering.value = null;
    spectrum.value = null;
    final wait = _retryAfter[_failures.clamp(0, _retryAfter.length - 1)];
    _failures++;
    _retry = Timer(wait, _open);
  }

  void close() {
    _closed = true;
    _retry?.cancel();
    _subscription?.cancel();
    _channel?.sink.close();
    _channel = null;
    _listeners.clear();
    metering.dispose();
    spectrum.dispose();
  }
}
