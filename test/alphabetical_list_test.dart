import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/search_session_provider.dart';
import 'package:kalinka/utils/library_alphabet.dart';
import 'package:kalinka/widgets/alphabet_index_rail.dart';
import 'package:kalinka/widgets/alphabetical_list.dart';
import 'package:kalinka/widgets/fast_scroller.dart';
import 'package:kalinka/widgets/infinite_list_view.dart';
import 'package:kalinka/widgets/keyboard/app_keyboard_navigation.dart';
import 'package:kalinka/widgets/scroll_reveal.dart';
import 'package:kalinka/widgets/search_cards/artwork_grid_card.dart';
import 'package:kalinka/widgets/search_cards/search_album_row.dart';
import 'package:kalinka/widgets/search_cards/search_folder_row.dart';
import 'package:kalinka/widgets/search_cards/search_track_row.dart';
import 'package:kalinka/widgets/shelf_heading.dart';

import 'support/favorites_server.dart' show captureForReview, loadAppFonts;
import 'support/focus.dart';
import 'support/home_shell.dart';

class _Library extends HomeApi {
  _Library({
    this.groups = const ['Air', 'Massive Attack', 'Zero 7'],
    this.groupSize = 30,
  });

  final List<String> groups;
  final int groupSize;

  @override
  Future<BrowseItemsList> browse(
    String id, {
    int offset = 0,
    int limit = 10,
    String? filter,
  }) async {
    final total = groups.length * groupSize;
    final items = <BrowseItem>[];
    for (var i = offset; i < math.min(total, offset + limit); i++) {
      final title = '${groups[i ~/ groupSize]} ${i % groupSize}';
      items.add(switch (id) {
        'kalinka:localfiles:catalog:tracks' => BrowseItem(
          id: 'kalinka:localfiles:track:$i',
          canAdd: true,
          canBrowse: false,
          track: Track(id: 't$i', title: title, duration: 124),
        ),
        'kalinka:localfiles:catalog:files' => BrowseItem(
          id: 'kalinka:localfiles:catalog:folder.$i',
          name: title,
          canAdd: true,
          canBrowse: true,
          catalog: Catalog(
            id: 'kalinka:localfiles:catalog:folder.$i',
            title: title,
            previewConfig: Preview(type: PreviewType.folder),
          ),
        ),
        _ => BrowseItem(
          id: 'kalinka:localfiles:album:$i',
          canAdd: true,
          canBrowse: true,
          album: Album(id: 'a$i', title: title),
        ),
      });
    }
    return BrowseItemsList(offset, limit, total, items);
  }
}

final _bubble = find.byKey(const ValueKey('alphabet-bubble'));

Finder _glyph(String label) => find.descendant(
  of: find.byType(AlphabetIndexRail),
  matching: find.text(label),
);

Finder _railSlot(String label) => find.byWidgetPredicate(
  (w) =>
      w is Semantics &&
      w.properties.label == label &&
      w.properties.button == true,
);

/// The initial the index marks as where the list is.
String _selectedLetter(WidgetTester tester) => tester
    .widgetList<Semantics>(
      find.descendant(
        of: find.byType(AlphabetIndexRail),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.selected == true,
        ),
      ),
    )
    .single
    .properties
    .label!;

double _railFont(WidgetTester tester, String label) => tester
    .widget<Text>(
      find.descendant(of: _railSlot(label), matching: find.text(label)),
    )
    .style!
    .fontSize!;

const _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';

/// [count] items, three to an initial, in a list that indexes once it
/// reaches [AlphabeticalList.minimumItems]; [buttons] makes them focusable,
/// noting each one [pressed]. [actions] stand around the list.
Widget _lettered(
  int count, {
  Key? key,
  int columns = 1,
  bool buttons = false,
  List<String>? pressed,
  Map<Type, Action<Intent>> actions = const {},
}) => MaterialApp(
  home: Scaffold(
    body: Actions(
      actions: actions,
      child: InfiniteListView<String>(
        key: key,
        chunkSize: 90,
        columns: columns,
        fastScroll: true,
        alphabetLabel: (name) => name[0],
        fetchChunk: (_, _) async => ItemChunk(
          total: count,
          items: [for (var i = 0; i < count; i++) '${_alphabet[i ~/ 3]} $i'],
        ),
        itemBuilder: (_, name, _, _) => SizedBox(
          height: 80,
          child: buttons
              ? TextButton(
                  onPressed: () => pressed?.add(name),
                  child: Text(name),
                )
              : Text(name),
        ),
      ),
    ),
  ),
);

/// A folder of [folders] subfolders, three to an initial, then [tracks]
/// tracks, fetched 30 at a time, noting each [requests] offset.
Widget _folder(int folders, int tracks, {List<int>? requests}) => MaterialApp(
  home: Scaffold(
    body: InfiniteListView<String>(
      fastScroll: true,
      alphabetHeadings: false,
      alphabetMinimum: AlphabeticalList.folderMinimumItems,
      alphabetLabel: (name) =>
          name.startsWith('track') ? AlphabetSection.tracks : name[0],
      fetchChunk: (offset, limit) async {
        requests?.add(offset);
        final all = [
          for (var i = 0; i < folders; i++) '${_alphabet[i ~/ 3]} $i',
          for (var i = 0; i < tracks; i++) 'track $i',
        ];
        return ItemChunk(
          total: all.length,
          items: all.skip(offset).take(limit).toList(),
        );
      },
      itemBuilder: (_, name, _, _) => SizedBox(height: 80, child: Text(name)),
    ),
  ),
);

/// How far shown the index lying over the list is.
double _railShown(WidgetTester tester) => tester
    .widget<Opacity>(
      find
          .ancestor(
            of: find.bySemanticsLabel('Alphabet index'),
            matching: find.byType(Opacity),
          )
          .first,
    )
    .opacity;

