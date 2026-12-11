import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/utils/refresh_pacer.dart';

void main() {
  late RefreshPacer pacer;

  /// The frame each step fell at, of [frames] refreshes at [screenHertz],
  /// and the time it played: the pacer told the screen refreshes at
  /// [reported] (as [screenHertz] when not given) and steps at most
  /// [maxRate] a second. A step says go on while [goOn] does. The pacer is
  /// left running: a test stops it before it ends, timers being checked
  /// before tear-downs run.
  Future<List<(int, Duration)>> steps(
    WidgetTester tester, {
    required double screenHertz,
    double? reported,
    required int maxRate,
    int frames = 12,
    bool Function(int step)? goOn,
  }) async {
    await tester.pumpWidget(const SizedBox());
    final refresh = Duration(microseconds: (1e6 / screenHertz).round());
    final taken = <(int, Duration)>[];
    var frame = 0;
    pacer = RefreshPacer((elapsed) {
      taken.add((frame, elapsed));
      return goOn?.call(taken.length) ?? true;
    })..pace(hertz: reported ?? screenHertz, maxRate: maxRate);
    pacer.start();
    for (; frame < frames; frame++) {
      await tester.pump(refresh);
    }
    return taken;
  }

  for (final (screen, reported, cap, stride) in [
    (30.0, 30.0, 30, 1),
    (30.0, 30.0, 60, 1),
    (59.94, 59.94, 60, 1),
    (60.0, 60.0, 30, 2),
    (120.0, 120.0, 60, 2),
    (144.0, 144.0, 60, 3),
    (60.0, 0.0, 30, 2),
  ]) {
    final every = const ['each', 'every other', 'every third'][stride - 1];
    testWidgets('a screen reporting $reported Hz under a cap of $cap steps at '
        '$every refresh', (tester) async {
      final taken = await steps(
        tester,
        screenHertz: screen,
        reported: reported,
        maxRate: cap,
      );
      pacer.stop();
      expect(pacer.stride, stride);
      final refresh = Duration(microseconds: (1e6 / screen).round());
      expect(taken, [
        for (var frame = 0; frame < 12; frame += stride)
          (frame, refresh * stride),
      ]);
    });
  }

  testWidgets('a step that says stop ends the stepping, and the next start '
      'plays one step first', (tester) async {
    final taken = await steps(
      tester,
      screenHertz: 30,
      maxRate: 30,
      frames: 6,
      goOn: (step) => step < 3,
    );
    expect(taken.map((step) => step.$1), [0, 1, 2]);
    expect(pacer.running, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);

    pacer.start();
    await tester.pump(const Duration(seconds: 2));
    pacer.stop();
    expect(taken, hasLength(4));
    expect(taken.last.$2, const Duration(microseconds: 33333));
  });

  testWidgets('stopped between steps, it asks for no frame and leaves no '
      'timer', (tester) async {
    final taken = await steps(tester, screenHertz: 60, maxRate: 30, frames: 1);
    expect(taken, hasLength(1));
    pacer.stop();
    await tester.pump(const Duration(milliseconds: 100));
    expect(taken, hasLength(1));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
