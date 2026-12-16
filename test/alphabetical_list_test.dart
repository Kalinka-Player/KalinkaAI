import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/search_session_provider.dart';
import 'package:kalinka/utils/library_alphabet.dart';
import 'package:kalinka/widgets/alphabetical_list.dart';
import 'package:kalinka/widgets/fast_scroller.dart';
import 'package:kalinka/widgets/infinite_list_view.dart';
import 'package:kalinka/widgets/keyboard/app_keyboard_navigation.dart';
import 'package:kalinka/widgets/scroll_reveal.dart';
import 'package:kalinka/widgets/scrub_bubble.dart';
import 'package:kalinka/widgets/search_cards/artwork_grid_card.dart';
import 'package:kalinka/widgets/shelf_heading.dart';

import 'support/focus.dart';
import 'support/home_shell.dart';

class _Library extends HomeApi {
  @override
  Future<BrowseItemsList> browse(
    String id, {
    int offset = 0,
    int limit = 10,
    String? filter,
  }) async {
    const letters = ['Air', 'Massive Attack', 'Zero 7'];
    final items = [
      for (var i = offset; i < math.min(90, offset + limit); i++)
        BrowseItem(
          id: 'kalinka:localfiles:album:$i',
          canAdd: true,
          canBrowse: true,
          album: Album(id: 'a$i', title: '${letters[i ~/ 30]} ${i % 30}'),
        ),
    ];
    return BrowseItemsList(offset, limit, 90, items);
  }
}

Finder _railSlot(String label) => find.byWidgetPredicate(
  (w) =>
      w is Semantics &&
      w.properties.label == label &&
      w.properties.button == true,
);

