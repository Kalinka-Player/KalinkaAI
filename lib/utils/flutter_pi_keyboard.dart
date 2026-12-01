import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Install at the messenger boundary because Flutter registers its keyboard
/// handler asynchronously after it synchronizes the platform keyboard state.
class FlutterPiBinding extends WidgetsFlutterBinding {
  @override
  BinaryMessenger createBinaryMessenger() =>
      FlutterPiKeyboardMessenger(super.createBinaryMessenger());
}

class FlutterPiKeyboardMessenger extends BinaryMessenger {
  FlutterPiKeyboardMessenger(this.delegate);
  final BinaryMessenger delegate;
  Future<ByteData?>? _returnReply;
  _HeldArrow? _held;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) =>
      delegate.send(channel, message);

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
  ) =>
      // ignore: deprecated_member_use
      delegate.handlePlatformMessage(channel, data, callback);

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {
    if (channel == SystemChannels.textInput.name && handler != null) {
      final codec = SystemChannels.textInput.codec;
      delegate.setMessageHandler(channel, (bytes) async {
        // flutter-pi sends performAction immediately after Return, even when
        // Flutter consumed the key to activate a key on the on-screen keypad.
        final reply = _returnReply;
        if (reply != null &&
            bytes != null &&
            codec.decodeMethodCall(bytes).method ==
                'TextInputClient.performAction') {
          _returnReply = null;
          final result = SystemChannels.keyEvent.codec.decodeMessage(
            await reply,
          );
          if (result is Map && result['handled'] == true) {
            return codec.encodeSuccessEnvelope(null);
          }
        }
        return handler(bytes);
      });
      return;
    }
    if (channel != SystemChannels.keyEvent.name || handler == null) {
      if (channel == SystemChannels.keyEvent.name) _release();
      delegate.setMessageHandler(channel, handler);
      return;
    }
    _release();
    delegate.setMessageHandler(channel, (bytes) {
      _returnReply = null;
      final codec = SystemChannels.keyEvent.codec;
      final message = codec.decodeMessage(bytes);
      if (message is! Map<String, dynamic> || message['toolkit'] != 'gtk') {
        return handler(bytes);
      }
      // flutter-pi encodes XKB symbols with %g, rounding the transport
      // symbols to the same JSON double. The Linux scan code survives.
      if (message['keyCode'] is double) {
        final key = kioskMediaKeys[kLinuxToPhysicalKey[message['scanCode']]];
        message['keyCode'] = (message['keyCode'] as double).toInt();
        if (key != null) message['specifiedLogicalKey'] = key.keyId;
        bytes = codec.encodeMessage(message);
      }
      _followHold(message, handler);
      final reply = handler(bytes);
      final key = kGtkToLogicalKey[message['keyCode']];
      if (message['type'] == 'keydown' &&
          (key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter)) {
        _returnReply = reply;
      }
      return reply;
    });
  }

  // libinput reports a press and a release but never a repeat. Repeat a held
  // arrow as the same key-down, which Flutter delivers as a KeyRepeatEvent.
  // Any other key press ends the repeat, and releasing it does not resume it.
  void _followHold(Map<String, dynamic> message, MessageHandler handler) {
    final key = kLinuxToPhysicalKey[message['scanCode']];
    switch (message['type']) {
      case 'keydown':
        _release();
        if (_repeatingArrows.contains(key)) {
          final codec = SystemChannels.keyEvent.codec;
          _held = _HeldArrow(
            key!,
            () => unawaited(_repeat(handler, codec.encodeMessage(message))),
          );
        }
      case 'keyup' when key == _held?.key:
        _release();
    }
  }

  // Report a failure as Flutter does for a platform message.
  Future<void> _repeat(MessageHandler handler, ByteData? bytes) async {
    try {
      await handler(bytes);
    } catch (exception, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: exception,
          stack: stack,
          library: 'services library',
          context: ErrorDescription('while repeating a held arrow key'),
        ),
      );
    }
  }

  void _release() {
    _held?.cancel();
    _held = null;
  }
}

final kioskMediaKeys = {
  PhysicalKeyboardKey.mediaRewind: LogicalKeyboardKey.mediaRewind,
  PhysicalKeyboardKey.mediaFastForward: LogicalKeyboardKey.mediaFastForward,
  PhysicalKeyboardKey.audioVolumeUp: LogicalKeyboardKey.audioVolumeUp,
  PhysicalKeyboardKey.audioVolumeDown: LogicalKeyboardKey.audioVolumeDown,
  PhysicalKeyboardKey.mediaPlay: LogicalKeyboardKey.mediaPlay,
  PhysicalKeyboardKey.mediaPause: LogicalKeyboardKey.mediaPause,
  PhysicalKeyboardKey.mediaPlayPause: LogicalKeyboardKey.mediaPlayPause,
  PhysicalKeyboardKey.mediaTrackPrevious: LogicalKeyboardKey.mediaTrackPrevious,
  PhysicalKeyboardKey.mediaTrackNext: LogicalKeyboardKey.mediaTrackNext,
};

final _repeatingArrows = {
  PhysicalKeyboardKey.arrowUp,
  PhysicalKeyboardKey.arrowDown,
  PhysicalKeyboardKey.arrowLeft,
  PhysicalKeyboardKey.arrowRight,
};

/// A short hold moves a few rows at a pace that is easy to stop on. A longer
/// hold speeds up through a long list, up to twenty steps a second.
class _HeldArrow {
  _HeldArrow(this.key, this._repeat) {
    _timer = Timer(const Duration(milliseconds: 400), _fire);
  }

  final PhysicalKeyboardKey key;
  final VoidCallback _repeat;
  late Timer _timer;
  int _repeats = 0;

  void _fire() {
    // Flutter can release the key itself, for example when it resynchronizes
    // the keyboard. A key-down for a released key would press it again.
    if (!HardwareKeyboard.instance.physicalKeysPressed.contains(key)) return;
    // Schedule first, so a failing repeat does not end the hold.
    _timer = Timer(_gapAfter(++_repeats), _fire);
    _repeat();
  }

  /// The first four repeats come 200 ms apart, about a second of single
  /// steps. Each later gap is a fifth shorter, down to 50 ms.
  static Duration _gapAfter(int repeats) {
    final ms = 200 * math.pow(0.8, math.max(0, repeats - 3));
    return Duration(milliseconds: math.max(50, ms.round()));
  }

  void cancel() => _timer.cancel();
}
