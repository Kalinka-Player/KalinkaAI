import 'dart:async';

import 'package:flutter/foundation.dart';

import 'fetch_json.dart' if (dart.library.js_interop) 'fetch_json_web.dart';

/// Looks for a streamer's player once a page has lost it, to a closing setup
/// hotspot or a new host name, and opens it where it answers.
///
/// The streamer may not have the name it was given: when another device on
/// the network already has it, the streamer takes the next free one, as
/// `living-room-2`. So the finder asks at each of those names which streamer
/// answers there, and opens only this one.
class StreamerFinder extends ChangeNotifier {
  /// How many names past a taken one the streamer is looked for at.
  static const alternatives = 4;

  final Future<void> Function(Uri) _open;
  final Future<Map<String, dynamic>?> Function(Uri) _read;
  final Duration _interval, _patience;
  Timer? _next, _impatience;
  Uri? _wanted, _found;
  String? _serverId;
  bool _slow = false;
  int _search = 0;

  StreamerFinder({
    required this._open,
    this._read = fetchJsonObject,
    this._interval = const Duration(seconds: 2),
    this._patience = const Duration(seconds: 45),
  });

  /// The player looked for, at the name the streamer was given; null while
  /// none is.
  Uri? get wanted => _wanted;

  /// Where the player answered, and was opened.
  Uri? get found => _found;

  /// Whether the player has been looked for long enough that the person may
  /// need to help, as by reconnecting this device.
  bool get slow => _slow;

  /// Looks for [player] until it is found or [stop]; looking for another
  /// replaces it. [serverId], when known, tells this streamer from others.
  void find(Uri player, {String? serverId}) {
    if (player == _wanted && serverId == _serverId) return;
    _cancel();
    _wanted = player;
    _serverId = serverId;
    _impatience = Timer(_patience, () {
      _slow = true;
      notifyListeners();
    });
    notifyListeners();
    _look(_search);
  }

  void stop() {
    if (_wanted == null) return;
    _cancel();
    notifyListeners();
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  void _cancel() {
    _search++;
    _next?.cancel();
    _impatience?.cancel();
    _wanted = _found = _serverId = null;
    _slow = false;
  }

  Future<void> _look(int search) async {
    final candidates = _candidates(_wanted!);
    final answers = await Future.wait([
      for (final player in candidates) _read(_identityAt(player)),
    ]);
    if (search != _search) return;
    for (final (i, answer) in answers.indexed) {
      final id = answer?['server_id'];
      if (id is String && (_serverId == null || id == _serverId)) {
        _impatience?.cancel();
        _found = candidates[i];
        notifyListeners();
        await _open(candidates[i]);
        return;
      }
    }
    _next = Timer(_interval, () => _look(search));
  }

  static List<Uri> _candidates(Uri player) {
    const suffix = '.local';
    final host = player.host;
    if (!host.endsWith(suffix)) return [player];
    final label = host.substring(0, host.length - suffix.length);
    return [
      player,
      for (var n = 2; n <= alternatives + 1; n++)
        player.replace(host: '$label-$n$suffix'),
    ];
  }

  static Uri _identityAt(Uri player) => Uri(
    scheme: player.scheme,
    host: player.host,
    port: player.port,
    path: '/server/name',
  );
}