/// Scrolls the list, and lets the index over it fade in.
Future<void> _scrollBy(WidgetTester tester, double by) async {
  await tester.drag(find.byType(CustomScrollView), Offset(0, -by));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

/// Settles past the moment the index over the list rests after.
Future<void> _rest(WidgetTester tester) async {
  await tester.pump(ScrollReveal.restAfter);
  await tester.pumpAndSettle();
}

/// Settles past the moment the index's enlarged labels shrink.
Future<void> _unzoom(WidgetTester tester) async {
  await tester.pump(AlphabetIndexRail.magnifyHold);
  await tester.pumpAndSettle();
}

/// Moves the list a pixel and back, which brings the index out over it.
Future<void> _show(WidgetTester tester) async {
  final position = tester
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position;
  final at = position.pixels;
  position.jumpTo(at < position.maxScrollExtent ? at + 1 : at - 1);
  position.jumpTo(at);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

ItemChunk<String> _page(String initial, {required int total}) =>
    ItemChunk(items: List.generate(30, (i) => '$initial $i'), total: total);

Widget _paged(ChunkFetcher<String> fetch, {int revision = 0}) => MaterialApp(
  home: Scaffold(
    body: InfiniteListView<String>(
      prefetchExtent: 0,
      fetchChunk: fetch,
      refreshKey: revision,
      alphabetLabel: (name) => name[0],
      itemBuilder: (_, item, _, _) => SizedBox(height: 80, child: Text(item)),
    ),
  ),
);

void main() {
  test(
    'only alphabetical library endpoints participate, using folded initials',
    () {
      final label = libraryAlphabetFor('kalinka:localfiles:catalog:albums')!;
      for (final id in [
        'kalinka:qobuz:catalog:albums',
        'kalinka:localfiles:catalog:recent-albums',
        'kalinka:localfiles:catalog:library',
      ]) {
        expect(libraryAlphabetFor(id), isNull);
      }
      String? from(String name, [String id = 'test']) =>
          label(BrowseItem(id: id, name: name, canAdd: false, canBrowse: true));
      expect(from('… Équinoxe'), 'E');
      expect(from('1984'), '#');
      expect(from('юность'), 'Ю');
      expect(from('… 陈奕迅'), '陈');
      expect(from('🟢 𠀀樂'), '𠀀');
      expect(from('Straße'), 'S');
      expect(from('ßeta'), 'S');
      expect(from('가나다'), '가');
      expect(
        from('Singles', 'kalinka:localfiles:playlist:unknown_album'),
        isNull,
      );
    },
  );

  test('My Library folders index their subfolders, then their tracks', () {
    final label = libraryAlphabetFor('kalinka:localfiles:catalog:folder.x')!;
    expect(libraryAlphabetFor('kalinka:localfiles:catalog:files'), isNotNull);
    expect(libraryAlphabetFor('kalinka:drives:catalog:folder.x'), isNull);
    final folder = BrowseItem(
      id: 'kalinka:localfiles:catalog:folder.y',
      name: '1984 Live',
      canAdd: true,
      canBrowse: true,
      catalog: Catalog(
        id: 'kalinka:localfiles:catalog:folder.y',
        title: '1984 Live',
        previewConfig: Preview(type: PreviewType.folder),
      ),
    );
    final track = BrowseItem(
      id: 'kalinka:localfiles:track:1',
      name: 'Avalon',
      canAdd: true,
      canBrowse: false,
      track: Track(id: '1', title: 'Avalon', duration: 250),
    );
    expect(label(folder), '#');
    expect(label(track), AlphabetSection.tracks);
  });

  testWidgets(
    'a pinned entry and interleaved scripts retain their server order',
    (tester) async {
      const labels = ['#', 'A', 'А', '王', 'B', 'Б', '陈'];
      final items = [
        'pinned',
        for (final label in labels)
          for (var i = 0; i < 8; i++) '$label $i',
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InfiniteListView<String>(
              fetchChunk: (_, _) async =>
                  ItemChunk(items: items, total: items.length),
              alphabetLabel: (item) =>
                  item == 'pinned' ? null : item.characters.first,
              itemBuilder: (_, name, _, _) =>
                  SizedBox(height: 90, child: Text(name)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('pinned').hitTestable(), findsOneWidget);
      final rail = tester.widget<AlphabetIndexRail>(
        find.byType(AlphabetIndexRail),
      );
      expect(rail.entries.map((entry) => entry.label), labels);
      expect(rail.entries[1].id, isNot(rail.entries[2].id));
      expect(tester.widget<Text>(_glyph('А')).locale, const Locale('ru'));
      expect(tester.widget<Text>(_glyph('王')).locale, const Locale('zh'));
      await _show(tester);
      await tester.tap(_railSlot('Cyrillic А'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('А 0').hitTestable(), findsOneWidget);
      expect(_selectedLetter(tester), 'Cyrillic А');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(_selectedLetter(tester), 'Chinese 王');
      expect(find.text('王 0').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'an out-of-order page hands the list back to its usual scroller',
    (tester) async {
      await tester.pumpWidget(
        _paged((offset, _) async => _page(offset == 0 ? 'B' : 'A', total: 60)),
      );
      await tester.pumpAndSettle();
      await _show(tester);
      await tester.tap(_railSlot('B'));
      await tester.pumpAndSettle();
      expect(find.byType(AlphabetIndexRail), findsNothing);
      expect(find.byType(ShelfHeading), findsNothing);
      expect(find.text('B 0').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'a clamped grid choice survives a mode switch until ordinary scrolling',
    (tester) async {
      await tester.pumpWidget(_lettered(78, columns: 4));
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      await _show(tester);
      await tester.tap(_railSlot('Y'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(position.pixels, position.maxScrollExtent);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(position.pixels, position.maxScrollExtent);
      expect(_selectedLetter(tester), 'Z');
      position.jumpTo(1);
      await tester.pumpAndSettle();
      expect(_selectedLetter(tester), 'A');
      expect(position.pixels, 1);
      await tester.tap(_railSlot('B'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(position.pixels, 0);
      expect(_selectedLetter(tester), 'B');
      await tester.binding.setSurfaceSize(const Size(1024, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpAndSettle();
      expect(_selectedLetter(tester), 'B');
    },
  );

  testWidgets(
    'incoming pages freeze the gesture, extend a run and preserve the viewport',
    (tester) async {
      final pending = Completer<ItemChunk<String>>();
      final requests = <int>[];
      await tester.pumpWidget(
        _paged((offset, limit) async {
          requests.add(offset);
          if (offset > 0) return pending.future;
          return ItemChunk(
            items: [for (var i = 0; i < 30; i++) '${i < 20 ? 'A' : 'B'} $i'],
            total: 60,
          );
        }),
      );
      await tester.pumpAndSettle();
      final group = tester
          .widget<AlphabeticalList>(find.byType(AlphabeticalList))
          .sections
          .last;
      await _show(tester);
      final start = tester.getCenter(_railSlot('B'));
      final finger = await tester.startGesture(start);
      await tester.pumpAndSettle();
      final y = tester.getTopLeft(find.text('B 20')).dy;
      final offset = _pixels(tester);
      expect(requests, [0, 30]);
      pending.complete(
        ItemChunk(
          items: [for (var i = 30; i < 60; i++) '${i < 35 ? 'B' : 'C'} $i'],
          total: 60,
        ),
      );
      await tester.pumpAndSettle();
      final sections = tester
          .widget<AlphabeticalList>(find.byType(AlphabeticalList))
          .sections;
      expect(sections.map((s) => s.start), [0, 20, 35]);
      expect(sections[1], same(group));
      expect(tester.getTopLeft(find.text('B 20')).dy, y);
      expect(_pixels(tester), offset);
      expect(_railSlot('C'), findsNothing);
      await finger.moveBy(const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(_selectedLetter(tester), 'B');
      await finger.up();
      await tester.pumpAndSettle();
      expect(_railSlot('C'), findsOneWidget);
      expect(_selectedLetter(tester), 'B');
      expect(requests, [0, 30]);
    },
  );

  testWidgets('Down coalesces at a split run and can retry a failed page', (
    tester,
  ) async {
    final pending = Completer<ItemChunk<String>>();
    final requests = <int>[];
    await tester.pumpWidget(
      _paged((offset, limit) async {
        requests.add(offset);
        expect(limit, 30);
        if (offset == 0) return _page('A', total: 90);
        if (offset == 30) return pending.future;
        if (requests.length == 3) throw StateError('offline');
        return _page('B', total: 90);
      }),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(requests, [0]);
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(requests, [0, 30]);
    pending.complete(_page('A', total: 90));
    await tester.pumpAndSettle();
    expect(requests, [0, 30, 60]);
    expect(find.bySemanticsLabel('Retry'), findsWidgets);
    expect(_selectedLetter(tester), 'A');
    expect(primaryFocus?.debugLabel, 'Alphabet index');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(requests, [0, 30, 60, 60]);
    expect(_selectedLetter(tester), 'B');
    expect(primaryFocus?.debugLabel, 'Alphabet index');
  });

  testWidgets('Up supersedes a pending forward step at the first group', (
    tester,
  ) async {
    final next = Completer<ItemChunk<String>>();
    await tester.pumpWidget(
      _paged(
        (offset, _) async => offset == 0 ? _page('A', total: 60) : next.future,
      ),
    );
    await tester.pumpAndSettle();
    for (final key in [
      LogicalKeyboardKey.tab,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
    next.complete(_page('B', total: 60));
    await tester.pumpAndSettle();
    expect(_railSlot('B'), findsOneWidget);
    expect(_selectedLetter(tester), 'A');
    expect(_pixels(tester), 0);
    expect(primaryFocus?.debugLabel, 'Alphabet index');
  });

  testWidgets('the wheel scrolls the list, over the index too', (tester) async {
    await tester.pumpWidget(_lettered(78));
    await tester.pumpAndSettle();
    Future<void> wheel(Finder target) async {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: tester.getCenter(target),
          scrollDelta: const Offset(0, 90),
        ),
      );
      await tester.pumpAndSettle();
    }

    // At rest the index is hidden and the wheel moves the list beneath.
    final top = _pixels(tester);
    await wheel(_railSlot('J'));
    expect(_pixels(tester), closeTo(top + 90, .1));
    expect(_railShown(tester), 1);
    // Out under the pointer, the index passes the wheel on.
    await wheel(_railSlot('J'));
    expect(_pixels(tester), closeTo(top + 180, .1));
    expect(_railFont(tester, 'J'), 13);
    await wheel(find.byType(CustomScrollView));
    expect(_pixels(tester), closeTo(top + 270, .1));
  });

  testWidgets('select, Space and Escape enter the item without activating it', (
    tester,
  ) async {
    final pressed = <String>[];
    await tester.pumpWidget(_lettered(78, buttons: true, pressed: pressed));
    await tester.pumpAndSettle();
    final item = find.widgetWithText(TextButton, 'A 0');
    traversableFocusNodesIn(item).first.requestFocus();
    await tester.pump();
    for (final key in [
      LogicalKeyboardKey.select,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.escape,
    ]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(primaryFocus?.debugLabel, 'Alphabet index');
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(focusIsOn(item), isTrue);
      expect(pressed, isEmpty);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(pressed, ['A 0']);
  });

  testWidgets('one forward step stops paging through a very long run', (
    tester,
  ) async {
    final requests = <int>[];
    await tester.pumpWidget(
      _paged((offset, limit) async {
        requests.add(offset);
        return _page('A', total: 12000);
      }),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(requests, [0, 30, 60, 90]);
    expect(_selectedLetter(tester), 'A');
  });

  testWidgets('a refreshed snapshot rejects a late page and pending step', (
    tester,
  ) async {
    final stale = Completer<ItemChunk<String>>();
    final requests = <int>[];
    Future<void> show(int revision) async {
      await tester.pumpWidget(
        _paged((offset, _) async {
          requests.add(offset);
          if (revision == 1) return _page('M', total: 30);
          if (offset > 0) return stale.future;
          return _page('A', total: 60);
        }, revision: revision),
      );
      await tester.pumpAndSettle();
    }

    await show(0);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await show(1);
    stale.complete(_page('Z', total: 60));
    await tester.pumpAndSettle();
    expect(requests, [0, 30, 0]);
    expect(_selectedLetter(tester), 'M');
    expect(_railSlot('Z'), findsNothing);
    expect(primaryFocus?.debugLabel, 'Alphabet index');
  });

  for (final (catalog, rowType) in [
    ('tracks', SearchTrackRow),
    ('albums', SearchAlbumRow),
    ('files', SearchFolderRow),
  ]) {
    testWidgets('indexed $catalog rows keep their inset under the index', (
      tester,
    ) async {
      if (Platform.environment.containsKey('KALINKA_REVIEW_DIR')) {
        await tester.runAsync(loadAppFonts);
      }
      final capture = GlobalKey();
      final container = await pumpHomeShell(
        tester,
        size: const Size(1024, 600),
        queue: SettableQueue(queueOf(0)),
        api: _Library(groups: _alphabet.split(''), groupSize: 2),
        themed: true,
        captureKey: capture,
      );
      container
          .read(searchSessionProvider.notifier)
          .openCatalog(
            id: 'kalinka:localfiles:catalog:$catalog',
            title: catalog[0].toUpperCase() + catalog.substring(1),
            preview: catalog == 'tracks'
                ? Preview(
                    type: PreviewType.imageText,
                    contentType: PreviewContentType.track,
                  )
                : null,
            folderLayout: catalog == 'files',
          );
      await tester.pumpAndSettle();
      final row = find.byType(rowType).first;
      final rail = find.byType(AlphabetIndexRail);
      final listing = find.byType(AlphabeticalList);
      final scroll = find
          .descendant(of: listing, matching: find.byType(CustomScrollView))
          .first;
      final edge = tester.getTopRight(listing).dx;
      expect(tester.getTopRight(scroll).dx, edge);
      expect(tester.getTopRight(rail).dx, edge);
      expect(tester.getTopRight(row).dx, edge - 16);
      final dividers = find.descendant(
        of: listing,
        matching: find.byType(Divider),
      );
      expect(dividers, findsWidgets);
      expect(tester.getTopRight(dividers.last).dx, edge - 16);
      expect(_railShown(tester), 0);
      expect(_railSlot('E').hitTestable(), findsNothing);

      await tester.drag(scroll, const Offset(0, -60));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_railShown(tester), 1);
      await tester.tap(_railSlot('E'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(_selectedLetter(tester), 'E');
      expect(_railFont(tester, 'E'), 22);
      expect(tester.getTopRight(rail).dx, edge);
      expect(tester.getTopRight(row).dx, edge - 16);
      await captureForReview(tester, capture, '$catalog-list');
      await _unzoom(tester);
      expect(_railFont(tester, 'E'), 13);
      expect(_selectedLetter(tester), 'E');
      await captureForReview(tester, capture, '$catalog-list-compact');
      final finger = await tester.startGesture(
        tester.getCenter(_railSlot('F')),
      );
      await tester.pumpAndSettle();
      expect(_selectedLetter(tester), 'F');
      expect(_bubble, findsOneWidget);
      await finger.up();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(_selectedLetter(tester), 'G');
      expect(tester.getTopRight(row).dx, edge - 16);
    });
  }

  for (final size in [
    const Size(390, 844),
    const Size(1024, 600),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'My Library keeps a single rail across input changes at $size',
      (tester) async {
        if (Platform.environment.containsKey('KALINKA_REVIEW_DIR')) {
          await tester.runAsync(loadAppFonts);
        }
        final capture = GlobalKey();
        final container = await pumpHomeShell(
          tester,
          size: size,
          queue: SettableQueue(queueOf(0)),
          api: _Library(groups: _alphabet.split(''), groupSize: 4),
          themed: true,
          captureKey: capture,
        );
        container
            .read(searchSessionProvider.notifier)
            .openCatalog(
              id: 'kalinka:localfiles:catalog:albums',
              title: 'Albums',
              preview: Preview(
                type: PreviewType.imageText,
                contentType: PreviewContentType.album,
              ),
            );
        await tester.pumpAndSettle();
        final listing = find.byType(AlphabeticalList);
        final scroll = find
            .descendant(of: listing, matching: find.byType(CustomScrollView))
            .first;
        expect(_railShown(tester), 0);
        await tester.drag(scroll, const Offset(0, -60));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(_railShown(tester), 1);
        final controller = tester.widget<AlphabeticalList>(listing).controller;
        final width = tester.getSize(scroll).width;
        expect(width, tester.getSize(listing).width);
        final name = 'albums-${size.width.toInt()}';
        final finger = await tester.startGesture(
          tester.getCenter(_railSlot('H')),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: _bubble, matching: find.text('H')),
          findsOneWidget,
        );
        expect(
          tester.getTopRight(_bubble).dx,
          lessThan(tester.getTopLeft(find.byType(AlphabetIndexRail)).dx),
        );
        expect(_selectedLetter(tester), 'H');
        expect(_railFont(tester, 'H'), 22);
        await captureForReview(tester, capture, '$name-touch');
        await finger.up();
        await tester.pump(const Duration(milliseconds: 500));

        final offset = controller.offset;
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(_railSlot('K')));
        await tester.pumpAndSettle();
        expect(_bubble, findsNothing);
        expect(controller.offset, offset);
        expect(_selectedLetter(tester), 'H');
        expect(tester.getSize(scroll).width, width);
        await captureForReview(tester, capture, '$name-mouse');

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(_selectedLetter(tester), 'I');
        expect(_railFont(tester, 'I'), 22);
        expect(tester.getSize(scroll).width, width);
        expect(find.byType(AlphabetIndexRail), findsOneWidget);
        await captureForReview(tester, capture, '$name-focus');
        final focusedOffset = controller.offset;
        await _unzoom(tester);
        expect(_selectedLetter(tester), 'I');
        expect(_railFont(tester, 'I'), 13);
        expect(tester.getSize(scroll).width, width);
        expect(controller.offset, focusedOffset);
        await captureForReview(tester, capture, '$name-compact');
      },
    );
  }

  testWidgets('My Library album grid reaches the index with a TV remote', (
    tester,
  ) async {
    final container = await pumpHomeShell(
      tester,
      size: const Size(1280, 720),
      queue: SettableQueue(queueOf(0)),
      api: _Library(),
      overrides: [localDisplayKioskProvider.overrideWithValue(true)],
    );
    container
        .read(searchSessionProvider.notifier)
        .openCatalog(
          id: 'kalinka:localfiles:catalog:albums',
          title: 'Albums',
          preview: Preview(
            type: PreviewType.imageText,
            contentType: PreviewContentType.album,
          ),
        );
    await tester.pumpAndSettle();
    final cards = find.byType(ArtworkGridCard);
    traversableFocusNodesIn(cards.first).first.requestFocus();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    await tester.pump();
    for (
      var i = 0;
      i < 10 &&
          FocusManager.instance.primaryFocus?.debugLabel != 'Alphabet index';
      i++
    ) {
      await press(LogicalKeyboardKey.arrowRight);
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Alphabet index');
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.arrowLeft);
    final firstZ = find.widgetWithText(ArtworkGridCard, 'Zero 7 0');
    expect(focusIsOn(firstZ), isTrue);
    expect(firstZ.hitTestable(), findsOneWidget);
  });

  testWidgets('scrolling and a filtered reload update the visible index', (
    tester,
  ) async {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    Future<void> show(int count, int revision) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InfiniteListView<String>(
              chunkSize: 90,
              reloadKey: revision,
              alphabetLabel: (name) => name[0],
              fetchChunk: (_, _) async => ItemChunk(
                total: count,
                items: [
                  for (var i = 0; i < count; i++) '${alphabet[i ~/ 3]} $i',
                ],
              ),
              itemBuilder: (_, name, _, _) =>
                  SizedBox(height: 80, child: Text(name)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(78, 0);
    final scroll = find.byType(CustomScrollView);
    await tester.drag(scroll, const Offset(0, -650));
    await tester.pumpAndSettle();
    expect(_selectedLetter(tester), isNot('A'));
    await tester.binding.setSurfaceSize(const Size(480, 180));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(_railSlot(_selectedLetter(tester)).hitTestable(), findsOneWidget);
    await show(7, 1);
    expect(find.byType(ShelfHeading), findsNothing);
    expect(find.text('A 0').hitTestable(), findsOneWidget);
  });

  testWidgets('index waits for a pending refresh before paging', (
    tester,
  ) async {
    final requests = <int>[];
    final refresh = Completer<ItemChunk<String>>();
    final revision = ValueNotifier(0);
    addTearDown(revision.dispose);
    ItemChunk<String> page(String initial, int count, int total) => ItemChunk(
      total: total,
      items: List.generate(count, (i) => '$initial $i'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<int>(
            valueListenable: revision,
            builder: (_, key, _) => InfiniteListView<String>(
              refreshKey: key,
              alphabetLabel: (name) => name[0],
              fetchChunk: (offset, _) async {
                requests.add(offset);
                if (offset != 0) return page('Z', 20, 40);
                if (key != 0) return refresh.future;
                return page('A', 30, 60);
              },
              itemBuilder: (_, item, _, _) =>
                  SizedBox(height: 80, child: Text(item)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _show(tester);
    revision.value++;
    await tester.pump();
    await tester.tap(
      find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.properties.label == 'A' &&
            w.properties.button == true,
      ),
    );
    await tester.pump();
    expect(requests, [0, 0]);
    refresh.complete(page('M', 20, 40));
    await tester.pumpAndSettle();
    expect(requests, [0, 0, 20]);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ShelfHeading, 'A'), findsNothing);
    expect(find.widgetWithText(ShelfHeading, 'Z'), findsOneWidget);
  });

  for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
    testWidgets(
      'tap and scrub the compact alphabet in both directions with ${kind.name}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(375, 504));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: InfiniteListView<String>(
                chunkSize: 104,
                fetchChunk: (_, _) async => ItemChunk(
                  total: 104,
                  items: [
                    for (final letter in alphabet.split(''))
                      for (var i = 1; i <= 4; i++) '$letter $i',
                  ],
                ),
                alphabetLabel: (name) => name[0],
                itemBuilder: (_, name, _, _) =>
                    SizedBox(height: 145, child: Text(name)),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        const railSlot = _railSlot;
        double font(String label) => _railFont(tester, label);
        Finder heading(String label) =>
            find.widgetWithText(ShelfHeading, label);
        void atLetter(String label) {
          expect(
            tester.widget<Semantics>(railSlot(label)).properties.selected,
            isTrue,
          );
          expect(tester.getTopLeft(heading(label)).dy, closeTo(12, 1));
        }

        await _scrollBy(tester, 200);
        await tester.tap(railSlot('M'), kind: kind);
        await tester.pumpAndSettle();
        atLetter('M');
        expect(
          find.descendant(of: heading('M'), matching: find.byType(Divider)),
          findsNothing,
        );
        final touch = kind == PointerDeviceKind.touch;
        for (final (label, size) in [
          ('M', 22),
          ('L', 17),
          ('N', 17),
          ('K', 15),
          ('O', 15),
          ('A', 13),
          ('Z', 13),
        ]) {
          expect(font(label), size);
        }
        // A tap lifts at once: the bubble is for a finger held down.
        expect(_bubble, findsNothing);
        await tester.binding.setSurfaceSize(const Size(375, 240));
        await tester.pumpAndSettle();
        final drag = await tester.startGesture(
          tester.getCenter(railSlot('M')),
          kind: kind,
        );
        Future<void> slideTo(String label) async {
          await drag.moveTo(tester.getCenter(railSlot(label)));
          await tester.pumpAndSettle();
          atLetter(label);
          expect(font(label), 22);
          if (touch) {
            expect(
              find.descendant(of: _bubble, matching: find.text(label)),
              findsOneWidget,
            );
            expect(
              tester.getTopRight(_bubble).dx,
              lessThan(tester.getTopLeft(_railSlot(label)).dx),
            );
          } else {
            expect(_bubble, findsNothing);
          }
        }

        await slideTo('Z');
        await slideTo('A');
        await drag.up();
        await tester.pumpAndSettle();
        atLetter('A');
        expect(_bubble, findsNothing);
      },
    );
  }

  for (final columns in [1, 3]) {
    testWidgets(
      'remote indexes paged catalog and enters its first item ($columns columns)',
      (tester) async {
        final secondPage = Completer<void>();
        final items = [
          for (var i = 0; i < 65; i++) 'A $i',
          for (var i = 65; i < 94; i++) 'M $i',
          for (var i = 94; i < 128; i++) 'Z $i',
        ];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AppKeyboardNavigation(
                child: AppKeyboardRegion(
                  area: AppKeyboardArea.content,
                  child: InfiniteListView<String>(
                    columns: columns,
                    prefetchExtent: 0,
                    sliverHeader: const PinnedHeaderSliver(
                      child: SizedBox(height: 56),
                    ),
                    fastScrollPadding: const EdgeInsets.only(top: 56),
                    fetchChunk: (offset, limit) async {
                      if (offset > 0) await secondPage.future;
                      return ItemChunk(
                        items: items.sublist(
                          offset,
                          math.min(items.length, offset + limit),
                        ),
                        total: items.length,
                      );
                    },
                    alphabetLabel: (item) => item[0],
                    itemBuilder: (_, item, index, _) => SizedBox(
                      height: index.isEven ? 65 : 80,
                      child: TextButton(onPressed: () {}, child: Text(item)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        final first = find.widgetWithText(TextButton, 'A ${columns - 1}');
        traversableFocusNodesIn(first).first.requestFocus();
        await tester.pump();
        await press(LogicalKeyboardKey.arrowRight);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'Alphabet index',
        );
        await press(LogicalKeyboardKey.arrowDown);
        secondPage.complete();
        await tester.pumpAndSettle();
        // A list heads each letter. A grid runs on, so a letter can start
        // mid-row: its row comes to the top, under the gap above it.
        for (final (label, first) in [('M', 'M 65'), ('Z', 'Z 94')]) {
          if (columns == 1) {
            final heading = find.widgetWithText(ShelfHeading, label);
            expect(tester.getTopLeft(heading).dy, closeTo(68, 1));
          } else {
            expect(find.byType(ShelfHeading), findsNothing);
            final item = find.widgetWithText(TextButton, first);
            expect(tester.getTopLeft(item).dy, closeTo(56 + 16, 1));
          }
          if (label == 'M') await press(LogicalKeyboardKey.arrowDown);
        }
        await press(LogicalKeyboardKey.enter);
        expect(focusIsOn(find.widgetWithText(TextButton, 'Z 94')), isTrue);
      },
    );
  }

  final platforms = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.linux,
  });
  testWidgets('an indexed list keeps the scrollbar the index lies over', (
    tester,
  ) async {
    Finder scrollbar() => defaultTargetPlatform == TargetPlatform.android
        ? find.byType(FastScroller)
        : find.byType(Scrollbar);

    await tester.pumpWidget(_lettered(78, key: const ValueKey(78)));
    await tester.pumpAndSettle();
    expect(find.byType(AlphabeticalList), findsOneWidget);
    expect(scrollbar(), findsOneWidget);

    await tester.pumpWidget(_lettered(20, key: const ValueKey(20)));
    await tester.pumpAndSettle();
    expect(find.byType(AlphabeticalList), findsNothing);
    expect(scrollbar(), findsOneWidget);
  }, variant: platforms);

  testWidgets('a finger past either end selects A or Z, named beside it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_lettered(78));
    await tester.pumpAndSettle();
    await _scrollBy(tester, 200);
    final finger = await tester.startGesture(
      tester.getCenter(_railSlot('M')),
      kind: PointerDeviceKind.touch,
    );
    final rail = find.byType(AlphabetIndexRail);
    for (final (label, edge) in [('Z', 843.0), ('A', 1.0)]) {
      await finger.moveTo(Offset(tester.getCenter(_railSlot(label)).dx, edge));
      await tester.pumpAndSettle();
      expect(_selectedLetter(tester), label);
      expect(_railFont(tester, label), 22);
      expect(
        find.descendant(of: _bubble, matching: find.text(label)),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(_bubble).dy,
        greaterThanOrEqualTo(tester.getTopLeft(rail).dy),
      );
      expect(
        tester.getBottomLeft(_bubble).dy,
        lessThanOrEqualTo(tester.getBottomLeft(rail).dy),
      );
    }
    await finger.up();
    await tester.pump();
    expect(_bubble, findsNothing);
  });

  testWidgets(
    'keyboard enlargement gives way to the resting strip after a touch outside',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_lettered(78));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Alphabet index');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(_selectedLetter(tester), 'C');
      expect(_railFont(tester, 'C'), 22);
      expect(_railFont(tester, 'B'), 17);
      expect(_railFont(tester, 'A'), 15);
      expect(_railFont(tester, 'F'), 13);
      expect(_bubble, findsNothing);

      await tester.tapAt(
        tester.getCenter(find.byType(CustomScrollView)),
        kind: PointerDeviceKind.touch,
      );
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Alphabet index');
      for (final label in ['A', 'B', 'C']) {
        expect(_railFont(tester, label), 13);
      }
      await _rest(tester);
      expect(_railShown(tester), 0);
    },
  );

  testWidgets(
    'the index takes no width at rest and lies over the list while it moves',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final size in const [
        Size(390, 844),
        Size(1280, 720),
        Size(1280, 560),
        Size(500, 400),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(_lettered(78));
        await tester.pumpAndSettle();
        expect(tester.getSize(find.byType(CustomScrollView)).width, size.width);
        expect(_railShown(tester), 0);
        expect(_railSlot('B').hitTestable(), findsNothing);

        await _scrollBy(tester, 200);
        expect(tester.getSize(find.byType(CustomScrollView)).width, size.width);
        expect(_railShown(tester), 1);
        final rail = find.bySemanticsLabel('Alphabet index');
        expect(tester.getSize(rail).width, 50);
        expect(tester.getTopRight(rail).dx, size.width);
        expect(_railFont(tester, 'B'), 13);

        final finger = await tester.startGesture(
          tester.getCenter(_railSlot('B')),
        );
        await _rest(tester);
        expect(_railShown(tester), 1);
        await finger.up();
        // Enlarged labels hold the index out; then it rests.
        await _unzoom(tester);
        expect(_railShown(tester), 1);
        await _rest(tester);
        expect(_railShown(tester), 0);
        expect(_railSlot('B').hitTestable(), findsNothing);
      }
    },
    variant: TargetPlatformVariant.all(),
  );

  testWidgets(
    'keys moving focus through the list bring the index out until a pointer',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(tester.view.reset);
      final field = FocusNode();
      addTearDown(field.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextField(focusNode: field),
                Expanded(child: _lettered(78, buttons: true)),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // A touch hides focus frames: keys are not in use.
      await tester.tapAt(const Offset(20, 300), kind: PointerDeviceKind.touch);
      await tester.pumpAndSettle();
      await _rest(tester);
      expect(_railShown(tester), 0);
      final first = find.widgetWithText(TextButton, 'A 0');

      // Focus put in the list by a pointer or the app leaves it alone.
      traversableFocusNodesIn(first).first.requestFocus();
      await tester.pumpAndSettle();
      await _rest(tester);
      expect(_railShown(tester), 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(focusIsOn(find.widgetWithText(TextButton, 'A 1')), isTrue);
      expect(_railShown(tester), 1);
      await _rest(tester);
      await _rest(tester);
      expect(_railShown(tester), 1);
      expect(_railFont(tester, 'A'), 13);

      // Focus leaving the list lets it rest, and typing there doesn't count.
      field.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await _rest(tester);
      expect(_railShown(tester), 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(field.hasFocus, isFalse);
      expect(_railShown(tester), 1);
      await tester.tapAt(const Offset(400, 400));
      await _rest(tester);
      expect(_railShown(tester), 0);
    },
  );

  testWidgets(
    'a mouse on the desktop scrollbar drags it with the index kept away',
    (tester) async {
      await tester.pumpWidget(_lettered(78));
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(400, 300));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(const Offset(796, 20));
      await tester.pumpAndSettle();
      await mouse.down(const Offset(796, 20));
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await mouse.moveBy(const Offset(0, 30));
        await tester.pump();
      }
      expect(_pixels(tester), greaterThan(0));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_railShown(tester), 0);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(_railShown(tester), 0);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: const Offset(400, 300),
          scrollDelta: const Offset(0, 90),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_railShown(tester), 1);

      // A mouse moving over the index keeps it out; resting, it lets go.
      final slot = tester.getCenter(_railSlot('M'));
      await mouse.moveTo(slot);
      await tester.pump(const Duration(milliseconds: 1000));
      await mouse.moveTo(slot + const Offset(0, 2));
      await tester.pump(const Duration(milliseconds: 1000));
      expect(_railShown(tester), 1);
      await _rest(tester);
      expect(_railShown(tester), 0);

      // Out again, it leaves the scrollbar in reach and steps aside for it.
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: const Offset(400, 300),
          scrollDelta: const Offset(0, 90),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_railShown(tester), 1);
      final before = _pixels(tester);
      await mouse.moveTo(Offset(796, slot.dy));
      await tester.pump();
      await mouse.down(Offset(796, slot.dy));
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await mouse.moveBy(const Offset(0, 30));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_pixels(tester), isNot(before));
      expect(_railShown(tester), 0);
      await mouse.up();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('a phone\'s thumb stays in reach beside the index', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final thumb = find.byKey(const ValueKey('fast-scroll-thumb'));
    await tester.pumpWidget(_lettered(78));
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(_railShown(tester), 1);
    // Level with the letters, the thumb lies beside them, not under them.
    final grip = tester.getCenter(thumb);
    final letters = find.descendant(
      of: find.byType(AlphabetIndexRail),
      matching: find.byType(DecoratedBox),
    );
    expect(
      grip.dy,
      inInclusiveRange(
        tester.getTopLeft(letters.first).dy,
        tester.getBottomLeft(letters.first).dy,
      ),
    );
    expect(
      tester.getTopRight(letters.first).dx,
      lessThan(tester.getTopLeft(thumb).dx + 48 - 8),
    );
    final selected = _selectedLetter(tester);
    final before = position.pixels;
    final finger = await tester.startGesture(Offset(386, grip.dy));
    await finger.moveBy(const Offset(0, 40));
    await tester.pump();
    await finger.moveBy(const Offset(0, 120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(position.pixels, greaterThan(before + 600));
    expect(_bubble, findsNothing);
    expect(_railShown(tester), 0);
    await finger.up();
    expect(_selectedLetter(tester), isNot(selected));
  });

  testWidgets(
    'on a phone the arrow right off the last column reaches the index',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_lettered(78, columns: 2, buttons: true));
      await tester.pumpAndSettle();
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      traversableFocusNodesIn(find.widgetWithText(TextButton, 'A 0')).first
          .requestFocus();
      await tester.pump();
      await press(LogicalKeyboardKey.arrowRight);
      expect(focusIsOn(find.widgetWithText(TextButton, 'A 1')), isTrue);
      await press(LogicalKeyboardKey.arrowRight);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Alphabet index');
      await _rest(tester);
      expect(_railShown(tester), 1);

      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.arrowLeft);
      // B starts beside A's last, and focus goes to it, not to the row.
      expect(focusIsOn(find.widgetWithText(TextButton, 'B 3')), isTrue);
      await _rest(tester);
      expect(_railShown(tester), 1);
      await tester.tapAt(const Offset(100, 400), kind: PointerDeviceKind.touch);
      await _rest(tester);
      expect(_railShown(tester), 0);
    },
  );

  testWidgets('on a phone the list keeps the arrows handled around it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final arrows = <TraversalDirection>[];
    await tester.pumpWidget(
      _lettered(
        78,
        columns: 2,
        buttons: true,
        actions: {
          DirectionalFocusIntent: CallbackAction<DirectionalFocusIntent>(
            onInvoke: (intent) => arrows.add(intent.direction),
          ),
        },
      ),
    );
    await tester.pumpAndSettle();
    traversableFocusNodesIn(find.widgetWithText(TextButton, 'A 0')).first
        .requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(arrows, [TraversalDirection.down]);
    expect(focusIsOn(find.widgetWithText(TextButton, 'A 0')), isTrue);

    // Nothing around the list took focus right: the index does.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(arrows, [TraversalDirection.down, TraversalDirection.right]);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Alphabet index');
  });

  testWidgets('with a screen reader on a phone the index stays shown', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_lettered(78));
    await tester.pumpAndSettle();
    await _rest(tester);
    expect(_railShown(tester), 1);
    expect(
      tester
          .getSemantics(_railSlot('M'))
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isTrue,
    );
    semantics.dispose();
  });

  testWidgets(
    "on a phone a touch beside the index's letters reaches the list",
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final pressed = <String>[];
      await tester.pumpWidget(_lettered(30, buttons: true, pressed: pressed));
      await tester.pumpAndSettle();
      await _scrollBy(tester, 200);
      expect(_railShown(tester), 1);
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final scrolled = position.pixels;
      final above = Offset(386, tester.getTopLeft(_railSlot('A')).dy - 40);
      expect(above.dy, greaterThan(0));

      await tester.tapAt(above, kind: PointerDeviceKind.touch);
      await tester.pumpAndSettle();
      expect(position.pixels, scrolled);
      expect(pressed, hasLength(1));
    },
  );

  testWidgets(
    "a letter whose items share the next one's first row is current",
    (tester) async {
      double top(String name) => tester.getTopLeft(find.text(name)).dy;
      // Four to a row: A's three and B's first fill the first.
      await tester.pumpWidget(_lettered(78, columns: 4));
      await tester.pumpAndSettle();
      expect(top('A 0'), top('B 3'));
      expect(_selectedLetter(tester), 'A');
    },
  );

  testWidgets('a grid runs on through the letters, a list heads each', (
    tester,
  ) async {
    await tester.pumpWidget(_lettered(78, columns: 2, key: const Key('grid')));
    await tester.pumpAndSettle();
    double top(String name) => tester.getTopLeft(find.text(name)).dy;
    expect(find.byType(ShelfHeading), findsNothing);
    expect(top('B 3'), top('A 2'));

    await _show(tester);
    await tester.tap(_railSlot('N'));
    await tester.pumpAndSettle();
    expect(_selectedLetter(tester), 'N');
    expect(top('N 39'), closeTo(16, 1));
    expect(top('M 38'), top('N 39'));

    await tester.pumpWidget(_lettered(78, key: const Key('list')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ShelfHeading, 'A'), findsOneWidget);
  });

  testWidgets(
    "a folder's index ends with a note for its tracks, paging no further",
    (tester) async {
      final requests = <int>[];
      await tester.pumpWidget(_folder(40, 2000, requests: requests));
      await tester.pumpAndSettle();
      expect(requests, [0]);
      expect(find.bySemanticsLabel('More letters'), findsOneWidget);

      await _show(tester);
      await tester.tap(_railSlot('A'));
      await tester.pumpAndSettle();
      expect(requests, [0]);
      await tester.tap(_railSlot('J'));
      await tester.pumpAndSettle();
      expect(requests, [0, 30]);
      expect(find.bySemanticsLabel('More letters'), findsNothing);
      expect(find.byType(ShelfHeading), findsNothing);

      await tester.tap(_railSlot('Tracks'));
      await tester.pumpAndSettle();
      expect(_selectedLetter(tester), 'Tracks');
      expect(tester.getTopLeft(find.text('track 0')).dy, closeTo(0, 1));
    },
  );

  testWidgets('a folder is indexed by its subfolders alone', (tester) async {
    await tester.pumpWidget(_folder(14, 60));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Alphabet index'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_folder(15, 60));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Alphabet index'), findsOneWidget);
  });

  testWidgets(
    "on a phone the thumb takes over in a folder's long run of tracks",
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final thumb = find.byKey(const ValueKey('fast-scroll-thumb'));
      await tester.pumpWidget(_folder(40, 300));
      await tester.pumpAndSettle();
      await _scrollBy(tester, 200);
      expect(_railShown(tester), 1);
      expect(thumb, findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('track 10'),
        600,
        scrollable: find.byType(Scrollable).first,
      );
      await _scrollBy(tester, 200);
      await tester.pump(const Duration(milliseconds: 400));
      expect(_railShown(tester), 0);
      expect(thumb.hitTestable(), findsOneWidget);

      // Held up into the folders, the thumb stays until let go.
      final hold = await tester.startGesture(tester.getCenter(thumb));
      await hold.moveBy(const Offset(0, -40));
      await hold.moveBy(const Offset(0, -2000));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_pixels(tester), 0);
      expect(_railShown(tester), 0);
      expect(thumb, findsOneWidget);

      await hold.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_railShown(tester), 1);
    },
  );

  testWidgets(
    'where lists have no thumb or scrollbar the index keeps its place',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_folder(40, 300));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('track 10'),
        600,
        scrollable: find.byType(Scrollable).first,
      );
      await _scrollBy(tester, 200);
      expect(_railShown(tester), 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets("a folder's short run of tracks keeps the index", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 300);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_folder(20, 4));
    await tester.pumpAndSettle();
    await _show(tester);
    await tester.tap(_railSlot('Tracks'));
    await tester.pumpAndSettle();
    expect(_selectedLetter(tester), 'Tracks');
    await _unzoom(tester);
    await _rest(tester);
    expect(_railShown(tester), 0);
    // Too short to want the scrollbar alone, it brings the index out.
    await _scrollBy(tester, 10);
    expect(_selectedLetter(tester), 'Tracks');
    expect(_railShown(tester), 1);
    expect(_railSlot('A').hitTestable(), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    "on a desktop the scrollbar alone serves a folder's long run of tracks",
    (tester) async {
      await tester.pumpWidget(_folder(40, 300));
      await tester.pumpAndSettle();
      expect(find.byType(Scrollbar), findsOneWidget);
      await _scrollBy(tester, 200);
      expect(_railShown(tester), 1);

      await tester.scrollUntilVisible(
        find.text('track 10'),
        600,
        scrollable: find.byType(Scrollable).first,
      );
      await _scrollBy(tester, 200);
      await tester.pump(const Duration(milliseconds: 400));
      expect(_railShown(tester), 0);
      expect(find.byType(Scrollbar), findsOneWidget);
      // Keys still bring the index out, to jump back to the folders.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(_railShown(tester), 1);
      expect(_railSlot('A').hitTestable(), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  group('an index over places held for items to come', () {
    late List<(int, int)> asked;

    /// 1040 items, [run] to a letter.
    Future<ScrollPosition> pump(
      WidgetTester tester, {
      required int columns,
      int run = 40,
      VoidCallback? onPlace,
      void Function(BuildContext context)? onItem,
    }) async {
      asked = [];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InfiniteListView<String>(
              columns: columns,
              columnGap: 0,
              rowGap: 0,
              alphabetHeadings: false,
              alphabetLabel: (name) => name[0],
              itemPlaceholder: (_) {
                onPlace?.call();
                return const SizedBox(key: ValueKey('place'), height: 80);
              },
              fetchChunk: (offset, limit) async {
                asked.add((offset, limit));
                await Future<void>.delayed(const Duration(milliseconds: 100));
                return ItemChunk(
                  total: 1040,
                  items: [
                    for (var i = offset; i < offset + limit && i < 1040; i++)
                      '${_alphabet[i ~/ run]} $i',
                  ],
                );
              },
              itemBuilder: (_, name, _, _) => SizedBox(
                height: 80,
                child: Builder(
                  builder: (context) {
                    onItem?.call(context);
                    return Text(name);
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester
          .widget<AlphabeticalList>(find.byType(AlphabeticalList))
          .controller
          .position;
    }

    int loaded() => asked.last.$1 + asked.last.$2;

    for (final columns in [1, 4]) {
      final full = 1040 / columns * 80 - 600;

      testWidgets('is its full length, loading only what is near '
          '($columns columns)', (tester) async {
        final position = await pump(tester, columns: columns);
        expect(position.maxScrollExtent, closeTo(full, 1));
        expect(loaded(), lessThan(120));
        expect(_selectedLetter(tester), 'A');
        final before = loaded();
        await _rest(tester);
        expect(loaded(), before);
      });

      testWidgets('lands in place far down, and names the letter there '
          '($columns columns)', (tester) async {
        final position = await pump(tester, columns: columns);
        final last = _alphabet[(loaded() - 1) ~/ 40];
        asked.clear();
        // Item 600, in P.
        final to = 600 / columns * 80;
        position.jumpTo(to);
        await tester.pump();
        expect(find.byKey(const ValueKey('place')), findsWidgets);
        expect(position.pixels, to);
        await tester.pump();
        expect(_selectedLetter(tester), last);
        await tester.pumpAndSettle();
        expect(position.pixels, to);
        expect(tester.getTopLeft(find.text('P 600')), Offset.zero);
        expect(_selectedLetter(tester), 'P');
        expect(position.maxScrollExtent, closeTo(full, 1));
        expect(asked.length, lessThan(4));
        expect(loaded(), lessThan(760));
      });
    }

    testWidgets('goes far without building all on the way, or their images', (
      tester,
    ) async {
      var places = 0, eager = 0;
      final position = await pump(
        tester,
        columns: 1,
        onPlace: () => places++,
        onItem: (context) {
          if (!Scrollable.recommendDeferredLoadingForContext(context)) eager++;
        },
      );
      places = eager = 0;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('place')), findsNothing);
      expect(places, lessThan(300));
      expect(eager, lessThan(100));
      expect(
        Scrollable.recommendDeferredLoadingForContext(
          tester.element(find.textContaining('Z').first),
        ),
        isFalse,
      );
    });

    testWidgets('does not load all of a letter longer than a chunk', (
      tester,
    ) async {
      final position = await pump(tester, columns: 1, run: 500);
      expect(loaded(), lessThan(120));
      position.jumpTo(1600);
      await tester.pumpAndSettle();
      expect(loaded(), lessThan(120));
    });

    testWidgets('a loaded letter goes to the top, whatever has loaded', (
      tester,
    ) async {
      final position = await pump(tester, columns: 1);
      position.jumpTo(100 * 80);
      await tester.pumpAndSettle();
      await _show(tester);
      await tester.tap(_railSlot('B'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('B 40')), Offset.zero);
      expect(_selectedLetter(tester), 'B');
    });
  });

  group('an index the server gives', () {
    late List<(int, int)> asked;
    late int built;

    /// 5200 items, 200 to a letter after 3 ahead of them.
    Future<ScrollPosition> pump(
      WidgetTester tester, {
      required int columns,
      bool headings = true,
      Future<LetterStarts?> Function()? letters,
    }) async {
      asked = [];
      built = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InfiniteListView<String>(
              columns: columns,
              columnGap: 0,
              rowGap: 0,
              firstChunk: 50,
              alphabetHeadings: headings,
              alphabetLabel: (name) => name[0] == '-' ? null : name[0],
              fetchLetters:
                  letters ??
                  () async {
                    await Future<void>.delayed(
                      const Duration(milliseconds: 150),
                    );
                    return (
                      total: 5203,
                      runs: [
                        (0, null),
                        for (var i = 0; i < 26; i++)
                          (3 + i * 200, _alphabet[i]),
                      ],
                    );
                  },
              forget: (name) => name,
              itemPlaceholder: (_) {
                built++;
                return const SizedBox(key: ValueKey('place'), height: 80);
              },
              fetchChunk: (offset, limit) async {
                asked.add((offset, limit));
                await Future<void>.delayed(const Duration(milliseconds: 100));
                return ItemChunk(
                  total: 5203,
                  items: [
                    for (var i = offset; i < offset + limit && i < 5203; i++)
                      i < 3 ? '- $i' : '${_alphabet[(i - 3) ~/ 200]} $i',
                  ],
                );
              },
              itemBuilder: (_, name, _, _) {
                built++;
                return SizedBox(
                  height: 80,
                  child: TextButton(onPressed: () {}, child: Text(name)),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester
          .widget<AlphabeticalList>(find.byType(AlphabeticalList))
          .controller
          .position;
    }

    int items() => asked.fold(0, (sum, chunk) => sum + chunk.$2);
    final place = find.byKey(const ValueKey('place'));

    for (final columns in [1, 4]) {
      testWidgets('goes to any letter at once, reading that alone '
          '($columns columns)', (tester) async {
        await pump(tester, columns: columns);
        for (final letter in ['T', 'C', 'Y', 'A']) {
          asked.clear();
          built = 0;
          await _show(tester);
          await tester.tap(_railSlot(letter), kind: PointerDeviceKind.mouse);
          await tester.pumpAndSettle();
          final start = 3 + _alphabet.indexOf(letter) * 200;
          expect(find.text('$letter $start').hitTestable(), findsOneWidget);
          expect(place.hitTestable(), findsNothing);
          expect(_selectedLetter(tester), letter);
          final top = columns == 1
              ? tester.getTopLeft(find.byType(ShelfHeading).first).dy
              : tester.getTopLeft(find.text('$letter $start')).dy;
          expect(top, inInclusiveRange(-1, 30));
          expect(items(), lessThan(200));
          expect(built, lessThan(400));
        }
      });

      testWidgets('lays out only what is near on the way to an end and back '
          '($columns columns)', (tester) async {
        final position = await pump(tester, columns: columns);
        asked.clear();
        built = 0;
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(_selectedLetter(tester), 'Z');
        expect(place.hitTestable(), findsNothing);
        position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(find.text('- 0').hitTestable(), findsOneWidget);
        expect(_selectedLetter(tester), 'A');
        expect(items(), lessThan(400));
        expect(built, lessThan(800));
      });
    }

    testWidgets('scrolls back through the letters without a jump', (
      tester,
    ) async {
      final position = await pump(tester, columns: 1);
      position.jumpTo(position.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      String? watched;
      double? before;
      for (var i = 0; i < 200; i++) {
        if (watched != null && find.text(watched).evaluate().isNotEmpty) {
          before = tester.getTopLeft(find.text(watched)).dy;
        } else {
          before = null;
        }
        final pixels = position.pixels;
        position.jumpTo(pixels - 40);
        await tester.pump(const Duration(milliseconds: 50));
        if (before != null && find.text(watched!).evaluate().isNotEmpty) {
          expect(
            tester.getTopLeft(find.text(watched)).dy - before,
            closeTo(40, 1),
          );
        }
        watched = tester
            .widgetList<Text>(
              find.descendant(
                of: find.byType(TextButton),
                matching: find.byType(Text),
              ),
            )
            .first
            .data;
      }
    });

    testWidgets('takes focus into a letter once it has loaded', (tester) async {
      await pump(tester, columns: 1);
      await _show(tester);
      await tester.tap(_railSlot('C'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      Focus.of(tester.element(_glyph('C').first)).requestFocus();
      await tester.pumpAndSettle();
      for (var i = 0; i < 10; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      // What was on its way when it was pressed was for a letter passed by.
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      final letter = _selectedLetter(tester);
      expect(letter, 'M');
      expect(
        find.descendant(
          of: find.byWidget(primaryFocus!.context!.widget),
          matching: find.text('M 2403'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('is done without where there is none', (tester) async {
      await pump(tester, columns: 1, letters: () async => null);
      expect(_railSlot('Z'), findsNothing);
      expect(_selectedLetter(tester), 'A');
      await pump(
        tester,
        columns: 1,
        letters: () async => throw StateError('offline'),
      );
      expect(tester.takeException(), isNull);
      expect(_selectedLetter(tester), 'A');
    });

    test('is known of a page pinned or renamed', () {
      final page = CatalogPage.fromItem(
        BrowseItem.fromJson({
          'id': 'kalinka:other:catalog:albums',
          'name': 'Albums',
          'can_browse': true,
          'can_add': false,
          'catalog': {'id': 'albums', 'title': 'Albums', 'letter_index': true},
        }),
      );
      expect(page.letterIndex, isTrue);
      expect(
        CatalogPage.fromJson(page.toJson()).retitled('Mine').letterIndex,
        isTrue,
      );
    });

    test('has the digits under one entry, and none for what is ahead', () {
      expect(
        letterRuns(
          LetterIndex.fromJson({
            'total': 12,
            'letters': [
              {'letter': '', 'offset': 0},
              {'letter': '1', 'offset': 1},
              {'letter': '9', 'offset': 3},
              {'letter': 'A', 'offset': 5},
              {'letter': '\u0416', 'offset': 8},
            ],
            'tracks_offset': 9,
          }),
        ),
        [
          (0, null),
          (1, '#'),
          (5, 'A'),
          (8, '\u0416'),
          (9, AlphabetSection.tracks),
        ],
      );
    });
  });
}

double _pixels(WidgetTester tester) => tester
    .state<ScrollableState>(find.byType(Scrollable).first)
    .position
    .pixels;
