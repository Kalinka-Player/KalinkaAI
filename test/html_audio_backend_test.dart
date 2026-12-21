@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/generated/kalinka/renderer/v1/renderer.pb.dart' as pb;
import 'package:kalinka/renderer/browser_settings.dart';
import 'package:kalinka/renderer/html_audio_backend.dart';
import 'package:kalinka/renderer/renderer_backend.dart';
import 'package:web/web.dart' as web;

// Zero-length WAV used for interrupted-load tests.
const _silence =
    'data:audio/wav;base64,UklGRiQAAABXQVZFZm10IBAAAAABAAEAgD4AAAB9AAACABAAZGF0YQAAAAA=';

// Ten milliseconds of 8 kHz mono PCM silence.
const _finiteSilence =
    'data:audio/wav;base64,UklGRsQAAABXQVZFZm10IBAAAAABAAEAQB8AAIA+AAACABAAZGF0YaAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';

void main() {
  late HtmlAudioBackend backend;
  late List<BackendEvent> events;
  late StreamSubscription<BackendEvent> subscription;

  setUp(() {
    backend = HtmlAudioBackend();
    events = [];
    subscription = backend.events.listen(events.add);
  });

  tearDown(() async {
    await subscription.cancel();
    backend.dispose();
  });

  Future<List<BackendFailed>> failuresAfterSettling() async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return events.whereType<BackendFailed>().toList();
  }

  test('browser DSD conversion options persist across renderer sessions', () {
    const key = 'kalinka.renderer.dsd.v1';
    final storage = web.window.localStorage;
    final old = storage.getItem(key);
    addTearDown(() {
      if (old == null) {
        storage.removeItem(key);
      } else {
        storage.setItem(key, old);
      }
    });
    storage.setItem(key, '{invalid');
    final fields = backend.settings.snapshot().sections.single.fields;
    expect(fields.map((f) => f.value), ['2x', 'auto', 'safe']);
    final reply = backend.settings.update(
      pb.ConfigUpdate(
        settings: [
          pb.ConfigUpdate_Setting(path: BrowserSettings.rate, value: '1x'),
          pb.ConfigUpdate_Setting(path: BrowserSettings.filter, value: '50k'),
          pb.ConfigUpdate_Setting(path: BrowserSettings.gain, value: '0'),
        ],
      ),
    );
    expect(reply.outcomes.every((o) => o.applied), isTrue);
    final fresh = HtmlAudioBackend();
    addTearDown(fresh.dispose);
    expect(fresh.settings.values.values, ['1x', '50k', '0']);
  });

  test('worker codecs are advertised independently of the media element', () {
    final formats = {for (final f in backend.formats) f.mediaType: f};
    expect(
      formats['audio/mp4']!.codecs,
      containsAll(['alac', 'aac', 'opus', 'flac']),
    );
    expect(formats, contains('audio/x-musepack'));
    expect(formats['audio/flac']!.frameRanges, isTrue);
    expect(formats['audio/wav']!.frameRanges, isTrue);
    expect(formats['audio/mp4']!.frameRanges, isFalse);
  });

  test('a range on a DSD source cannot start the entire disc', () async {
    final failed = backend.events.firstWhere((event) => event is BackendFailed);
    backend.play(
      uri: 'unreachable.dsf',
      mimeType: 'audio/x-dsf',
      range: (start: 1, end: 1024, rate: 88200),
      startOffsetMs: 0,
      generation: 1,
    );
    final failure = await failed as BackendFailed;
    expect(failure.kind, BackendErrorKind.decode);
    expect(failure.message, contains('track frame ranges'));
  });

  test('stopping mid-load is not a playback failure', () async {
    backend.play(
      uri: _silence,
      mimeType: 'audio/wav',
      startOffsetMs: 0,
      generation: 1,
    );
    backend.stop();
    expect(await failuresAfterSettling(), isEmpty);
  });

  test('pausing a pending start offset does not restart or fail', () async {
    backend.play(
      uri: _finiteSilence,
      mimeType: 'audio/wav',
      startOffsetMs: 5,
      generation: 1,
    );
    backend.pause();
    expect(await failuresAfterSettling(), isEmpty);
    expect(backend.isPaused, isTrue);
    expect(events.whereType<BackendPlaying>(), isEmpty);
  });

  test('a replaced source reports only for the source that stands', () async {
    backend.play(
      uri: _silence,
      mimeType: 'audio/wav',
      startOffsetMs: 0,
      generation: 1,
    );
    backend.play(
      uri: _silence,
      mimeType: 'audio/wav',
      startOffsetMs: 0,
      generation: 2,
    );
    final failures = await failuresAfterSettling();
    expect(failures, hasLength(lessThanOrEqualTo(1)));
    expect(failures.every((event) => event.generation == 2), isTrue);
  });

  test('loaded metadata reports the browser output and the length', () async {
    backend.play(
      uri: _finiteSilence,
      mimeType: 'audio/wav',
      startOffsetMs: 0,
      generation: 7,
    );
    await Future<void>.delayed(const Duration(milliseconds: 400));

    final device = events.whereType<BackendDeviceFormat>().single;
    expect(device.generation, 7);
    expect(device.sampleRateHz, greaterThan(0));
    expect(device.channels, greaterThan(0));

    // A separate event: a live stream reports the device and no length.
    final duration = events.whereType<BackendDuration>().single;
    expect(duration.generation, 7);
    expect(duration.durationMs, greaterThanOrEqualTo(0));
  });

  test('a DSD source the converter cannot open says why', () async {
    if (!backend.formats.any((format) => format.mediaType == 'audio/dsd')) {
      markTestSkipped('this browser cannot convert DSD');
      return;
    }
    backend.play(
      uri: 'missing.dsf',
      mimeType: 'audio/x-dsf',
      startOffsetMs: 0,
      generation: 3,
    );
    await Future<void>.delayed(const Duration(seconds: 2));
    final failure = events.whereType<BackendFailed>().first;
    expect(failure.generation, 3);
    expect(failure.message, isNotEmpty);
  });

  test('an empty file reports a decode error', () async {
    backend.play(
      uri: _silence,
      mimeType: 'audio/wav',
      startOffsetMs: 0,
      generation: 1,
    );
    expect(await failuresAfterSettling(), isNotEmpty);
  });
}
