import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/playqueue_events.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/selection_state_provider.dart';
import 'package:kalinka/providers/source_modules_provider.dart';
import 'package:kalinka/providers/toast_provider.dart';
import 'package:kalinka/providers/wire_event_provider.dart'
    show playQueueEventBusProvider;
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/search_cards/artwork_grid_card.dart';
import 'package:kalinka/widgets/search_cards/browse_item_rows.dart';
import 'package:kalinka/widgets/search_cards/browse_navigation_scope.dart';
import 'package:kalinka/widgets/search_cards/item_menu.dart';
import 'package:kalinka/widgets/search_cards/row_play_button.dart';
import 'package:kalinka/widgets/search_cards/search_track_row.dart';

import 'support/favorites_server.dart';
import 'support/home_shell.dart';
import 'support/queue_api.dart';

const _album = 'kalinka:library:album:7';
const _artist = 'kalinka:library:artist:3';
const _folder = 'kalinka:library:catalog:folder.a2luZA';
const _path = '/music/Miles Davis/Kind of Blue/01 So What.flac';

/// Answers a folder's page by its id.
class _Api extends QueueApi with FavoritesServer {
  @override
  Future<BrowseItem> getMetadata(String id) async =>
      BrowseItem(id: id, name: 'Kind of Blue', canBrowse: true, canAdd: true);
}

BrowseItem _track({String source = 'library', bool file = true}) {
  final id = 'kalinka:$source:track:1';
  return BrowseItem(
    id: id,
    name: 'So What',
    canBrowse: false,
    canAdd: true,
    track: Track(
      id: id,
      title: 'So What',
      duration: 545,
      performer: Artist(id: _artist, name: 'Miles Davis'),
      album: Album(id: _album, title: 'Kind of Blue'),
      filePath: file ? _path : null,
      folderId: file ? _folder : null,
    ),
  );
}

final _albumItem = BrowseItem(
  id: _album,
  name: 'Kind of Blue',
  canBrowse: true,
  canAdd: true,
  album: Album(
    id: _album,
    title: 'Kind of Blue',
    artist: Artist(id: _artist, name: 'Miles Davis'),
  ),
);

BrowseItem _playlist({required bool canEdit}) => BrowseItem(
  id: 'kalinka:library:playlist:1',
  name: 'Late Night',
  canBrowse: true,
  canAdd: true,
  canEdit: canEdit,
  playlist: Playlist(
    id: 'kalinka:library:playlist:1',
    name: 'Late Night',
    trackCount: 3,
  ),
);

/// A source with pages to open and favourites to keep, unless told it has
/// none.
ModuleInfo _source(
  String name, {
  bool catalogs = true,
  bool favorites = true,
}) => ModuleInfo(
  name: name,
  title: name,
  enabled: true,
  state: ModuleState.ready,
  capabilities: [
    if (favorites) ModuleCapability.favorites,
    if (catalogs) ModuleCapability.catalogs,
  ],
);

final _labels = [for (final action in ItemMenuAction.values) action.label];

