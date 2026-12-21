/// Web Audio playback for bounded sources. A queued source can already have
/// nodes on the audio clock when the UI learns that the old one ended.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:web/web.dart' as web;

import 'dsd_media_type.dart';
import 'renderer_backend.dart';

extension type _Chunk(JSObject _) implements JSObject {
  external JSArray<JSFloat32Array> get planes;
  external int get sampleRate;
  external double get frames;
  external double get offset;
  external bool get last;
  external bool? get ended;
  external String? get live;
  external String? get error;
  external bool? get network;
}

class ScheduledAudio {
  ScheduledAudio(
    this.device,
    this.emit,
    this.onLive,
    this.dsdOptions,
    this._volume,
  );

  final web.AudioContext device;
  final void Function(BackendEvent) emit;
  final void Function(String, int) onLive;
  final Map<String, String> Function() dsdOptions;

  static bool get supported =>
      globalContext.has('Worker') &&
      globalContext.has('WebAssembly') &&
      globalContext.has('AudioBuffer');

  web.AudioContext? _context;
  web.GainNode? _gain;
  double _volume;
  int _generation = 0;
  _Track? _current;
  _Track? _next;
  bool _paused = false;
  bool _playing = false;

  bool get isPaused => _paused;

  int get positionMs {
    final track = _current;
    if (track == null) return 0;
    final origin = track.origin;
    if (origin == null) return track.item.startOffsetMs;
    final position = (_context!.currentTime - origin) * track.rate;
    return (position.clamp(track.offset, track.until) * 1000 / track.rate)
        .round();
  }

  void play(PlaybackItem item, int generation, {required bool advance}) {
    _generation = generation;
    _current?.dispose();
    _playing = false;
    if (advance && _next?.item == item) {
      final track = _current = _next!;
      _next = null;
      _pump(track);
      return;
    }
    _next?.dispose();
    _next = null;
    _current = _load(item);
  }

  void prepareNext(PlaybackItem? item) {
    if (_next?.item == item) return;
    _next?.dispose();
    _next = item == null ? null : _load(item);
  }

  // A change must also reach an already buffered successor. Leave the
  // current track on its original settings until a seek or another play.
  void refreshQueuedDsd() {
    final next = _next;
    if (next == null || !isDsdMediaType(next.item.mimeType)) return;
    next.dispose();
    _next = _load(next.item);
  }

  _Track _load(PlaybackItem item) {
    final track = _Track(item);
    // Don't call the engine during play() or before the owner holds this track.
    scheduleMicrotask(() {
      if (!track.disposed) track.load(device, dsdOptions, () => _pump(track));
    });
    return track;
  }

  void _open(int rate) {
    // Match the source clock so resampling to the physical device happens
    // once, downstream of every join (including joins between decode blocks).
    late final web.AudioContext context;
    try {
      context = web.AudioContext(web.AudioContextOptions(sampleRate: rate));
    } catch (_) {
      // Some output devices only allow the default rate.
      context = web.AudioContext();
    }
    _context = context;
    _gain = context.createGain()..connect(context.destination);
    setVolume(_volume);
    context.onstatechange = ((web.Event _) {
      if (context.state == 'running' && _current != null) _pump(_current!);
    }).toJS;
    unawaited(_setSuspended(_paused));
  }

  // A pending resume can reject on close, e.g. if autoplay was blocked
  // and a new track displaced the one waiting for user interaction.
  Future<void> _setSuspended(bool suspend) async {
    final context = _context;
    if (context == null) return;
    try {
      await (suspend ? context.suspend() : context.resume()).toDart;
    } catch (error) {
      if (_context == context && _current != null && !_current!.reportedEnd) {
        emit(
          BackendFailed(
            _generation,
            BackendErrorKind.internal,
            'Web Audio: $error',
          ),
        );
      }
    }
  }

