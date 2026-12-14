/// Plays a DSD file through an audio element. A worker runs the renderer's
/// own DSD converter, built to WebAssembly, and hands back fragmented MP4 of
/// FLAC frames, which Media Source Extensions play like any other stream.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'renderer_backend.dart';

const _mp4Flac = 'audio/mp4; codecs="flac"';

/// FLAC frames, and so seek targets, start on multiples of this.
const _blockFrames = 4096;

/// What one segment the worker makes holds at most.
const _segmentFrames = 8 * _blockFrames;

/// Bytes of PCM kept buffered ahead: Chromium refuses an append past about
/// 12 MB, played audio included.
const _aheadBytes = 5000000;

/// Seconds of played audio kept for a short seek back.
const _keptSeconds = 4.0;

/// The smallest modules using what the converter needs: 128-bit SIMD and the
/// legacy exception-handling instructions it is built with.
const _simdProbe = [
  0, 97, 115, 109, 1, 0, 0, 0, 1, 5, 1, 96, 0, 1, 123, 3, 2, 1, 0, 10, 10, 1, //
  8, 0, 65, 0, 253, 15, 253, 98, 11,
];
const _exceptionsProbe = [
  0, 97, 115, 109, 1, 0, 0, 0, 1, 4, 1, 96, 0, 0, 3, 2, 1, 0, 13, 3, 1, 0, 0, //
  10, 9, 1, 7, 0, 6, 64, 7, 0, 11, 11,
];

/// A message from the worker; which fields it has depends on [type].
extension type _Reply._(JSObject _) implements JSObject {
  external String get type;
  external int? get id;
  external int get rate;
  external int get channels;

  /// The track's length in 'opened', the segment's in 'segment'.
  external double get frames;
  external double get first;
  external JSArrayBuffer? get init;
  external JSArrayBuffer? get bytes;
  external String? get kind;
  external String? get message;
}

class DsdMediaSource {
  /// Whether this browser can play DSD this way.
  static final bool supported = _probe();

  static bool _probe() {
    try {
      if (!globalContext.has('MediaSource') ||
          !globalContext.has('Worker') ||
          !globalContext.has('WebAssembly')) {
        return false;
      }
      final wasm = globalContext['WebAssembly'] as JSObject;
      bool validates(List<int> module) => wasm
          .callMethod<JSBoolean>(
            'validate'.toJS,
            Uint8List.fromList(module).toJS,
          )
          .toDart;
      return web.MediaSource.isTypeSupported(_mp4Flac) &&
          validates(_simdProbe) &&
          validates(_exceptionsProbe);
    } catch (_) {
      return false;
    }
  }

  /// Starts loading [uri] into [_element], from [startMs] on. [onFailed]
  /// hears once why it cannot play; a decode error in the element itself
  /// arrives as the element's own. Throws, leaving nothing behind and the
  /// element untouched, when the conversion cannot start at all.
  DsdMediaSource(
    this._element, {
    required String uri,
    required int startMs,
    required this.onFailed,
  }) {
    try {
      // The worker would resolve a relative address against its own.
      final url = web.URL(uri, web.document.baseURI).href;
      _source = web.MediaSource();
      final objectUrl = _objectUrl = web.URL.createObjectURL(_source);
      _on(_source, 'sourceopen', (_) {
        if (!_sourceOpen.isCompleted) _sourceOpen.complete();
      });
      final worker = _worker = web.Worker('dsd/dsd_worker.js'.toJS);
      worker.onmessage = ((web.MessageEvent event) {
        _receive(event.data as _Reply);
      }).toJS;
      worker.onerror = ((web.Event _) {
        _fail(BackendErrorKind.internal, 'the DSD converter could not start');
      }).toJS;
      worker.postMessage({'type': 'open', 'url': url}.jsify());
      _on(_element, 'seeking', (_) => _seeking());
      _element.src = objectUrl;
    } catch (_) {
      dispose();
      rethrow;
    }
    _start(startMs);
  }

  final void Function(BackendErrorKind kind, String message) onFailed;
  final web.HTMLAudioElement _element;
  late final web.MediaSource _source;
  web.Worker? _worker;
  String? _objectUrl;
  final _sourceOpen = Completer<void>();
  final _opened = Completer<_Reply>();
  final _replies = <int, Completer<_Reply>>{};
  final _listeners = <(web.EventTarget, String, JSFunction)>[];
  web.SourceBuffer? _buffer;
  Future<void> _operations = Future.value();
  int _requests = 0;
  int _rate = 0;
  int _frames = 0;
  double _aheadSeconds = 0;

  /// Bumped by each seek that needs new audio, so the old fetch stops.
  int _run = 0;

  /// Clears of the whole buffer still queued: what it holds is about to go.
  int _clearing = 0;

  /// The frame the next segment starts at.
  int _nextFrame = 0;
  bool _closed = false;
  bool _failed = false;

  void _on(web.EventTarget target, String type, void Function(web.Event) fn) {
    final js = fn.toJS;
    target.addEventListener(type, js);
    _listeners.add((target, type, js));
  }

  Future<void> _start(int startMs) async {
    final _Reply opened;
    try {
      opened = await _opened.future;
      await _sourceOpen.future;
    } catch (_) {
      return; // _fail has said why
    }
    if (_closed) return;
    try {
      _rate = opened.rate;
      _frames = opened.frames.toInt();
      _aheadSeconds = math.min(15, _aheadBytes / (_rate * opened.channels * 3));
      // Before the first buffer, so loadedmetadata reports the length.
      _source.duration = _frames / _rate;
      _buffer = _source.addSourceBuffer(_mp4Flac);
      await _operate((buffer) => buffer.appendBuffer(opened.init!));
    } catch (e) {
      _fail(BackendErrorKind.decode, 'the browser refused the converted audio');
      return;
    }
    // A seek during the append has already started from its own target.
    if (_run == 0) _restart(startMs * _rate ~/ 1000, clear: false);
  }

