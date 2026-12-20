import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

final _modifiers = <LogicalKeyboardKey>{
  LogicalKeyboardKey.shiftLeft,
  LogicalKeyboardKey.shiftRight,
  LogicalKeyboardKey.controlLeft,
  LogicalKeyboardKey.controlRight,
  LogicalKeyboardKey.altLeft,
  LogicalKeyboardKey.altRight,
  LogicalKeyboardKey.metaLeft,
  LogicalKeyboardKey.metaRight,
};

/// Focus frames show only once a key is used, as `:focus-visible` does in a
/// browser. Flutter counts a mouse click as keyboard use; here any pointer
/// press hides them and the next key other than a modifier brings them back,
/// so Ctrl- or Shift-click leaves them hidden.
void showFocusOnlyForKeys() {
  final focus = FocusManager.instance;
  GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
    if (event is PointerDownEvent) {
      focus.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
    }
  });
  HardwareKeyboard.instance.addHandler((event) {
    if (event is KeyDownEvent && !_modifiers.contains(event.logicalKey)) {
      focus.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    }
    return false;
  });
}
