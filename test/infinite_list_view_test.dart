import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/widgets/infinite_list_view.dart';
import 'package:kalinka/widgets/keyboard/keyboard_activation.dart';

void main() {
  for (final columns in [2, 3, 4]) {
    testWidgets(
      'a $columns-column grid continues around shelves across pages',
      (tester) async {
        final offsets = <int>[];
        // The next page can finish a row or interrupt it with a shelf.
        const data = [
          'A',
          'B',
          'shelf',
          'C',
          'D',
          'E',
          'shelf',
          'shelf',
          'F',
          'G',
        ];
        final grid = InfiniteListView<String>(
          columns: columns,
          chunkSize: 2,
          rowGap: 0,
          columnGap: 0,
          fullWidth: (item) => item == 'shelf',
          header: const SizedBox(height: 10),
          fetchChunk: (offset, limit) async {
            offsets.add(offset);
            return ItemChunk(
              items: data.skip(offset).take(limit).toList(),
              total: data.length,
            );
          },
          rowsDependOn: (_) => true,
          itemBuilder: (_, item, index, _) => SizedBox(
            key: ValueKey(index),
            height: 30,
            child: Text('$index $item'),
          ),
        );
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: grid)));
        await tester.pumpAndSettle();
        expect(offsets, [0, 2, 4, 6, 8]);
        Rect box(int i) => tester.getRect(find.byKey(ValueKey(i)));
        final width = tester.getSize(find.byWidget(grid)).width;
        for (var i = 0; i < data.length; i++) {
          final expected = data[i] == 'shelf' ? width : width / columns;
          expect(box(i).width, closeTo(expected, 0.1));
          expect(find.text('$i ${data[i]}'), findsOneWidget);
        }
        expect(box(1).bottom, box(2).top);
        expect(box(2).bottom, box(3).top);
        expect(box(3).top, box(4).top);
        expect(box(5).bottom, box(6).top);
        expect(box(6).bottom, box(7).top);
        expect(box(7).bottom, box(8).top);
        expect(box(9).top, box(8).top);
      },
    );
  }

  group('fills past the viewport without scrolling', () {
    // Rows of 100 in a grid of two columns.
    Future<List<int>> pump(
      WidgetTester tester, {
      required double height,
      int available = 200,
      String? Function(int)? alphabetLabel,
      List<int>? offsets,
    }) async {
      final asked = offsets ?? <int>[];
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(400, height);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: LayoutBuilder(
            builder: (_, _) => InfiniteListView<int>(
              columns: 2,
              chunkSize: 10,
              rowGap: 0,
              alphabetLabel: alphabetLabel,
              alphabetMinimum: 1,
              fetchChunk: (offset, limit) async {
                asked.add(offset);
                return ItemChunk(
                  items: [
                    for (
                      var i = offset;
                      i < available && i < offset + limit;
                      i++
                    )
                      i,
                  ],
                  total: 200,
                );
              },
              itemBuilder: (_, item, _, _) => SizedBox(height: 100),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return asked;
    }

    double below(WidgetTester tester) => tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position
        .extentAfter;

    testWidgets('when the first chunk only just overflows it', (tester) async {
      // The first chunk is 500 tall, 20 more than the window.
      final offsets = await pump(tester, height: 480);
      expect(offsets, [0, 10]);
      expect(below(tester), greaterThan(250));
    });

    testWidgets('when the window grows', (tester) async {
      final offsets = await pump(tester, height: 480);
      tester.view.physicalSize = const Size(400, 1400);
      await tester.pumpAndSettle();
      expect(offsets, [0, 10, 20, 30]);
      expect(below(tester), greaterThan(250));
    });

    testWidgets('but not to the end of an indexed list', (tester) async {
      // A letter to a row: every one is built, however far down.
      final offsets = await pump(
        tester,
        height: 480,
        alphabetLabel: (item) => String.fromCharCode(65 + item ~/ 2),
      );
      expect(offsets, [0, 10, 20]);
    });

    testWidgets('but stops at an empty chunk short of the total', (
      tester,
    ) async {
      final offsets = await pump(tester, height: 480, available: 10);
      expect(offsets, [0, 10]);
    });
  });

  group('holding places for items to come', () {
    late List<(int, int)> asked;
    late bool fail;
    late int available;

    Future<void> pump(WidgetTester tester, {int columns = 7}) async {
      asked = [];
      fail = false;
      available = 1459;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(700, 480);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: InfiniteListView<int>(
            columns: columns,
            columnGap: 0,
            rowGap: 0,
            // ignore: prefer_const_constructors
            itemPlaceholder: (_) =>
                SizedBox(key: const ValueKey('place'), height: 100),
            fetchChunk: (offset, limit) async {
              asked.add((offset, limit));
              await Future<void>.delayed(const Duration(milliseconds: 100));
              if (fail) throw StateError('offline');
              return ItemChunk(
                items: [
                  for (var i = offset; i < offset + limit && i < available; i++)
                    i,
                ],
                total: 1459,
              );
            },
            itemBuilder: (_, item, _, _) =>
                SizedBox(height: 100, child: Text('$item')),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    ScrollPosition position(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable)).position;
    final place = find.byKey(const ValueKey('place'));

    testWidgets('the list is its full length from the first chunk', (
      tester,
    ) async {
      await pump(tester);
      // 209 rows, the last one part-filled.
      expect(position(tester).maxScrollExtent, 209 * 100 - 480);
      // The fifth row is whole: two items and five places.
      expect(tester.getTopLeft(find.text('29')), const Offset(100, 400));
      expect([
        for (final e in place.evaluate())
          if (tester.getTopLeft(find.byWidget(e.widget)).dy == 400) e,
      ], hasLength(5));
      await tester.pumpAndSettle();
      expect(place, findsNothing);
      // No more than the pane and a little past it.
      expect(asked.last.$1 + asked.last.$2, lessThan(100));
    });

    testWidgets('scrolls on past what has loaded, which then lands in place', (
      tester,
    ) async {
      await pump(tester);
      await tester.pumpAndSettle();
      asked.clear();
      position(tester).jumpTo(10000);
      await tester.pump();
      expect(position(tester).pixels, 10000);
      expect(place, findsWidgets);
      await tester.pumpAndSettle();
      expect(place, findsNothing);
      expect(position(tester).pixels, 10000);
      expect(tester.getTopLeft(find.text('700')), Offset.zero);
      expect(asked.length, lessThan(4));
      expect(find.text('1458'), findsNothing);
    });

    testWidgets('stops loading for a place scrolled away from', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      asked.clear();
      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pump();
      position(tester).jumpTo(0);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(asked, hasLength(1));
    });

    testWidgets('ends at a retry when loading fails, and goes on from it', (
      tester,
    ) async {
      await pump(tester);
      await tester.pumpAndSettle();
      fail = true;
      position(tester).jumpTo(5000);
      await tester.pumpAndSettle();
      expect(place, findsNothing);
      expect(find.text('Retry').hitTestable(), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);
      expect(position(tester).maxScrollExtent, 209 * 100 - 480);
    });

    testWidgets('gives places up when the total was too high', (tester) async {
      await pump(tester, columns: 1);
      available = 40;
      position(tester).jumpTo(20000);
      await tester.pumpAndSettle();
      expect(place, findsNothing);
      expect(position(tester).maxScrollExtent, 40 * 100 - 480);
    });
  });

  for (final (name, header, sliverHeader) in [
    ('plain', false, false),
    ('headed', true, false),
    ('sliver-headed', true, true),
  ]) {
    testWidgets('a $name list goes far without building all on the way', (
      tester,
    ) async {
      var built = 0;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(700, 500);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: InfiniteListView<int>(
            header: header ? const SizedBox(height: 330) : null,
            sliverHeader: sliverHeader
                ? const SliverToBoxAdapter(child: SizedBox(height: 40))
                : null,
            itemPlaceholder: (_) {
              built++;
              return const SizedBox(height: 50);
            },
            forget: (item) => item,
            fetchChunk: (offset, limit) async => ItemChunk(
              total: 5000,
              items: [
                for (var i = offset; i < offset + limit && i < 5000; i++) i,
              ],
            ),
            itemBuilder: (_, item, _, _) {
              built++;
              return SizedBox(height: 50, child: Text('item $item'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;

      built = 0;
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      expect(built, lessThan(100));
      await tester.pumpAndSettle();
      expect(find.text('item 4999'), findsOneWidget);
      expect(tester.getBottomLeft(find.text('item 4999')).dy, 500);

      built = 0;
      position.jumpTo(0);
      await tester.pump();
      expect(built, lessThan(100));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('item 0')).dy,
        (header ? 330 : 0) + (sliverHeader ? 40 : 0),
      );

      // Partway back up, and on by hand to the very top.
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      position.jumpTo(3000);
      await tester.pumpAndSettle();
      expect(find.textContaining('item'), findsWidgets);
      for (var i = 0; i < 100 && position.pixels > 0; i++) {
        position.jumpTo(position.pixels < 100 ? 0 : position.pixels - 100);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(position.pixels, 0);
      expect(
        tester.getTopLeft(find.text('item 0')).dy,
        (header ? 330 : 0) + (sliverHeader ? 40 : 0),
      );
    });
  }

  for (final (sliverHeader, flung) in [
    (false, false),
    (false, true),
    (true, false),
    (true, true),
  ]) {
    testWidgets('another listing starts at its top, under its header '
        '(sliver header: $sliverHeader, flung: $flung)', (tester) async {
      final asked = <int>[];
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(700, 1000);
      addTearDown(tester.view.reset);
      Future<void> pump(String key) => tester.pumpWidget(
        MaterialApp(
          home: InfiniteListView<int>(
            key: const PageStorageKey('list'),
            reloadKey: key,
            header: const SizedBox(height: 300),
            sliverHeader: sliverHeader
                ? const SliverToBoxAdapter(child: SizedBox(height: 50))
                : null,
            // As tall as the pane, so the header can be scrolled off it.
            initialPlaceholder: const SizedBox(height: 1000),
            itemPlaceholder: (_) => const SizedBox(height: 50),
            fetchChunk: (offset, limit) async {
              asked.add(offset);
              await Future<void>.delayed(const Duration(milliseconds: 50));
              return ItemChunk(
                total: 5000,
                items: [for (var i = offset; i < offset + limit; i++) i],
              );
            },
            itemBuilder: (_, item, _, _) =>
                SizedBox(height: 50, child: Text('$key $item')),
          ),
        ),
      );
      await pump('a');
      await tester.pumpAndSettle();
      for (var i = 0; i < 6; i++) {
        await tester.drag(find.byType(Scrollable), const Offset(0, -800));
        await tester.pumpAndSettle();
      }
      if (flung) {
        await tester.fling(
          find.byType(Scrollable),
          const Offset(0, -300),
          3000,
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      asked.clear();
      await pump('b');
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      expect(position.pixels, 0);
      expect(tester.getTopLeft(find.text('b 0')).dy, sliverHeader ? 350 : 300);
      // What the pane shows and a little past it.
      expect(asked, [0, 30]);
      expect(tester.takeException(), isNull);
    });
  }

  group('forgetting items scrolled away from', () {
    late List<(int, int)> asked;
    late List<String> loaded;
    late bool fail;

    Future<ScrollPosition> pump(
      WidgetTester tester, {
      String? Function(String)? alphabetLabel,
      Widget Function(String item)? card,
      bool forgets = true,
    }) async {
      asked = [];
      loaded = [];
      fail = false;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(700, 500);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: InfiniteListView<String>(
            columns: 7,
            columnGap: 0,
            rowGap: 0,
            firstChunk: 60,
            alphabetLabel: alphabetLabel,
            itemPlaceholder: forgets
                ? (_) => const SizedBox(height: 100, child: Text('place'))
                : null,
            forget: forgets
                ? (item) => item.startsWith('~') ? item : '~$item'
                : null,
            rowsDependOn: (_) => true,
            fetchChunk: (offset, limit) async {
              asked.add((offset, limit));
              await Future<void>.delayed(const Duration(milliseconds: 100));
              if (fail) throw StateError('offline');
              return ItemChunk(
                items: [
                  for (var i = offset; i < offset + limit && i < 1459; i++)
                    '$i',
                ],
                total: 1459,
              );
            },
            itemBuilder: (_, item, _, all) {
              loaded = all;
              return SizedBox(
                height: 100,
                child: card?.call(item) ?? Text(item),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.state<ScrollableState>(find.byType(Scrollable)).position;
    }

    Iterable<String> whole() => loaded.where((item) => !item.startsWith('~'));

    testWidgets('keeps a few pages of them, wherever it is', (tester) async {
      final position = await pump(tester);
      for (var y = 0.0; y < position.maxScrollExtent; y += 170) {
        position.jumpTo(y);
        await tester.pump(const Duration(milliseconds: 60));
        expect(whole().length, lessThanOrEqualTo(4 * 77));
      }
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(loaded, hasLength(1459));
      expect(find.text('1458'), findsOneWidget);
      expect(find.text('place'), findsNothing);
      expect(whole().length, lessThanOrEqualTo(4 * 77));
    });

    testWidgets('fetches them again on the way back, in place', (tester) async {
      final position = await pump(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      asked.clear();

      position.jumpTo(3000);
      await tester.pump();
      expect(find.text('place'), findsWidgets);
      expect(find.textContaining('~'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('place'), findsNothing);
      expect(position.pixels, 3000);
      expect(tester.getTopLeft(find.text('210')), Offset.zero);
      expect(asked, hasLength(1));

      // At a hand's pace they are back before they are in sight.
      asked.clear();
      for (var y = 3000.0; y >= 0; y -= 50) {
        position.jumpTo(y);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('place').hitTestable(), findsNothing);
      }
      expect(find.text('0'), findsOneWidget);
      expect(asked.length, lessThan(12));
    });

    testWidgets('asks again on a later scroll after a failure', (tester) async {
      final position = await pump(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      asked.clear();
      fail = true;
      position.jumpTo(3000);
      await tester.pumpAndSettle();
      expect(asked, hasLength(1));
      expect(find.text('place'), findsWidgets);
      // Not at each frame of a scroll, however soon it is refused.
      for (var y = 3000.0; y < 3300; y += 10) {
        position.jumpTo(y);
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(asked, hasLength(1));
      fail = false;
      await tester.pump(const Duration(seconds: 1));
      position.jumpTo(3010);
      await tester.pumpAndSettle();
      expect(find.text('place'), findsNothing);
    });

    testWidgets('but not one that has the focus', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      final position = await pump(
        tester,
        card: (item) => KeyboardActivation(
          focusNode: item.replaceAll('~', '') == '3' ? node : null,
          onActivate: () {},
          child: Text(item),
        ),
      );
      node.requestFocus();
      await tester.pumpAndSettle();
      for (final y in [6000.0, 12000.0]) {
        position.jumpTo(y);
        await tester.pumpAndSettle();
      }
      expect(whole(), contains('3'));
      expect(node.hasFocus, isTrue);
    });

    testWidgets('and has them all again once laid out without places', (
      tester,
    ) async {
      final position = await pump(tester);
      position.jumpTo(5000);
      await tester.pumpAndSettle();
      expect(whole().length, lessThan(loaded.length));
      await pump(tester, forgets: false);
      expect(tester.takeException(), isNull);
      expect(whole(), hasLength(loaded.length));
    });

    testWidgets('but not of an indexed list', (tester) async {
      final position = await pump(
        tester,
        alphabetLabel: (item) => String.fromCharCode(
          65 + int.parse(item.replaceAll('~', '')) ~/ 100,
        ),
      );
      position.jumpTo(3000);
      await tester.pumpAndSettle();
      expect(whole(), hasLength(loaded.length));
    });
  });
}
