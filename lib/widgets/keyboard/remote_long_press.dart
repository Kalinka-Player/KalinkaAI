import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/kiosk_provider.dart';

/// On the server's own display, holding the TV remote's OK does what a long
/// press does on touch, whichever control inside has focus. A shorter press
/// acts on release instead of on press. Elsewhere, and where there is no
/// long press, OK acts at once as before.
///
/// A TV sends a held OK as one press, and repeats it only if it repeats that
/// button at all; without a repeat the kernel ends the press itself 550 ms
/// after it began. So a hold counts from [hold], inside that cut-off and well
/// past a quick tap's 75–300 ms.
class RemoteLongPress extends ConsumerStatefulWidget {
  const RemoteLongPress({
    super.key,
    required this.onLongPress,
    this.onHoldChanged,
    required this.child,
  });

  static const hold = Duration(milliseconds: 450);

  /// Null where a long press does nothing either.
  final VoidCallback? onLongPress;

  /// Shows a hold building up, such as a row's long-press ring: true when OK
  /// goes down, false when it comes up or the long press happens.
  final ValueChanged<bool>? onHoldChanged;

  final Widget child;

  @override
  ConsumerState<RemoteLongPress> createState() => _RemoteLongPressState();
}

class _RemoteLongPressState extends ConsumerState<RemoteLongPress> {
  static final _ok = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.select,
  };

  // The control OK went down on. While it is set, OK's release is ours too.
  FocusNode? _pressed;
  bool _longPressed = false;
  bool _showingHold = false;
  Timer? _timer;
  // A busy frame can deliver the release before an overdue timer runs.
  final _held = Stopwatch();

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (!_ok.contains(event.logicalKey)) return KeyEventResult.ignored;
    if (_pressed != null) {
      if (event is KeyUpEvent) _release();
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    if (event is! KeyDownEvent ||
        widget.onLongPress == null ||
        !ref.read(localDisplayKioskProvider) ||
        keyboard.isShiftPressed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    _pressed = FocusManager.instance.primaryFocus;
    _longPressed = false;
    _held
      ..reset()
      ..start();
    _timer = Timer(RemoteLongPress.hold, _longPress);
    // Moving focus mid-hold, even within this area, abandons the hold.
    FocusManager.instance.addListener(_focusChanged);
    _showingHold = true;
    widget.onHoldChanged?.call(true);
    return KeyEventResult.handled;
  }

  void _focusChanged() {
    if (FocusManager.instance.primaryFocus != _pressed) _end();
  }

  void _longPress() {
    _timer?.cancel();
    _hideHold();
    final action = widget.onLongPress;
    // Selection can start elsewhere mid-hold. The release then acts as a
    // short press, which selection gives its own meaning.
    if (_longPressed || action == null) return;
    _longPressed = true;
    action();
  }

  void _release() {
    if (!_longPressed && _held.elapsed >= RemoteLongPress.hold) _longPress();
    final pressed = _pressed?.context;
    final short = !_longPressed;
    _end();
    // The press was held back to tell it from a hold. Act on it now, on the
    // control it went down on, as Flutter would have on the press.
    if (short && pressed != null && pressed.mounted) {
      Actions.maybeInvoke(pressed, const ActivateIntent());
    }
  }

  void _hideHold() {
    if (!_showingHold) return;
    _showingHold = false;
    widget.onHoldChanged?.call(false);
  }

  /// Ends the hold: released, abandoned, or its control gone.
  void _end() {
    _timer?.cancel();
    _held.stop();
    FocusManager.instance.removeListener(_focusChanged);
    _hideHold();
    _pressed = null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    FocusManager.instance.removeListener(_focusChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onKey,
    child: widget.child,
  );
}
