import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';

/// Steps something drawn at the screen's refreshes rather than on a timer of
/// its own, which would beat against them: at each refresh, or at every
/// second or third where the screen refreshes faster than [maxRate].
///
/// Each step is handed the time since the previous one by the frames' own
/// clock, so what it plays keeps its pace however the frames fall. A frame is
/// asked for only for a step: Flutter rasterises the whole window for each
/// one, and a frame skipped costs nothing.
///
/// Belongs to the UI thread, like the frames it waits for.
class RefreshPacer {
  /// Plays [elapsed] and says whether to go on stepping: false stops the
  /// pacer until [start] again. The first step after [start] plays one
  /// step's time, what came since being due by then.
  final bool Function(Duration elapsed) onStep;

  RefreshPacer(this.onStep);

  /// Whether a step is still to come.
  bool get running => _running;
  bool _running = false;

  int _stride = 1;
  Duration _refresh = const Duration(microseconds: 16667);

  /// The step due at the next frame, once asked for.
  int? _frame;

  /// Asks for that frame half a refresh ahead of it, where refreshes are
  /// skipped.
  Timer? _wake;

  /// When the frame of the last step began.
  Duration? _stepped;

  /// Every how many refreshes a step falls.
  int get stride => _stride;

  /// To a screen refreshing at [hertz], taken as 60 where it reports none,
  /// stepping at most [maxRate] times a second.
  void pace({required double hertz, required int maxRate}) {
    final rate = hertz > 0 ? hertz : 60.0;
    _refresh = Duration(microseconds: (1e6 / rate).round());
    // 59.94 Hz under a cap of 60 still steps at each refresh.
    _stride = math.max(1, (rate / maxRate - 0.01).ceil());
  }

  void start() {
    if (_running) return;
    _running = true;
    _stepped = null;
    _awaitFrame();
  }

  void stop() {
    _running = false;
    _stepped = null;
    _wake?.cancel();
    _wake = null;
    final frame = _frame;
    if (frame != null) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
    }
    _frame = null;
  }

  void _awaitFrame() {
    _frame = SchedulerBinding.instance.scheduleFrameCallback(_onFrame);
  }

  void _onFrame(Duration _) {
    _frame = null;
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    final last = _stepped;
    _stepped = now;
    if (!onStep(last == null ? _refresh * _stride : now - last)) {
      stop();
    } else if (_stride == 1) {
      _awaitFrame();
    } else {
      _wake = Timer(_refresh * (_stride - 0.5), () {
        _wake = null;
        _awaitFrame();
      });
    }
  }
}
