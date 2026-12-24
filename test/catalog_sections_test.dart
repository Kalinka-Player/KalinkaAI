import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/widgets/home/preview_shelf.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kalinka/data_model/browse_filters.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/providers/box_control_provider.dart';
import 'package:kalinka/providers/collections_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/listing_presentation_provider.dart';
import 'package:kalinka/providers/pinned_catalogs_provider.dart';
import 'package:kalinka/providers/search_session_provider.dart';
import 'package:kalinka/providers/shelf_preview_provider.dart';
import 'package:kalinka/widgets/browse_rows_shimmer.dart';
import 'package:kalinka/widgets/loading_shimmer.dart';
import 'package:kalinka/widgets/procedural_album_art.dart';
import 'package:kalinka/widgets/search/catalog_page_view.dart';
import 'package:kalinka/widgets/search_cards/artwork_grid_card.dart';
import 'package:kalinka/widgets/search_cards/search_track_row.dart';

const _textField = FilterSpec(
  id: 'q',
  kind: FilterKind.text,
  label: 'Search your library',
);
const _typeField = FilterSpec(
  id: 'type',
  kind: FilterKind.choice,
  label: 'Type',
  ops: [FilterOp.any],
);
const _genreField = FilterSpec(
  id: 'genre',
  kind: FilterKind.choice,
  label: 'Genre',
  ops: [FilterOp.any],
);
const _decadeField = FilterSpec(
  id: 'decade',
  kind: FilterKind.choice,
  label: 'Decade',
  ops: [FilterOp.any],
);

BrowseItem _section({
  required String id,
  required String name,
  required PreviewContentType contentType,
  List<FilterSpec> filters = const [_textField, _genreField],
}) {
  return BrowseItem(
    id: id,
    name: name,
    canBrowse: true,
    canAdd: false,
    catalog: Catalog(
      id: id,
      title: name,
      filters: filters,
      role: CatalogRole.library,
      previewConfig: Preview(
        type: PreviewType.imageText,
        contentType: contentType,
        itemsCount: 3,
        cardSize: CardSize.small,
      ),
    ),
  );
}

final _sections = [
  _section(
    id: 'kalinka:localfiles:catalog:artists',
    name: 'Artists',
    contentType: PreviewContentType.artist,
  ),
  _section(
    id: 'kalinka:localfiles:catalog:albums',
    name: 'Albums',
    contentType: PreviewContentType.album,
  ),
];

BrowseItem _album(String id, String title) => BrowseItem(
  id: id,
  name: title,
  canBrowse: true,
  canAdd: false,
  album: Album(id: id, title: title),
);

CatalogPage get _libraryPage => CatalogPage.category(
  id: 'kalinka:localfiles:catalog:library',
  title: 'My Library',
  filters: const [_textField, _typeField, _genreField],
  sections: _sections,
);

/// Answers each browse from a per-catalog script, and records what it was
/// asked, so a test can tell which listing the page actually requested.
class _ScriptedBrowseApi implements KalinkaPlayerProxy {
  final Map<String, List<BrowseItem>> byCatalog;
  final List<({String id, String? filter, int limit})> calls = [];

  /// Held open by a test that wants to see the shelves while they load.
  final Completer<void>? gate;

  /// Every filtered browse comes back empty.
  final bool filteredOut;

  _ScriptedBrowseApi(this.byCatalog, {this.gate, this.filteredOut = false});

  @override
  Future<BrowseItemsList> browse(
    String id, {
    int offset = 0,
    int limit = 10,
    String? filter,
  }) async {
    calls.add((id: id, filter: filter, limit: limit));
    if (gate != null) await gate!.future;
    final items = filteredOut && filter != null
        ? const <BrowseItem>[]
        : byCatalog[id] ?? const <BrowseItem>[];
    return BrowseItemsList(
      offset,
      limit,
      items.length,
      items.skip(offset).take(limit).toList(),
    );
  }

