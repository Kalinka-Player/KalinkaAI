import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/alphabet_index_layout.dart';
import 'package:kalinka/widgets/alphabet_index_rail.dart';

final _bubble = find.byKey(const ValueKey('alphabet-bubble'));
final _rail = find.byType(AlphabetIndexRail);

List<AlphabetIndexEntry> _entries(int count) => [
  for (var i = 0; i < count; i++)
    AlphabetIndexEntry(id: i, label: '$i', semanticLabel: 'Group $i'),
];

Widget _fixture(
  List<AlphabetIndexEntry> entries, {
  required ValueNotifier<int> current,
  ValueChanged<int>? selected,
  ValueChanged<int>? activated,
  ValueChanged<double>? scrolled,
  FocusNode? node,
  double height = 315,
  double scale = 1,
  bool reduce = false,
  AlphabetIndexMode mode = AlphabetIndexMode.automatic,
}) => MaterialApp(
  theme: AppTheme.dark(),
  home: MediaQuery(
    data: MediaQueryData(
      textScaler: TextScaler.linear(scale),
      disableAnimations: reduce,
    ),
    child: Scaffold(
      body: Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
          height: height,
          child: ValueListenableBuilder(
            valueListenable: current,
            builder: (_, value, _) => AlphabetIndexRail(
              entries: entries,
              activeIndex: value,
              mode: mode,
              focusNode: node,
              onSelect: (i) {
                current.value = i;
                selected?.call(i);
              },
              onActivate: (i) => activated?.call(i),
              onScroll: scrolled,
            ),
          ),
        ),
      ),
    ),
  ),
);

Future<void> _wheel(WidgetTester tester, Offset position, double dy) async {
  await tester.sendEventToBinding(
    PointerScrollEvent(
      kind: PointerDeviceKind.mouse,
      position: position,
      scrollDelta: Offset(0, dy),
    ),
  );
  await tester.pump();
}

/// The label in the strip, not the bubble beside a finger.
Finder _label(int index) => find.descendant(
  of: find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        w.properties.label == 'Group $index' &&
        w.properties.button == true,
  ),
  matching: find.text('$index'),
);

double _font(WidgetTester tester, int index) =>
    tester.widget<Text>(_label(index)).style!.fontSize!;

Size _panel(WidgetTester tester) => tester.getSize(
  find.descendant(of: _rail, matching: find.byType(DecoratedBox)).first,
);

