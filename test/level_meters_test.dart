import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/generated/kalinka/renderer/v1/renderer.pb.dart' as pb;
import 'package:kalinka/providers/display_settings_provider.dart';
import 'package:kalinka/providers/level_feed_provider.dart';
import 'package:kalinka/utils/web_build_target.dart';
import 'package:kalinka/widgets/meters/level_meters.dart';
import 'package:kalinka/widgets/meters/meter_ballistics.dart';
import 'package:kalinka/widgets/meters/meter_skins.dart';

void main() {
  late LevelFeed feed;

  /// Whether each feed opened asked for the spectrum.
  final asked = <bool>[];

  /// How many feeds were let go.
  var closed = 0;
  setUp(() {
    asked.clear();
    closed = 0;
  });

  /// Shows [style], under a [TickerMode] that [shown] switches when given,
  /// its faces from [bundle] when given, stepping at most [maxFrameRate]
  /// times a second.
  Future<void> pump(
    WidgetTester tester,
    MeterStyle style, {
    ValueNotifier<bool>? shown,
    AssetBundle? bundle,
    int maxFrameRate = 60,
  }) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The browser test server doesn't serve the app's asset bundle.
    if (kIsWeb) bundle ??= _DialBundle();
    final Widget meters = bundle == null
        ? LevelMeters(style: style, maxFrameRate: maxFrameRate)
        : DefaultAssetBundle(
            bundle: bundle,
            child: LevelMeters(style: style, maxFrameRate: maxFrameRate),
          );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          levelFeedProvider.overrideWith((ref, spectrum) {
            asked.add(spectrum);
            final made = feed = LevelFeed(null);
            ref.onDispose(() {
              closed++;
              made.close();
            });
            return made;
          }),
        ],
        child: MaterialApp(
          home: shown == null
              ? meters
              : ValueListenableBuilder<bool>(
                  valueListenable: shown,
                  builder: (context, on, child) =>
                      TickerMode(enabled: on, child: child!),
                  child: meters,
                ),
        ),
      ),
    );
  }

  /// A batch of [windows] 10 ms windows, all at [rms] and twice it at peak.
  List<int> batch(double rms, {int windows = 4}) =>
      (pb.Levels()
            ..windowUs = 10000
            ..peak.addAll(List.filled(windows * 2, rms * 2))
            ..rms.addAll(List.filled(windows * 2, rms)))
          .writeToBuffer();

  /// [batch], each window with every band of its spectrum at [steps] half-dB
  /// below full scale.
  List<int> spectral(double rms, int steps, {int windows = 4}) =>
      (pb.Levels.fromBuffer(batch(rms, windows: windows))
            ..bands = 31
            ..spectrum = List.filled(windows * 31, steps))
          .writeToBuffer();

  final readingsPainter = find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter is MeterReadingsPainter,
  );

  List<MeterBallistics> needles(WidgetTester tester) =>
      (tester.widget<CustomPaint>(readingsPainter).painter!
              as MeterReadingsPainter)
          .readings
          .elements;

  /// Lets a face drawn from a picture load it, which happens off the test's
  /// clock, and draw.
  Future<void> drawFace(WidgetTester tester) async {
    for (var i = 0; i < 200 && readingsPainter.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  testWidgets('the needles rise to the level played and fall in silence', (
    tester,
  ) async {
    await pump(tester, MeterStyle.classic);
    // 0 VU for a second, sent in batches as the renderer does.
    for (var i = 0; i < 25; i++) {
      feed.receive(batch(vuReference));
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(needles(tester)[0].value, closeTo(1, 0.02));
    expect(needles(tester)[1].value, closeTo(1, 0.02));

    await tester.pump(const Duration(seconds: 2));
    expect(needles(tester).every((needle) => needle.atRest), isTrue);
  });

  /// Which of [frames] refreshes of a screen at [hertz] the needles already
  /// up move at, fed as the renderer feeds them: 40 ms batches, loud and
  /// quiet in turn, so they never settle.
  Future<List<int>> movesOver(
    WidgetTester tester, {
    required double hertz,
    int frames = 12,
  }) async {
    final readings =
        (tester.widget<CustomPaint>(readingsPainter).painter!
                as MeterReadingsPainter)
            .readings;
    var moved = false;
    void move() => moved = true;
    readings.addListener(move);
    final refresh = Duration(microseconds: (1e6 / hertz).round());
    const lead = Duration(milliseconds: 80);
    var fed = Duration.zero;
    var played = Duration.zero;
    var loud = true;
    final moves = <int>[];
    for (var frame = -1; frame < frames; frame++) {
      for (; fed < played + lead; fed += const Duration(milliseconds: 40)) {
        feed.receive(batch(loud ? vuReference : 0));
        loud = !loud;
      }
      moved = false;
      await tester.pump(refresh);
      played += refresh;
      if (frame >= 0 && moved) moves.add(frame);
    }
    readings.removeListener(move);
    return moves;
  }

  /// Which of [frames] refreshes of a screen at [hertz] the needles move at,
  /// stepping at most [maxFrameRate] times a second.
  Future<List<int>> movesAt(
    WidgetTester tester, {
    required double hertz,
    required int maxFrameRate,
    int frames = 12,
  }) async {
    tester.view.display.refreshRate = hertz;
    addTearDown(tester.view.display.resetRefreshRate);
    await pump(tester, MeterStyle.classic, maxFrameRate: maxFrameRate);
    return movesOver(tester, hertz: hertz, frames: frames);
  }

  testWidgets('the needles move at each refresh of a 30 Hz screen', (
    tester,
  ) async {
    expect(
      await movesAt(tester, hertz: 30, maxFrameRate: 30),
      List.generate(12, (frame) => frame),
    );
    await tester.pump(const Duration(seconds: 3));
  });

  void expectEveryOther(List<int> moves) {
    expect(moves, hasLength(6));
    for (var i = 1; i < moves.length; i++) {
      expect(moves[i] - moves[i - 1], 2);
    }
  }

  testWidgets(
    'the 15 fps kiosk cap moves needles on alternate 30 Hz refreshes',
    (tester) async {
      expectEveryOther(await movesAt(tester, hertz: 30, maxFrameRate: 15));
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('past their cap the needles move at every other refresh', (
    tester,
  ) async {
    expectEveryOther(await movesAt(tester, hertz: 60, maxFrameRate: 30));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the needles follow the screen to a new refresh rate', (
    tester,
  ) async {
    await movesAt(tester, hertz: 30, maxFrameRate: 30);
    tester.view.display.refreshRate = 60;
    expectEveryOther(await movesOver(tester, hertz: 60));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('each style draws its face and its readings', (tester) async {
    for (final style in MeterStyle.values) {
      await pump(tester, style);
      await drawFace(tester);
      feed.receive(spectral(0.3, 20));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(
        needles(tester).any((needle) => !needle.atRest),
        isTrue,
        reason: style.name,
      );
      await tester.pump(const Duration(seconds: 3));
    }
  });

  testWidgets('a deck dial shows its needles once its face is drawn', (
    tester,
  ) async {
    await pump(tester, MeterStyle.silver);
    expect(readingsPainter, findsNothing);
    await drawFace(tester);
    expect(readingsPainter, findsOneWidget);
    for (var i = 0; i < 25; i++) {
      feed.receive(batch(vuReference));
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(needles(tester)[0].value, closeTo(1, 0.02));
    expect(needles(tester)[1].value, closeTo(1, 0.02));
  });

  testWidgets(
    'a WebP face resizes and releases its artwork on a style change',
    (tester) async {
      final artwork = <ui.Image>[];
      final previous = ui.Image.onCreate;
      ui.Image.onCreate = (image) {
        if (image.width == 4 && image.height == 4) artwork.add(image);
        previous?.call(image);
      };
      addTearDown(() => ui.Image.onCreate = previous);

      final bundle = _DialBundle();
      await pump(tester, MeterStyle.silver, bundle: bundle);
      for (final width in [1280.0, 1600.0]) {
        tester.view.physicalSize = Size(width, 720);
        await tester.pump();
        await drawFace(tester);
        expect(tester.takeException(), isNull);
        expect(readingsPainter, findsOneWidget);
        expect(artwork, isNotEmpty);
        if (compiledToWasm) {
          // skwasm needs the same live source at both sizes.
          expect(artwork.single.debugDisposed, isFalse);
        }
      }

      await pump(tester, MeterStyle.classic, bundle: bundle);
      expect(artwork.every((image) => image.debugDisposed), isTrue);
    },
  );

  testWidgets('a late failure cannot replace a reselected meter face', (
    tester,
  ) async {
    final bundle = _DelayedDialBundle();
    await pump(tester, MeterStyle.silver, bundle: bundle);
    await pump(tester, MeterStyle.classic, bundle: bundle);
    await pump(tester, MeterStyle.silver, bundle: bundle);
    expect(bundle.loads, hasLength(2));
    bundle.loads.first.completeError(FlutterError('Obsolete load'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(readingsPainter, findsNothing);
    bundle.loads.last.complete(await _DialBundle().load('silver'));
    await drawFace(tester);
    expect(readingsPainter, findsOneWidget);
  });

  testWidgets('a deck dial whose picture will not load still shows its '
      'needles', (tester) async {
    await pump(tester, MeterStyle.silver, bundle: _MissingBundle());
    await drawFace(tester);
    expect(tester.takeException(), isA<FlutterError>());
    expect(readingsPainter, findsOneWidget);
    for (var i = 0; i < 25; i++) {
      feed.receive(batch(vuReference));
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(needles(tester)[0].value, closeTo(1, 0.02));
  });

  testWidgets('unseen, the meters rest and let the feed go, and take it '
      'again when seen', (tester) async {
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    await pump(tester, MeterStyle.classic, shown: shown);
    for (var i = 0; i < 10; i++) {
      feed.receive(batch(vuReference));
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(needles(tester)[0].atRest, isFalse);

    // Covered by another route, or the display blanked.
    shown.value = false;
    await tester.pump();
    expect(closed, 1);
    expect(needles(tester).every((needle) => needle.atRest), isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(needles(tester).every((needle) => needle.atRest), isTrue);

    shown.value = true;
    await tester.pump();
    expect(asked, [false, false]);
    for (var i = 0; i < 25; i++) {
      feed.receive(batch(vuReference));
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(needles(tester)[0].value, closeTo(1, 0.02));
  });

  testWidgets('a hidden window lets the feed go until it shows again', (
    tester,
  ) async {
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await pump(tester, MeterStyle.spectrum);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(closed, 1);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(asked, [true, true]);
    expect(closed, 1);
  });

  testWidgets('a face laid out unseen is drawn only once seen', (tester) async {
    final shown = ValueNotifier(false);
    addTearDown(shown.dispose);
    await pump(tester, MeterStyle.classic, shown: shown);
    expect(readingsPainter, findsNothing);
    expect(asked, isEmpty);
    shown.value = true;
    await tester.pump();
    expect(readingsPainter, findsOneWidget);
    expect(asked, [false]);
  });

  testWidgets('the peak lamp lights at full scale and goes out after', (
    tester,
  ) async {
    await pump(tester, MeterStyle.classic);
    final readings =
        (tester
                    .widget<CustomPaint>(
                      find.byWidgetPredicate(
                        (w) =>
                            w is CustomPaint &&
                            w.painter is MeterReadingsPainter,
                      ),
                    )
                    .painter!
                as MeterReadingsPainter)
            .readings;
    List<int> peaks(double left, double right) =>
        (pb.Levels()
              ..windowUs = 10000
              ..peak.addAll([left, right])
              ..rms.addAll([left / 2, right / 2]))
            .writeToBuffer();

    // A master limited at −0.1 dBFS is short of it.
    feed.receive(peaks(0.988, 0.988));
    await tester.pump(const Duration(milliseconds: 40));
    expect(readings.lamps, [0, 0]);

    // Full scale on the right lights the right lamp only.
    feed.receive(peaks(0.2, 1.0));
    await tester.pump(const Duration(milliseconds: 40));
    expect(readings.lamps[0], 0);
    expect(readings.lamps[1], greaterThan(0));

    await tester.pump(const Duration(milliseconds: 400));
    expect(readings.lamps, [0, 0]);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('says so when the output sends no levels', (tester) async {
    await pump(tester, MeterStyle.classic);
    feed.receive('{"metering": false}');
    await tester.pump();
    expect(find.text("This output doesn't report its levels"), findsOneWidget);
    feed.receive('{"metering": true}');
    await tester.pump();
    expect(find.text("This output doesn't report its levels"), findsNothing);
  });

  testWidgets('the spectrum asks for it, and its bands rise and fall', (
    tester,
  ) async {
    await pump(tester, MeterStyle.spectrum);
    expect(asked, [true]);
    // −10 dB in every band.
    for (var i = 0; i < 5; i++) {
      feed.receive(spectral(0.1, 20));
      await tester.pump(const Duration(milliseconds: 40));
    }
    final bands = needles(tester);
    expect(bands, hasLength(31));
    for (final band in bands) {
      expect(band.value, closeTo(-10, 0.5));
    }
    await tester.pump(const Duration(seconds: 4));
    expect(bands.every((band) => band.atRest), isTrue);
  });

  testWidgets('a needle style leaves the spectrum unasked', (tester) async {
    await pump(tester, MeterStyle.classic);
    expect(asked, [false]);
  });

  testWidgets('says so when the output sends no spectrum', (tester) async {
    await pump(tester, MeterStyle.spectrum);
    feed.receive('{"metering": true, "spectrum": false}');
    await tester.pump();
    expect(
      find.text("This output doesn't report its spectrum"),
      findsOneWidget,
    );
    await pump(tester, MeterStyle.ladder);
    feed.receive('{"metering": true, "spectrum": false}');
    await tester.pump();
    expect(find.text("This output doesn't report its spectrum"), findsNothing);
  });

  test('repaints while only a held mark falls, until it rests', () {
    final readings = MeterSkin.of(MeterStyle.ladder).readings();
    var repaints = 0;
    readings.addListener(() => repaints++);
    void play(double peak, double seconds) {
      for (var t = 0.0; t < seconds; t += 0.01) {
        readings.step(peak, peak, peak / 2, peak / 2, Uint8List(0), 0.01);
        readings.publish();
      }
    }

    play(1, 0.01);
    // Past the bar's fall from full scale, not its mark's.
    play(0, 4.3);
    final bar = readings.elements.first;
    expect(bar.value, -48);
    expect(bar.held, greaterThan(-48));
    repaints = 0;
    play(0, 2);
    expect(repaints, greaterThan(10));
    expect(readings.atRest, isTrue);
  });
}

/// A 4×4 lossless WebP, distinguishable by size from the cached face.
class _DialBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(
    base64Decode('UklGRh4AAABXRUJQVlA4TBEAAAAvA8AAAAdQi7aXqP+BiOh/AAA='),
  );
}

/// Has no meter faces.
class _MissingBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => throw FlutterError('No $key');
}

class _DelayedDialBundle extends CachingAssetBundle {
  final loads = <Completer<ByteData>>[];

  @override
  Future<ByteData> load(String key) {
    final request = Completer<ByteData>();
    loads.add(request);
    return request.future;
  }
}