  @override
  Future<FilterValueList> getFilterValues(
    String catalogId,
    String field, {
    int offset = 0,
    int limit = 50,
    String query = '',
  }) async => const FilterValueList(offset: 0, limit: 50, total: 0, items: []);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

late SharedPreferences _prefs;

typedef _Harness = ({_ScriptedBrowseApi api, ProviderContainer container});

Future<_Harness> _pump(
  WidgetTester tester, {
  Map<String, List<BrowseItem>> catalogs = const {},
  Completer<void>? gate,
  List<BrowseItem>? sections,
  CatalogPage? initialPage,
  bool filteredOut = false,
  List<FilterSpec> filters = const [_textField, _typeField, _genreField],
}) async {
  final page =
      initialPage ??
      CatalogPage.category(
        id: 'kalinka:localfiles:catalog:library',
        title: 'My Library',
        filters: filters,
        sections: sections ?? _sections,
      );
  final api = _ScriptedBrowseApi(
    catalogs,
    gate: gate,
    filteredOut: filteredOut,
  );
  final container = ProviderContainer(
    overrides: [
      kalinkaProxyProvider.overrideWithValue(api),
      sharedPrefsProvider.overrideWithValue(_prefs),
      serverStorageKeyProvider.overrideWithValue(
        ServerStorageKey.ofServer('demo', confirmed: true),
      ),
    ],
  );
  addTearDown(container.dispose);
  container
      .read(searchSessionProvider.notifier)
      .openCatalog(
        id: page.id!,
        title: page.title!,
        filters: page.filters,
        sections: page.sections,
        preview: page.preview,
      );

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) {
              final shown = ref.watch(searchSessionProvider).catalogPage;
              return CatalogPageView(
                key: ValueKey(shown.id),
                page: shown,
                onBackToCatalogs: () {},
              );
            },
          ),
        ),
      ),
    ),
  );
  if (gate == null) await tester.pumpAndSettle();
  return (api: api, container: container);
}

