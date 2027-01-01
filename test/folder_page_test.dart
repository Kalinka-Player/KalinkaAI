import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kalinka/data_model/browse_filters.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/storage.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/demo_mode.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/search_session_provider.dart';
import 'package:kalinka/providers/selection_state_provider.dart';
import 'package:kalinka/providers/source_modules_provider.dart';
import 'package:kalinka/providers/storage_volumes_provider.dart';
import 'package:kalinka/providers/wire_event_provider.dart'
    show playQueueEventBusProvider;
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/breadcrumb_crumb.dart';
import 'package:kalinka/widgets/browse_filters/active_filter_chips.dart';
import 'package:kalinka/widgets/browse_rows_shimmer.dart';
import 'package:kalinka/widgets/column_separator.dart';
import 'package:kalinka/widgets/loading_shimmer.dart';
import 'package:kalinka/widgets/procedural_album_art.dart';
import 'package:kalinka/widgets/search/browse_visit_scope.dart';
import 'package:kalinka/widgets/search/catalog_page_view.dart';
import 'package:kalinka/widgets/search/folder_page_actions.dart';
import 'package:kalinka/widgets/search/folder_trail.dart';
import 'package:kalinka/widgets/search/track_group_actions.dart';
import 'package:kalinka/widgets/search_cards/row_columns.dart';
import 'package:kalinka/widgets/search_cards/search_folder_row.dart';
import 'package:kalinka/widgets/search_cards/search_track_row.dart';
import 'package:kalinka/widgets/shelf_heading.dart';

import 'support/favorites_server.dart' show captureForReview, loadAppFonts;
import 'support/server_answer.dart';

class _FixedConnection extends ConnectionStateNotifier {
  @override
  ConnectionStatus build() => ConnectionStatus.connected;
}

class _FolderApi implements KalinkaPlayerProxy {
  final Map<String, List<BrowseItem>> byId;
  final asked = <(String, int, int)>[];

  /// The filter document each listing was last asked with.
  final filters = <String, String?>{};

  /// What was put in the queue, and which of it played.
  List<String>? queued;
  int? played;

  @override
  Future<StatusMessage> replace(List<String> items) async {
    queued = List.of(items);
    return StatusMessage(count: items.length);
  }

  @override
  Future<StatusMessage> play([int? index]) async {
    played = index;
    return StatusMessage();
  }

  /// Held letters are not answered until this completes.
  Completer<void>? holdLetters;
  Completer<void>? holdRows;
  int lettersAsked = 0;

  /// Whether it says where the letters start, as API 0.32 does.
  final bool indexes;

  _FolderApi(this.byId, {this.indexes = false});

  @override
  Future<LetterIndex?> letterIndex(String id, {String? filter}) async {
    lettersAsked++;
    await holdLetters?.future;
    final items = byId[id];
    if (!indexes || items == null) return null;
    final folders = items.takeWhile((item) => item.catalog != null).length;
    return LetterIndex(
      total: items.length,
      letters: [
        for (var i = 0; i < folders; i++)
          if (i == 0 || items[i].name![0] != items[i - 1].name![0])
            (letter: items[i].name![0], offset: i),
      ],
      tracksOffset: folders < items.length ? folders : null,
    );
  }

  @override
  Future<BrowseItemsList> browse(
    String id, {
    int offset = 0,
    int limit = 10,
    String? filter,
  }) async {
    asked.add((id, offset, limit));
    filters[id] = filter;
    if (holdRows != null) await holdRows!.future;
    final items = byId[id] ?? const <BrowseItem>[];
    final end = (offset + limit).clamp(0, items.length);
    return BrowseItemsList(
      offset,
      limit,
      items.length,
      offset >= items.length ? const [] : items.sublist(offset, end),
    );
  }

  @override
  Future<FilterValueList> getFilterValues(
    String catalogId,
    String field, {
    int offset = 0,
    int limit = 50,
    String query = '',
  }) async => const FilterValueList(
    offset: 0,
    limit: 50,
    total: 1,
    items: [FilterValue(id: 'jazz', name: 'Jazz')],
  );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

const _folderFields = [
  FilterSpec(
    id: 'q',
    kind: FilterKind.text,
    label: 'Search folders and tracks',
  ),
  FilterSpec(
    id: 'genre',
    kind: FilterKind.choice,
    label: 'Genre',
    ops: [FilterOp.any],
  ),
];

const _libraryId = 'kalinka:localfiles:catalog:files';
const _playlistsId = 'kalinka:localfiles:catalog:playlists';

String _idOf(String name) => 'kalinka:localfiles:catalog:folder.$name';

BrowseItem _folder(
  String name, {
  bool canAdd = true,
  CatalogContents? contents,
}) => BrowseItem(
  id: _idOf(name),
  name: name,
  subname: '2 tracks',
  canBrowse: true,
  canAdd: canAdd,
  catalog: Catalog(
    id: _idOf(name),
    title: name,
    description: '2 folders · 2 tracks · 15 min',
    previewConfig: Preview(type: PreviewType.folder),
    contents: contents,
  ),
);

BrowseItem _track(String id, String title, {int? number}) => BrowseItem(
  id: 'kalinka:localfiles:track:$id',
  name: title,
  subname: 'Miles Davis',
  canBrowse: false,
  canAdd: true,
  track: Track(id: id, title: title, duration: 450, trackNumber: number),
);

BrowseItem _playlist(String id, String name) => BrowseItem(
  id: 'kalinka:localfiles:playlist:$id',
  name: name,
  canBrowse: true,
  canAdd: true,
  playlist: Playlist(id: id, name: name, trackCount: 3),
);

final _playlistsShelf = BrowseItem(
  id: _playlistsId,
  name: 'Playlists',
  canBrowse: true,
  canAdd: false,
  catalog: Catalog(
    id: _playlistsId,
    title: 'Playlists',
    previewConfig: Preview(
      type: PreviewType.imageText,
      contentType: PreviewContentType.playlist,
      itemsCount: 3,
    ),
  ),
);

final _listings = <String, List<BrowseItem>>{
  _libraryId: [_folder('Jazz', canAdd: false), _folder('Rock')],
  _idOf('Jazz'): [
    _folder('Kind of Blue'),
    _folder('Blue Train'),
    _folder('Box set'),
  ],
  _idOf('Kind of Blue'): [
    _folder('Bonus tracks'),
    _folder('Other sessions'),
    _track('t1', 'So What'),
    _track('t2', 'Blue in Green'),
  ],
  _playlistsId: [_playlist('p1', 'Evening')],
  _idOf('Box set'): [for (var i = 0; i < 30; i++) _track('b$i', 'Take $i')],
  _idOf(_longName): [for (var i = 0; i < 30; i++) _track('q$i', 'Take $i')],
  _idOf('Shelf'): [for (var i = 0; i < 10; i++) _folder('Shelf $i')],
  // Five folders to each initial, A0 to Z4.
  _idOf('Archive'): [
    for (var i = 0; i < 130; i++)
      _folder('${String.fromCharCode(65 + i ~/ 5)}${i % 5}'),
  ],
  // Too few folders for the alphabet index, A0 to B4.
  _idOf('Loose'): [
    for (var i = 0; i < 10; i++)
      _folder('${String.fromCharCode(65 + i ~/ 5)}${i % 5}'),
    for (var i = 0; i < 80; i++) _track('l$i', 'Loose $i'),
  ],
  // Forty folders to each initial, then tracks.
  _idOf('Vast'): [
    for (var i = 0; i < 1040; i++)
      _folder('${String.fromCharCode(65 + i ~/ 40)}${i % 40}'),
    for (var i = 1; i <= 400; i++) _track('v$i', 'Vast $i'),
  ],
  _idOf('Fifty'): [
    _folder('Scans'),
    for (var i = 1; i <= 50; i++) _track('f$i', 'Part $i'),
  ],
  _idOf('Side B'): [
    for (var i = 4; i <= 6; i++) _track('s$i', 'Side $i', number: i),
  ],
  _idOf('Two discs'): [
    for (final (i, tag) in [1, 2, 1, 2].indexed)
      _track('d$i', 'Disc track $i', number: tag),
  ],
  _idOf('Half tagged'): [
    for (final (i, tag) in [3, null, 5].indexed)
      _track('h$i', 'Half $i', number: tag),
  ],
  _idOf('Sessions'): [
    for (var i = 1; i <= 80; i++)
      _track('x$i', 'Session $i', number: i <= 60 ? i + 1 : null),
  ],
};

const _longName =
    'The Complete Columbia Studio Recordings of the Second Great Quintet';

late SharedPreferences _prefs;

/// The drives plugged in, as a test swaps them.
class _Drives extends StorageVolumesNotifier {
  @override
  Future<List<StorageVolume>> build() async => [_drive('BOOTFS')];

