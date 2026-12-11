import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/generated/kalinka/renderer/v1/renderer.pb.dart' as pb;
import 'package:kalinka/providers/level_feed_provider.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// A socket whose server end the test holds.
class _Socket implements WebSocketChannel {
  final _incoming = StreamController<dynamic>();
  final _outgoing = StreamController<dynamic>();
  final _ready = Completer<void>();
  late final WebSocketSink _sink = _Sink(_outgoing);

  void open() => _ready.complete();
  void fail() => _ready.completeError(const SocketExceptionLike());
  void send(Object message) => _incoming.add(message);
  Future<void> drop() => _incoming.close();

  bool get closed => _outgoing.isClosed;

  @override
  Future<void> get ready => _ready.future;
  @override
  Stream<dynamic> get stream => _incoming.stream;
  @override
  WebSocketSink get sink => _sink;
  @override
  String? get protocol => null;
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class SocketExceptionLike implements Exception {
  const SocketExceptionLike();
}

class _Sink implements WebSocketSink {
  final StreamController<dynamic> _controller;
  _Sink(this._controller);

  @override
  void add(dynamic data) => _controller.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future<void> addStream(Stream<dynamic> stream) => stream.drain<void>();
  @override
  Future<void> close([int? closeCode, String? closeReason]) =>
      _controller.close();
  @override
  Future<void> get done => _controller.done;
}

void main() {
  final uri = Uri.parse('ws://kalinka.local:8000/meter/ws');

  List<int> levels(double peak) =>
      (pb.Levels()
            ..windowUs = 10000
            ..peak.addAll([peak, peak])
            ..rms.addAll([peak / 2, peak / 2]))
          .writeToBuffer();

  test('hands each batch to its listeners and says whether it meters', () {
    fakeAsync((async) {
      final socket = _Socket();
      final feed = LevelFeed(uri, connect: (_) => socket);
      final peaks = <double>[];
      feed.listen((levels) => peaks.add(levels.peak.first));
      socket.open();
      async.flushMicrotasks();

      expect(feed.metering.value, isNull);
      socket.send(jsonEncode({'metering': true}));
      socket.send(levels(0.5));
      async.flushMicrotasks();
      expect(feed.metering.value, isTrue);
      expect(peaks, [0.5]);

      socket.send(jsonEncode({'metering': false}));
      async.flushMicrotasks();
      expect(feed.metering.value, isFalse);
      feed.close();
      expect(socket.closed, isTrue);
    });
  });

  test('says whether the output measures the spectrum too', () {
    fakeAsync((async) {
      final socket = _Socket();
      final feed = LevelFeed(uri, connect: (_) => socket);
      socket.open();
      async.flushMicrotasks();
      expect(feed.spectrum.value, isNull);

      socket.send(jsonEncode({'metering': true, 'spectrum': true}));
      async.flushMicrotasks();
      expect(feed.spectrum.value, isTrue);
      // A server from before the spectrum leaves it out.
      socket.send(jsonEncode({'metering': true}));
      async.flushMicrotasks();
      expect(feed.spectrum.value, isFalse);
      feed.close();
    });
  });

  test('asks for the spectrum in the address only when wanted', () {
    const address = (scheme: 'https', host: 'kalinka.local', port: 8443);
    expect(
      meterSocketUri(address, spectrum: false).toString(),
      'wss://kalinka.local:8443/meter/ws',
    );
    expect(
      meterSocketUri(address, spectrum: true).toString(),
      'wss://kalinka.local:8443/meter/ws?spectrum=1',
    );
    expect(
      meterSocketUri((scheme: 'http', host: '', port: 0), spectrum: true),
      isNull,
    );
  });

  test('stops handing batches to a listener that has left', () {
    fakeAsync((async) {
      final socket = _Socket();
      final feed = LevelFeed(uri, connect: (_) => socket);
      final peaks = <double>[];
      final leave = feed.listen((levels) => peaks.add(levels.peak.first));
      socket.open();
      async.flushMicrotasks();
      socket.send(levels(0.25));
      async.flushMicrotasks();
      leave();
      socket.send(levels(0.75));
      async.flushMicrotasks();
      expect(peaks, [0.25]);
      feed.close();
    });
  });

  test('opens the socket again after a drop, and forgets the status', () {
    fakeAsync((async) {
      final sockets = <_Socket>[];
      final feed = LevelFeed(uri, connect: (_) => _Socket()..let(sockets.add));
      sockets.last.open();
      async.flushMicrotasks();
      sockets.last.send(jsonEncode({'metering': true}));
      async.flushMicrotasks();

      sockets.last.drop();
      async.flushMicrotasks();
      expect(feed.metering.value, isNull);
      expect(sockets, hasLength(1));
      async.elapse(const Duration(seconds: 1));
      expect(sockets, hasLength(2));
      feed.close();
    });
  });

  test('closing it closes its socket, open or still opening, and opens no '
      'other', () {
    fakeAsync((async) {
      final sockets = <_Socket>[];
      final feed = LevelFeed(uri, connect: (_) => _Socket()..let(sockets.add));
      sockets.last.open();
      async.flushMicrotasks();
      feed.close();
      async.flushMicrotasks();
      expect(sockets.single.closed, isTrue);

      final opening = <_Socket>[];
      LevelFeed(uri, connect: (_) => _Socket()..let(opening.add)).close();
      opening.single.open();
      async.flushMicrotasks();
      expect(opening.single.closed, isTrue);

      async.elapse(const Duration(minutes: 1));
      expect(sockets, hasLength(1));
      expect(opening, hasLength(1));
    });
  });

  test('backs off while the server cannot be reached', () {
    fakeAsync((async) {
      final sockets = <_Socket>[];
      final feed = LevelFeed(
        uri,
        connect: (_) => _Socket()
          ..fail()
          ..let(sockets.add),
      );
      async.elapse(const Duration(seconds: 1));
      expect(sockets, hasLength(2));
      async.elapse(const Duration(seconds: 2));
      expect(sockets, hasLength(3));
      async.elapse(const Duration(seconds: 4));
      expect(sockets, hasLength(3));
      async.elapse(const Duration(seconds: 1));
      expect(sockets, hasLength(4));
      feed.close();
      async.elapse(const Duration(minutes: 1));
      expect(sockets, hasLength(4));
    });
  });

  test('opens nothing without an address', () {
    var opened = 0;
    LevelFeed(
      null,
      connect: (_) {
        opened++;
        return _Socket();
      },
    ).close();
    expect(opened, 0);
  });
}

extension<T> on T {
  void let(void Function(T) use) => use(this);
}
