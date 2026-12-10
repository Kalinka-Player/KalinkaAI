import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/widgets/meters/level_playout.dart';

void main() {
  /// Which windows played over [elapsedUs], by number; silence is 0.
  List<int> play(LevelPlayout playout, int elapsedUs) {
    final played = <int>[];
    playout.advance(
      elapsedUs,
      (peakLeft, _, _, _, _, _) => played.add((peakLeft * 100).round()),
    );
    return played;
  }

  /// [count] windows of 10 ms, numbered from 1 by their left peaks.
  void send(LevelPlayout playout, int count) => playout.add(10000, [
    for (var i = 1; i <= count; i++) ...[i / 100, 0],
  ], List.filled(count * 2, 0.0));

  test('plays each window when its turn comes, however they arrive', () {
    final playout = LevelPlayout();
    send(playout, 4);
    expect(play(playout, 15000), [1]);
    expect(play(playout, 15000), [2, 3]);
    expect(play(playout, 5000), isEmpty);
    expect(play(playout, 5000), [4]);
    expect(play(playout, 33000), isEmpty);
  });

  test('carries the levels of both channels in order', () {
    final playout = LevelPlayout()..add(10000, [0.1, 0.2], [0.3, 0.4]);
    final played = <List<num>>[];
    playout.advance(
      10000,
      (pl, pr, rl, rr, us, _) => played.add([pl, pr, rl, rr, us]),
    );
    expect(played.single[0], closeTo(0.1, 1e-6));
    expect(played.single[1], closeTo(0.2, 1e-6));
    expect(played.single[2], closeTo(0.3, 1e-6));
    expect(played.single[3], closeTo(0.4, 1e-6));
    expect(played.single[4], 10000);
  });

  test('cuts a backlog after a stall back to its newest windows', () {
    final playout = LevelPlayout(
      target: const Duration(milliseconds: 40),
      backlog: const Duration(milliseconds: 200),
    );
    send(playout, 30);
    final played = play(playout, 1000000);
    expect(played.takeWhile((window) => window > 0), [27, 28, 29, 30]);
  });

  test('plays silence once nothing has come for a while', () {
    final playout = LevelPlayout(grace: const Duration(milliseconds: 100));
    send(playout, 1);
    expect(play(playout, 10000), [1]);
    expect(play(playout, 50000), isEmpty);
    expect(playout.starved, isFalse);
    expect(play(playout, 60000), everyElement(0));
    expect(playout.starved, isTrue);
  });

  test('waits out the grace by the clock, frame after frame', () {
    final playout = LevelPlayout(grace: const Duration(milliseconds: 150));
    send(playout, 1);
    expect(play(playout, 10000), [1]);
    for (var frame = 0; frame < 4; frame++) {
      expect(play(playout, 33333), isEmpty, reason: 'frame $frame');
    }
    expect(play(playout, 33333), everyElement(0));
  });

  test('ignores a message without a window length', () {
    final playout = LevelPlayout()..add(0, [0.5, 0.5], [0.1, 0.1]);
    expect(play(playout, 10000), isEmpty);
  });

  test('drops the oldest windows past what it can hold', () {
    final playout = LevelPlayout(
      backlog: const Duration(seconds: 10),
      target: const Duration(seconds: 10),
    );
    send(playout, 200);
    expect(play(playout, 10000), [73]);
  });

  test('hands each window its own spectrum, and silence none', () {
    final playout = LevelPlayout()
      ..add(10000, [0.1, 0.1, 0.2, 0.2], [0, 0, 0, 0], [1, 2, 3, 4, 5, 6], 3);
    final spectra = <List<int>>[];
    void visit(double _, double _, double _, double _, int _, Uint8List s) =>
        spectra.add(List.of(s));
    playout.advance(20000, visit);
    expect(spectra, [
      [1, 2, 3],
      [4, 5, 6],
    ]);
    playout.advance(200000, visit);
    expect(spectra.skip(2), everyElement(isEmpty));
  });

  test('keeps no spectrum from a message too short for its bands', () {
    final playout = LevelPlayout()
      ..add(10000, [0.1, 0.1, 0.2, 0.2], [0, 0, 0, 0], [1, 2, 3], 3);
    final spectra = <List<int>>[];
    playout.advance(20000, (_, _, _, _, _, s) => spectra.add(List.of(s)));
    expect(spectra, [isEmpty, isEmpty]);
  });
}
