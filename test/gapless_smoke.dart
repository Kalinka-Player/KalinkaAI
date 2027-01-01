// Browser entry point for test/gapless_smoke.py.
import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:kalinka/renderer/html_audio_backend.dart';
import 'package:kalinka/renderer/renderer_backend.dart';
import 'package:kalinka/renderer/scheduled_meter.dart';
import 'package:web/web.dart' as web;

@JS()
external void report(String failure);

@JS()
external set probeSeek(JSFunction run);

@JS()
external set probeMeter(JSFunction run);

@JS()
external void resetSchedule();

Future<void> checkMeterClock() async {
  // The first callback can arrive after a short attack has already played.
  final clock =
      {'state': 'running', 'currentTime': 0.100, 'outputLatency': 0.100}.jsify()
          as web.AudioContext;
  final buffer = web.AudioBuffer(
    web.AudioBufferOptions(length: 4800, sampleRate: 48000),
  );
  final pcm = Float32List(4800)
    ..[0] = 1
    ..[120] = 0.75;
  buffer.copyToChannel(pcm.toJS, 0);
  var reply = Completer<BackendLevels>();
  final meter = ScheduledMeter(
    clock,
    spectrum: false,
    generation: () => 1,
    emit: (batch) => reply.complete(batch),
    onError: () => reply.completeError('Meter failed'),
  );
  try {
    const boundary = 0.016 + (4800 - 120) / 48000;
    meter.add(buffer, 0.016, 120);
    meter.add(buffer, boundary, 0);
    clock['currentTime'] = 0.140.toJS;
    final levels = await reply.future.timeout(const Duration(seconds: 2));
    // 40 ms played + 50 ms lead - 16 ms before the start = 7 full windows.
    if (levels.peak.length != 14 || levels.peak.first != 0.75) {
      throw StateError('Wrong clock, offset or lost attack: ${levels.peak}');
    }

    // Replacing the successor with silence preserves the current partial
    // window and must not repeat any of the 50 ms already measured ahead.
    reply = Completer<BackendLevels>();
    meter.cancelFrom(boundary);
    final silent = web.AudioBuffer(
      web.AudioBufferOptions(length: 4800, sampleRate: 48000),
    );
    meter.add(silent, boundary, 0);
    clock['currentTime'] = 0.190.toJS;
    final joined = await reply.future.timeout(const Duration(seconds: 2));
    if (joined.peak.length != 10 || joined.peak.any((v) => v != 0)) {
      throw StateError(
        'Wrong levels after replacing the queue: ${joined.peak}',
      );
    }
  } finally {
    meter.dispose();
  }
}

Future<void> seekBeforeJoin() async {
  final backend = HtmlAudioBackend();
  backend.setMeterMode(MeterMode.spectrum);
  final done = Completer<void>();
  var batches = 0;
  final item = (
    uri: Uri.base.resolve('once.pcm?epoch=9123456789').toString(),
    mimeType: 'application/vnd.kalinka.music-pcm',
    range: null,
    startOffsetMs: 0,
  );
  final subscription = backend.events.listen((event) {
    if (done.isCompleted) return;
    if (event is BackendFailed) done.completeError(event.message);
    if (event is BackendLevels) batches++;
    if (event is BackendEnded && event.generation == 1) {
      backend.play(
        uri: item.uri,
        mimeType: item.mimeType,
        startOffsetMs: 0,
        generation: 2,
        advance: true,
      );
    }
    if (event is BackendEnded && event.generation == 2) done.complete();
  });
  try {
    backend.play(
      uri: Uri.base.resolve('disc.wav').toString(),
      mimeType: 'audio/wav',
      startOffsetMs: 0,
      generation: 1,
    );
    backend.prepareNext(item);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    backend.pause();
    final paused = batches;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (batches != paused) throw StateError('Meter continued while paused');
    resetSchedule();
    backend.seek(0);
    backend.resume();
    await done.future.timeout(const Duration(seconds: 8));
    if (batches == paused) throw StateError('Meter did not resume after seek');
  } finally {
    await subscription.cancel();
    backend.dispose();
  }
}

void main() {
  probeMeter = (() => checkMeterClock().toJS).toJS;
  probeSeek = (() => seekBeforeJoin().toJS).toJS;
  final backend = HtmlAudioBackend()..setVolume(0);
  final measured = <int>{};
  var mode = MeterMode.off;
  // Neither boundary is a decode block. The last two are streams of unknown
  // length, as a transcoder sends them, and include partial final blocks.
  final disc = Uri.base.resolve('disc.wav').toString();
  final stream = Uri.base.resolve('stream.wav').toString();
  final items = <PlaybackItem>[
    for (final (start, end) in [(137, 90001), (90001, 156211)])
      (
        uri: disc,
        mimeType: 'audio/wav',
        range: (start: start, end: end, rate: 88200),
        startOffsetMs: 0,
      ),
    (
      uri: Uri.base.resolve('stream.pcm?epoch=9123456789').toString(),
      mimeType: 'application/vnd.kalinka.music-pcm',
      range: null,
      startOffsetMs: 0,
    ),
    for (var i = 0; i < 2; i++)
      (uri: stream, mimeType: 'audio/wav', range: null, startOffsetMs: 0),
  ];

  void play(int index) {
    final item = items[index];
    backend.play(
      uri: item.uri,
      mimeType: item.mimeType,
      startOffsetMs: item.startOffsetMs,
      generation: index + 1,
      range: item.range,
      advance: index > 0,
    );
    if (index + 1 < items.length) backend.prepareNext(items[index + 1]);
  }

  backend.events.listen((event) {
    if (event is BackendFailed) report(event.message);
    if (event is BackendLevels) {
      final bands = mode == MeterMode.spectrum ? 31 : 0;
      final windows = event.peak.length ~/ 2;
      if (mode == MeterMode.off ||
          event.windowUs != 10000 ||
          windows == 0 ||
          event.spectrum.length != windows * bands ||
          event.rms.length != windows * 2) {
        report('Incorrect meter batch for $mode');
        return;
      }
      for (var i = 0; i < windows * 2; i += 2) {
        if (event.peak[i] != event.peak[i + 1] ||
            event.rms[i] != event.rms[i + 1] ||
            event.peak[i] < event.rms[i] ||
            event.rms[i] <= 0) {
          report('Expected pre-volume mono levels in both channels');
          return;
        }
      }
      measured.add(event.generation);
    }
    if (event is BackendPlaying && event.generation == 1) {
      backend.setMeterMode(mode = MeterMode.levels);
    }
    if (event is BackendPlaying && event.generation == 2) {
      backend.setMeterMode(mode = MeterMode.spectrum);
    }
    if (event is BackendDeviceFormat &&
        event.generation <= items.length &&
        event.decoded != (rate: 88200, channels: 1, depth: 16)) {
      report(
        'Wrong source format for item ${event.generation}: ${event.decoded}',
      );
    }
    if (event is BackendPlaying && event.generation == items.length + 1) {
      if (backend.supportsMetering) {
        report('Live audio still advertises metering');
        return;
      }
      backend.stop();
      if (!backend.supportsMetering) {
        report('Metering unavailable after live playback');
        return;
      }
      backend.dispose();
      report('');
    }
    if (event is BackendEnded) {
      if (!measured.contains(event.generation)) {
        report('No levels during source ${event.generation}');
        return;
      }
      if (event.generation < items.length) {
        play(event.generation);
      } else {
        backend.play(
          uri: Uri.base.resolve('content/live').toString(),
          mimeType: 'audio/wav',
          startOffsetMs: 0,
          generation: items.length + 1,
        );
      }
    }
  });
  play(0);
}
