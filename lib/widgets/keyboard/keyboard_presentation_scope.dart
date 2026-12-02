import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';

/// Lets the shell clear its mini-player before the keyboard starts rising.
/// This is transient presentation state, separate from the saved preference.
class KeyboardPresentationController {
  bool usesPlatformKeyboard = true;
  // iOS browsers require the editable to open within the original gesture.
  bool get requiresImmediateInput =>
      usesPlatformKeyboard &&
      kIsWeb &&
      defaultTargetPlatform == TargetPlatform.iOS;
  Future<void>? _transition;
  bool _active = false;
  bool get active => _active;
  Future<void> Function(bool)? _onVisibilityChanged;

  void attach(Future<void> Function(bool) onVisibilityChanged) {
    _onVisibilityChanged = onVisibilityChanged;
  }

  void detach(Future<void> Function(bool) onVisibilityChanged) {
    if (_onVisibilityChanged == onVisibilityChanged) {
      _onVisibilityChanged = null;
    }
  }

  Future<void> setActive(bool active) async {
    if (_active != active) {
      _active = active;
      _transition = _onVisibilityChanged?.call(active);
    }
    await _transition;
  }
}

class KeyboardPresentationScope extends InheritedWidget {
  const KeyboardPresentationScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final KeyboardPresentationController controller;

  static KeyboardPresentationController? maybeOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<KeyboardPresentationScope>()
          ?.controller;

  @override
  bool updateShouldNotify(KeyboardPresentationScope oldWidget) =>
      controller != oldWidget.controller;
}

/// Lets the shell finish sliding away before a settings editor opens the IME.
/// Desktop text entry and the app's own keypad keep their usual focus handling.
class SettingsEditingFocusNode extends FocusNode {
  @override
  bool consumeKeyboardToken() {
    if (!super.consumeKeyboardToken()) return false;
    final mobile =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final scope = context
        ?.getInheritedWidgetOfExactType<KeyboardPresentationScope>()
        ?.controller;
    if (!mobile ||
        scope == null ||
        !scope.usesPlatformKeyboard ||
        scope._onVisibilityChanged == null) {
      return true;
    }

    final ready = scope.setActive(true);
    if (scope.requiresImmediateInput) return true;
    final editor = context?.findAncestorStateOfType<EditableTextState>();
    if (editor == null) return true;
    unawaited(
      ready.then((_) {
        if (editor.mounted && hasPrimaryFocus && scope.active) {
          editor.requestKeyboard();
        }
      }),
    );
    return false;
  }
}