  void swap(String id) => state = AsyncData([_drive(id)]);
}

StorageVolume _drive(String id) => StorageVolume(
  id: id,
  kind: VolumeKind.removable,
  label: id,
  mountPoint: '/media/kalinka/$id',
);

const _drivesRoot = 'kalinka:drives:catalog:root';

BrowseItem _driveFolder(String name, {String? icon, String? volume}) {
  final entity = volume == null ? 'folder.$name' : 'volume.$volume';
  return BrowseItem(
    icon: icon,
    id: 'kalinka:drives:catalog:$entity',
    name: name,
    canBrowse: true,
    canAdd: true,
    catalog: Catalog(
      id: 'kalinka:drives:catalog:$entity',
      title: name,
      previewConfig: Preview(type: PreviewType.folder),
      live: true,
      onStorage: true,
    ),
  );
}

const _usb = StorageDevice(
  id: 'usb',
  label: 'SanDisk',
  medium: StorageMedium.usb,
  summary: 'USB drive · 64 GB',
  state: VolumeState.mounted,
  canEject: true,
);

StorageDevice _share(String host) => StorageDevice(
  id: 'smb-$host',
  label: 'Saved',
  summary: 'SMB · $host.local',
  medium: StorageMedium.network,
  state: VolumeState.mounted,
  canUnmount: true,
);

class _ShareApi extends _FolderApi {
  _ShareApi.mounted(List<StorageDevice> devices)
    : this([
        for (final d in devices)
          _driveFolder(d.label, icon: d.medium.iconName, volume: d.id),
      ], mounted: devices);

  _ShareApi(List<BrowseItem> roots, {this.mounted = const []})
    : super({_drivesRoot: roots});

  final List<StorageDevice> mounted;
  final ejected = <String>[];
  final unmounted = <String>[];

  @override
  Future<void> ejectVolume(String id) async => ejected.add(id);

  @override
  Future<void> unmountStorageDevice(String id) async => unmounted.add(id);

  final attempts = <(SmbLogin, String)>[];
  final requested = <SmbLogin>[];
  final nfs = <NfsTarget>[];
  Completer<void>? connecting;
  int rescans = 0;
  int pendingScans = 0;

  @override
  Future<void> rescanShares() async {
    rescans++;
  }

  @override
  Future<StorageDeviceList> listStorageDevices() async => pendingScans-- > 0
      ? const StorageDeviceList(scanning: true)
      : StorageDeviceList(
          devices: [
            ...mounted,
            const StorageDevice(
              id: 'nfs-test',
              label: 'Recordings',
              medium: StorageMedium.network,
              nfs: NfsTarget(host: 'recorder', export: '/recordings'),
              canMount: true,
            ),
          ],
        );

  @override
  Future<BrowseItem> openNfs(NfsTarget target) async {
    nfs.add(target);
    await connecting?.future;
    return _driveFolder('Recordings', icon: 'network_share');
  }

  @override
  Future<Map<String, dynamic>> getServerVersion() async => {
    'storage': {'smb': true},
  };

  @override
  Future<SmbDiscovery> smbHosts() async => (
    hosts: {'192.0.2.5': 'Stereo NAS'},
    connected: {'smb://192.0.2.5/Saved'},
  );

  @override
  Future<List<String>> smbShares(SmbLogin login) async {
    requested.add(login);
    return ['Saved', 'Music', 'Public'];
  }