/// The menu's rows top to bottom, by what they say.
List<String> _rows(WidgetTester tester) {
  final texts = tester
      .widgetList<Text>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) =>
                w is MenuItemButton ||
                (w.key is ValueKey<String> &&
                    (w.key as ValueKey<String>).value.startsWith('item-menu-')),
          ),
          matching: find.byType(Text),
        ),
      )
      .map((text) => text.data ?? '')
      .where((label) => _labels.contains(label) || label.startsWith('Remove'))
      .toList();
  return texts.toSet().toList();
}

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget child, {
    required Size size,
    _Api? api,
    List<ModuleInfo>? sources,
    List<BrowseItem>? opened,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        kalinkaProxyProvider.overrideWithValue(api ?? _Api()),
        connectionStateProvider.overrideWith(SettableConnection.new),
        playerStateProvider.overrideWithValue(PlaybackState.empty),
        sourceModulesProvider.overrideWith(
          (ref) => sources ?? [_source('library')],
        ),
        playQueueEventBusProvider.overrideWith(
          (ref) => const Stream<PlayQueueEvent>.empty(),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: BrowseNavigationScope(
              onOpen: (item) => opened?.add(item),
              child: SingleChildScrollView(child: child),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  const wide = Size(1000, 800);
  const phone = Size(390, 800);
  final menuButton = find.byType(ItemMenuButton);

  testWidgets('a track row ends in a ⋮ that opens its menu by groups', (
    tester,
  ) async {
    await pump(tester, BrowseItemRows(items: [_track()]), size: wide);

    final row = tester.getRect(find.byType(BrowseItemRows));
    expect(tester.getRect(menuButton).right, closeTo(row.right, 0.01));

    await tester.tap(menuButton);
    await tester.pumpAndSettle();

    expect(_rows(tester), [
      'Play now',
      'Play next',
      'Add to queue',
      'Go to album',
      'Go to artist',
      'Open folder',
      'Show file path',
      'Add to favourites',
      'Add to collection',
    ]);
    // A popup under the button, its right edge under the button's, its
    // three groups apart.
    expect(find.text('TRACK'), findsNothing);
    final button = tester.getRect(menuButton);
    // The nearest is the row's own button; next out, the panel.
    final panel = tester.getRect(
      find
          .ancestor(of: find.text('Play now'), matching: find.byType(Material))
          .at(1),
    );
    expect(panel.top, greaterThanOrEqualTo(button.bottom));
    expect(panel.right, closeTo(button.right, 0.01));
    expect(panel.width, 256);
    final menu = find
        .ancestor(of: find.text('Play now'), matching: find.byType(Column))
        .first;
    expect(
      find.descendant(of: menu, matching: find.byType(Divider)),
      findsNWidgets(2),
    );
  });

  testWidgets('every kind of row ends its ⋮ at the same edge', (tester) async {
    for (final size in [phone, wide]) {
      await pump(
        tester,
        BrowseItemRows(items: [_track(), _albumItem]),
        size: size,
      );
      final edges = [
        for (final button in menuButton.evaluate())
          tester.getRect(find.byWidget(button.widget)).right,
      ];
      expect(edges, [size.width, size.width]);
    }
  });

  testWidgets('the menu draws its icons large, level with their labels', (
    tester,
  ) async {
    for (final (size, icon) in [(phone, 22.0), (wide, 28.0)]) {
      await pump(tester, BrowseItemRows(items: [_track()]), size: size);
      await tester.tap(menuButton);
      await tester.pumpAndSettle();
      for (final action in [ItemMenuAction.playNext, ItemMenuAction.collect]) {
        final glyph = find.byIcon(action.icon);
        final style = IconTheme.of(tester.element(glyph));
        expect(tester.widget<Icon>(glyph).size ?? style.size, icon);
        expect(
          tester.getCenter(glyph).dy,
          closeTo(tester.getCenter(find.text(action.label)).dy, 1),
        );
      }
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
    }
  });

  for (final (kind, item) in [
    ('album', _albumItem),
    ('playlist', _playlist(canEdit: false)),
    ('collection', _playlist(canEdit: true)),
  ]) {
    testWidgets('a row of kind $kind has a play button only where it fits', (
      tester,
    ) async {
      await pump(tester, BrowseItemRows(items: [item]), size: phone);
      expect(find.byType(RowPlayButton), findsNothing);
      await tester.tap(menuButton);
      await tester.pumpAndSettle();
      expect(find.text('Play now'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      await pump(tester, BrowseItemRows(items: [item]), size: wide);
      expect(find.byType(RowPlayButton), findsOneWidget);
    });
  }

  testWidgets('Play next and Add to queue act on the track alone', (
    tester,
  ) async {
    final api = _Api();
    await pump(
      tester,
      BrowseItemRows(items: [_track()]),
      size: wide,
      api: api,
    );

    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play next'));
    await tester.pumpAndSettle();
    expect(find.text('Add to queue'), findsNothing);

    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to queue'));
    await tester.pumpAndSettle();

    expect(api.added.map((a) => a.$1), [
      ['kalinka:library:track:1'],
      ['kalinka:library:track:1'],
    ]);
    expect(api.added.last.$2, isNull);
  });

  testWidgets('Go to album and Open folder open pages where the row is', (
    tester,
  ) async {
    final opened = <BrowseItem>[];
    await pump(
      tester,
      BrowseItemRows(items: [_track()]),
      size: wide,
      opened: opened,
    );

    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go to album'));
    await tester.pumpAndSettle();
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open folder'));
    await tester.pumpAndSettle();

    expect(opened.map((item) => item.id), [_album, _folder]);
  });

  testWidgets('copies the file path', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final container = await pump(
      tester,
      BrowseItemRows(items: [_track()]),
      size: wide,
    );

    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show file path'));
    await tester.pumpAndSettle();
    expect(find.text(_path, findRichText: true), findsOneWidget);
    await tester.tap(find.text('Copy path'));
    await tester.pumpAndSettle();

    expect(copied, [_path]);
    expect(container.read(toastProvider).map((t) => t.message), [
      'Path copied',
    ]);
  });

  testWidgets('offers no file, album or artist it cannot open', (tester) async {
    await pump(
      tester,
      BrowseItemRows(items: [_track(file: false)]),
      size: wide,
      sources: [_source('library', catalogs: false)],
    );

    await tester.tap(menuButton);
    await tester.pumpAndSettle();

    expect(_rows(tester), [
      'Play now',
      'Play next',
      'Add to queue',
      'Add to favourites',
      'Add to collection',
    ]);
  });

  testWidgets('has no ⋮ where nothing applies, its room kept', (tester) async {
    final stream = BrowseItem(
      id: 'kalinka:radio:track:2',
      name: 'Live',
      canBrowse: false,
      canAdd: false,
      track: Track(id: 'kalinka:radio:track:2', title: 'Live', duration: 545),
    );
    await pump(
      tester,
      BrowseItemRows(items: [_track(), stream]),
      size: wide,
      sources: [
        _source('library'),
        _source('radio', catalogs: false, favorites: false),
      ],
    );

    expect(menuButton, findsNWidgets(2));
    expect(find.byIcon(Icons.more_vert_rounded), findsOneWidget);
    final times = find.text('9:05');
    expect(
      tester.getRect(times.first).right,
      closeTo(tester.getRect(times.last).right, 0.01),
    );
  });

  testWidgets('leaves out the album or folder page it is already on', (
    tester,
  ) async {
    await pump(
      tester,
      Column(
        children: [
          SearchTrackRow(item: _track(), albumTrackNumber: 1),
          SearchTrackRow(item: _track(), folderTrackNumber: 1),
        ],
      ),
      size: wide,
    );

    await tester.tap(menuButton.first);
    await tester.pumpAndSettle();
    expect(find.text('Go to album'), findsNothing);
    expect(find.text('Open folder'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(menuButton.last);
    await tester.pumpAndSettle();
    expect(find.text('Go to album'), findsOneWidget);
    expect(find.text('Open folder'), findsNothing);
  });

  testWidgets('marks a favourite and says so the next time', (tester) async {
    final api = _Api();
    await pump(
      tester,
      BrowseItemRows(items: [_track()]),
      size: wide,
      api: api,
    );

    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to favourites'));
    await tester.pumpAndSettle();
    await tester.tap(menuButton);
    await tester.pumpAndSettle();

    expect(api.marked, ['kalinka:library:track:1']);
    expect(find.text('Remove from favourites'), findsOneWidget);
  });

  testWidgets('is a bottom sheet on a phone, acted on once it closes', (
    tester,
  ) async {
    final api = _Api();
    await pump(
      tester,
      BrowseItemRows(items: [_track()]),
      size: phone,
      api: api,
    );

    await tester.tap(menuButton);
    await tester.pumpAndSettle();

    expect(find.text('TRACK'), findsOneWidget);
    expect(find.text('So What · Miles Davis'), findsOneWidget);
    expect(find.byType(MenuItemButton), findsNothing);

    await tester.tap(find.text('Add to queue'));
    await tester.pumpAndSettle();

    expect(find.text('TRACK'), findsNothing);
    expect(api.added.single.$1, ['kalinka:library:track:1']);
  });

  testWidgets('an album card has its ⋮ beside its name, and plays it whole', (
    tester,
  ) async {
    final api = _Api();
    await pump(
      tester,
      SizedBox(width: 200, child: ArtworkGridCard(item: _albumItem)),
      size: wide,
      api: api,
    );

    // Beside the name, centred on its line, the glyph centred in its
    // circle.
    final name = tester.getRect(find.text('Kind of Blue'));
    final menu = tester.getRect(find.byType(IconButton));
    final glyph = tester.getRect(find.byIcon(Icons.more_vert_rounded));
    final line = TextPainter(
      text: TextSpan(text: ' ', style: KalinkaTextStyles.trackRowTitle),
      textDirection: TextDirection.ltr,
    )..layout();
    addTearDown(line.dispose);
    expect(menu.left, greaterThanOrEqualTo(name.right));
    expect(menu.center.dy, closeTo(name.top + line.height / 2, 0.5));
    expect(glyph.center.dx, closeTo(menu.center.dx, 0.01));
    expect(glyph.center.dy, closeTo(menu.center.dy, 0.01));

    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    expect(_rows(tester), [
      'Play now',
      'Play next',
      'Add to queue',
      'Go to artist',
      'Add to favourites',
      'Add to collection',
    ]);

    await tester.tap(find.text('Play now'));
    await tester.pumpAndSettle();
    expect(api.replaced.single, [_album]);
    expect(api.played.single, 0);
  });

  testWidgets('Shift+F10 on a focused card opens its menu at the first row', (
    tester,
  ) async {
    await pump(
      tester,
      SizedBox(width: 200, child: ArtworkGridCard(item: _albumItem)),
      size: wide,
    );

    // One stop per card: the ⋮ is no stop of its own.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(
      Focus.of(tester.element(find.byIcon(Icons.more_vert_rounded))).hasFocus,
      isFalse,
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();

    final first = find.byKey(const ValueKey('item-menu-play'));
    expect(first, findsOneWidget);
    expect(
      Focus.of(
        tester.element(
          find.descendant(of: first, matching: find.text('Play now')),
        ),
      ).hasPrimaryFocus,
      isTrue,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(first, findsNothing);
  });

  testWidgets('goes with its room while tracks are picked', (tester) async {
    for (final size in [phone, wide]) {
      final container = await pump(
        tester,
        BrowseItemRows(items: [_track()]),
        size: size,
      );
      final row = tester.getRect(find.byType(SearchTrackRow));

      container
          .read(selectionStateProvider.notifier)
          .enterSelectionMode('another');
      await tester.pumpAndSettle();

      expect(menuButton, findsNothing);
      final time = tester.getRect(find.text('9:05'));
      expect(time.right, closeTo(size.width - 8, 0.01));
      if (size == wide) {
        expect(
          tester.getRect(find.text('TIME')).right,
          closeTo(time.right, 0.01),
        );
      }
      expect(tester.getRect(find.byType(SearchTrackRow)), row);
    }
  });

  testWidgets('every row a tap would pick is marked while picking', (
    tester,
  ) async {
    final container = await pump(
      tester,
      BrowseItemRows(
        items: [
          _track(),
          _albumItem,
          _playlist(canEdit: false),
          _playlist(canEdit: true),
        ],
      ),
      size: phone,
    );
    final empty = find.byIcon(Icons.circle_outlined);
    expect(empty, findsNothing);

    container
        .read(selectionStateProvider.notifier)
        .enterSelectionMode('another');
    await tester.pumpAndSettle();
    expect(empty, findsNWidgets(4));

    await tester.tap(find.text('So What'));
    await tester.pumpAndSettle();
    expect(empty, findsNWidgets(3));
    expect(find.byIcon(Icons.check), findsOneWidget);
  });
}
