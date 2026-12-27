// Browser entry point for test/gapless_smoke.py.
import 'dart:async';
import 'dart:js_interop';

import 'package:kalinka/renderer/html_audio_backend.dart';
import 'package:kalinka/renderer/renderer_backend.dart';

@JS()
external void report(String failure);

@JS()
external set probeSeek(JSFunction run);

@JS()
external void resetSchedule();

Future<void> seekBeforeJoin() async {
  final backend = HtmlAudioBackend();
  final done = Completer<void>();
  final item = (
    uri: Uri.base.resolve('once.pcm?epoch=9123456789').toString(),
    mimeType: 'application/vnd.kalinka.music-pcm',
    range: null,
    startOffsetMs: 0,
  );
  final subscription = backend.events.listen((event) {
    if (done.isCompleted) return;
    if (event is BackendFailed) done.completeError(event.message);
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
    resetSchedule();
    backend.seek(0);
    await done.future.timeout(const Duration(seconds: 8));
  } finally {
    await subscription.cancel();
    backend.dispose();
  }
}

void main() {
  probeSeek = (() => seekBeforeJoin().toJS).toJS;
  final backend = HtmlAudioBackend();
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
    if (event is BackendDeviceFormat &&
        event.generation <= items.length &&
        event.decoded != (rate: 88200, channels: 1, depth: 16)) {
      report(
        'Wrong source format for item ${event.generation}: ${event.decoded}',
      );
    }
    if (event is BackendPlaying && event.generation == items.length + 1) {
      backend.dispose();
      report('');
    }
    if (event is BackendEnded) {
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
