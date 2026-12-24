import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/widgets/alphabetical_list.dart';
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
            initialPlaceholder: (_) => const SizedBox(height: 1000),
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

  group('loading only around where the list is', () {
    late List<(int, int)> asked;
    late bool fail;
    late int available;
    late int revision;
    late List<int> run;

    Future<ScrollPosition> pump(
      WidgetTester tester, {
      bool first = true,
      double row = 50,
    }) async {
      if (first) {
        asked = [];
        fail = false;
        available = 5000;
        revision = 0;
      }
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(700, 500);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: InfiniteListView<int>(
            firstChunk: 50,
            refreshKey: revision,
            itemPlaceholder: (_) =>
                const SizedBox(height: 50, child: Text('place')),
            forget: (item) => item,
            fetchChunk: (offset, limit) async {
              asked.add((offset, limit));
              final now = revision;
              await Future<void>.delayed(const Duration(milliseconds: 100));
              if (fail) throw StateError('offline');
              return ItemChunk(
                total: 5000,
                items: [
                  for (var i = offset; i < offset + limit && i < available; i++)
                    i + now * 10000,
                ],
              );
            },
            itemBuilder: (context, item, index, _) => SizedBox(
              height: row,
              child: Builder(
                builder: (context) {
                  run = InfiniteListView.runAt(context, index);
                  return Text('$item');
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.state<ScrollableState>(find.byType(Scrollable)).position;
    }

    int items() => asked.fold(0, (sum, chunk) => sum + chunk.$2);

    testWidgets('a jump to the end reads the end alone', (tester) async {
      final position = await pump(tester);
      asked.clear();
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('4999').hitTestable(), findsOneWidget);
      expect(find.text('place'), findsNothing);
      expect(asked, hasLength(1));
      expect(items(), lessThan(100));
      // A row there is queued with those around it.
      expect(run.first, greaterThan(4900));
      expect(run.last, 4999);

      asked.clear();
      position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text('0'), findsOneWidget);
      expect(find.text('place'), findsNothing);
      expect(items(), lessThan(100));
    });

    testWidgets('scrolls on from there either way, up to what it has', (
      tester,
    ) async {
      final position = await pump(tester);
      position.jumpTo(200 * 50);
      await tester.pumpAndSettle();
      for (final to in [0.0, 400 * 50.0]) {
        final step = to < position.pixels ? -50.0 : 50.0;
        while ((position.pixels - to).abs() > 1) {
          position.jumpTo(position.pixels + step);
          await tester.pump(const Duration(milliseconds: 50));
          expect(find.text('place').hitTestable(), findsNothing);
          final top = (position.pixels / 50).round();
          expect(tester.getTopLeft(find.text('$top')).dy, closeTo(0, .1));
        }
      }
      // Met on the way up, the two are one run.
      expect(run.first, 0);
    });

    testWidgets('tries again by itself after a failure', (tester) async {
      final position = await pump(tester);
      asked.clear();
      fail = true;
      position.jumpTo(100000);
      await tester.pumpAndSettle();
      expect(find.text('place'), findsWidgets);
      expect(position.pixels, 100000);
      fail = false;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('2000'), findsOneWidget);
      expect(asked, hasLength(2));
    });

    testWidgets('a refresh reads the top and what is in sight', (tester) async {
      final position = await pump(tester);
      position.jumpTo(100000);
      await tester.pumpAndSettle();
      asked.clear();
      revision = 1;
      await pump(tester, first: false);
      expect(find.text('12000'), findsOneWidget);
      expect(find.text('place'), findsNothing);
      expect(position.pixels, 100000);
      expect(asked, hasLength(lessThan(4)));
      expect(items(), lessThan(200));
    });

    testWidgets('holds places as tall as its rows turned out', (tester) async {
      final position = await pump(tester, row: 90);
      expect(position.maxScrollExtent, closeTo(5000 * 90 - 500, 1));
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      expect(tester.getSize(find.byType(ClipRect).last).height, 90);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.text('4999')).dy, closeTo(500, 90));
      expect(position.pixels, closeTo(position.maxScrollExtent, 1));
    });

    testWidgets('finds the end of a list shorter than its total', (
      tester,
    ) async {
      final position = await pump(tester);
      available = 120;
      position.jumpTo(100000);
      await tester.pumpAndSettle();
      expect(find.text('119'), findsOneWidget);
      expect(find.text('place'), findsNothing);
      expect(position.maxScrollExtent, 120 * 50 - 500);
    });
  });

  group('loading in place holds together when', () {
    late List<(int, int)> asked;
    late int available, total, revision, reload, places;
    late double Function(int) height;
    late Future<LetterStarts?> Function()? letters;
    late bool Function(int offset) fail;
    late bool labelled;
    late int columns;
    late Map<int, FocusNode> nodes;
    var shift = 0;
    late Map<int, List<int>> runs;

    LetterStarts starts([int extra = 0]) => (
      total: 5200 + extra,
      runs: [
        for (var i = 0; i < 26; i++)
          (i * 200 + (i > 0 ? extra : 0), _letters[i]),
      ],
    );

    setUp(() {
      asked = [];
      available = total = 5200;
      revision = reload = places = 0;
      height = (_) => 50;
      letters = () async => starts();
      fail = (_) => false;
      labelled = true;
      columns = 1;
      nodes = {};
      runs = {};
      shift = 0;
    });

    Future<ScrollPosition> pump(
      WidgetTester tester, {
      bool settle = true,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(700, 500);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InfiniteListView<int>(
              firstChunk: 50,
              refreshKey: revision,
              reloadKey: reload,
              columns: columns,
              alphabetLabel: labelled
                  ? (i) => _letters[(i ~/ 200).clamp(0, 25)]
                  : null,
              fetchLetters: letters,
              forget: (i) => i,
              itemPlaceholder: (_) {
                places++;
                return const SizedBox(height: 50, child: Text('place'));
              },
              fetchChunk: (offset, limit) async {
                asked.add((offset, limit));
                final failing = fail(offset);
                await Future<void>.delayed(const Duration(milliseconds: 100));
                if (failing) throw StateError('offline');
                return ItemChunk(
                  total: total,
                  items: [
                    for (
                      var i = offset;
                      i < offset + limit && i < available;
                      i++
                    )
                      i - shift,
                  ],
                );
              },
              itemBuilder: (context, item, index, _) {
                runs[index] = InfiniteListView.runAt<int>(context, index);
                return SizedBox(
                  height: height(item),
                  child: KeyboardActivation(
                    focusNode: nodes[item],
                    onActivate: () {},
                    child: Text('$item'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      if (settle) await tester.pumpAndSettle();
      return tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
    }

    testWidgets('one row after the letters is measured only once', (
      tester,
    ) async {
      available = total = 5201;
      letters = () async => (
        total: 5201,
        runs: [...starts().runs, (5200, AlphabetSection.tracks)],
      );
      final p = await pump(tester);
      places = 0;
      for (var i = 0; i < 5; i++) {
        await pump(tester, settle: false);
      }
      expect(places, 0);
      expect(p.maxScrollExtent, greaterThan(5200 * 50));
    });

    testWidgets('a refresh whose letters fail keeps those it had', (
      tester,
    ) async {
      final p = await pump(tester);
      p.jumpTo(p.maxScrollExtent * .8);
      await tester.pumpAndSettle();
      asked.clear();
      letters = () async => throw StateError('offline');
      revision++;
      await pump(tester);
      expect(asked.fold(0, (s, c) => s + c.$2), lessThan(400));
    });

    testWidgets('a chunk failing once the letters are here ends nothing', (
      tester,
    ) async {
      final c = Completer<LetterStarts?>();
      letters = () => c.future;
      fail = (offset) => offset == 50;
      var p = await pump(tester, settle: false);
      await tester.pump(const Duration(milliseconds: 110)); // first chunk
      await tester.pump();
      p = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      p.jumpTo(p.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 20));
      c.complete(starts());
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);
      expect(p.maxScrollExtent, greaterThan(200000));
    });

    testWidgets('items gone from its top are not polled for', (tester) async {
      letters = null;
      labelled = false;
      final p = await pump(tester);
      p.jumpTo(p.maxScrollExtent);
      await tester.pumpAndSettle();
      available = 0;
      p.jumpTo(0);
      await tester.pumpAndSettle();
      asked.clear();
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(asked, isEmpty);
    });

    testWidgets('letters may come for a list shorter than its total', (
      tester,
    ) async {
      labelled = false;
      available = 120;
      var c = Completer<LetterStarts?>();
      letters = () => c.future;
      final p = await pump(tester);
      p.jumpTo(100000);
      await tester.pumpAndSettle();
      c.complete(starts());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('119'), findsOneWidget);
      revision++;
      letters = () async => starts();
      await pump(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a row scrolled away keeps the focus through a refresh', (
      tester,
    ) async {
      final node = nodes[150] = FocusNode();
      addTearDown(node.dispose);
      for (final l in [false, true]) {
        labelled = l;
        letters = l ? () async => starts() : null;
        reload++;
        await tester.pumpWidget(const SizedBox());
        final p = await pump(tester);
        p.jumpTo(150 * 50);
        await tester.pumpAndSettle();
        node.requestFocus();
        await tester.pumpAndSettle();
        expect(node.hasFocus, isTrue);
        p.jumpTo(100000);
        await tester.pumpAndSettle();
        expect(node.hasFocus, isTrue, reason: 'held $l');
        revision++;
        await pump(tester);
        expect(node.hasFocus, isTrue, reason: 'refreshed $l');
        expect(runs[150], contains(150));
      }
    });

    testWidgets('a refresh of an indexed list keeps its rows', (tester) async {
      letters = null;
      final node = nodes[3] = FocusNode();
      addTearDown(node.dispose);
      await pump(tester);
      node.requestFocus();
      await tester.pumpAndSettle();
      final e = tester.element(find.text('4'));
      revision++;
      await pump(tester);
      expect(node.hasFocus, isTrue);
      expect(identical(e, tester.element(find.text('4'))), isTrue);
    });

    testWidgets('rows stay with their letter as it moves down', (tester) async {
      final node = nodes[1005] = FocusNode();
      addTearDown(node.dispose);
      final p = await pump(tester);
      p.jumpTo(1000 * 50 + 5 * 40);
      await tester.pumpAndSettle();
      node.requestFocus();
      await tester.pumpAndSettle();
      final e = tester.element(find.text('1007'));
      letters = () async => starts(1);
      shift = 1;
      total = available = 5201;
      revision++;
      await pump(tester);
      expect(identical(e, tester.element(find.text('1007'))), isTrue);
      expect(node.hasFocus, isTrue);
    });

    testWidgets('rows of uneven height do not jump on the way up', (
      tester,
    ) async {
      height = (i) => i % 7 == 0 || i % 5 == 0 ? 70 : 50;
      final p = await pump(tester);
      p.jumpTo(p.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      var worst = 0.0;
      for (var i = 0; i < 300; i++) {
        final rows = {
          for (final e in find.byType(Text).hitTestable().evaluate())
            if (int.tryParse((e.widget as Text).data!) != null)
              (e.widget as Text).data!: tester
                  .getTopLeft(find.byWidget(e.widget))
                  .dy,
        };
        p.jumpTo(p.pixels - 40);
        await tester.pump(const Duration(milliseconds: 50));
        for (final MapEntry(:key, :value) in rows.entries) {
          final f = find.text(key);
          if (f.evaluate().isEmpty) continue;
          final d = tester.getTopLeft(f).dy - value - 40;
          if (d.abs() > worst.abs()) worst = d;
          break;
        }
      }
      expect(worst.abs(), lessThan(1));
    });

    testWidgets('its columns or text change far down', (tester) async {
      final p = await pump(tester);
      p.jumpTo(40000);
      await tester.pumpAndSettle();
      for (final (across, scale) in [(3, 1.0), (1, 1.0), (1, 1.5)]) {
        asked.clear();
        columns = across;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pump(tester);
        expect(find.text('place').hitTestable(), findsNothing);
        expect(asked.fold(0, (s, c) => s + c.$2), lessThan(300));
      }
    });

    testWidgets('another listing measures its own places', (tester) async {
      letters = null;
      labelled = false;
      height = (_) => 90;
      final p = await pump(tester);
      height = (_) => 50;
      reload++;
      await pump(tester);
      p.jumpTo(100000);
      await tester.pump();
      expect(tester.getSize(find.byType(ClipRect).last).height, 50);
      await tester.pumpAndSettle();
    });
  });
}

const _letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