void main() {
  test('sampled labels round trip and hover never alters the hit map', () {
    for (final count in [1, 2, 11, 26, 147, 5000]) {
      for (final active in [
        0,
        count ~/ 3,
        count - 1,
        if (count > 2) 2,
        if (count > 2) count - 3,
      ]) {
        final layout = AlphabetIndexLayout(
          height: 210,
          count: count,
          active: active,
          slotHeight: 21,
          hasMore: false,
        );
        expect(layout.indices.first, 0);
        expect(layout.indices.last, count - 1);
        expect(layout.indices, contains(active));
        expect(layout.indices.length, lessThanOrEqualTo(10));
        for (var i = 0; i < count; i++) {
          final y = layout.yFor(i);
          expect(layout.at(y), i);
          final shown = layout.visible(active, i);
          expect(shown, contains(i));
          expect(shown, contains(active));
          expect(layout.at(y), i);
          expect(shown, shown.toSet().toList()..sort());
        }
      }
    }
  });

  testWidgets(
    'a finger names its group beside it while the labels grow in place',
    (tester) async {
      final current = ValueNotifier(7);
      addTearDown(current.dispose);
      final selections = <int>[];
      await tester.pumpWidget(
        _fixture(_entries(15), current: current, selected: selections.add),
      );
      List<Offset> centers() => [
        for (var i = 0; i < 15; i++) tester.getCenter(_label(i)),
      ];
      final before = centers();
      final panel = _panel(tester);
      final origin = before[6];
      final finger = await tester.startGesture(origin);
      expect(selections, [6]);
      await tester.pumpAndSettle();
      expect(centers(), before);
      expect(_panel(tester), panel);
      for (final (index, size) in [
        (6, 22),
        (5, 17),
        (7, 17),
        (4, 15),
        (8, 15),
        (3, 13),
        (9, 13),
      ]) {
        expect(_font(tester, index), size);
      }
      // Left of the strip and above the finger.
      expect(
        find.descendant(of: _bubble, matching: find.text('6')),
        findsOneWidget,
      );
      expect(
        tester.getTopRight(_bubble).dx,
        lessThanOrEqualTo(tester.getTopLeft(_rail).dx - 20),
      );
      expect(tester.getBottomLeft(_bubble).dy, closeTo(origin.dy - 12, .5));

      await finger.moveTo(before[9]);
      await tester.pump();
      expect(selections, [6, 9]);
      expect(
        find.descendant(of: _bubble, matching: find.text('9')),
        findsOneWidget,
      );
      expect(tester.getBottomLeft(_bubble).dy, closeTo(before[9].dy - 12, .5));
      await finger.cancel();
      await tester.pumpAndSettle();
      expect(_bubble, findsNothing);
      expect(_font(tester, 9), 13);

      await tester.tapAt(origin);
      await tester.pumpAndSettle();
      expect(_bubble, findsNothing);
      expect(_font(tester, 6), 22);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(_font(tester, 6), 13);
    },
  );

  testWidgets(
    'precision drag traverses skipped groups with scaled text and reduced motion',
    (tester) async {
      final current = ValueNotifier(2400);
      addTearDown(current.dispose);
      await tester.pumpWidget(
        _fixture(_entries(5000), current: current, scale: 2, reduce: true),
      );
      expect(find.byType(Text), findsNWidgets(8));
      final origin = tester.getCenter(_label(2400));
      final finger = await tester.startGesture(origin);
      await tester.pump();
      expect(_font(tester, 2400), 22);
      expect(_bubble, findsOneWidget);
      await finger.moveBy(const Offset(-120, 0));
      for (var i = 1; i <= 5; i++) {
        await finger.moveBy(const Offset(0, 3));
        await tester.pump();
        expect(current.value, 2400 + i);
      }
      await finger.moveTo(origin + const Offset(0, -500));
      await tester.pump();
      expect(current.value, 0);
      expect(
        tester.getTopLeft(_label(0)).dy,
        greaterThanOrEqualTo(tester.getTopLeft(_rail).dy),
      );
      expect(
        tester.getTopLeft(_bubble).dy,
        greaterThanOrEqualTo(tester.getTopLeft(_rail).dy),
      );
      await finger.moveTo(origin + const Offset(0, 500));
      await tester.pump();
      expect(current.value, 4999);
      expect(
        tester.getBottomLeft(_label(4999)).dy,
        lessThanOrEqualTo(tester.getBottomLeft(_rail).dy),
      );
      await finger.up();
      await tester.pump();
      expect(_bubble, findsNothing);
    },
  );

  testWidgets(
    'hover only highlights and a click enlarges the group and its neighbours',
    (tester) async {
      final current = ValueNotifier(0);
      addTearDown(current.dispose);
      await tester.pumpWidget(
        _fixture(_entries(9), current: current, height: 360),
      );
      final width = tester.getSize(_rail).width;
      expect(width, 50);
      expect(_panel(tester), const Size(32, 9 * 21));
      List<Offset> centers() => [
        for (var i = 0; i < 9; i++) tester.getCenter(_label(i)),
      ];
      final before = centers();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(before[4]);
      await tester.pumpAndSettle();
      expect(_font(tester, 4), 13);
      expect(
        tester.widget<Text>(_label(4)).style!.color,
        KalinkaColors.textPrimary,
      );
      expect(centers(), before);
      expect(current.value, 0);
      for (final next in [4, 8, 0]) {
        await mouse.moveTo(before[next]);
        await tester.pump();
        await mouse.down(before[next]);
        await mouse.up();
        await tester.pumpAndSettle();
        expect(current.value, next);
        expect(centers(), before);
        expect(_panel(tester), const Size(32, 9 * 21));
        expect(tester.getSize(_rail).width, width);
        expect(_font(tester, next), 22);
        for (final (distance, size) in [(1, 17), (2, 15), (3, 13)]) {
          for (final i in [next - distance, next + distance]) {
            if (i >= 0 && i < 9) expect(_font(tester, i), size);
          }
        }
        final style = tester.widget<Text>(_label(next)).style!;
        expect(style.color, KalinkaColors.textPrimary);
        expect(_bubble, findsNothing);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(current.value, 1);
      expect(_font(tester, 1), 22);
      expect(_font(tester, 0), 17);
      expect(centers(), before);
      expect(_panel(tester), const Size(32, 9 * 21));
    },
  );

  testWidgets('a click or drag holds the magnifier for two seconds after use', (
    tester,
  ) async {
    final current = ValueNotifier(4);
    addTearDown(current.dispose);
    await tester.pumpWidget(
      _fixture(_entries(9), current: current, height: 360),
    );
    const almost = Duration(milliseconds: 1900);
    Future<void> pastHold() async {
      await tester.pump(AlphabetIndexRail.magnifyHold - almost);
      await tester.pumpAndSettle();
    }

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final middle = tester.getCenter(_label(4));
    await mouse.moveTo(middle);
    await tester.pump(const Duration(seconds: 3));
    expect(_font(tester, 4), 13);

    await mouse.down(middle);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(_font(tester, 4), 22);
    // Hovering is not use, so it neither extends nor restarts the hold.
    await mouse.moveBy(const Offset(0, 2));
    await tester.pump(almost - const Duration(milliseconds: 200));
    expect(_font(tester, 4), 22);
    await pastHold();
    expect(_font(tester, 4), 13);

    await mouse.moveTo(middle);
    await mouse.down(middle);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(_font(tester, 4), 22);
    await mouse.moveTo(tester.getCenter(_label(5)));
    await mouse.up();
    await tester.pump(almost);
    expect(current.value, 5);
    expect(_font(tester, 5), 22);
    await pastHold();
    expect(_font(tester, 5), 13);
  });

  testWidgets('the outer edge stays clear for the list\'s own scrollbar', (
    tester,
  ) async {
    final current = ValueNotifier(0);
    addTearDown(current.dispose);
    final selections = <int>[];
    await tester.pumpWidget(
      _fixture(_entries(9), current: current, selected: selections.add),
    );
    final right = tester.getTopRight(_rail).dx;
    final four = tester.getCenter(_label(4));
    final face = find
        .descendant(of: _rail, matching: find.byType(DecoratedBox))
        .first;
    expect(tester.getTopRight(face).dx, right - AlphabetIndexRail.lane);
    expect(tester.getSize(face).width, 32);
    expect(four.dx, closeTo(right - AlphabetIndexRail.lane - 16, .5));
    await tester.tapAt(Offset(right - 4, four.dy));
    await tester.pump();
    expect(selections, isEmpty);
    await tester.tapAt(Offset(right - AlphabetIndexRail.lane - 2, four.dy));
    await tester.pump();
    expect(selections, [4]);
  });

  testWidgets(
    'idle keyboard shrinks the labels without losing focus or selection',
    (tester) async {
      final current = ValueNotifier(24);
      final node = FocusNode();
      addTearDown(node.dispose);
      addTearDown(current.dispose);
      await tester.pumpWidget(
        _fixture(_entries(50), current: current, node: node),
      );
      node.requestFocus();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 1900));
      expect(_font(tester, 25), 22);
      // The whole range stays in reach.
      expect(_label(0), findsOneWidget);
      expect(_label(49), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue);
      expect(current.value, 25);
      expect(_font(tester, 25), 13);
      expect(_label(0), findsOneWidget);
      expect(_label(49), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(current.value, 26);
      expect(_font(tester, 26), 22);
    },
  );

  testWidgets(
    'hover reveals omitted groups inline, clicks match, the wheel passes on',
    (tester) async {
      final current = ValueNotifier(0);
      addTearDown(current.dispose);
      final selections = <int>[];
      final scrolled = <double>[];
      await tester.pumpWidget(
        _fixture(
          _entries(29),
          current: current,
          selected: selections.add,
          scrolled: scrolled.add,
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_label(0)));
      await tester.pump();
      final seven = Offset.lerp(
        tester.getCenter(_label(4)),
        tester.getCenter(_label(8)),
        .75,
      )!;
      expect(_label(7), findsNothing);
      await mouse.moveTo(seven);
      await tester.pump();
      expect(_label(7), findsOneWidget);
      expect(_font(tester, 7), 13);
      expect(selections, isEmpty);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(_label(7), findsNothing);
      await mouse.moveTo(seven);
      await tester.pump();
      await mouse.down(seven);
      await mouse.up();
      await tester.pump();
      expect(selections, [7]);
      expect(_bubble, findsNothing);
      await _wheel(tester, seven, 120);
      await _wheel(tester, seven, -6);
      expect(scrolled, [120, -6]);
      expect(current.value, 7);
      final visible = tester.getCenter(_label(7));
      await mouse.down(visible);
      await mouse.moveTo(visible + const Offset(-120, -600));
      await tester.pump();
      expect(current.value, 0);
      await mouse.moveTo(visible + const Offset(-120, 600));
      await tester.pump();
      expect(current.value, 28);
      await mouse.up();
    },
  );

  testWidgets(
    'automatic input switches keep focus, ignore jitter and handle key repeat',
    (tester) async {
      final current = ValueNotifier(10);
      final node = FocusNode();
      addTearDown(node.dispose);
      addTearDown(current.dispose);
      final activations = <int>[];
      await tester.pumpWidget(
        _fixture(
          _entries(50),
          current: current,
          node: node,
          activated: activations.add,
        ),
      );
      await tester.tapAt(tester.getCenter(_label(10)));
      await tester.pumpAndSettle();
      expect(_bubble, findsNothing);
      expect(_font(tester, 10), 22);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await tester.pump(const Duration(milliseconds: 410));
      await mouse.moveTo(tester.getCenter(_rail));
      await tester.pump();
      expect(current.value, 10);
      expect(node.hasFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(current.value, 13);
      expect(_font(tester, 13), 22);
      // Jitter from a resting mouse leaves the keyboard in charge.
      await mouse.moveBy(const Offset(0, 1));
      await tester.pump();
      expect(_font(tester, 13), 22);
      expect(
        find.descendant(
          of: _rail,
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                (w.decoration as BoxDecoration).border != null,
          ),
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      expect(activations, [13]);
      final finger = await tester.startGesture(tester.getCenter(_label(13)));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: _bubble, matching: find.text('13')),
        findsOneWidget,
      );
      expect(node.hasFocus, isTrue);
      await finger.moveBy(const Offset(0, 500));
      await tester.pump();
      expect(current.value, 49);
      await finger.up();
    },
  );
}