  void _receive(_Reply reply) {
    if (_closed) return;
    final id = reply.id;
    if (reply.type == 'opened') {
      if (!_opened.isCompleted) _opened.complete(reply);
    } else if (id != null) {
      _replies.remove(id)?.complete(reply);
    } else if (reply.type == 'failed') {
      _fail(_kindOf(reply), reply.message ?? 'the DSD file cannot play');
    }
  }

  Future<_Reply> _request(int? from) {
    final id = ++_requests;
    final reply = _replies[id] = Completer<_Reply>();
    _worker?.postMessage({'type': 'next', 'id': id, 'from': from}.jsify());
    return reply.future;
  }

  void _seeking() {
    if (_buffer == null || _rate == 0) return;
    final frame = (_element.currentTime * _rate).floor();
    if (!_covered(frame)) _restart(frame, clear: true);
  }

  /// Whether [frame] is buffered and staying, or in the segment that comes
  /// next.
  bool _covered(int frame) {
    if (_clearing == 0) {
      final at = frame / _rate;
      final ranges = _buffer!.buffered;
      for (var i = 0; i < ranges.length; i++) {
        if (at >= ranges.start(i) && at < ranges.end(i)) return true;
      }
    }
    return frame >= _nextFrame && frame < _nextFrame + _segmentFrames;
  }

  void _restart(int frame, {required bool clear}) {
    final run = ++_run;
    _nextFrame = math.min(frame, _frames) ~/ _blockFrames * _blockFrames;
    if (!clear) {
      _pump(run);
      return;
    }
    _clearing++;
    _operate((buffer) => buffer.remove(0, double.infinity))
        .then((_) {}, onError: (_) {})
        .then((_) {
          _clearing--;
          return _pump(run);
        });
  }

  Future<void> _pump(int run) async {
    int? from = _nextFrame;
    while (run == _run && !_closed) {
      final ahead = _nextFrame / _rate - _element.currentTime;
      if (from == null && ahead > _aheadSeconds) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        continue;
      }
      final reply = await _request(from);
      from = null;
      if (run != _run || _closed) return;
      switch (reply.type) {
        case 'segment':
          if (!await _append(reply.bytes!, run)) return;
          // A seek meanwhile has moved _nextFrame for the run it started.
          if (run != _run || _closed) return;
          _nextFrame = (reply.first + reply.frames).toInt();
          await _dropPlayed();
        case 'end':
          await _operations;
          if (run == _run && !_closed && _source.readyState == 'open') {
            _source.endOfStream();
          }
          return;
        default:
          _fail(_kindOf(reply), reply.message ?? 'DSD conversion failed');
          return;
      }
    }
  }

  /// Appends [bytes], making room when the browser has none. @return false
  /// once the segment no longer matters or cannot go in.
  Future<bool> _append(JSArrayBuffer bytes, int run) async {
    for (var attempt = 0; ; attempt++) {
      try {
        await _operate((buffer) => buffer.appendBuffer(bytes));
        return true;
      } catch (e) {
        if (run != _run || _closed) return false;
        if (attempt == 3) {
          _fail(BackendErrorKind.internal, 'no room for the audio: $e');
          return false;
        }
        await _dropPlayed();
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  Future<void> _dropPlayed() async {
    final ranges = _buffer?.buffered;
    final until = _element.currentTime - _keptSeconds;
    if (ranges == null || ranges.length == 0) return;
    if (ranges.start(0) >= until - _keptSeconds) return;
    try {
      await _operate((buffer) => buffer.remove(0, until));
    } catch (_) {
      // The next append tells whether room is short.
    }
  }

  /// Runs [action] once every earlier one has finished, completing when the
  /// buffer has taken it in.
  Future<void> _operate(void Function(web.SourceBuffer buffer) action) {
    final done = _operations.then((_) => _once(action));
    _operations = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<void> _once(void Function(web.SourceBuffer buffer) action) {
    final buffer = _buffer;
    if (buffer == null || _closed) return Future.value();
    final done = Completer<void>();
    late final JSFunction ended;
    ended = ((web.Event _) {
      buffer.removeEventListener('updateend', ended);
      if (!done.isCompleted) done.complete();
    }).toJS;
    buffer.addEventListener('updateend', ended);
    try {
      action(buffer);
    } catch (e) {
      buffer.removeEventListener('updateend', ended);
      done.completeError(e);
    }
    return done.future;
  }

  static BackendErrorKind _kindOf(_Reply reply) => reply.kind == 'network'
      ? BackendErrorKind.network
      : BackendErrorKind.decode;

  void _fail(BackendErrorKind kind, String message) {
    if (_closed || _failed) return;
    _failed = true;
    if (!_opened.isCompleted) _opened.completeError(StateError(message));
    onFailed(kind, message);
  }

  /// Stops the conversion; the caller resets the element.
  void dispose() {
    if (_closed) return;
    _closed = true;
    _run++;
    _worker?.terminate();
    for (final (target, type, fn) in _listeners) {
      target.removeEventListener(type, fn);
    }
    _listeners.clear();
    // A pump awaiting one of these is dropped with them.
    _replies.clear();
    final objectUrl = _objectUrl;
    if (objectUrl != null) web.URL.revokeObjectURL(objectUrl);
  }
}
