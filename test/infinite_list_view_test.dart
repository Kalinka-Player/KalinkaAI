import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/widgets/infinite_list_view.dart';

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
}
