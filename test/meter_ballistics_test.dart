import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/widgets/meters/meter_ballistics.dart';

void main() {
  group('VuBallistics', () {
    /// Feeds [input] in 10 ms windows for [ms] and returns where it stands
    /// after each, as the meters are fed.
    List<double> run(VuBallistics vu, double input, int ms) => [
      for (var t = 10; t <= ms; t += 10) (vu..step(input, 0.01)).value,
    ];

    test('reaches 99 % of a step in 300 ms, as IEC 60268-17 asks', () {
      final values = run(VuBallistics(), 1, 1000);
      final reached = values.indexWhere((v) => v >= 0.99);
      expect((reached + 1) * 10, inInclusiveRange(270, 330));
    });

    test('overshoots a step by about one and a half percent', () {
      final peak = run(VuBallistics(), 1, 1000).reduce((a, b) => a > b ? a : b);
      expect(peak, inInclusiveRange(1.005, 1.02));
    });

    test('falls back and comes to rest in silence', () {
      final vu = VuBallistics();
      run(vu, 1, 500);
      expect(vu.atRest, isFalse);
      run(vu, 0, 1500);
      expect(vu.value, lessThan(1e-4));
      expect(vu.atRest, isTrue);
    });

    test('never swings below its stop', () {
      final vu = VuBallistics();
      run(vu, 1.4, 500);
      expect(run(vu, 0, 1000).every((v) => v >= 0), isTrue);
    });
  });

  group('PeakBallistics', () {
    test('rises to a peak at once', () {
      final peak = PeakBallistics()..step(0.5, 0.01);
      expect(peak.value, closeTo(-6.02, 0.01));
    });

    test('falls at its rate and holds the highest peak a while', () {
      final peak = PeakBallistics(fallDbPerSecond: 20, hold: 1)..step(1, 0.01);
      for (var i = 0; i < 50; i++) {
        peak.step(0, 0.01);
      }
      expect(peak.value, closeTo(-10, 0.01));
      expect(peak.held, 0);
      for (var i = 0; i < 100; i++) {
        peak.step(0, 0.01);
      }
      expect(peak.held, lessThan(0));
      expect(peak.held, greaterThanOrEqualTo(peak.value));
    });

    test('rests at its floor', () {
      final peak = PeakBallistics(floorDb: -48)..step(1, 0.01);
      expect(peak.atRest, isFalse);
      for (var i = 0; i < 1000; i++) {
        peak.step(0, 0.01);
      }
      expect(peak.value, -48);
      expect(peak.atRest, isTrue);
    });
  });

  test('a peak bar takes a level in dB as it does a linear one', () {
    final linear = PeakBallistics()..step(0.1, 0.01);
    final decibels = PeakBallistics()..stepDb(-20, 0.01);
    expect(decibels.value, closeTo(linear.value, 1e-9));
    expect((PeakBallistics()..stepDb(-90, 0.01)).value, -60);
  });

  test('a needle holds no mark apart from itself', () {
    final needle = VuBallistics()..step(1, 0.1);
    expect(needle.held, needle.value);
  });
}
