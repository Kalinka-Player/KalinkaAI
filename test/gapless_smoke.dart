// Browser entry point for test/gapless_smoke.py.
import 'dart:js_interop';

import 'package:kalinka/renderer/html_audio_backend.dart';
import 'package:kalinka/renderer/renderer_backend.dart';

@JS()
external void report(String failure);

void main() {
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
