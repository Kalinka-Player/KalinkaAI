// Browser entry point for test/gapless_smoke.py.
import 'dart:js_interop';

import 'package:kalinka/generated/kalinka/renderer/v1/renderer.pb.dart' as pb;
import 'package:kalinka/renderer/browser_settings.dart';
import 'package:kalinka/renderer/html_audio_backend.dart';
import 'package:kalinka/renderer/renderer_backend.dart';

@JS()
external void report(String failure);

@JS()
external set changeDsdRate(JSFunction callback);

void main() {
  final backend = HtmlAudioBackend();
  // Change settings after the last track is already scheduled. Only the
  // queued DSF must be prepared again, without moving its start time.
  changeDsdRate = (() {
    final result = backend.settings.update(
      pb.ConfigUpdate(
        settings: [
          pb.ConfigUpdate_Setting(path: BrowserSettings.rate, value: '1x'),
        ],
      ),
    );
    if (!result.outcomes.single.applied) report('Cannot set DSD rate');
  }).toJS;

  // Neither boundary is a decode block. The last two files exercise the
  // DSD converter on the same clock and include partial final blocks.
  final disc = Uri.base.resolve('disc.wav').toString();
  final dsd = Uri.base.resolve('tone.dsf').toString();
  final items = <PlaybackItem>[
    for (final (start, end) in [(137, 90001), (90001, 156211)])
      (
        uri: disc,
        mimeType: 'audio/wav',
        range: (start: start, end: end, rate: 88200),
        startOffsetMs: 0,
      ),
    for (var i = 0; i < 2; i++)
      (uri: dsd, mimeType: 'audio/x-dsf', range: null, startOffsetMs: 0),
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