/// The initial the index marks as where the list is.
String _selectedLetter(WidgetTester tester) => tester
    .widgetList<Semantics>(
      find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.properties.button == true &&
            w.properties.selected == true,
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

/// How far shown the index lying over a phone's list is.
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

/// Scrolls the list, and lets the index over a phone's list fade in.
Future<void> _scrollBy(WidgetTester tester, double by) async {
  await tester.drag(find.byType(CustomScrollView), Offset(0, -by));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

/// Settles past the moment an index over a phone's list rests after.
Future<void> _rest(WidgetTester tester) async {
  await tester.pump(ScrollReveal.restAfter);
  await tester.pumpAndSettle();
}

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
    expect(find.text(_selectedLetter(tester)).hitTestable(), findsWidgets);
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
        await tester.binding.setSurfaceSize(const Size(375, 525));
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

        await tester.tap(railSlot('M'), kind: kind);
        await tester.pumpAndSettle();
        atLetter('M');
        final bubble = find.byType(ScrubBubble);
        expect(bubble, findsNothing);
        expect(
          find.descendant(of: heading('M'), matching: find.byType(Divider)),
          findsNothing,
        );
        final touch = kind == PointerDeviceKind.touch;
        if (touch) {
          // A finger hides the letter under it, so none is enlarged there.
          for (final label in ['L', 'N', 'K', 'O']) {
            expect(font(label), font('M'));
          }
        } else {
          expect(font('M'), greaterThan(font('L')));
          expect(font('L'), equals(font('N')));
          expect(font('L'), greaterThan(font('K')));
          expect(font('K'), equals(font('O')));
        }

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
          if (!touch) {
            expect(bubble, findsNothing);
            return;
          }
          expect(
            find.descendant(of: bubble, matching: find.text(label)),
            findsOneWidget,
          );
          expect(
            tester.getTopRight(bubble).dx,
            lessThan(tester.getTopLeft(railSlot(label)).dx),
          );
        }

        await slideTo('Z');
        await slideTo('A');
        await drag.up();
        await tester.pumpAndSettle();
        atLetter('A');
        expect(bubble, findsNothing);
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
  testWidgets(
    'the index stands in for the scrollbar, which a short list keeps',
    (tester) async {
      Finder scrollbar() => defaultTargetPlatform == TargetPlatform.android
          ? find.byType(FastScroller)
          : find.byType(Scrollbar);

      await tester.pumpWidget(_lettered(78, key: const ValueKey(78)));
      await tester.pumpAndSettle();
      expect(find.byType(AlphabeticalList), findsOneWidget);
      expect(find.byType(FastScroller), findsNothing);
      expect(find.byType(Scrollbar), findsNothing);

      await tester.pumpWidget(_lettered(20, key: const ValueKey(20)));
      await tester.pumpAndSettle();
      expect(find.byType(AlphabeticalList), findsNothing);
      expect(scrollbar(), findsOneWidget);
    },
    variant: platforms,
  );

  testWidgets('a finger past either end leaves the bubble beside A or Z', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_lettered(78));
    await tester.pumpAndSettle();
    await _scrollBy(tester, 200);
    final bubble = find.byType(ScrubBubble);
    final finger = await tester.startGesture(
      tester.getCenter(_railSlot('M')),
      kind: PointerDeviceKind.touch,
    );
    for (final (label, edge) in [('Z', 843.0), ('A', 1.0)]) {
      await finger.moveTo(Offset(tester.getCenter(_railSlot(label)).dx, edge));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: bubble, matching: find.text(label)),
        findsOneWidget,
      );
      expect(
        tester.getCenter(bubble).dy,
        closeTo(tester.getCenter(_railSlot(label)).dy, 0.5),
      );
    }
    await finger.up();
  });

  testWidgets(
    'a keyboard enlarges the initial it moves to, a finger does not',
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
      expect(_railFont(tester, 'C'), 24);
      expect(_railFont(tester, 'B'), 20);
      expect(_railFont(tester, 'A'), 17);
      expect(find.byType(ScrubBubble), findsNothing);

      await tester.tapAt(
        tester.getCenter(find.byType(CustomScrollView)),
        kind: PointerDeviceKind.touch,
      );
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Alphabet index');
      for (final label in ['A', 'B', 'C']) {
        expect(_railFont(tester, label), 12);
      }
      await _rest(tester);
      expect(_railShown(tester), 0);
    },
  );

  testWidgets(
    'on a phone the index is narrower and its initials smaller at rest',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<double> railOn(Size size) async {
        tester.view.physicalSize = size;
        await tester.pumpWidget(_lettered(78));
        await tester.pumpAndSettle();
        expect(_railFont(tester, 'B'), _railFont(tester, 'A'));
        return tester.getSize(find.bySemanticsLabel('Alphabet index')).width;
      }

      expect(await railOn(const Size(390, 844)), 36);
      expect(_railFont(tester, 'A'), 12);
      expect(await railOn(const Size(1280, 720)), 48);
      expect(_railFont(tester, 'A'), 14);
      expect(tester.getSize(find.byType(CustomScrollView)).width, 1280 - 48);
    },
  );

  testWidgets('on a phone the index lies over the list, shown while it moves', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_lettered(78));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(CustomScrollView)).width, 390);
    expect(_railShown(tester), 0);
    expect(_railSlot('M').hitTestable(), findsNothing);

    await _scrollBy(tester, 200);
    expect(_railShown(tester), 1);
    expect(_railSlot('M').hitTestable(), findsOneWidget);

    final finger = await tester.startGesture(
      tester.getCenter(_railSlot('M')),
      kind: PointerDeviceKind.touch,
    );
    await _rest(tester);
    expect(_railShown(tester), 1);
    await finger.up();
    await _rest(tester);
    expect(_railShown(tester), 0);
    expect(_railSlot('M').hitTestable(), findsNothing);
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
      expect(find.text('…'), findsOneWidget);

      await tester.tap(_railSlot('A'));
      await tester.pumpAndSettle();
      expect(requests, [0, 30]);
      expect(find.text('…'), findsNothing);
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
      expect(thumb, findsNothing);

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
      expect(thumb, findsNothing);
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

  testWidgets(
    "on a desktop a folder's long run of tracks has its scrollbar back",
    (tester) async {
      await tester.pumpWidget(_folder(40, 300));
      await tester.pumpAndSettle();
      expect(find.byType(Scrollbar), findsNothing);

      await tester.scrollUntilVisible(
        find.text('track 10'),
        600,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.byType(Scrollbar), findsOneWidget);
      // Beside it, the index stays to jump back to the folders.
      expect(_railSlot('A').hitTestable(), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}

double _pixels(WidgetTester tester) => tester
    .state<ScrollableState>(find.byType(Scrollable).first)
    .position
    .pixels;
