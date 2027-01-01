/// Web Audio playback for bounded sources. A queued source can already have
/// nodes on the audio clock when the UI learns that the old one ended.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:web/web.dart' as web;

import 'renderer_backend.dart';
import 'scheduled_meter.dart';

extension type _Chunk(JSObject _) implements JSObject {
  external JSArray<JSFloat32Array> get planes;
  external int get sampleRate;
  external int? get bitsPerSample;
  external double get frames;
  external double get offset;
  external bool get last;
  external String? get epoch;
  external bool? get ended;
  external String? get live;
  external String? get error;
  external bool? get network;
  external bool? get filled;
}

class ScheduledAudio {
  ScheduledAudio(
    this.device,
    this.emit,
    this.onLive,
    this._volume, {
    required this.onMeterError,
  });

  final web.AudioContext device;
  final void Function(BackendEvent) emit;
  final void Function(String, int) onLive;
  final void Function() onMeterError;

  static bool get supported =>
      globalContext.has('Worker') &&
      globalContext.has('WebAssembly') &&
      globalContext.has('AudioBuffer');

  web.AudioContext? _context;
  web.GainNode? _gain;
  int? _sourceRate;
  double _volume;
  int _generation = 0;
  _Track? _current;
  _Track? _next;
  bool _paused = false;
  bool _playing = false;
  MeterMode _meterMode = MeterMode.off;
  ScheduledMeter? _meter;

  void setMeterMode(MeterMode mode) {
    if (_meterMode == mode) return;
    _meterMode = mode;
    _stopMeter();
    _startMeter();
  }

  void _stopMeter() {
    _meter?.dispose();
    _meter = null;
  }

  void _startMeter() {
    if (_meterMode == MeterMode.off || !_playing || _meter != null) return;
    try {
      final meter = _meter = ScheduledMeter(
        _context!,
        spectrum: _meterMode == MeterMode.spectrum,
        generation: () => _generation,
        emit: emit,
        onError: onMeterError,
      );
      // A listener can arrive after the whole track has been scheduled.
      for (final track in [_current, _next].nonNulls) {
        for (final entry in track.scheduled.entries) {
          meter.add(entry.key.buffer!, entry.value, track.skip);
        }
      }
    } catch (_) {
      onMeterError();
    }
  }

  bool get isPaused => _paused;

  ({int frame, int queued})? get playout {
    final track = _current;
    final context = _context;
    if (track == null || track.origin == null || context == null) return null;
    final now = outputTime(context);
    final frame = ((now - track.origin!) * track.rate).floor().clamp(
      track.offset,
      track.until,
    );
    return (frame: frame, queued: track.until - frame);
  }

  int get positionMs {
    final track = _current;
    if (track == null) return 0;
    final origin = track.origin;
    if (origin == null) return track.item.startOffsetMs;
    if (track.music) return playout!.frame * 1000 ~/ track.rate;
    final position = (_context!.currentTime - origin) * track.rate;
    return (position.clamp(track.offset, track.until) * 1000 / track.rate)
        .round();
  }

  void play(PlaybackItem item, int generation, {required bool advance}) {
    _generation = generation;
    final old = _current;
    final music = isMusicStream(item.mimeType, item.uri);
    web.Worker? reader;
    final prepared = _next?.item == item && (advance || music);
    if (!prepared || !advance) _stopMeter();
    if (!prepared && !advance && music && old?.music == true) {
      reader = old!.worker;
      old.worker = null;
    }
    old?.dispose();
    _playing = false;
    if (prepared) {
      final track = _current = _next!;
      if (!advance) track.unschedule();
      _next = null;
      _pump(track);
      return;
    }
    _next?.dispose();
    _next = null;
    _current = _load(item, reader);
    if (music &&
        (_paused ||
            old?.reportedEnd == true ||
            _context?.state == 'suspended')) {
      resume();
    }
  }

  void prepareNext(PlaybackItem? item) {
    if (_next?.item == item) return;
    final boundary = _current?.endTime;
    if (_next != null && boundary != null) _meter?.cancelFrom(boundary);
    _next?.dispose();
    _next = item == null ? null : _load(item);
  }