  @override
  Future<BrowseItem> connectSmb(SmbLogin login, String path) async {
    attempts.add((login, path));
    await connecting?.future;
    if (path == 'Music' && login.password != 'test-value') {
      throw const SmbFailure('Access denied');
    }
    return _driveFolder(path, icon: 'network_share');
  }
}

void _openDrives(ProviderContainer container) => container
    .read(searchSessionProvider.notifier)
    .openCatalog(
      id: _drivesRoot,
      title: 'Drives & shares',
      provider: 'Drives & shares',
      folderLayout: true,
      live: true,
      onStorage: true,
    );

void _openLibrary(ProviderContainer container) => container
    .read(searchSessionProvider.notifier)
    .openCatalog(id: _libraryId, title: 'My Library');

/// Drives' top page, on one drive, with nothing but the page around it.
/// [kept] builds it as the browse view keeps a visit: under its own visit,
/// whatever the session shows.
Future<ProviderContainer> _pumpDrives(
  WidgetTester tester,
  _FolderApi api, {
  bool kept = false,
  GlobalKey? capture,
}) async {
  final container = ProviderContainer(
    overrides: [
      sharedPrefsProvider.overrideWithValue(_prefs),
      kalinkaProxyProvider.overrideWithValue(api),
      sourceModulesProvider.overrideWith((ref) => const <ModuleInfo>[]),
      connectionStateProvider.overrideWith(_FixedConnection.new),
      serverAnswering('box-1'),
      playerStateProvider.overrideWithValue(PlaybackState.empty),
      storageVolumesProvider.overrideWith(_Drives.new),
      demoModeProvider.overrideWithValue(false),
      playQueueEventBusProvider.overrideWith((_) => const Stream.empty()),
    ],
  );
  addTearDown(container.dispose);
  _openDrives(container);
  final visit = container.read(searchSessionProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: capture == null ? null : AppTheme.dark(),
        builder: capture == null
            ? null
            : (_, child) => RepaintBoundary(key: capture, child: child),
        home: Scaffold(
          body: kept
              ? BrowseVisitScope(
                  visit: visit,
                  child: CatalogPageView(
                    page: visit.catalogPage,
                    onBackToCatalogs: () {},
                  ),
                )
              : Consumer(
                  builder: (context, ref, _) => CatalogPageView(
                    page: ref.watch(searchSessionProvider).catalogPage,
                    onBackToCatalogs: () {},
                  ),
                ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<ProviderContainer> _pumpLibrary(
  WidgetTester tester, {
  List<BrowseItem> openedFolders = const [],
  GlobalKey? capture,
  _FolderApi? api,
  List<FilterSpec> filters = const [],
  BrowseFilterQuery? filter,
  List<BrowseItem> sections = const [],
}) async {
  final container = ProviderContainer(
    overrides: [
      sharedPrefsProvider.overrideWithValue(_prefs),
      kalinkaProxyProvider.overrideWithValue(api ?? _FolderApi(_listings)),
      sourceModulesProvider.overrideWith((ref) => const <ModuleInfo>[]),
      connectionStateProvider.overrideWith(_FixedConnection.new),
      serverAnswering('box-1'),
      playerStateProvider.overrideWithValue(PlaybackState.empty),
    ],
  );
  addTearDown(container.dispose);
  final session = container.read(searchSessionProvider.notifier);
  session.openCatalog(
    id: _libraryId,
    title: 'My Library',
    filters: filters,
    sections: sections.isEmpty ? [_playlistsShelf] : sections,
    folderLayout: true,
  );
  if (filter != null) session.setCatalogFilter(filter);
  for (final folder in openedFolders) {
    session.openFolder(folder);
  }

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: capture == null ? null : AppTheme.dark(),
        builder: capture == null
            ? null
            : (_, child) => RepaintBoundary(key: capture, child: child),
        home: Scaffold(
          body: Consumer(
            // The trail sits in the bar above the page, as Find Music sets it.
            builder: (context, ref, _) => Column(
              children: [
                const SizedBox(height: 48, child: FolderTrail()),
                Expanded(
                  child: CatalogPageView(
                    page: ref.watch(searchSessionProvider).catalogPage,
                    onBackToCatalogs: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Finder _heading(String title) =>
    find.byWidgetPredicate((w) => w is ShelfHeading && w.title == title);

int? _tally(WidgetTester tester, String title) =>
    tester.widget<ShelfHeading>(_heading(title)).count;

Finder _inTrail(Finder finder) =>
    find.descendant(of: find.byType(FolderTrail), matching: finder);

final _topCrumb = _inTrail(find.byIcon(Icons.folder_outlined));

final _upButton = find.byIcon(Icons.drive_folder_upload_outlined);

String? _shown(ProviderContainer container) =>
    container.read(searchSessionProvider).shownListing.title;

Finder _trackRow(String title) =>
    find.ancestor(of: find.text(title), matching: find.byType(SearchTrackRow));

int? _numberOf(WidgetTester tester, String title) =>
    tester.widget<SearchTrackRow>(_trackRow(title)).folderTrackNumber;

List<int?> _numbers(WidgetTester tester) => [
  for (final row in tester.widgetList<SearchTrackRow>(
    find.byType(SearchTrackRow),
  ))
    row.folderTrackNumber,
];

final _list = find.byType(Scrollable).first;

double _scrolled(WidgetTester tester) =>
    tester.state<ScrollableState>(_list).position.pixels;

final _thumb = find.byKey(const ValueKey('fast-scroll-thumb'));

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _prefs = await SharedPreferences.getInstance();
  });

  for (final width in [375.0, 1024.0]) {
    testWidgets('a folder waits for its subfolders at $width', (tester) async {
      if (Platform.environment.containsKey('KALINKA_REVIEW_DIR')) {
        await tester.runAsync(loadAppFonts);
      }
      tester.view.physicalSize = Size(width, 750);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final capture = GlobalKey();
      final api = _FolderApi(_listings, indexes: true)..holdRows = Completer();
      await _pumpLibrary(
        tester,
        openedFolders: [_folder('Kind of Blue')],
        api: api,
        capture: capture,
      );
      final groups = find.byType(BrowseRowsShimmer);
      expect(
        tester
            .widgetList<BrowseRowsShimmer>(groups)
            .map((row) => (row.shape, row.count)),
        [(ShimmerRowShape.folder, 2), (ShimmerRowShape.folderTrack, 2)],
      );
      expect(find.byType(ShimmerPulse), findsNothing);
      expect(
        find.descendant(
          of: groups.first,
          matching: find.byIcon(Icons.folder_outlined),
        ),
        findsNWidgets(2),
      );
      final covers = [
        for (final size in [68.0, 44.0])
          tester.getRect(
            find
                .byWidgetPredicate(
                  (w) =>
                      w is ShimmerBlock && w.width == size && w.height == size,
                )
                .first,
          ),
      ];
      await captureForReview(
        tester,
        capture,
        'waiting-folder-${width.toInt()}',
      );
      api.holdRows!.complete();
      await tester.pumpAndSettle();
      expect(groups, findsNothing);
      for (final (i, type) in [SearchFolderRow, SearchTrackRow].indexed) {
        final art = find.descendant(
          of: find.byType(type).first,
          matching: find.byType(ProceduralAlbumArt),
        );
        expect(tester.getRect(art), covers[i]);
      }
      await captureForReview(tester, capture, 'landed-folder-${width.toInt()}');
    });
  }

  testWidgets(
    'a folder without an index waits on folders and then numbered tracks',
    (tester) async {
      final api = _FolderApi(_listings)..holdRows = Completer();
      await _pumpLibrary(tester, openedFolders: [_folder('Loose')], api: api);
      final rows = find.byType(BrowseRowsShimmer);
      expect(
        tester.widget<BrowseRowsShimmer>(rows).shape,
        ShimmerRowShape.folder,
      );
      final first = api.holdRows!;
      api.holdRows = Completer();
      first.complete();
      await tester.pumpAndSettle();
      final position = tester.state<ScrollableState>(_list).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      expect(rows, findsWidgets);
      for (final row in tester.widgetList<BrowseRowsShimmer>(rows)) {
        expect(row.shape, ShimmerRowShape.folderTrack);
      }
      api.holdRows!.complete();
      await tester.pumpAndSettle();
      expect(rows, findsNothing);
    },
  );

  testWidgets('a folder groups its subfolders above its tracks, counted', (
    tester,
  ) async {
    await _pumpLibrary(
      tester,
      openedFolders: [_folder('Jazz', canAdd: false), _folder('Kind of Blue')],
    );

    expect(_tally(tester, 'FOLDERS'), 2);
    expect(_tally(tester, 'TRACKS'), 2);
    expect(find.byType(SearchFolderRow), findsNWidgets(2));
    expect(_inTrail(find.text('Kind of Blue')), findsOneWidget);
    expect(find.text('Kind of Blue'), findsNWidgets(2));
    // The page's own description, and each folder row's in its column.
    expect(find.text('2 folders · 2 tracks · 15 min'), findsNWidgets(3));
  });

  testWidgets(
    'a folder page names its folders\' types and its tracks\' artists',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const held = CatalogContents(
        folders: 1,
        formats: [StoredFormat(audioCodec: 'mp3')],
      );
      final opened = _folder('Typed', contents: held);
      final api = _FolderApi({
        ..._listings,
        _idOf('Typed'): [
          _folder('Inside', contents: held),
          _track('y1', 'Song'),
        ],
      })..holdRows = Completer();
      await _pumpLibrary(tester, openedFolders: [opened], api: api);
      // The folder opened says its source gives types, so the column waits too.
      expect(find.text('TYPE'), findsOneWidget);
      final waiting = tester.getTopLeft(find.text('TYPE')).dx;

      api.holdRows!.complete();
      await tester.pumpAndSettle();

      final type = tester.getTopLeft(find.text('TYPE')).dx;
      expect(type, waiting);
      expect(type, tester.getTopLeft(find.text('ARTIST')).dx);
      expect(
        find.descendant(
          of: find.byType(SearchFolderRow),
          matching: find.text('MP3'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('types that only a later page gives reach the rows above it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final folders = [
      for (var i = 0; i < 200; i++)
        _folder(
          'Late $i',
          contents: i < 50 ? null : const CatalogContents(folders: 1),
        ),
    ];
    final api = _FolderApi({..._listings, _idOf('Late'): folders});
    await _pumpLibrary(tester, openedFolders: [_folder('Late')], api: api);
    final first = api.asked.firstWhere((ask) => ask.$1 == _idOf('Late'));
    expect(first.$3, 50);
    expect(find.text('TYPE'), findsNothing);

    final position = tester.state<ScrollableState>(_list).position;
    position.jumpTo(50 * 80);
    await tester.pumpAndSettle();
    expect(api.asked.last.$2, greaterThanOrEqualTo(50));
    position.jumpTo(0);
    await tester.pumpAndSettle();

    expect(find.text('TYPE'), findsOneWidget);
  });

  testWidgets(
    'a wide folder row sets out what it holds on the tracks\' lines',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pumpLibrary(
        tester,
        openedFolders: [
          _folder('Jazz', canAdd: false),
          _folder('Kind of Blue'),
        ],
      );

      final folderRow = find.byType(SearchFolderRow).first;
      Finder inFolder(Finder f) => find.descendant(of: folderRow, matching: f);
      // What it holds moves to its details column, off its second line.
      expect(
        inFolder(find.text('2 folders · 2 tracks · 15 min')),
        findsOneWidget,
      );
      expect(inFolder(find.text('Folder')), findsOneWidget);
      expect(inFolder(find.text('Folder · 2 tracks')), findsNothing);

      Finder cells(Finder row) =>
          find.descendant(of: row, matching: find.byType(RowColumnCells));
      expect(find.byType(ColumnSeparator), findsNothing);
      expect(
        tester.getTopLeft(cells(_trackRow('So What'))).dx,
        closeTo(tester.getTopLeft(cells(folderRow)).dx, 0.01),
      );
      // Named under each group's heading, in its terms, on the same lines.
      final titles = find.byType(RowColumnsHeader);
      expect(titles, findsNWidgets(2));
      expect(find.text('DETAILS'), findsOneWidget);
      expect(find.text('ALBUM'), findsOneWidget);
      // Each name starts where its group's words do, past a track's number.
      double left(Finder f) => tester.getTopLeft(f).dx;
      expect(
        left(find.text('NAME')),
        left(inFolder(find.text('Bonus tracks'))),
      );
      expect(
        left(find.text('TITLE')),
        left(
          find.descendant(
            of: _trackRow('So What'),
            matching: find.text('So What'),
          ),
        ),
      );
      for (final heading in [titles.first, titles.last]) {
        expect(
          left(find.descendant(of: heading, matching: find.text('ARTIST'))),
          closeTo(left(cells(folderRow)) + RowColumns.gap, 0.01),
        );
      }
      final folders = tester.getRect(_heading('FOLDERS'));
      expect(
        tester.getRect(titles.first).top,
        greaterThanOrEqualTo(folders.bottom),
      );
      expect(
        tester.getRect(titles.first).bottom,
        lessThanOrEqualTo(tester.getRect(folderRow).top),
      );
      final tracks = tester.getRect(_heading('TRACKS'));
      expect(
        tester.getRect(titles.last).top,
        greaterThanOrEqualTo(tracks.bottom),
      );
      expect(
        tester.getRect(titles.last).bottom,
        lessThanOrEqualTo(tester.getRect(_trackRow('So What')).top),
      );
    },
  );

  testWidgets(
    'Drives separates USB and saved shares from available SMB shares',
    (tester) async {
      if (Platform.environment.containsKey('KALINKA_REVIEW_DIR')) {
        await tester.runAsync(loadAppFonts);
      }
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final capture = GlobalKey();
      final api = _ShareApi.mounted([_usb, _share('studio')]);
      final container = await _pumpDrives(tester, api, capture: capture);
      expect(find.text('Drives & shares'), findsOneWidget);
      expect(find.byType(FolderPageActions), findsNothing);
      expect(find.text('Drives'), findsOneWidget);
      expect(find.text('Network shares'), findsOneWidget);
      expect(find.text('Available on your network'), findsOneWidget);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text('Mounted'), findsNWidgets(2));
      expect(find.byTooltip('Eject SanDisk'), findsOneWidget);
      expect(find.byTooltip('Unmount Saved'), findsOneWidget);
      expect(
        tester.getCenter(find.text('Network shares')).dy,
        lessThan(tester.getCenter(find.text('Saved')).dy),
      );
      final found = tester.getCenter(find.text('Available on your network')).dy;
      expect(
        tester.getCenter(find.byTooltip('Refresh network shares')).dy,
        closeTo(found, 1),
      );
      expect(tester.getCenter(find.text('Saved')).dy, lessThan(found));
      expect(tester.getCenter(find.text('Public')).dy, greaterThan(found));
      expect(find.text('Public'), findsOneWidget);
      expect(api.requested.single.username, isNull);
      await captureForReview(tester, capture, 'shares');
      await tester.tap(find.text('Music'));
      await tester.pumpAndSettle();
      expect(find.text('Account'), findsOneWidget);
      expect(api.attempts, isEmpty);
      await tester.tap(find.text('Account'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('smb-user')),
        'listener',
      );
      final password = find.byKey(const ValueKey('smb-password'));
      await tester.enterText(password, 'test-value');
      expect(
        tester
            .widget<TextField>(
              find.descendant(of: password, matching: find.byType(TextField)),
            )
            .obscureText,
        isTrue,
      );
      await tester.pumpAndSettle();
      await captureForReview(tester, capture, 'share-login');
      await tester.tap(find.byKey(const ValueKey('smb-go')));
      await tester.pumpAndSettle();
      final (login, path) = api.attempts.last;
      expect(login.host, '192.0.2.5');
      expect(login.username, 'listener');
      expect(login.password, 'test-value');
      expect(path, 'Music');
      expect(container.read(searchSessionProvider).shownListing.title, 'Music');
      expect(find.text('Available on your network'), findsNothing);
    },
  );

  for (final device in [_usb, _share('studio')]) {
    testWidgets('chevrons follow eject and open ${device.label}', (
      tester,
    ) async {
      final api = _ShareApi.mounted([device]);
      final container = await _pumpDrives(tester, api);
      final eject = find.byIcon(Icons.eject_rounded);
      final chevron = find.descendant(
        of: find.byType(SearchFolderRow),
        matching: find.byIcon(Icons.chevron_right),
      );
      expect(
        tester.getRect(eject).right,
        lessThan(tester.getRect(chevron).left),
      );
      expect(tester.getCenter(eject).dy, tester.getCenter(chevron).dy);
      await tester.tap(chevron);
      await tester.pumpAndSettle();
      expect(
        container.read(searchSessionProvider).shownListing.id,
        endsWith('volume.${device.id}'),
      );
      expect(api.ejected, isEmpty);
      expect(api.unmounted, isEmpty);
    });
  }

  testWidgets(
    'mounted shares highlight the entire tile through the eject action',
    (tester) async {
      if (Platform.environment.containsKey('KALINKA_REVIEW_DIR')) {
        await tester.runAsync(loadAppFonts);
      }
      tester.view.physicalSize = const Size(1024, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final capture = GlobalKey();
      final api = _ShareApi.mounted([_usb, _share('studio'), _share('lounge')]);
      final container = await _pumpDrives(tester, api, capture: capture);
      final lounge = find.byKey(const ValueKey('disconnect-smb-lounge'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final label = find.text('SMB · lounge.local');
      await mouse.moveTo(tester.getCenter(label));
      await tester.pump();
      final tile = find.ancestor(
        of: label,
        matching: find.byType(SearchFolderRow),
      );
      final highlight = find.descendant(
        of: tile,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is ColoredBox && widget.color == const Color(0x0DFFFFFF),
        ),
      );
      final bounds = tester.getRect(tile);
      expect(tester.getRect(highlight), bounds);
      expect(bounds.contains(tester.getCenter(lounge)), isTrue);
      await captureForReview(tester, capture, 'shares-kiosk');
      await mouse.moveTo(tester.getCenter(lounge));
      await tester.pump();
      expect(tester.getRect(highlight), bounds);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(highlight, findsNothing);
      final focus = Focus.of(tester.element(label));
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(tester.getRect(highlight), bounds);
      expect(focus.hasPrimaryFocus, isTrue);
      container
          .read(selectionStateProvider.notifier)
          .toggleContainer(tester.widget<SearchFolderRow>(tile).item.id);
      await tester.pumpAndSettle();
      expect(lounge, findsNothing);
      expect(focus.hasPrimaryFocus, isTrue);
    },
  );

  testWidgets(
    'disconnect controls act on the chosen volume and leave the listing open',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _ShareApi.mounted([_usb, _share('studio'), _share('lounge')]);
      final container = await _pumpDrives(tester, api);
      expect(find.text('Saved'), findsNWidgets(2));
      expect(find.text('Unmount'), findsNothing);
      expect(find.text('Eject'), findsNothing);
      expect(find.byIcon(Icons.eject_rounded), findsNWidgets(3));
      expect(find.byTooltip('Unmount Saved'), findsNWidgets(2));
      final lounge = find.byKey(const ValueKey('disconnect-smb-lounge'));
      await tester.tap(lounge, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('My Library keeps its own access'),
        findsOneWidget,
      );
      expect(find.textContaining('SMB · lounge.local'), findsNWidgets(2));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.unmounted, isEmpty);
      await tester.tap(lounge);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-unmount')));
      await tester.pumpAndSettle();
      expect(api.unmounted, ['smb-lounge']);
      expect(api.ejected, isEmpty);
      expect(
        container.read(searchSessionProvider).shownListing.id,
        _drivesRoot,
      );
      final eject = find.descendant(
        of: find.byTooltip('Eject SanDisk'),
        matching: find.byIcon(Icons.eject_rounded),
      );
      Focus.of(tester.element(eject)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(api.ejected, ['usb']);
      expect(
        container.read(searchSessionProvider).shownListing.id,
        _drivesRoot,
      );
      await tester.tap(find.text('SMB · studio.local'));
      await tester.pumpAndSettle();
      expect(
        container.read(searchSessionProvider).shownListing.id,
        endsWith('volume.smb-studio'),
      );
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'system USB stays browsable and selection hides disconnect controls',
    (tester) async {
      final api = _ShareApi.mounted([
        const StorageDevice(
          id: 'external',
          label: 'MyMusic',
          medium: StorageMedium.usb,
          state: VolumeState.mounted,
          bySystem: true,
        ),
        _share('studio'),
      ]);
      final container = await _pumpDrives(tester, api);
      expect(find.text('System mounted'), findsOneWidget);
      expect(find.byTooltip('Eject MyMusic'), findsNothing);
      expect(find.byIcon(Icons.eject_rounded), findsOneWidget);
      final hold = await tester.startGesture(
        tester.getCenter(find.text('MyMusic')),
      );
      await tester.pump(const Duration(milliseconds: 1200));
      await hold.up();
      await tester.pumpAndSettle();
      expect(container.read(selectionStateProvider).isActive, isTrue);
      expect(find.byIcon(Icons.eject_rounded), findsNothing);
      expect(api.ejected, isEmpty);
    },
  );

  testWidgets(
    'a connected NFS share can be unmounted with larger text on a narrow display',
    (tester) async {
      if (Platform.environment.containsKey('KALINKA_REVIEW_DIR')) {
        await tester.runAsync(loadAppFonts);
      }
      tester.view.physicalSize = const Size(345, 840);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final capture = GlobalKey();
      final api = _ShareApi.mounted([
        const StorageDevice(
          id: 'nfs-archive',
          label: 'Archive',
          summary: 'NFS · archive.local',
          medium: StorageMedium.network,
          state: VolumeState.mounted,
          nfs: NfsTarget(host: 'archive.local', export: '/music'),
          canUnmount: true,
        ),
      ]);
      await _pumpDrives(tester, api, capture: capture);
      expect(find.text('Drives'), findsNothing);
      expect(find.text('Archive'), findsOneWidget);
      expect(find.text('Network shares'), findsOneWidget);
      await captureForReview(tester, capture, 'shares-large');
      await tester.tap(find.byTooltip('Unmount Archive'));
      await tester.pumpAndSettle();
      expect(find.textContaining('temporary NFS mount'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('confirm-unmount')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-unmount')));
      await tester.pumpAndSettle();
      expect(api.unmounted, ['nfs-archive']);
    },
  );

  testWidgets('NFS exports open without an SMB sign-in', (tester) async {
    final api = _ShareApi([]);
    final container = await _pumpDrives(tester, api);
    await tester.tap(find.text('Recordings'));
    await tester.pumpAndSettle();
    expect(api.nfs.single.address, 'recorder:/recordings');
    expect(api.attempts, isEmpty);
    expect(
      container.read(searchSessionProvider).shownListing.title,
      'Recordings',
    );
  });

  testWidgets('a volume notification can arrive before the mount answer', (
    tester,
  ) async {
    final api = _ShareApi([])..connecting = Completer();
    final container = await _pumpDrives(tester, api);
    await tester.tap(find.text('Recordings'));
    await tester.pumpAndSettle();
    (container.read(storageVolumesProvider.notifier) as _Drives).swap(
      'Recordings',
    );
    await tester.pumpAndSettle();
    api.connecting!.complete();
    await tester.pumpAndSettle();
    expect(
      container.read(searchSessionProvider).shownListing.title,
      'Recordings',
    );
  });

  testWidgets(
    'refresh asks the streamer to scan and an NFS export can be typed',
    (tester) async {
      final api = _ShareApi([]);
      final container = await _pumpDrives(tester, api);
      await tester.tap(find.byTooltip('Refresh network shares'));
      await tester.pumpAndSettle();
      expect(api.rescans, 1);
      await tester.tap(find.text('Connect manually'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('NFS'));
      await tester.pumpAndSettle();
      expect(find.text('Account'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('smb-host')),
        'nas.local',
      );
      await tester.enterText(find.byKey(const ValueKey('smb-path')), '/albums');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('smb-go')));
      await tester.pumpAndSettle();
      expect(api.nfs.single.address, 'nas.local:/albums');
      expect(
        container.read(searchSessionProvider).shownListing.title,
        'Recordings',
      );
    },
  );

  testWidgets('a slow scan can find an export after the first nine seconds', (
    tester,
  ) async {
    final api = _ShareApi([])..pendingScans = 4;
    await _pumpDrives(tester, api);
    for (var i = 0; i < 4; i++) {
      expect(find.text('Recordings'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }
    expect(find.text('Recordings'), findsOneWidget);
  });

  testWidgets('a scan that never ends offers another refresh', (tester) async {
    final api = _ShareApi([])..pendingScans = 30;
    await _pumpDrives(tester, api);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('taking longer'), findsOneWidget);
    api.pendingScans = 0;
    await tester.tap(find.byTooltip('Refresh network shares'));
    await tester.pumpAndSettle();
    expect(find.text('Recordings'), findsOneWidget);
    expect(find.textContaining('taking longer'), findsNothing);
  });

  testWidgets('an authenticated mount cannot be dismissed while pending', (
    tester,
  ) async {
    final api = _ShareApi([])..connecting = Completer();
    final container = await _pumpDrives(tester, api);
    await tester.tap(find.text('Public'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('smb-go')));
    await tester.pumpAndSettle();
    expect(api.attempts, hasLength(1));
    await tester.tap(find.text('Cancel'), kind: PointerDeviceKind.mouse);
    await tester.tapAt(const Offset(5, 5));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Connecting…'), findsOneWidget);
    api.connecting!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Connecting…'), findsNothing);
    expect(container.read(searchSessionProvider).shownListing.title, 'Public');
  });

  testWidgets('a guest opens a discovered share without a drive', (
    tester,
  ) async {
    final api = _ShareApi([]);
    final container = await _pumpDrives(tester, api);
    expect(find.text('Available on your network'), findsOneWidget);
    await tester.tap(find.text('Public'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(api.attempts, isEmpty);
    await tester.tap(find.byKey(const ValueKey('smb-go')));
    await tester.pumpAndSettle();
    expect(container.read(searchSessionProvider).shownListing.title, 'Public');
    final (login, path) = api.attempts.single;
    expect(login.request(path: path), {
      'host': '192.0.2.5',
      'port': 445,
      'mode': 'guest',
      'path': 'Public',
    });
  });

  testWidgets('an unlisted server can list shares, retry and switch to guest', (
    tester,
  ) async {
    final api = _ShareApi([]);
    final container = await _pumpDrives(tester, api);
    await tester.tap(find.byKey(const ValueKey('connect-smb')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('smb-host')), 'nas:1445');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('List shares'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('List shares'));
    await tester.pumpAndSettle();
    expect(api.requested.last.port, 1445);
    expect(api.requested.last.host, 'nas');
    await tester.ensureVisible(find.text('Music').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Music').last);
    await tester.pumpAndSettle();
    expect(find.text('Access denied'), findsOneWidget);
    await tester.ensureVisible(find.text('Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('smb-user')), 'listener');
    await tester.enterText(
      find.byKey(const ValueKey('smb-password')),
      'unused',
    );
    await tester.tap(find.text('Guest'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('smb-path')),
      'Public/Jazz',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('smb-go')));
    await tester.pumpAndSettle();
    expect(api.attempts.last.$1.password, isNull);
    expect(
      container.read(searchSessionProvider).shownListing.title,
      'Public/Jazz',
    );
  });

  testWidgets('Escape leaves text editing before dismissing the SMB dialog', (
    tester,
  ) async {
    final api = _ShareApi([]);
    await _pumpDrives(tester, api);
    await tester.tap(find.byKey(const ValueKey('connect-smb')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('smb-host')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('smb-host')), findsNothing);
    expect(api.attempts, isEmpty);
  });

  testWidgets('a drive keeps folder rows while another page is on its way', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final api = _FolderApi({
      _drivesRoot: [for (var i = 0; i < 60; i++) _driveFolder('Folder $i')],
    })..holdRows = Completer();
    await _pumpDrives(tester, api);
    final rows = find.byType(BrowseRowsShimmer);
    expect(
      tester.widget<BrowseRowsShimmer>(rows).shape,
      ShimmerRowShape.folder,
    );
    api.holdRows!.complete();
    await tester.pumpAndSettle();
    api.holdRows = Completer();
    final position = tester.state<ScrollableState>(_list).position;
    for (var i = 0; i < 4 && rows.evaluate().isEmpty; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(rows, findsOneWidget, reason: '${api.asked} $position');
    final footer = tester.widget<BrowseRowsShimmer>(rows);
    expect(footer.shape, ShimmerRowShape.folder);
    expect(footer.leadingDivider, isTrue);
    api.holdRows!.complete();
    await tester.pumpAndSettle();
    expect(rows, findsNothing);
  });

  testWidgets('a drive plugged in where another was lists its own folders', (
    tester,
  ) async {
    final api = _FolderApi({
      _drivesRoot: [_driveFolder('overlays')],
    });
    final container = await _pumpDrives(tester, api);
    expect(find.text('overlays'), findsOneWidget);

    // Left, then the stick swapped for another, then Drives opened again.
    _openLibrary(container);
    await tester.pumpAndSettle();
    api.byId[_drivesRoot] = [_driveFolder('Jazz')];
    (container.read(storageVolumesProvider.notifier) as _Drives).swap('MUSIC');
    _openDrives(container);
    await tester.pumpAndSettle();

    expect(find.text('Jazz'), findsOneWidget);
    expect(find.text('overlays'), findsNothing);

    // Swapped while shown, the page lists the drive plugged in.
    api.byId[_drivesRoot] = [_driveFolder('Rock')];
    (container.read(storageVolumesProvider.notifier) as _Drives).swap('SPARE');
    await tester.pumpAndSettle();

    expect(find.text('Rock'), findsOneWidget);
  });

  testWidgets('a drive folder shows what was copied to it since', (
    tester,
  ) async {
    final api = _FolderApi({
      _drivesRoot: [_driveFolder('Jazz')],
    });
    final container = await _pumpDrives(tester, api);

    // Walked back into after files were copied.
    _openLibrary(container);
    await tester.pumpAndSettle();
    api.byId[_drivesRoot] = [_driveFolder('Blues'), _driveFolder('Jazz')];
    _openDrives(container);
    await tester.pumpAndSettle();
    expect(find.text('Blues'), findsOneWidget);

    // Shown while they were copied from another window.
    api.byId[_drivesRoot] = [
      _driveFolder('Blues'),
      _driveFolder('Jazz'),
      _driveFolder('Rock'),
    ];
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Rock'), findsOneWidget);
  });

  testWidgets('a drive page kept under another reads again when Back shows '
      'it, and not while hidden', (tester) async {
    final api = _FolderApi({
      _drivesRoot: [_driveFolder('Jazz')],
    });
    final container = await _pumpDrives(tester, api, kept: true);

    _openLibrary(container);
    await tester.pumpAndSettle();
    final asked = api.asked.length;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(api.asked, hasLength(asked));

    api.byId[_drivesRoot] = [_driveFolder('Blues'), _driveFolder('Jazz')];
    container.read(searchSessionProvider.notifier).goBack();
    await tester.pumpAndSettle();
    expect(find.text('Blues'), findsOneWidget);
  });

  testWidgets('a folder numbers its tracks before their covers', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpLibrary(
      tester,
      openedFolders: [_folder('Jazz', canAdd: false), _folder('Kind of Blue')],
    );
    await tester.scrollUntilVisible(
      find.text('Blue in Green'),
      100,
      scrollable: _list,
    );

    expect(_numbers(tester), [1, 2]);
    final row = _trackRow('So What');
    expect(find.descendant(of: row, matching: find.text('1')), findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.textContaining('Unknown artist')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.byType(ProceduralAlbumArt)),
      findsOneWidget,
    );
    expect(
      tester.getCenter(find.descendant(of: row, matching: find.text('1'))).dx,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(
                of: row,
                matching: find.byType(ProceduralAlbumArt),
              ),
            )
            .dx,
      ),
    );
    expect(find.bySemanticsLabel(RegExp(r'^Track 2\b')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('untagged tracks are numbered in listing order across pages', (
    tester,
  ) async {
    await _pumpLibrary(tester, openedFolders: [_folder('Fifty')]);
    expect(_numberOf(tester, 'Part 1'), 1);

    await tester.scrollUntilVisible(
      find.text('Part 50'),
      400,
      scrollable: _list,
    );
    await tester.pumpAndSettle();

    expect(_numberOf(tester, 'Part 50'), 50);
    for (final row in tester.widgetList<SearchTrackRow>(
      find.byType(SearchTrackRow),
    )) {
      expect(row.item.name, 'Part ${row.folderTrackNumber}');
    }
  });

  testWidgets('tags rising in listing order are shown as tagged', (
    tester,
  ) async {
    await _pumpLibrary(tester, openedFolders: [_folder('Side B')]);

    expect(_numbers(tester), [4, 5, 6]);
  });

  for (final (name, why) in [
    ('Two discs', 'tags that start again'),
    ('Half tagged', 'untagged tracks'),
  ]) {
    testWidgets('a folder with $why is numbered by position', (tester) async {
      await _pumpLibrary(tester, openedFolders: [_folder(name)]);

      final count = _listings[_idOf(name)]!.length;
      expect(_numbers(tester), [for (var i = 1; i <= count; i++) i]);
    });
  }

  testWidgets('a later page without tags renumbers the whole folder', (
    tester,
  ) async {
    await _pumpLibrary(tester, openedFolders: [_folder('Sessions')]);
    expect(_numberOf(tester, 'Session 1'), 2);

    await tester.scrollUntilVisible(
      find.text('Session 80'),
      400,
      scrollable: _list,
    );
    await tester.pumpAndSettle();
    expect(_numberOf(tester, 'Session 80'), 80);

    tester.state<ScrollableState>(_list).position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(_numberOf(tester, 'Session 1'), 1);
  });

  testWidgets('tracks directly in a folder can be played or enqueued', (
    tester,
  ) async {
    await _pumpLibrary(
      tester,
      openedFolders: [_folder('Jazz', canAdd: false), _folder('Kind of Blue')],
    );

    expect(find.text('Play all'), findsOneWidget);
    expect(find.text('Enqueue'), findsOneWidget);
  });

  testWidgets('a folder holding only folders offers nothing to play', (
    tester,
  ) async {
    await _pumpLibrary(tester, openedFolders: [_folder('Jazz', canAdd: false)]);

    expect(find.text('Play all'), findsNothing);
    expect(_heading('TRACKS'), findsNothing);
  });

  group('under a filter', () {
    const jazz = BrowseFilterQuery(
      selections: {
        kGenreFieldId: ['jazz'],
      },
    );
    const jazzDocument = '{"genre":{"any":["jazz"]}}';
    final chips = find.byType(ActiveFilterChips);

    testWidgets('each folder walked into is listed by it', (tester) async {
      final api = _FolderApi(_listings);
      await _pumpLibrary(
        tester,
        api: api,
        filters: _folderFields,
        filter: jazz,
      );
      expect(api.filters[_libraryId], jazzDocument);

      await tester.tap(
        find.descendant(
          of: find.byType(SearchFolderRow),
          matching: find.text('Jazz'),
        ),
      );
      await tester.pumpAndSettle();

      expect(api.filters[_idOf('Jazz')], jazzDocument);
      expect(
        find.descendant(of: chips, matching: find.text('Jazz')),
        findsOneWidget,
      );
    });

    testWidgets('clearing its chips lists the folder whole again', (
      tester,
    ) async {
      final api = _FolderApi(_listings);
      final container = await _pumpLibrary(
        tester,
        api: api,
        filters: _folderFields,
        filter: jazz,
        openedFolders: [_folder('Jazz', canAdd: false)],
      );

      await tester.tap(
        find.descendant(of: chips, matching: find.text('Clear filters')),
      );
      await tester.pumpAndSettle();

      expect(container.read(searchSessionProvider).catalogFilter.isEmpty, true);
      expect(api.filters[_idOf('Jazz')], isNull);
      expect(
        find.descendant(of: chips, matching: find.text('Jazz')),
        findsNothing,
      );
    });

    testWidgets('a folder\'s Play all and Enqueue wait until it is lifted', (
      tester,
    ) async {
      await _pumpLibrary(
        tester,
        filters: _folderFields,
        filter: jazz,
        openedFolders: [
          _folder('Jazz', canAdd: false),
          _folder('Kind of Blue'),
        ],
      );

      expect(
        tester.widget<PlayAllChip>(find.byType(PlayAllChip)).enabled,
        false,
      );
      expect(tester.widget<AddAllChip>(find.byType(AddAllChip)).enabled, false);
      expect(
        find.byTooltip('Clear the filters to queue all of Kind of Blue'),
        findsNWidgets(2),
      );
    });

    testWidgets('the library\'s shelves narrow by it too', (tester) async {
      final searchable = BrowseItem(
        id: _playlistsId,
        name: 'Playlists',
        canBrowse: true,
        canAdd: false,
        catalog: Catalog(
          id: _playlistsId,
          title: 'Playlists',
          filters: [_folderFields.first],
          previewConfig: Preview(
            type: PreviewType.imageText,
            contentType: PreviewContentType.playlist,
            itemsCount: 3,
          ),
        ),
      );
      final api = _FolderApi(_listings);
      await _pumpLibrary(
        tester,
        api: api,
        filters: _folderFields,
        filter: const BrowseFilterQuery(text: 'eve'),
        sections: [searchable],
      );

      expect(find.text('PLAYLISTS'), findsOneWidget);
      expect(api.filters[_playlistsId], '{"q":{"contains":"eve"}}');
    });

    testWidgets('a shelf that cannot be narrowed by it leaves', (tester) async {
      await _pumpLibrary(tester, filters: _folderFields, filter: jazz);

      expect(find.text('PLAYLISTS'), findsNothing);
      expect(find.text('Jazz'), findsWidgets);
    });
  });

  testWidgets('a folder row shows its folder in place', (tester) async {
    final container = await _pumpLibrary(tester);

    await tester.tap(find.text('Jazz'));
    await tester.pumpAndSettle();

    expect(
      container.read(searchSessionProvider).catalogPage.title,
      'My Library',
    );
    expect(_shown(container), 'Jazz');
    expect(find.text('Kind of Blue'), findsOneWidget);
    expect(find.text('Rock'), findsNothing);
  });

  testWidgets('a crumb shows the folder it names', (tester) async {
    final container = await _pumpLibrary(
      tester,
      openedFolders: [_folder('Jazz', canAdd: false), _folder('Kind of Blue')],
    );

    await tester.tap(find.text('Jazz'));
    await tester.pumpAndSettle();

    expect(_shown(container), 'Jazz');
    expect(find.text('Blue Train'), findsOneWidget);
  });

  testWidgets('the page\'s own crumb returns to the library\'s top', (
    tester,
  ) async {
    // Room for the folder rows under the shelf's cards.
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = await _pumpLibrary(
      tester,
      openedFolders: [_folder('Jazz', canAdd: false), _folder('Kind of Blue')],
    );

    await tester.tap(_topCrumb);
    await tester.pumpAndSettle();

    expect(_shown(container), 'My Library');
    expect(find.text('Rock'), findsOneWidget);
  });

  testWidgets('the library\'s shelves show at its top and nowhere below', (
    tester,
  ) async {
    await _pumpLibrary(tester);
    expect(find.text('PLAYLISTS'), findsOneWidget);
    expect(find.text('Evening'), findsOneWidget);

    await tester.tap(find.text('Jazz'));
    await tester.pumpAndSettle();
    expect(find.text('PLAYLISTS'), findsNothing);
  });

  testWidgets('the trail stays in reach however far a folder scrolls', (
    tester,
  ) async {
    await _pumpLibrary(
      tester,
      openedFolders: [_folder('Jazz', canAdd: false), _folder('Box set')],
    );
    final home = tester.getTopLeft(_topCrumb);

    await tester.drag(_list, const Offset(0, -1500));
    await tester.pumpAndSettle();

    expect(find.text('Take 0').hitTestable(), findsNothing);
    expect(tester.getTopLeft(_topCrumb), home);
    expect(find.text('Jazz').hitTestable(), findsOneWidget);
  });

  testWidgets('a long folder name is cut short on the trail', (tester) async {
    await _pumpLibrary(
      tester,
      openedFolders: [_folder(_longName), _folder('Disc 1')],
    );

    final crumb = find.ancestor(
      of: find.text(_longName),
      matching: find.byType(BreadcrumbCrumb),
    );
    expect(
      tester.getSize(crumb).width,
      lessThanOrEqualTo(FolderTrail.crumbWidth),
    );
    expect(
      tester.widget<Text>(find.text(_longName)).overflow,
      TextOverflow.ellipsis,
    );
  });

  testWidgets('the trail ends on the folder shown, which it does not open', (
    tester,
  ) async {
    final container = await _pumpLibrary(
      tester,
      openedFolders: [_folder('Jazz', canAdd: false), _folder('Kind of Blue')],
    );

    await tester.tap(_inTrail(find.text('Kind of Blue')));
    await tester.pumpAndSettle();

    expect(_shown(container), 'Kind of Blue');
    expect(container.read(searchSessionProvider).folderPath, hasLength(2));
  });

  testWidgets('a deep trail folds its middle, keeping the page and the folder '
      'shown', (tester) async {
    final container = await _pumpLibrary(
      tester,
      openedFolders: [for (var i = 1; i <= 8; i++) _folder('Level $i folder')],
    );
    bool inTrail(int level) =>
        _inTrail(find.text('Level $level folder')).evaluate().isNotEmpty;

    expect(tester.takeException(), isNull);
    expect(_topCrumb, findsOneWidget);
    expect(inTrail(8), isTrue);
    expect(inTrail(1), isFalse);
    final firstShown = [for (var i = 1; i <= 8; i++) i].firstWhere(inTrail);
    expect(firstShown, greaterThan(2));

    await tester.tap(_inTrail(find.text('…')));
    await tester.pumpAndSettle();

    expect(_shown(container), 'Level ${firstShown - 1} folder');
  });

  testWidgets('a shallow trail folds nothing', (tester) async {
    await _pumpLibrary(
      tester,
      openedFolders: [_folder('Jazz', canAdd: false), _folder('Kind of Blue')],
    );

    expect(_inTrail(find.text('…')), findsNothing);
  });

  group('the crumbs a trail keeps', () {
    int start(List<double> widths, double available) => foldedTailStart(
      widths,
      separator: 10,
      ellipsis: 20,
      available: available,
    );

    test('all of them when they fit', () {
      expect(start([100, 100, 100, 100], 430), 1);
    });

    test('the first and the last, however narrow the room', () {
      expect(start([100, 100], 50), 1);
      expect(start([100, 100, 100, 100], 50), 3);
    });

    test('as many before the last as fit beside the ellipsis', () {
      // 100 first + 10 + 20 ellipsis + 10 + 100 last leaves 150: one more.
      expect(start([100, 100, 100, 100, 100], 390), 3);
    });
  });

  testWidgets('the way up shows the enclosing folder, and stops at the top', (
    tester,
  ) async {
    final container = await _pumpLibrary(
      tester,
      openedFolders: [_folder('Jazz', canAdd: false), _folder('Kind of Blue')],
    );

    // At the far end of the row, clear of Play all.
    expect(
      tester.getTopLeft(_upButton).dx,
      greaterThan(tester.getTopRight(find.text('Enqueue')).dx),
    );
    await tester.tap(_upButton);
    await tester.pumpAndSettle();
    expect(_shown(container), 'Jazz');

    await tester.tap(_upButton);
    await tester.pumpAndSettle();
    expect(_shown(container), 'My Library');
    expect(_upButton, findsNothing);
  });

  testWidgets('a folder\'s actions hold under the trail once scrolled to it', (
    tester,
  ) async {
    final container = await _pumpLibrary(
      tester,
      openedFolders: [_folder('Jazz', canAdd: false), _folder('Box set')],
    );
    final list = _list;

    await tester.drag(list, const Offset(0, -1500));
    await tester.pumpAndSettle();

    final held = _upButton.hitTestable();
    expect(held, findsOneWidget);
    expect(find.text('Play all').hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(held).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byType(FolderTrail)).dy),
    );
    expect(
      tester.getBottomLeft(held).dy,
      lessThanOrEqualTo(
        tester
            .getBottomLeft(find.byKey(const ValueKey('catalog-header-surface')))
            .dy,
      ),
    );

    await tester.drag(list, const Offset(0, 1500));
    await tester.pumpAndSettle();
    expect(_upButton, findsOneWidget);

    await tester.drag(list, const Offset(0, -1500));
    await tester.pumpAndSettle();
    await tester.tap(_upButton.hitTestable());
    await tester.pumpAndSettle();
    expect(_shown(container), 'Jazz');

    // Back into the folder it was held in, which opens where it was left.
    await tester.tap(find.text('Box set'));
    await tester.pumpAndSettle();
    expect(_shown(container), 'Box set');
    expect(_upButton.hitTestable(), findsOneWidget);
  });

  for (final (where, width) in [('under', 420.0), ('beside', 1200.0)]) {
    testWidgets('a two-line folder title scrolls away with its actions '
        '$where it', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pumpLibrary(tester, openedFolders: [_folder(_longName)]);
      final title = find.byKey(const ValueKey('catalog-expanded-title'));
      final identity = find.byKey(const ValueKey('catalog-identity'));
      final fontSize = tester.widget<Text>(title).style!.fontSize!;
      final height = tester.getSize(title).height;
      expect(height, greaterThan(fontSize * 2));
      final top = tester.getTopLeft(title).dy;
      final scroll = tester.state<ScrollableState>(_list).position;

      for (var offset = 0.0; offset < height; offset += 2) {
        scroll.jumpTo(offset);
        await tester.pumpAndSettle();
        if (width < 800) {
          // It slides under the bar, whole until out of sight.
          expect(title, findsOneWidget);
          expect(tester.getTopLeft(title).dy, top - offset);
        }
        if (title.evaluate().isEmpty) break;
        final opacity = tester
            .widget<Opacity>(
              find.ancestor(of: identity, matching: find.byType(Opacity)).first,
            )
            .opacity;
        if (offset <= 8) expect(opacity, greaterThan(0));
        // Play all never passes over what is still showing of it.
        if (opacity > 0) {
          expect(
            tester
                .getRect(find.text('Play all'))
                .overlaps(tester.getRect(identity)),
            isFalse,
          );
        }
      }

      scroll.jumpTo(height + 1);
      await tester.pumpAndSettle();
      expect(title, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a folder walked back into opens where it was left', (
    tester,
  ) async {
    final api = _FolderApi(_listings);
    final container = await _pumpLibrary(
      tester,
      api: api,
      openedFolders: [_folder('Archive')],
    );
    await tester.drag(_list, const Offset(0, -1500));
    await tester.pumpAndSettle();
    final left = _scrolled(tester);
    expect(left, greaterThan(0));

    final row = find.byType(SearchFolderRow).hitTestable().first;
    final name = tester.widget<SearchFolderRow>(row).item.name!;
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(_shown(container), name);
    expect(_scrolled(tester), 0);

    final asked = api.asked.length;
    await tester.tap(_upButton.hitTestable());
    await tester.pumpAndSettle();
    expect(_shown(container), 'Archive');
    expect(_scrolled(tester), left);
    expect(find.text(name).hitTestable(), findsOneWidget);
    // What it had loaded comes back with it.
    expect(api.asked.length, asked);
  });

  group('with the server saying where its letters start, a folder', () {
    Finder slot(String label) => find.byWidgetPredicate(
      (w) =>
          w is Semantics &&
          w.properties.label == label &&
          w.properties.button == true,
    );

    Future<(ProviderContainer, _FolderApi)> open(WidgetTester tester) async {
      final api = _FolderApi(_listings, indexes: true);
      final container = await _pumpLibrary(
        tester,
        api: api,
        openedFolders: [_folder('Vast')],
      );
      await tester.drag(_list, const Offset(0, -300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      return (container, api);
    }

    int items(_FolderApi api) => api.asked
        .where((a) => a.$1 == _idOf('Vast'))
        .fold(0, (sum, a) => sum + a.$3);

    testWidgets('has them all from the start, and loads only what is shown', (
      tester,
    ) async {
      final (_, api) = await open(tester);
      expect(slot('Z'), findsOneWidget);
      expect(items(api), 50);

      await tester.tap(slot('Z'));
      await tester.pumpAndSettle();
      expect(find.text('Z0').hitTestable(), findsOneWidget);
      expect(items(api), lessThan(300));
    });

    testWidgets('goes to its tracks, headed, counted and numbered', (
      tester,
    ) async {
      final (_, api) = await open(tester);
      await tester.tap(slot('Tracks'));
      await tester.pumpAndSettle();
      expect(find.text('TRACKS').hitTestable(), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('TRACKS'),
            matching: find.byType(ShelfHeading),
          ),
          matching: find.textContaining('400'),
        ),
        findsOneWidget,
      );
      expect(_numberOf(tester, 'Vast 1'), 1);
      expect(items(api), lessThan(300));
      RowColumnsListing columns() => tester.widget(
        find
            .ancestor(
              of: find.byType(SearchTrackRow).first,
              matching: find.byType(RowColumnsListing),
            )
            .first,
      );
      final beside = columns();

      tester
          .state<ScrollableState>(_list)
          .position
          .jumpTo(
            tester.state<ScrollableState>(_list).position.maxScrollExtent,
          );
      await tester.pumpAndSettle();
      expect(_numberOf(tester, 'Vast 400'), 400);
      // Alike with folders loaded beside them and without.
      final alone = columns();
      expect(alone.tracks, beside.tracks);
      expect(alone.hideTrackType, beside.hideTrackType);
      expect(alone.details, beside.details);

      // Played from there, it is queued with all those above it, as a folder
      // scrolled down to it is.
      await tester.tap(find.text('Vast 398'));
      await tester.pumpAndSettle();
      expect(api.queued, [
        for (var i = 1; i <= 400; i++) 'kalinka:localfiles:track:v$i',
      ]);
      expect(api.played, 397);
      expect(items(api), lessThan(600));
    });

    testWidgets('walked back into opens where it was left, far down', (
      tester,
    ) async {
      final (container, api) = await open(tester);
      await tester.tap(slot('M'));
      await tester.pumpAndSettle();
      await tester.drag(_list, const Offset(0, -137));
      await tester.pumpAndSettle();
      final row = find.byType(SearchFolderRow).hitTestable().first;
      final name = tester.widget<SearchFolderRow>(row).item.name!;
      final left = _scrolled(tester), top = tester.getTopLeft(row).dy;
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(_shown(container), name);

      final asked = items(api);
      await tester.tap(_upButton.hitTestable());
      await tester.pumpAndSettle();
      expect(_shown(container), 'Vast');
      expect(_scrolled(tester), left);
      expect(
        tester
            .getTopLeft(
              find.ancestor(
                of: find.text(name),
                matching: find.byType(SearchFolderRow),
              ),
            )
            .dy,
        closeTo(top, .5),
      );
      expect(items(api), asked);

      // What it had is still good for going elsewhere.
      await tester.drag(_list, const Offset(0, -60));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(slot('Tracks'));
      await tester.pumpAndSettle();
      expect(_numberOf(tester, 'Vast 1'), 1);
    });

    testWidgets('left before its new letters came asks for them again', (
      tester,
    ) async {
      final api = _FolderApi(_listings, indexes: true)
        ..holdLetters = Completer();
      await _pumpLibrary(tester, api: api, openedFolders: [_folder('Vast')]);
      await tester.tap(find.byType(SearchFolderRow).hitTestable().first);
      await tester.pumpAndSettle();
      api
        ..holdLetters!.complete()
        ..holdLetters = null
        ..lettersAsked = 0;
      await tester.tap(_upButton.hitTestable());
      await tester.pumpAndSettle();
      expect(api.lettersAsked, 1);
      await tester.drag(_list, const Offset(0, -60));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(slot('Z'), findsOneWidget);
    });

    testWidgets('left near its top opens there too', (tester) async {
      final (container, _) = await open(tester);
      await tester.pumpAndSettle();
      final row = find.byType(SearchFolderRow).hitTestable().at(1);
      final name = tester.widget<SearchFolderRow>(row).item.name!;
      final top = tester.getTopLeft(row).dy;
      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(_upButton.hitTestable());
      await tester.pumpAndSettle();
      expect(_shown(container), 'Vast');
      expect(
        tester
            .getTopLeft(
              find.ancestor(
                of: find.text(name),
                matching: find.byType(SearchFolderRow),
              ),
            )
            .dy,
        closeTo(top, .5),
      );
    });
  });

  testWidgets('a long folder\'s thumb drags it past what has loaded', (
    tester,
  ) async {
    final api = _FolderApi(_listings);
    await _pumpLibrary(tester, api: api, openedFolders: [_folder('Loose')]);
    expect(_thumb, findsNothing);

    await tester.drag(_list, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(_thumb.hitTestable(), findsOneWidget);
    expect(find.text('Loose 79'), findsNothing);

    final hold = await tester.startGesture(tester.getCenter(_thumb));
    await hold.moveBy(const Offset(0, -40));
    await tester.pump();
    // Held, it names the initial of the folders it is at.
    expect(find.text('A'), findsOneWidget);

    await hold.moveBy(const Offset(0, 1000));
    await tester.pumpAndSettle();
    await hold.up();
    await tester.pumpAndSettle();
    expect(find.text('A'), findsNothing);
    expect(find.text('Loose 79').hitTestable(), findsOneWidget);
    // The rest loaded in one go rather than a chunk at a time.
    expect(api.asked.where((a) => a.$1 == _idOf('Loose')), hasLength(2));

    // It fades once the list rests.
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(_thumb, findsNothing);
  });

  testWidgets(
    'a folder of many subfolders has the alphabet index over its thumb',
    (tester) async {
      await _pumpLibrary(tester, openedFolders: [_folder('Archive')]);
      await tester.drag(_list, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Alphabet index'), findsOneWidget);
      expect(_thumb, findsOneWidget);
    },
  );

  testWidgets(
    'a folder has no thumb where lists have a scrollbar of their own',
    (tester) async {
      await _pumpLibrary(tester, openedFolders: [_folder('Archive')]);
      await tester.drag(_list, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(_thumb, findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('a folder only a little longer than the screen has no thumb', (
    tester,
  ) async {
    await _pumpLibrary(tester, openedFolders: [_folder('Shelf')]);
    await tester.drag(_list, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(_scrolled(tester), greaterThan(0));
    expect(_thumb, findsNothing);
  });

  testWidgets('a folder held joins a selection, and a tap then toggles it', (
    tester,
  ) async {
    final container = await _pumpLibrary(
      tester,
      openedFolders: [_folder('Jazz', canAdd: false)],
    );
    Set<String> chosen() =>
        container.read(selectionStateProvider).selectedContainerIds;

    final hold = await tester.startGesture(
      tester.getCenter(find.text('Kind of Blue')),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await hold.up();
    await tester.pump();
    expect(chosen(), {_idOf('Kind of Blue')});

    await tester.tap(find.text('Blue Train'));
    await tester.pump();
    expect(chosen(), {_idOf('Kind of Blue'), _idOf('Blue Train')});
    expect(_shown(container), 'Jazz');

    await tester.tap(find.text('Kind of Blue'));
    await tester.pump();
    expect(chosen(), {_idOf('Blue Train')});
  });
}