void _reopen(ProviderContainer container) {
  final session = container.read(searchSessionProvider.notifier);
  final page = _libraryPage;
  session.backToCatalogsRoot();
  session.openCatalog(
    id: page.id!,
    title: page.title!,
    filters: page.filters,
    sections: page.sections,
  );
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _prefs = await SharedPreferences.getInstance();
  });

  group('discovery', () {
    const root = 'kalinka:demo:catalog:jazz';
    final page = CatalogPage.category(
      id: root,
      title: 'Jazz',
      preview: Preview(type: PreviewType.imageText),
    );
    BrowseItem shelf(
      String title,
      String? kind, {
      String role = 'discovery',
      int limit = 12,
    }) {
      final id = 'kalinka:demo:catalog:$title';
      return BrowseItem.fromJson({
        'id': id,
        'name': title,
        'can_browse': true,
        'can_add': false,
        'catalog': {
          'id': id,
          'title': title,
          'role': role,
          'preview_config': {
            'type': 'carousel',
            'content_type': kind,
            'items_count': limit,
          },
        },
      });
    }

    BrowseItem mix(int i) {
      final id = 'kalinka:demo:catalog:mix-$i';
      return BrowseItem(
        id: id,
        canBrowse: true,
        canAdd: true,
        catalog: Catalog(
          id: id,
          title: 'Mix $i',
          image: AlbumImage(aspectRatio: 1),
          previewConfig: Preview(
            type: PreviewType.tile,
            contentType: PreviewContentType.track,
          ),
        ),
      );
    }

    testWidgets('mixes preview as covers, and open their own track listing', (
      tester,
    ) async {
      final stations = shelf('Stations', 'catalog', limit: 10);
      final mixes = List.generate(10, mix);
      final harness = await _pump(
        tester,
        initialPage: page,
        catalogs: {
          root: [stations],
          stations.id: mixes,
        },
      );
      expect(
        tester.widget<PreviewShelf>(find.byType(PreviewShelf)).items,
        mixes,
      );
      expect(harness.api.calls.map((call) => call.id), [root, stations.id]);
      expect(ArtworkGridCard.captionOf(mixes[1]).$1, 'Mix 1');
      await tester.tap(find.text('Mix 1'));
      await tester.pumpAndSettle();
      expect(
        harness.container.read(searchSessionProvider).catalogPage.id,
        mixes[1].id,
      );
      expect(harness.api.calls.last.id, mixes[1].id);
    });

    testWidgets(
      'Automatic and Small give compact shelves the same cover size',
      (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final history = shelf('History', 'catalog', limit: 4);
        final radio = shelf('Radio', 'catalog', limit: 10);
        final harness = await _pump(
          tester,
          initialPage: page,
          catalogs: {
            root: [history, radio],
            history.id: List.generate(4, mix),
            radio.id: List.generate(10, (i) => mix(i + 4)),
          },
        );
        final sizes = harness.container.read(shelfPreviewsProvider.notifier);
        Rect cover(int i) => tester.getRect(
          find.byWidgetPredicate(
            (w) =>
                w is ProceduralAlbumArt &&
                w.trackId == 'kalinka:demo:catalog:mix-$i',
          ),
        );
        for (final width in [400.0, 936.0, 1040.0, 1280.0]) {
          await tester.binding.setSurfaceSize(Size(width, 1100));
          sizes.set(history.id, HomePreviewType.automatic);
          sizes.set(radio.id, HomePreviewType.automatic);
          await tester.pumpAndSettle();
          final automatic = cover(0);
          expect(automatic.left, tester.getTopLeft(find.text('HISTORY')).dx);
          expect(automatic.left, 16);
          expect(cover(1).left - automatic.right, closeTo(22, 0.01));
          final radioStart = cover(4);
          expect(radioStart.left, automatic.left);
          expect(radioStart.width, closeTo(automatic.width, 0.01));
          expect(radioStart.height, closeTo(automatic.height, 0.01));
          sizes.set(history.id, HomePreviewType.preview);
          sizes.set(radio.id, HomePreviewType.preview);
          await tester.pumpAndSettle();
          expect(cover(0), automatic, reason: '4 mixes at $width');
          expect(cover(4), radioStart, reason: '10 mixes at $width');
        }
        expect(harness.api.calls, hasLength(3));
      },
    );

    testWidgets('the preview picker remembers a shelf independently of pins', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final history = shelf('History', 'catalog', limit: 6);
      final radio = shelf('Radio', 'catalog', limit: 10);
      final harness = await _pump(
        tester,
        initialPage: page,
        catalogs: {
          root: [history, radio],
          history.id: List.generate(6, mix),
          radio.id: List.generate(10, mix),
        },
      );
      final container = harness.container;
      final collage = find.byKey(const ValueKey('home-album-collage'));
      expect(collage, findsOneWidget);
      expect(find.byType(PreviewShelf), findsOneWidget);
      expect(tester.getTopLeft(find.text('Mix 0').first).dx, 16);
      // Six covers now fit on the rail. Automatic can use Small here.
      await tester.binding.setSurfaceSize(const Size(1010, 1100));
      await tester.pumpAndSettle();
      expect(collage, findsNothing);
      await tester.binding.setSurfaceSize(const Size(1000, 1100));
      await tester.pumpAndSettle();
      expect(collage, findsOneWidget);

      Future<void> choose(String title, HomePreviewType size) async {
        await tester.tap(find.byTooltip('Preview for $title'));
        await tester.pumpAndSettle();
        expect(find.text('Shortcut only'), findsNothing);
        await tester.tap(
          find.byKey(ValueKey('home-preview-option-${size.name}')),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
      }

      await choose('History', HomePreviewType.preview);
      expect(collage, findsNothing);
      expect(find.byType(PreviewShelf), findsNWidgets(2));
      expect(tester.getTopLeft(find.text('Mix 0').first).dx, 16);
      await choose('Radio', HomePreviewType.large);
      expect(collage, findsOneWidget);
      expect(tester.getTopLeft(find.text('Mix 0').last).dx, 16);
      container.invalidate(shelfPreviewsProvider);
      await tester.pumpAndSettle();
      expect(container.read(shelfPreviewsProvider), {
        history.id: HomePreviewType.preview,
        radio.id: HomePreviewType.large,
      });
      expect(container.read(pinnedCatalogsProvider), isEmpty);
      await choose('History', HomePreviewType.automatic);
      expect(container.read(shelfPreviewsProvider), {
        radio.id: HomePreviewType.large,
      });
      expect(harness.api.calls, hasLength(3));
      await tester.tap(find.text('View All').first);
      await tester.pumpAndSettle();
      final card = tester.getSize(find.byType(ArtworkGridCard).first);
      expect(card.width, lessThan(240));
      expect(card.height, greaterThan(card.width));
    });

    testWidgets('the first browse shows named rails and short track lists', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(890, 1300));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final releases = shelf('New Albums', 'album');
      final tracks = shelf('Top Tracks', 'track', role: 'library');
      final classics = shelf('Classic Albums', 'album');
      final later = [for (var i = 0; i < 10; i++) shelf('Later $i', 'album')];
      final harness = await _pump(
        tester,
        initialPage: page,
        catalogs: {
          root: [releases, tracks, classics, ...later],
          releases.id: [_album('new', 'Just released')],
          tracks.id: [
            for (var i = 0; i < 9; i++)
              BrowseItem(
                id: 'kalinka:demo:track:$i',
                canBrowse: false,
                canAdd: true,
                track: Track(
                  id: 'kalinka:demo:track:$i',
                  title: 'Song $i',
                  duration: 65,
                ),
              ),
          ],
          classics.id: [_album('classic', 'Old favourite')],
          for (final child in later) child.id: [_album('later', 'Later')],
        },
      );
      expect(find.text('NEW ALBUMS'), findsOneWidget);
      expect(find.text('TOP TRACKS'), findsOneWidget);
      expect(find.text('CLASSIC ALBUMS'), findsOneWidget);
      expect(find.byType(PreviewShelf), findsAtLeastNWidgets(2));
      expect(find.byType(SearchTrackRow), findsNWidgets(5));
      final calls = harness.api.calls;
      expect(calls.where((call) => call.id == root), hasLength(1));
      expect(calls.singleWhere((call) => call.id == tracks.id).limit, 5);
      expect(calls.singleWhere((call) => call.id == releases.id).limit, 12);
      expect(calls.any((call) => call.id == later.last.id), isFalse);
      await tester.tap(find.text('View All').at(2));
      await tester.pumpAndSettle();
      expect(
        harness.container.read(searchSessionProvider).catalogPage.id,
        classics.id,
      );
      expect(find.text('Old favourite'), findsOneWidget);
    });

    testWidgets(
      'a short mixed preview wraps its heading and reloads in order',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 780));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final mixed = shelf(
          'Guest Curated: Berghain | Panorama Bar',
          null,
          limit: 2,
        );
        final track = BrowseItem(
          id: 'kalinka:demo:track:1',
          canBrowse: false,
          canAdd: true,
          track: Track(id: 'kalinka:demo:track:1', title: 'Song', duration: 65),
        );
        final album = _album('album', 'Album');
        final harness = await _pump(
          tester,
          initialPage: page,
          catalogs: {
            root: [mixed],
            mixed.id: [track, album, _album('more', 'Not in preview')],
          },
        );
        expect(harness.api.calls.last.limit, 2);
        expect(find.text('· 3'), findsNothing);
        List<BrowseItem> shown() =>
            tester.widget<PreviewShelf>(find.byType(PreviewShelf)).items;
        expect(shown(), [track, album]);
        harness.api.byCatalog[mixed.id] = [album, track];
        tester
            .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
            .show();
        await tester.pumpAndSettle();
        expect(shown(), [album, track]);
        expect(harness.api.calls.where((c) => c.id == root), hasLength(2));
      },
    );

    testWidgets('an empty library still offers its catalog links', (
      tester,
    ) async {
      final albums = shelf('Favourite Albums', 'album', role: 'library');
      final harness = await _pump(
        tester,
        initialPage: page,
        catalogs: {
          root: [albums],
        },
      );
      expect(find.byType(PreviewShelf), findsNothing);
      await tester.tap(find.text('Favourite Albums'));
      await tester.pumpAndSettle();
      expect(
        harness.container.read(searchSessionProvider).catalogPage.id,
        albums.id,
      );
    });

    testWidgets('adjacent cards share a row between full-width shelves', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final releases = shelf('New releases', 'album');
      final history = shelf('Your listening history', 'catalog', role: 'index');
      final radio = shelf('Personal radio stations', 'catalog', role: 'index');
      final albums = shelf('Suggested new albums for you', 'album');
      final more = shelf('Explore', 'catalog', role: 'index');
      final harness = await _pump(
        tester,
        initialPage: page,
        catalogs: {
          root: [releases, history, radio, albums, more],
          releases.id: [_album('one', 'One')],
          albums.id: [for (var i = 0; i < 10; i++) _album('a$i', 'Album $i')],
        },
      );
      Rect card(int i) => tester.getRect(find.byType(ArtworkGridCard).at(i));
      Rect rail(int i) => tester.getRect(find.byType(PreviewShelf).at(i));
      for (final width in [1280.0, 936.0, 400.0]) {
        await tester.binding.setSurfaceSize(Size(width, 1100));
        await tester.pumpAndSettle();
        expect(rail(0).bottom, lessThanOrEqualTo(card(0).top));
        expect(rail(1).width, closeTo(width - 32, 0.1));
        expect(rail(1).top, greaterThan(card(1).bottom));
        expect(card(2).top, greaterThanOrEqualTo(rail(1).bottom));
        expect(card(2).width, card(0).width);
        if (width > 400) {
          expect(card(0).top, card(1).top);
          expect(card(1).left, closeTo(card(0).right, 0.1));
          expect(card(0).width, lessThanOrEqualTo(width / 2));
        } else {
          expect(card(1).top, greaterThanOrEqualTo(card(0).bottom));
          expect(card(0).left, card(1).left);
        }
      }
      expect(harness.api.calls.map((c) => c.id), [
        root,
        releases.id,
        albums.id,
      ]);
    });

    testWidgets('a filtered result stays a link if its preview cannot filter', (
      tester,
    ) async {
      final releases = shelf('New Albums', 'album');
      final harness = await _pump(
        tester,
        initialPage: CatalogPage.category(
          id: root,
          title: 'Jazz',
          preview: page.preview,
          filters: const [_textField],
        ),
        catalogs: {
          root: [releases],
          releases.id: [_album('new', 'Just released')],
        },
      );
      expect(find.byType(PreviewShelf), findsOneWidget);
      harness.api.calls.clear();
      harness.container
          .read(searchSessionProvider.notifier)
          .setCatalogFilter(const BrowseFilterQuery(text: 'new'));
      await tester.pumpAndSettle();
      expect(harness.api.calls.single.id, root);
      expect(harness.api.calls.single.filter, '{"q":{"contains":"new"}}');
      expect(find.byType(PreviewShelf), findsNothing);
      expect(find.byType(ArtworkGridCard), findsOneWidget);
      await tester.tap(find.byType(ArtworkGridCard));
      await tester.pumpAndSettle();
      expect(
        harness.container.read(searchSessionProvider).catalogPage.id,
        releases.id,
      );
    });

    testWidgets('links stay cards and List keeps the catalogs as rows', (
      tester,
    ) async {
      final links = shelf('Decades', 'catalog', role: 'index');
      final releases = shelf('New Albums', 'album');
      final harness = await _pump(
        tester,
        initialPage: page,
        catalogs: {
          root: [links, releases],
          releases.id: [_album('new', 'Just released')],
        },
      );
      expect(find.byType(ArtworkGridCard), findsOneWidget);
      expect(find.byType(PreviewShelf), findsOneWidget);
      expect(harness.api.calls.any((call) => call.id == links.id), isFalse);
      harness.container
          .read(listingPresentationProvider.notifier)
          .set(ListingLayout.of(root, page.preview)!, ListingPresentation.list);
      await tester.pumpAndSettle();
      expect(find.byType(PreviewShelf), findsNothing);
      expect(find.text('New Albums'), findsOneWidget);
      expect(find.text('Decades'), findsOneWidget);
    });
  });

  group('capabilities', () {
    test('the kind field is told apart from the genre one', () {
      final caps = _libraryPage.filterCapabilities;

      expect(caps.typeField?.id, 'type');
      expect(caps.choices.map((facet) => facet.id), ['genre']);
      expect(caps.choice('genre')?.vocabulary?.field, 'genre');
      expect(caps.type, FacetSupport.supported);
    });

    test('the kinds offered are the ones the sections name', () {
      expect(_libraryPage.filterCapabilities.types, [
        SearchType.artist,
        SearchType.album,
      ]);
    });

    test('a category with no sections offers no kind group', () {
      const page = CatalogPage.category(
        id: 'kalinka:localfiles:catalog:albums',
        title: 'Albums',
        filters: [_textField, _typeField],
      );

      // Nothing to choose between, so the field alone does not light it up.
      expect(page.filterCapabilities.type, FacetSupport.hidden);
    });

    test('the chosen kind travels in the document', () {
      const query = BrowseFilterQuery(type: SearchType.album);

      expect(
        query.encoded(_libraryPage.filterCapabilities),
        '{"type":{"any":["album"]}}',
      );
    });

    test('a query is honoured only where each of its answers is live', () {
      final byNameOnly = BrowseFilterCapabilities.fromSpecs(const [
        _textField,
      ], catalogId: 'kalinka:localfiles:catalog:artists');

      expect(const BrowseFilterQuery().isHonouredBy(byNameOnly), isTrue);
      expect(
        const BrowseFilterQuery(text: 'moon').isHonouredBy(byNameOnly),
        isTrue,
      );
      expect(
        const BrowseFilterQuery(
          selections: {
            kGenreFieldId: ['jazz'],
          },
        ).isHonouredBy(byNameOnly),
        isFalse,
      );
      expect(
        const BrowseFilterQuery(
          text: 'moon',
          selections: {
            kGenreFieldId: ['jazz'],
          },
        ).isHonouredBy(byNameOnly),
        isFalse,
      );
    });
  });

  group('sections', () {
    testWidgets('a large shelf reserves its lead and neighbouring covers', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1040, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final gate = Completer<void>();
      final albums = _sections.last;
      final harness = await _pump(
        tester,
        gate: gate,
        sections: [albums],
        catalogs: {
          albums.id: [for (var i = 0; i < 8; i++) _album('a$i', 'Album $i')],
        },
      );
      harness.container
          .read(shelfPreviewsProvider.notifier)
          .set(albums.id, HomePreviewType.large);
      await tester.pump();
      final covers = find.byWidgetPredicate(
        (w) => w is ShimmerBlock && w.width != null && w.height == w.width,
      );
      final lead = tester.getRect(covers.first);
      final next = tester.getRect(covers.at(1));
      gate.complete();
      await tester.pumpAndSettle();
      final loaded = find.byType(ProceduralAlbumArt);
      expect(lead, tester.getRect(loaded.first));
      expect(next, tester.getRect(loaded.at(1)));
    });

    testWidgets('Recently added offers preview sizes for Albums and Artists', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1040, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final albums = _section(
        id: 'kalinka:localfiles:catalog:recent-albums',
        name: 'Albums',
        contentType: PreviewContentType.album,
      );
      final tracks = _section(
        id: 'kalinka:localfiles:catalog:recent-tracks',
        name: 'Tracks',
        contentType: PreviewContentType.track,
      );
      final artists = _section(
        id: 'kalinka:localfiles:catalog:recent-artists',
        name: 'Artists',
        contentType: PreviewContentType.artist,
      );
      final harness = await _pump(
        tester,
        initialPage: CatalogPage.category(
          id: 'kalinka:localfiles:catalog:recent',
          title: 'Recently added',
          preview: Preview(
            type: PreviewType.imageText,
            cardSize: CardSize.small,
          ),
          sections: [albums, tracks, artists],
        ),
        catalogs: {
          artists.id: [
            BrowseItem(
              id: 'kalinka:localfiles:artist:1',
              canBrowse: true,
              canAdd: false,
              artist: Artist(id: '1', name: 'Air'),
            ),
          ],
          albums.id: [for (var i = 0; i < 8; i++) _album('a$i', 'Album $i')],
          tracks.id: [
            BrowseItem(
              id: 'kalinka:localfiles:track:1',
              canBrowse: false,
              canAdd: true,
              track: Track(id: '1', title: 'Song', duration: 65),
            ),
          ],
        },
      );
      expect(find.byTooltip('Preview for Artists'), findsOneWidget);
      expect(find.byTooltip('Preview for Tracks'), findsNothing);
      expect(find.byType(SearchTrackRow), findsOneWidget);
      expect(find.byType(PreviewShelf), findsNWidgets(2));
      await tester.tap(find.byTooltip('Preview for Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home-preview-option-large')));
      await tester.pumpAndSettle();
      expect(find.byType(AdaptiveAlbumPreview), findsOneWidget);
      expect(find.byType(PreviewShelf), findsOneWidget);
      expect(harness.container.read(shelfPreviewsProvider), {
        albums.id: HomePreviewType.large,
      });
      expect(harness.api.calls, hasLength(3));
    });

    testWidgets('My Library root cards do not fetch shelf previews', (
      tester,
    ) async {
      const root = 'kalinka:localfiles:catalog:root';
      final harness = await _pump(
        tester,
        initialPage: CatalogPage.category(
          id: root,
          title: 'My Library',
          preview: Preview(
            type: PreviewType.imageText,
            contentType: PreviewContentType.catalog,
          ),
        ),
        catalogs: {root: _sections},
      );
      expect(find.byType(ArtworkGridCard), findsNWidgets(2));
      expect(find.byType(PreviewShelf), findsNothing);
      expect(harness.api.calls.single.id, root);
    });

    testWidgets('each shelf browses its own catalog', (tester) async {
      final harness = await _pump(
        tester,
        catalogs: {
          'kalinka:localfiles:catalog:artists': [_album('a1', 'Air')],
          'kalinka:localfiles:catalog:albums': [_album('b1', 'Moon Safari')],
        },
      );

      expect(harness.api.calls.map((c) => c.id), [
        'kalinka:localfiles:catalog:artists',
        'kalinka:localfiles:catalog:albums',
      ]);
      // A rail of covers asks for at least a dozen, not the page's chunk
      // size.
      expect(harness.api.calls.first.limit, 12);
      expect(find.text('ARTISTS'), findsOneWidget);
      expect(find.text('ALBUMS'), findsOneWidget);
    });

    testWidgets('a shelf shimmers until its items arrive', (tester) async {
      final gate = Completer<void>();
      await _pump(
        tester,
        gate: gate,
        catalogs: {
          'kalinka:localfiles:catalog:albums': [_album('b1', 'Moon Safari')],
        },
      );
      await tester.pump();

      // Albums shimmer as the rail of covers they will be.
      expect(find.byType(PreviewShelfShimmer), findsWidgets);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(PreviewShelfShimmer), findsNothing);
      expect(find.byType(BrowseRowsShimmer), findsNothing);
      expect(find.text('Moon Safari'), findsOneWidget);
    });

    testWidgets('a shelf below the fold is not fetched', (tester) async {
      final shelves = [
        for (var i = 0; i < 12; i++)
          _section(
            id: 'kalinka:localfiles:catalog:shelf$i',
            name: 'Shelf $i',
            contentType: PreviewContentType.album,
          ),
      ];
      final harness = await _pump(
        tester,
        sections: shelves,
        catalogs: {
          for (final shelf in shelves)
            shelf.id: [_album('${shelf.id}:1', 'One'), _album('2', 'Two')],
        },
      );

      final asked = harness.api.calls.map((c) => c.id);
      expect(asked, contains(shelves.first.id));
      expect(asked, isNot(contains(shelves.last.id)));
    });

    testWidgets('an empty shelf is left out entirely', (tester) async {
      await _pump(
        tester,
        catalogs: {
          'kalinka:localfiles:catalog:albums': [_album('b1', 'Moon Safari')],
        },
      );

      expect(find.text('ARTISTS'), findsNothing);
      expect(find.text('ALBUMS'), findsOneWidget);
    });

    testWidgets('View all opens the shelf as a pinnable catalog page', (
      tester,
    ) async {
      final harness = await _pump(
        tester,
        catalogs: {
          'kalinka:localfiles:catalog:albums': [_album('b1', 'Moon Safari')],
        },
      );
      harness.api.calls.clear();

      await tester.tap(find.text('View All').first);
      await tester.pumpAndSettle();

      expect(find.text('ALBUMS'), findsNothing);
      expect(harness.api.calls.first.id, 'kalinka:localfiles:catalog:albums');
      expect(harness.api.calls.first.filter, isNull);
      expect(
        harness.container.read(searchSessionProvider).catalogPage.isCatalog,
        isTrue,
      );

      harness.container.read(searchSessionProvider.notifier).backFromCatalog();
      await tester.pumpAndSettle();

      expect(find.text('ALBUMS'), findsOneWidget);
    });

    testWidgets('a kind chosen as a filter is kept for the next visit', (
      tester,
    ) async {
      final harness = await _pump(tester);
      final session = harness.container.read(searchSessionProvider.notifier);

      session.setCatalogFilter(const BrowseFilterQuery(type: SearchType.album));
      _reopen(harness.container);

      expect(
        harness.container.read(searchSessionProvider).catalogFilter.type,
        SearchType.album,
      );
    });

    testWidgets('View all is a way in, not a filter kept for next time', (
      tester,
    ) async {
      final harness = await _pump(
        tester,
        catalogs: {
          'kalinka:localfiles:catalog:albums': [_album('b1', 'Moon Safari')],
        },
      );

      SearchSessionState state() =>
          harness.container.read(searchSessionProvider);

      await tester.tap(find.text('View All').first);
      await tester.pumpAndSettle();
      expect(state().catalogPage.id, 'kalinka:localfiles:catalog:albums');
      expect(state().catalogFilter.type, isNull);
      _reopen(harness.container);

      expect(state().expandedShelf, isNull);
      expect(state().catalogFilter.type, isNull);
    });

    testWidgets('a filter changed after View all keeps the shelf open', (
      tester,
    ) async {
      final harness = await _pump(
        tester,
        catalogs: {
          'kalinka:localfiles:catalog:albums': [_album('b1', 'Moon Safari')],
        },
      );
      final session = harness.container.read(searchSessionProvider.notifier);
      SearchSessionState state() =>
          harness.container.read(searchSessionProvider);

      await tester.tap(find.text('View All').first);
      await tester.pumpAndSettle();
      harness.api.calls.clear();
      session.setCatalogFilter(
        state().catalogFilter.withSelected(kGenreFieldId, ['jazz']),
      );
      await tester.pumpAndSettle();
      expect(state().catalogPage.id, 'kalinka:localfiles:catalog:albums');
      expect(harness.api.calls.first.filter, '{"genre":{"any":["jazz"]}}');

      session.backFromCatalog();
      expect(state().catalogPage.id, 'kalinka:localfiles:catalog:library');
      expect(state().catalogFilter.isEmpty, isTrue);
      _reopen(harness.container);
      expect(state().catalogFilter.type, isNull);
      expect(state().catalogFilter.genreIds, isEmpty);
    });

    testWidgets('the page filter reaches each shelf in its own terms', (
      tester,
    ) async {
      final harness = await _pump(
        tester,
        catalogs: {
          'kalinka:localfiles:catalog:albums': [_album('b1', 'Moon Safari')],
        },
      );
      harness.api.calls.clear();

      harness.container
          .read(searchSessionProvider.notifier)
          .setCatalogFilter(const BrowseFilterQuery(text: 'moon'));
      await tester.pumpAndSettle();

      // A shelf never sees `type` — it is already one kind, and its source
      // would refuse a field it did not declare.
      expect(harness.api.calls.map((c) => c.filter).toSet(), {
        '{"q":{"contains":"moon"}}',
      });
    });
  });

  group('a shelf the filter cannot reach', () {
    final artistsByName = _section(
      id: 'kalinka:localfiles:catalog:artists',
      name: 'Artists',
      contentType: PreviewContentType.artist,
      filters: const [_textField],
    );
    final albumsByName = _section(
      id: 'kalinka:localfiles:catalog:albums',
      name: 'Albums',
      contentType: PreviewContentType.album,
      filters: const [_textField],
    );
    final catalogs = {
      'kalinka:localfiles:catalog:artists': [_album('a1', 'Air')],
      'kalinka:localfiles:catalog:albums': [_album('b1', 'Moon Safari')],
    };

    testWidgets('is left out rather than listed unfiltered', (tester) async {
      final harness = await _pump(
        tester,
        sections: [artistsByName, _sections[1]],
        catalogs: catalogs,
      );
      harness.api.calls.clear();

      harness.container
          .read(searchSessionProvider.notifier)
          .setCatalogFilter(
            const BrowseFilterQuery(
              selections: {
                kGenreFieldId: ['jazz'],
              },
            ),
          );
      await tester.pumpAndSettle();

      expect(find.text('ARTISTS'), findsNothing);
      expect(find.text('ALBUMS'), findsOneWidget);
      // Not fetched and hidden — never asked for.
      expect(harness.api.calls.map((c) => c.id), [
        'kalinka:localfiles:catalog:albums',
      ]);
    });

    testWidgets('a decade leaves out the shelves without decades', (
      tester,
    ) async {
      final albumsByDecade = _section(
        id: 'kalinka:localfiles:catalog:albums',
        name: 'Albums',
        contentType: PreviewContentType.album,
        filters: const [_textField, _genreField, _decadeField],
      );
      final harness = await _pump(
        tester,
        sections: [_sections[0], albumsByDecade],
        catalogs: catalogs,
        filters: const [_textField, _typeField, _genreField, _decadeField],
      );
      harness.api.calls.clear();

      harness.container
          .read(searchSessionProvider.notifier)
          .setCatalogFilter(
            const BrowseFilterQuery(
              selections: {
                kGenreFieldId: ['jazz'],
                'decade': ['1970'],
              },
            ),
          );
      await tester.pumpAndSettle();

      expect(find.text('ARTISTS'), findsNothing);
      expect(find.text('ALBUMS'), findsOneWidget);
      expect(harness.api.calls.single.id, 'kalinka:localfiles:catalog:albums');
      expect(
        harness.api.calls.single.filter,
        '{"genre":{"any":["jazz"]},"decade":{"any":["1970"]}}',
      );
    });

    testWidgets('is back once that filter is cleared', (tester) async {
      final harness = await _pump(
        tester,
        sections: [artistsByName, _sections[1]],
        catalogs: catalogs,
      );
      final session = harness.container.read(searchSessionProvider.notifier);

      session.setCatalogFilter(
        const BrowseFilterQuery(
          selections: {
            kGenreFieldId: ['jazz'],
          },
        ),
      );
      await tester.pumpAndSettle();
      session.setCatalogFilter(const BrowseFilterQuery(text: 'air'));
      await tester.pumpAndSettle();

      expect(find.text('ARTISTS'), findsOneWidget);
      expect(find.text('ALBUMS'), findsOneWidget);
    });

    testWidgets('leaves the page saying nothing matches when none is left', (
      tester,
    ) async {
      final harness = await _pump(
        tester,
        sections: [artistsByName, albumsByName],
        catalogs: catalogs,
      );
      harness.api.calls.clear();

      harness.container
          .read(searchSessionProvider.notifier)
          .setCatalogFilter(
            const BrowseFilterQuery(
              selections: {
                kGenreFieldId: ['jazz'],
              },
            ),
          );
      await tester.pumpAndSettle();

      expect(find.text('ARTISTS'), findsNothing);
      expect(find.text('ALBUMS'), findsNothing);
      expect(find.text('Nothing matches these filters'), findsOneWidget);
      expect(find.text('Reset filters'), findsOneWidget);
      expect(harness.api.calls, isEmpty);
    });
  });

  testWidgets('a collections write asks every shelf again, empty ones too', (
    tester,
  ) async {
    final catalogs = <String, List<BrowseItem>>{};
    final harness = await _pump(tester, catalogs: catalogs);
    expect(find.text('ALBUMS'), findsNothing);

    catalogs['kalinka:localfiles:catalog:albums'] = [
      _album('b1', 'Moon Safari'),
    ];
    harness.container.read(collectionsRevisionProvider.notifier).bump();
    await tester.pumpAndSettle();

    expect(find.text('ALBUMS'), findsOneWidget);
    expect(find.text('Moon Safari'), findsOneWidget);
  });

  testWidgets('every shelf empty under the filter says so, with a reset', (
    tester,
  ) async {
    final harness = await _pump(
      tester,
      filteredOut: true,
      catalogs: {
        'kalinka:localfiles:catalog:artists': [_album('a1', 'Air')],
        'kalinka:localfiles:catalog:albums': [_album('b1', 'Moon Safari')],
      },
    );
    final session = harness.container.read(searchSessionProvider.notifier);

    session.setCatalogFilter(const BrowseFilterQuery(text: 'zzz'));
    await tester.pumpAndSettle();

    expect(find.text('ARTISTS'), findsNothing);
    expect(find.text('ALBUMS'), findsNothing);
    expect(find.text('My Library'), findsOneWidget);
    expect(find.text('Nothing matches these filters'), findsOneWidget);

    await tester.tap(find.text('Reset filters'));
    await tester.pumpAndSettle();

    expect(
      harness.container.read(searchSessionProvider).catalogFilter.isEmpty,
      isTrue,
    );
    expect(find.text('Air'), findsOneWidget);
    expect(find.text('Moon Safari'), findsOneWidget);
  });
}
