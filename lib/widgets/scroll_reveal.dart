import 'dart:async';

import 'package:flutter/widgets.dart';

/// The fade of a control at a list's edge that shows while the list moves
/// or the control is in use, and rests a moment after.
///
/// Owned by the state that shows the control, which disposes it.
class ScrollReveal {
  ScrollReveal({required TickerProvider vsync})
    : _shown = AnimationController(
        vsync: vsync,
        duration: const Duration(milliseconds: 150),
        reverseDuration: const Duration(milliseconds: 300),
      );

  static const restAfter = Duration(milliseconds: 1500);

  final AnimationController _shown;
  Timer? _rest;

  /// Switches at once instead of fading; the owner sets it from the context
  /// as it builds.
  bool reduceMotion = false;

  /// How far shown, from 0 (hidden) to 1.
  Animation<double> get opacity => _shown;

  bool get hidden => _shown.value == 0;

  void show() {
    _rest?.cancel();
    if (reduceMotion) {
      _shown.value = 1;
    } else {
      _shown.forward();
    }
  }

  void hide() {
    _rest?.cancel();
    if (reduceMotion) {
      _shown.value = 0;
    } else {
      _shown.reverse();
    }
  }

  /// Hides after [restAfter], unless [held] then says it is still in use.
  void restSoon(bool Function() held) {
    _rest?.cancel();
    _rest = Timer(restAfter, () {
      if (!held()) hide();
    });
  }

  void dispose() {
    _rest?.cancel();
    _shown.dispose();
  }
}
