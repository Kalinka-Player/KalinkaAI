import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/providers/display_settings_provider.dart';
import 'package:kalinka/widgets/meters/meter_skins.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('dialAngle', () {
    const scale = [(-30.0, -40.0), (-20.0, -30.0), (0.0, 10.0), (6.0, 40.0)];
    double degrees(double db) =>
        dialAngle(scale, math.pow(10, db / 20).toDouble()) * 180 / math.pi;

    test('rests for silence and for levels under the scale', () {
      expect(dialAngle(scale, 0) * 180 / math.pi, closeTo(-40, 1e-9));
      expect(dialAngle(scale, double.nan) * 180 / math.pi, closeTo(-40, 1e-9));
      expect(degrees(-60), closeTo(-40, 1e-9));
    });

    test('points at each printed mark for its level', () {
      expect(degrees(-20), closeTo(-30, 1e-9));
      expect(degrees(0), closeTo(10, 1e-9));
    });

    test('reads straight between marks, in decibels', () {
      expect(degrees(-10), closeTo(-10, 1e-9));
      expect(degrees(3), closeTo(25, 1e-9));
    });

    test('stops past the end of the scale', () {
      expect(degrees(20), closeTo(40, 1e-9));
    });
  });

  test('each deck dial draws on a face that ships with the app', () async {
    for (final style in [
      MeterStyle.silver,
      MeterStyle.amber,
      MeterStyle.green,
    ]) {
      final artwork = MeterSkin.of(style).artwork(const Size(1200, 400));
      expect(artwork, isNotNull, reason: style.name);
      final data = await rootBundle.load(artwork!.asset);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final face = (await codec.getNextFrame()).image;
      expect(face.width, greaterThan(artwork.width), reason: style.name);
      face.dispose();
      codec.dispose();
    }
  });

  test('drawn styles need no picture', () {
    for (final style in [
      MeterStyle.classic,
      MeterStyle.night,
      MeterStyle.ladder,
      MeterStyle.spectrum,
    ]) {
      expect(MeterSkin.of(style).artwork(const Size(1200, 400)), isNull);
    }
  });
}
