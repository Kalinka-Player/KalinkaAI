import 'dart:async';
import 'dart:collection';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:web/web.dart' as web;

import 'renderer_backend.dart';

/// Where playback has reached on the output device, in Web Audio seconds.
double outputTime(web.AudioContext context) {
  final latency = context.has('outputLatency') ? context.outputLatency : 0.0;
  return context.currentTime - (latency.isFinite ? latency : 0);
}

extension type _Samples._(JSObject _) implements JSObject {
  external factory _Samples({
    required int rate,
    required JSFloat32Array left,
    required JSFloat32Array right,
    required bool reset,
    required bool spectrum,
  });
}

extension type _Readings(JSObject _) implements JSObject {
  external int get windowUs;
  external JSFloat32Array get peak;
  external JSFloat32Array get rms;
  external JSUint8Array get spectrum;
}

typedef _Block = ({web.AudioBuffer buffer, double startTime, int skip});

/// Sends the worker only the PCM coming due, including across gapless joins.
/// A block may be heard after its source node has fired 'ended'.
class ScheduledMeter {
  ScheduledMeter(
    this._context, {
    required this.spectrum,
    required this.generation,
    required this.emit,
    required this.onError,
  }) : _nextTime = outputTime(_context) {
    _worker.onerror = ((web.Event _) => _fail()).toJS;
    _worker.onmessage = ((web.MessageEvent event) {
      if (!_timer.isActive) return;
      _busy = false;
      if (_reset ||
          _context.state != 'running' ||
          outputTime(_context) - _sentAt > _backlog) {
        return;
      }
      final batches = event.data as JSArray<_Readings>;
      for (final batch in batches.toDart) {
        emit(
          BackendLevels(
            generation(),
            windowUs: batch.windowUs,
            peak: batch.peak.toDart,
            rms: batch.rms.toDart,
            spectrum: batch.spectrum.toDart,
          ),
        );
      }
    }).toJS;
    _timer = Timer.periodic(
      const Duration(milliseconds: 40),
      (_) => _measure(),
    );
    // Let the scheduler supply its existing buffers, then catch the attack
    // even on a continuous stream that starts just 16 ms ahead.
    scheduleMicrotask(_measure);
  }

  static const _lead = 0.050;
  static const _backlog = 0.200;

  final web.AudioContext _context;
  final bool spectrum;
  final int Function() generation;
  final void Function(BackendLevels) emit;
  final void Function() onError;
  final _worker = web.Worker('cue/meter.js'.toJS);
  final _blocks = Queue<_Block>();
  late final Timer _timer;
  bool _busy = false;
  bool _reset = false;
  double _sentAt = 0;
  double _nextTime;

  void add(web.AudioBuffer buffer, double startTime, int skip) {
    // Bound retained buffers even if a background tab's timer is throttled.
    if (_blocks.length == 32) _blocks.removeFirst();
    _blocks.add((buffer: buffer, startTime: startTime, skip: skip));
  }

  /// Withdraw a queued track without replaying the lead of the current one.
  void cancelFrom(double boundary) {
    _blocks.removeWhere((block) => block.startTime >= boundary);
    if (_nextTime > boundary) {
      // The worker already received some of the withdrawn PCM.
      _nextTime = boundary;
      _reset = true;
    }
  }

  void _measure() {
    if (!_timer.isActive || _busy || _blocks.isEmpty) return;
    try {
      if (_context.state == 'running') _tick();
    } catch (_) {
      _fail();
    }
  }

  void _tick() {
    final now = outputTime(_context);
    final samples = <_Samples>[];
    while (_blocks.isNotEmpty) {
      final (:buffer, :startTime, :skip) = _blocks.first;
      final rate = buffer.sampleRate.round();
      final until = math.min(
        buffer.length,
        skip + ((now + _lead - startTime) * rate).floor(),
      );
      if (until <= skip) break;
      final stale = _nextTime < now - _backlog;
      final from = stale ? now : _nextTime;
      final start =
          skip + math.max<int>(0, ((from - startTime) * rate).round());
      if (start < until) {
        JSFloat32Array channel(int index) {
          final data = JSFloat32Array.withLength(until - start);
          buffer.copyFromChannel(data, index, start);
          return data;
        }

        final left = channel(0);
        samples.add(
          _Samples(
            rate: rate,
            left: left,
            right: buffer.numberOfChannels > 1 ? channel(1) : left,
            reset: _reset || stale || startTime - from > 1 / rate,
            spectrum: spectrum,
          ),
        );
        _reset = false;
        _nextTime = startTime + (until - skip) / rate;
      }
      if (until < buffer.length) break;
      _blocks.removeFirst();
    }
    if (samples.isEmpty) return;
    _busy = true;
    _sentAt = now;
    _worker.postMessage(samples.toJS);
  }

  void _fail() {
    if (_timer.isActive) onError();
  }

  void dispose() {
    _timer.cancel();
    _worker.terminate();
    _blocks.clear();
  }
}
