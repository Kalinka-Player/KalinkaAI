import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/utils/flutter_pi_keyboard.dart';
import 'package:kalinka/widgets/keyboard/app_keyboard_navigation.dart';

import 'support/focus.dart';

typedef _Key = ({int keysym, int scan});

const _down = (keysym: 0xff54, scan: 116);
const _right = (keysym: 0xff53, scan: 114);
const _enter = (keysym: 0xff0d, scan: 36);

/// Routes the key channel through the flutter-pi messenger, as on the Pi.
/// Returns a sender for flutter-pi's GTK-style key messages.
Future<void> Function(String type, _Key key) _flutterPi(
  WidgetTester tester, {
  Future<Object?> Function(Object? message)? handler,
}) {
  final messenger = tester.binding.defaultBinaryMessenger;
  final channel = BasicMessageChannel<dynamic>(
    SystemChannels.keyEvent.name,
    SystemChannels.keyEvent.codec,
    binaryMessenger: FlutterPiKeyboardMessenger(messenger),
  );
  final dispatch =
      // ignore: deprecated_member_use
      ServicesBinding.instance.keyEventManager.handleRawKeyMessage;
  channel.setMessageHandler(handler ?? dispatch);
  addTearDown(() => SystemChannels.keyEvent.setMessageHandler(dispatch));
  return (type, key) => messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMessage(<String, dynamic>{
      'keymap': 'linux',
      'toolkit': 'gtk',
      'type': type,
      'keyCode': key.keysym,
      'scanCode': key.scan,
      'unicodeScalarValues': 0,
      'modifiers': 0,
    }),
    (_) {},
  );
}

/// Milliseconds from the start of the test to each repeat of each key.
Map<LogicalKeyboardKey, List<int>> _recordRepeats(WidgetTester tester) {
  final start = tester.binding.clock.now();
  final repeats = <LogicalKeyboardKey, List<int>>{};
  bool record(KeyEvent event) {
    if (event is KeyRepeatEvent) {
      repeats
          .putIfAbsent(event.logicalKey, () => [])
          .add(tester.binding.clock.now().difference(start).inMilliseconds);
    }
    return false;
  }

  HardwareKeyboard.instance.addHandler(record);
  addTearDown(() => HardwareKeyboard.instance.removeHandler(record));
  return repeats;
}

void main() {
  testWidgets(
    'a held arrow repeats slowly at first, faster the longer it is held, and stops on release',
    (tester) async {
      await tester.pumpWidget(const SizedBox());
      final repeats = _recordRepeats(tester);
      final send = _flutterPi(tester);

      await send('keydown', _down);
      await tester.pump(const Duration(milliseconds: 1700));
      expect(repeats[LogicalKeyboardKey.arrowDown], [
        // Four steps a fifth of a second apart after the initial delay,
        400, 600, 800, 1000,
        // then each gap a fifth shorter, down to twenty steps a second.
        1160, 1288, 1390, 1472, 1538, 1590, 1640, 1690,
      ]);

      await send('keyup', _down);
      await tester.pump(const Duration(seconds: 1));
      expect(repeats[LogicalKeyboardKey.arrowDown], hasLength(12));
      expect(HardwareKeyboard.instance.physicalKeysPressed, isEmpty);
    },
  );

  testWidgets('another key press ends the repeat, and only arrows repeat', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox());
    final repeats = _recordRepeats(tester);
    final send = _flutterPi(tester);

    await send('keydown', _down);
    await tester.pump(const Duration(milliseconds: 500));
    await send('keydown', _right);
    await tester.pump(const Duration(milliseconds: 500));
    // Releasing the newer arrow does not resume the one still held.
    await send('keyup', _right);
    await tester.pump(const Duration(seconds: 1));
    await send('keyup', _down);
    expect(repeats, {
      LogicalKeyboardKey.arrowDown: [400],
      LogicalKeyboardKey.arrowRight: [900],
    });

    await send('keydown', _down);
    await tester.pump(const Duration(milliseconds: 300));
    await send('keydown', _enter);
    await tester.pump(const Duration(seconds: 1));
    await send('keyup', _enter);
    await send('keyup', _down);
    await tester.pump(const Duration(seconds: 1));
    expect(repeats.keys, isNot(contains(LogicalKeyboardKey.enter)));
    expect(repeats[LogicalKeyboardKey.arrowDown], [400]);
  });

  testWidgets('a repeat that fails is reported and the hold goes on', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox());
    final repeats = _recordRepeats(tester);
    var messages = 0;
    final send = _flutterPi(
      tester,
      handler: (message) async {
        // The key-down, then the first repeat.
        if (++messages == 2) throw StateError('repeat failed');
        // ignore: deprecated_member_use
        return ServicesBinding.instance.keyEventManager.handleRawKeyMessage(
          message,
        );
      },
    );

    await send('keydown', _down);
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isStateError);
    await send('keyup', _down);
    expect(repeats[LogicalKeyboardKey.arrowDown], [600]);
  });

  testWidgets('a key Flutter has already released is not pressed again', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox());
    final events = <KeyEvent>[];
    bool record(KeyEvent event) {
      events.add(event);
      return false;
    }

    final send = _flutterPi(tester);

    await send('keydown', _down);
    // Clearing also drops the handlers, so record from here on.
    HardwareKeyboard.instance.clearState();
    HardwareKeyboard.instance.addHandler(record);
    addTearDown(() => HardwareKeyboard.instance.removeHandler(record));
    await tester.pump(const Duration(seconds: 2));
    await send('keyup', _down);
    expect(events, isEmpty);
  });

  testWidgets('holding Down walks a lazy listing and stops where released', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppKeyboardNavigation(
            controller: AppKeyboardNavigationController(localKiosk: true),
            child: AppKeyboardRegion(
              area: AppKeyboardArea.content,
              child: ListView.builder(
                scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                itemExtent: 52,
                itemCount: 60,
                itemBuilder: (_, i) =>
                    TextButton(onPressed: () {}, child: Text('Track $i')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final send = _flutterPi(tester);
    bool focused(int i) =>
        focusIsOn(find.widgetWithText(TextButton, 'Track $i'));
    // Frames come between repeats on the device, as each move may wait for
    // the listing to build its next row.
    Future<void> hold(int ms) async {
      for (var t = 0; t < ms; t += 10) {
        await tester.pump(const Duration(milliseconds: 10));
      }
    }

    await send('keydown', _down);
    await send('keyup', _down);
    await tester.pumpAndSettle();
    expect(focused(0), isTrue);

    await send('keydown', _down);
    await hold(1000);
    expect(focused(5), isTrue);
    await hold(1000);
    // Fourteen faster repeats in the second second of the hold.
    expect(focused(19), isTrue);
    await send('keyup', _down);
    await hold(1000);
    expect(focused(19), isTrue);
  });
}