  _Track _load(PlaybackItem item, [web.Worker? reader]) {
    final track = _Track(item)..worker = reader;
    // Don't call the engine during play() or before the owner holds this track.
    scheduleMicrotask(() {
      if (track.disposed) return;
      track.load(device, () => _pump(track));
      if (_paused) track.hold(true);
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
    _sourceRate = rate;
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
        _playing = false;
        if (_next == null) {
          _stopMeter();
          unawaited(_setSuspended(true));
        }
        emit(BackendEnded(_generation));
      }
      return;
    }
    // On a slow network a queued track would hold up the playing one.
    _current?.readAhead();
    if (_current?.hasReadAhead ?? false) _next?.readAhead();
    try {
      if (active && track.rate != 0 && !track.reportedFormat) {
        if (track.music &&
            track.origin == null &&
            _context != null &&
            _sourceRate != track.rate) {
          _closeClock();
        }
        if (_context == null && !track.complete && track.pending.length < 2) {
          track.pull();
          return;
        }
        if (_context == null) _open(track.rate);
        track.reportedFormat = true;
        emit(
          BackendDeviceFormat(
            _generation,
            decoded: track.channels == 0
                ? null
                : (
                    rate: track.rate,
                    channels: track.channels,
                    depth: track.depth,
                  ),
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
          _startMeter();
        } else if (_playing && track.scheduled.isEmpty && !track.complete) {
          _playing = false;
          _stopMeter();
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
    final node = context.createBufferSource()
      ..buffer = buffer
      ..connect(_gain!);
    final now = context.currentTime;
    final rate = track.rate;
    final first = track.until;
    var when = track.origin == null ? boundary : track.origin! + first / rate;
    if (when == null || when < now) {
      final lead = track.music && track.origin == null ? 0.016 : 0.04;
      when = ((now + lead) * context.sampleRate).ceil() / context.sampleRate;
      track.origin = when - first / rate;
    }
    // Keep one origin for all blocks to avoid cumulative rounding error.
    track.origin ??= when - first / rate;
    track.scheduled[node] = when;
    node.onended = ((web.Event _) {
      if (track.disposed) return;
      node.disconnect();
      track.scheduled.remove(node);
      _pump(track);
    }).toJS;
    // Only complete, browser-decoded files need an offset here. The worker
    // has already sought and clipped its own output in source frames.
    final skip = track.skip;
    node.start(
      (when * context.sampleRate).round() / context.sampleRate,
      skip / rate,
    );
    track.until += buffer.length - skip;
    _meter?.add(buffer, when, skip);
  }

  void pause() {
    _stopMeter();
    _current?.hold(true);
    _paused = true;
    _playing = false;
    unawaited(_setSuspended(true));
  }

  void resume() {
    _current?.hold(false);
    _paused = false;
    unawaited(_setSuspended(false));
    if (_current != null) _pump(_current!);
  }

  void seek(int positionMs) {
    final item = _current!.item;
    final following = _next;
    _next = null;
    following?.unschedule();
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
    _next = following;
  }

  void setVolume(double value) {
    _volume = value;
    _gain?.gain.value = value;
  }

  void dispose() {
    _current?.dispose();
    _next?.dispose();
    _current = _next = null;
    _closeClock();
  }

  void _closeClock() {
    _stopMeter();
    _context?.onstatechange = null;
    _context?.close();
    _context = null;
  }
}

class _Track {
  _Track(this.item);
  final PlaybackItem item;
  late final music = isMusicStream(item.mimeType, item.uri);
  final pending = Queue<web.AudioBuffer>();
  final scheduled = <web.AudioBufferSourceNode, double>{};
  int get skip => whole ? offset : 0;
  web.Worker? worker;
  int channels = 0, depth = 0;
  int rate = 0, frames = 0, offset = 0, until = 0;
  bool complete = false, disposed = false, requested = true;
  bool reportedFormat = false, reportedEnd = false, whole = false;
  bool _readsAhead = false, _filled = false;
  int reportedFrames = 0;
  String? liveUri;
  String? failure;
  BackendErrorKind kind = BackendErrorKind.decode;
  double? origin;

  double? get endTime => complete && pending.isEmpty && origin != null
      ? origin! + until / rate
      : null;

  void load(web.AudioContext device, void Function() ready) {
    try {
      if (item.range != null &&
          item.mimeType != 'audio/flac' &&
          item.mimeType != 'audio/wav') {
        throw StateError('This format does not support track frame ranges');
      }
      // Data URLs already contain a complete in-memory file.
      if (item.range == null && item.uri.startsWith('data:')) {
        unawaited(_decodeInline(device, ready));
        return;
      }
      final epoch = music ? Uri.parse(item.uri).queryParameters['epoch'] : null;
      final decoder = worker ??= web.Worker('cue/worker.js'.toJS);
      decoder.onerror = ((web.Event _) {
        failure = 'The browser audio decoder could not start';
        ready();
      }).toJS;
      decoder.onmessage = ((web.MessageEvent event) {
        if (disposed) return;
        final chunk = _Chunk(event.data as JSObject);
        // A cancelled fetch may already have posted a block to the event queue.
        if (chunk.epoch != epoch) return;
        if (chunk.filled == true) {
          _filled = true;
          ready();
          return;
        }
        requested = false;
        try {
          if (chunk.live != null) {
            if (item.range != null) throw StateError('A disc cannot be live');
            liveUri = chunk.live;
          } else if (chunk.error != null) {
            failure = chunk.error;
            if (chunk.network == true) kind = BackendErrorKind.network;
          } else if (chunk.ended == true) {
            frames = chunk.frames.toInt();
            complete = true;
          } else {
            if (rate == 0) {
              rate = chunk.sampleRate;
              channels = chunk.planes.toDart.length;
              depth = chunk.bitsPerSample ?? 0;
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
      decoder.postMessage(
        {
          'type': 'open',
          'uri': web.URL(item.uri, web.document.baseURI).href,
          'format': item.mimeType,
          'music': music,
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

  void hold(bool paused) {
    if (music) worker?.postMessage((paused ? 'pause' : 'resume').toJS);
  }

  void pull() {
    if (requested || worker == null) return;
    requested = true;
    worker!.postMessage('next'.toJS);
  }

  /// Whether the worker holds all it is meant to, or needs no more.
  bool get hasReadAhead => _filled || complete;

  /// Has the worker download ahead of what [pull] asks it to decode.
  void readAhead() {
    if (music || _readsAhead || worker == null) return;
    _readsAhead = true;
    worker!.postMessage({'type': 'readAhead'}.jsify());
  }

  void unschedule() {
    for (final node in scheduled.keys.toList().reversed) {
      if (!disposed) pending.addFirst(node.buffer!);
      node.onended = null;
      node.stop();
      node.disconnect();
    }
    scheduled.clear();
    origin = null;
    until = offset;
  }

  void dispose() {
    disposed = true;
    worker?.terminate();
    unschedule();
    pending.clear();
  }
}