  void _pump(_Track track) {
    if (track.disposed) return;
    final active = track == _current;
    if (track.liveUri case final url?) {
      if (active) onLive(url, _generation);
      return;
    }
    if (track.failure case final message?) {
      if (active) emit(BackendFailed(_generation, track.kind, message));
      return;
    }
    if (track.complete && track.pending.isEmpty && track.scheduled.isEmpty) {
      if (active && !track.reportedEnd) {
        track.reportedEnd = true;
        if (_next == null) unawaited(_setSuspended(true));
        emit(BackendEnded(_generation));
      }
      return;
    }
    try {
      if (active && track.rate != 0 && !track.reportedFormat) {
        // Give the decoder one block of reserve before starting a new
        // clock. A queued successor already has a deadline on that clock.
        if (_context == null && !track.complete && track.pending.length < 2) {
          track.pull();
          return;
        }
        if (_context == null) _open(track.rate);
        track.reportedFormat = true;
        emit(
          BackendDeviceFormat(
            _generation,
            sampleRateHz: device.sampleRate.round(),
            channels: device.destination.channelCount,
            bitsPerSample: 32,
            sampleFormat: 'FLOAT32',
          ),
        );
      }
      // Some formats only have an estimate until the final packet.
      if (active &&
          track.rate > 0 &&
          track.frames > 0 &&
          track.reportedFrames != track.frames) {
        track.reportedFrames = track.frames;
        emit(
          BackendDuration(
            _generation,
            durationMs: (track.frames * 1000 / track.rate).round(),
          ),
        );
      }
      // Wait for the exact time of the outgoing track's last frame.
      final boundary = active ? null : _current?.endTime;
      if (active || boundary != null) {
        while (track.pending.isNotEmpty && !_paused) {
          _schedule(track, track.pending.removeFirst(), boundary);
        }
      }
      if (active) {
        if (_paused && track.rate != 0) {
          emit(BackendPaused(_generation));
        } else if (!_paused &&
            track.scheduled.isNotEmpty &&
            !_playing &&
            _context?.state == 'running') {
          _playing = true;
          emit(BackendPlaying(_generation));
        } else if (_playing && track.scheduled.isEmpty && !track.complete) {
          _playing = false;
          emit(BackendStalled(_generation));
        }
        if (track.endTime != null && _next != null) _pump(_next!);
      }
      // Bound queued PCM even when paused or when the tab stops getting
      // callbacks. The worker decodes only one block per request.
      if (!track.complete &&
          track.pending.length + track.scheduled.length < 8) {
        track.pull();
      }
    } catch (error) {
      track.failure = error.toString();
      _pump(track);
    }
  }

  void _schedule(_Track track, web.AudioBuffer buffer, double? boundary) {
    final context = _context!;
    final now = context.currentTime;
    final rate = track.rate;
    final first = track.until;
    var when = track.origin == null ? boundary : track.origin! + first / rate;
    if (when == null || when < now) {
      when = ((now + 0.04) * context.sampleRate).ceil() / context.sampleRate;
      track.origin = when - first / rate;
    }
    // Keep one origin for all blocks to avoid cumulative rounding error.
    track.origin ??= when - first / rate;
    final node = context.createBufferSource()
      ..buffer = buffer
      ..connect(_gain!);
    track.scheduled.add(node);
    node.onended = ((web.Event _) {
      if (track.disposed) return;
      node.disconnect();
      track.scheduled.remove(node);
      _pump(track);
    }).toJS;
    // Only complete, browser-decoded files need an offset here. The worker
    // has already sought and clipped its own output in source frames.
    final skip = track.whole ? track.offset : 0;
    node.start(
      (when * context.sampleRate).round() / context.sampleRate,
      skip / rate,
    );
    track.until += buffer.length - skip;
  }

  void pause() {
    _paused = true;
    _playing = false;
    unawaited(_setSuspended(true));
  }

  void resume() {
    _paused = false;
    unawaited(_setSuspended(false));
    if (_current != null) _pump(_current!);
  }

  void seek(int positionMs) {
    final item = _current!.item;
    final following = _next?.item;
    play(
      (
        uri: item.uri,
        mimeType: item.mimeType,
        range: item.range,
        startOffsetMs: math.max(0, positionMs),
      ),
      _generation,
      advance: false,
    );
    prepareNext(following);
  }

  void setVolume(double value) {
    _volume = value;
    _gain?.gain.value = value;
  }

  void dispose() {
    _current?.dispose();
    _next?.dispose();
    _current = _next = null;
    _context?.onstatechange = null;
    _context?.close();
    _context = null;
  }
}

