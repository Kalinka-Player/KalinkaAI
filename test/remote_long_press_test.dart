import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/selection_state_provider.dart';
import 'package:kalinka/widgets/keyboard/remote_long_press.dart';
import 'package:kalinka/widgets/search_cards/long_press_ring_painter.dart';
import 'package:kalinka/widgets/search_cards/search_album_row.dart';

import 'support/focus.dart';

/// Two buttons inside a long-press area, one outside it, focus on the first.
/// [longPress] can turn the long press off later, as selection mode does.
Future<List<String>> _pump(
  WidgetTester tester, {
  bool localDisplay = true,
  bool longPress = true,
  ValueNotifier<bool>? longPressOn,
}) async {
  final log = <String>[];
  final on = longPressOn ?? ValueNotifier(longPress);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [localDisplayKioskProvider.overrideWithValue(localDisplay)],
      child: MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ValueListenableBuilder(
                valueListenable: on,
                builder: (_, on, child) => RemoteLongPress(
                  onLongPress: on ? () => log.add('long press') : null,
                  onHoldChanged: (holding) => log.add('holding $holding'),
                  child: child!,
                ),
                child: Row(
                  children: [
                    TextButton(
                      autofocus: true,
                      onPressed: () => log.add('A'),
                      child: const Text('A'),
                    ),
                    TextButton(
                      onPressed: () => log.add('B'),
                      child: const Text('B'),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () => log.add('outside'),
                child: const Text('Outside'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return log;
}

void main() {
  testWidgets('a short OK acts on release, on the focused control', (
    tester,
  ) async {
    final log = await _pump(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 440));
    expect(log, ['holding true']);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 1));
    expect(log, ['holding true', 'holding false', 'A']);
  });

  testWidgets('a held OK long-presses at 450 ms and its release does nothing', (
    tester,
  ) async {
    final log = await _pump(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 449));
    expect(log, ['holding true']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(log, ['holding true', 'holding false', 'long press']);
    // The kernel ends a held OK the TV does not repeat at 550 ms.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(seconds: 1));
    expect(log, ['holding true', 'holding false', 'long press']);
  });

  testWidgets('a release that overtakes a late timer still long-presses', (
    tester,
  ) async {
    final log = await _pump(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    // Real time passes while the test clock, and so the timer, stands still.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(log, ['holding true', 'holding false', 'long press']);
    await tester.pump(const Duration(seconds: 1));
    expect(log, hasLength(3));
  });

  for (final to in ['B', 'Outside']) {
    testWidgets('moving to $to mid-hold abandons it', (tester) async {
      final log = await _pump(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 200));
      Focus.of(tester.element(find.text(to))).requestFocus();
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(log, ['holding true', 'holding false']);
    });
  }

  testWidgets('a hold whose long press goes away acts as a short press', (
    tester,
  ) async {
    final on = ValueNotifier(true);
    addTearDown(on.dispose);
    final log = await _pump(tester, longPressOn: on);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 200));
    // Selection mode started from elsewhere.
    on.value = false;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(log, ['holding true', 'holding false']);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(log, ['holding true', 'holding false', 'A']);
  });

  testWidgets(
    'OK acts on press away from the display or without a long press',
    (tester) async {
      for (final (localDisplay, longPress) in [(false, true), (true, false)]) {
        final log = await _pump(
          tester,
          localDisplay: localDisplay,
          longPress: longPress,
        );
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        expect(log, ['A'], reason: 'local display $localDisplay');
        await tester.pump(const Duration(seconds: 1));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        expect(log, ['A'], reason: 'local display $localDisplay');
      }
    },
  );

  testWidgets('Shift+Enter passes through for its own shortcut', (
    tester,
  ) async {
    final log = await _pump(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    expect(await tester.sendKeyDownEvent(LogicalKeyboardKey.enter), isFalse);
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(log, isEmpty);
  });

  testWidgets("holding OK on an album row's button selects the album", (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(
      overrides: [
        sharedPrefsProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        localDisplayKioskProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);
    final album = BrowseItem(
      id: 'kalinka:jamendo:album:1',
      name: 'Kind of Blue',
      canBrowse: true,
      canAdd: true,
      album: Album(id: 'kalinka:jamendo:album:1', title: 'Kind of Blue'),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(body: SearchAlbumRow(item: album)),
        ),
      ),
    );
    await tester.pump();
    // The row itself takes no focus: its play button and chevron do.
    traversableFocusNodesIn(find.byType(SearchAlbumRow)).last.requestFocus();
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 200));
    final ring = find.byWidgetPredicate(
      (widget) =>
          widget is CustomPaint && widget.painter is LongPressRingPainter,
    );
    expect(ring, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      container.read(selectionStateProvider).isContainerSelected(album.id),
      isTrue,
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(ring, findsNothing);
    expect(
      container.read(selectionStateProvider).isContainerSelected(album.id),
      isTrue,
    );
  });
}