class _Track {
  _Track(this.item);
  final PlaybackItem item;
  final pending = Queue<web.AudioBuffer>();
  final scheduled = <web.AudioBufferSourceNode>{};
  web.Worker? worker;
  int rate = 0, frames = 0, offset = 0, until = 0;
  bool complete = false, disposed = false, requested = false;
  bool reportedFormat = false, reportedEnd = false, whole = false;
  int reportedFrames = 0;
  String? liveUri;
  String? failure;
  BackendErrorKind kind = BackendErrorKind.decode;
  double? origin;

  double? get endTime => complete && pending.isEmpty && origin != null
      ? origin! + until / rate
      : null;

  void load(
    web.AudioContext device,
    Map<String, String> Function() dsdOptions,
    void Function() ready,
  ) {
    try {
      if (item.range != null &&
          item.mimeType != 'audio/flac' &&
          item.mimeType != 'audio/wav') {
        throw StateError('This format does not support track frame ranges');
      }
      final dsd = isDsdMediaType(item.mimeType);
      // Data URLs already contain a complete in-memory file.
      if (!dsd && item.range == null && item.uri.startsWith('data:')) {
        unawaited(_decodeInline(device, ready));
        return;
      }
      final decoder = worker = web.Worker(
        (dsd ? 'dsd/dsd_worker.js' : 'cue/worker.js').toJS,
      );
      decoder.onerror = ((web.Event _) {
        failure = 'The browser audio decoder could not start';
        ready();
      }).toJS;
      decoder.onmessage = ((web.MessageEvent event) {
        if (disposed) return;
        final chunk = _Chunk(event.data as JSObject);
        requested = false;
        try {
          if (chunk.live != null) {
            if (item.range != null) throw StateError('A disc cannot be live');
            liveUri = chunk.live;
          } else if (chunk.error != null) {
            failure = chunk.error;
            if (chunk.network == true) kind = BackendErrorKind.network;
          } else if (chunk.ended == true) {
            if (!dsd) frames = chunk.frames.toInt();
            complete = true;
          } else {
            if (rate == 0) {
              rate = chunk.sampleRate;
              until = offset = chunk.offset.toInt();
            }
            frames = chunk.frames.toInt();
            final planes = chunk.planes.toDart;
            final buffer = web.AudioBuffer(
              web.AudioBufferOptions(
                numberOfChannels: planes.length,
                length: planes.first.toDart.length,
                sampleRate: rate,
              ),
            );
            for (int i = 0; i < planes.length; i++) {
              buffer.copyToChannel(planes[i], i);
            }
            pending.add(buffer);
            complete = chunk.last;
          }
        } catch (error) {
          failure = error.toString();
        }
        ready();
      }).toJS;
      requested = true;
      decoder.postMessage(
        {
          'type': 'open',
          if (dsd) 'pcm': true,
          if (dsd) 'settings': dsdOptions(),
          (dsd ? 'url' : 'uri'): web.URL(item.uri, web.document.baseURI).href,
          'format': item.mimeType,
          'rate': item.range?.rate,
          'start': item.range?.start,
          'end': item.range?.end,
          'offsetMs': item.startOffsetMs,
        }.jsify(),
      );
    } catch (error) {
      failure = error.toString();
      ready();
    }
  }

  Future<void> _decodeInline(
    web.AudioContext device,
    void Function() ready,
  ) async {
    try {
      final response = await web.window.fetch(item.uri.toJS).toDart;
      final data = await response.arrayBuffer().toDart;
      if (disposed) return;
      final buffer = await device.decodeAudioData(data).toDart;
      if (disposed) return;
      if (buffer.length == 0) throw StateError('No audio samples');
      whole = complete = true;
      frames = buffer.length;
      rate = buffer.sampleRate.round();
      until = offset = (item.startOffsetMs * rate ~/ 1000).clamp(0, frames);
      if (offset < frames) pending.add(buffer);
    } catch (error) {
      failure = error.toString();
    } finally {
      if (!disposed) ready();
    }
  }

  void pull() {
    if (requested || worker == null) return;
    requested = true;
    worker!.postMessage('next'.toJS);
  }

  void dispose() {
    disposed = true;
    worker?.terminate();
    for (final node in scheduled) {
      node.onended = null;
      node.stop();
      node.disconnect();
    }
    scheduled.clear();
    pending.clear();
  }
}
