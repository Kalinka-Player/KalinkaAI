import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/utils/playback_utils.dart';
import 'package:kalinka/widgets/search_cards/browse_item_rows.dart';
import 'package:kalinka/widgets/search_cards/row_columns.dart';
import 'package:kalinka/widgets/search_cards/search_folder_row.dart';
import 'package:kalinka/widgets/track_format_badge.dart';

import 'support/favorites_server.dart';

const _mp3 = StoredFormat(
  mimeType: 'audio/mpeg',
  audioCodec: 'mp3',
  sampleRate: 44100,
);

const _aac = StoredFormat(mimeType: 'audio/mp4', audioCodec: 'aac');

StoredFormat _flac(int bits, int rate) => StoredFormat(
  mimeType: 'audio/flac',
  audioCodec: 'flac',
  sampleRate: rate,
  bitsPerSample: bits,
);

BrowseItem _folder(String name, [CatalogContents? contents]) => BrowseItem(
  id: 'kalinka:localfiles:catalog:folder.$name',
  name: name,
  subname: '12 tracks',
  canBrowse: true,
  canAdd: true,
  catalog: Catalog(
    id: 'kalinka:localfiles:catalog:folder.$name',
    title: name,
    description: '12 tracks · 45 min',
    previewConfig: Preview(type: PreviewType.folder),
    contents: contents,
  ),
);

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  Future<void> pumpRows(
    WidgetTester tester,
    List<BrowseItem> items, {
    required double width,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 900),
              textScaler: TextScaler.linear(textScale),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                child: BrowseItemRows(items: items, inFolder: true),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Finder row(String name) => find.ancestor(
    of: find.text(name),
    matching: find.byType(SearchFolderRow),
  );
  List<String> badges(WidgetTester tester, Finder of) => [
    for (final badge in tester.widgetList<TrackFormatBadge>(
      find.descendant(of: of, matching: find.byType(TrackFormatBadge)),
    ))
      badge.mark.label,
  ];
  Finder says(String name, String text) => find.descendant(
    of: row(name),
    matching: find.textContaining(text, findRichText: true),
  );

  final folders = [
    _folder('Only folders', const CatalogContents(folders: 3)),
    _folder('Both', const CatalogContents(folders: 2, formats: [_mp3])),
    _folder('Album', CatalogContents(formats: [_flac(24, 96000)])),
  ];

  testWidgets('a wide folder row sets what it holds in a Type column', (
    tester,
  ) async {
    await pumpRows(tester, folders, width: 900);

    expect(find.text('TYPE'), findsOneWidget);
    expect(find.text('ARTIST'), findsNothing);
    expect(says('Only folders', 'Folders'), findsOneWidget);
    expect(badges(tester, row('Only folders')), isEmpty);
    expect(says('Both', 'Folders'), findsOneWidget);
    expect(badges(tester, row('Both')), ['MP3']);
    expect(says('Album', 'Folders'), findsNothing);
    expect(badges(tester, row('Album')), ['HI-RES']);

    // In one column, under its name.
    final left = tester.getTopLeft(find.text('TYPE')).dx;
    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: row('Album'),
              matching: find.byType(TrackFormatBadge),
            ),
          )
          .dx,
      closeTo(left, 1),
    );
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('a narrow one says it on its second line at $scale', (
      tester,
    ) async {
      await pumpRows(tester, folders, width: 390, textScale: scale);

      expect(find.byType(RowColumnCells), findsWidgets);
      expect(find.text('TYPE'), findsNothing);
      expect(badges(tester, row('Both')), ['MP3']);
      expect(says('Both', 'Folders'), findsOneWidget);
      expect(says('Both', '12 tracks'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a format with no name to give leaves the row as it was', (
    tester,
  ) async {
    final odd = _folder(
      'Odd',
      const CatalogContents(formats: [StoredFormat(sampleRate: 44100)]),
    );

    await pumpRows(tester, [odd], width: 390);
    expect(find.text('Folder · 12 tracks'), findsOneWidget);

    await pumpRows(tester, [odd], width: 900);
    expect(find.text('TYPE'), findsNothing);
    expect(find.text('Folder'), findsOneWidget);
  });

  test('the Type column leaves the details room for a long line', () {
    for (final width in [800.0, 900.0, 1100.0]) {
      final columns = RowColumns(width, artists: false, contents: true);
      expect(columns.artist, isTrue);
      expect(columns.detailWidth, greaterThanOrEqualTo(208));
    }
  });

  test('and where there is no Type column, the name keeps its own room', () {
    const typed = RowColumns(620, artists: false, contents: true);
    const plain = RowColumns(620, artists: false);
    expect(typed.artist, isFalse);
    expect(typed.detailWidth, plain.detailWidth);
  });

  for (final (width, scale, formats) in [
    (390.0, 1.0, [_flac(24, 96000), _flac(16, 44100), _mp3, _aac]),
    (390.0, 2.0, [_flac(24, 96000)]),
    (620.0, 1.0, [_flac(24, 96000), _flac(16, 44100), _mp3]),
    (800.0, 1.0, [_flac(24, 96000), _flac(16, 44100), _mp3]),
  ]) {
    testWidgets('all of a type is in sight at $width, text at $scale', (
      tester,
    ) async {
      await tester.runAsync(loadAppFonts);
      await pumpRows(
        tester,
        [_folder('Mixed', CatalogContents(folders: 2, formats: formats))],
        width: width,
        textScale: scale,
      );

      final line = tester.renderObject<RenderParagraph>(
        says('Mixed', 'Folders'),
      );
      expect(line.didExceedMaxLines, isFalse);
      expect(badges(tester, row('Mixed')), hasLength(formats.length));
    });
  }

  testWidgets('folders of a source that says nothing stay as they were', (
    tester,
  ) async {
    await pumpRows(tester, [_folder('A'), _folder('B')], width: 900);
    expect(find.text('TYPE'), findsNothing);
    expect(find.text('Folder'), findsNWidgets(2));

    await pumpRows(tester, [_folder('A')], width: 390);
    expect(find.text('Folder · 12 tracks'), findsOneWidget);
  });

  test('formats a track would mark alike share one mark', () {
    final marks = formatMarks([
      _flac(16, 44100),
      _mp3,
      _flac(16, 48000),
      _flac(24, 96000),
      const StoredFormat(),
    ]);

    expect(marks.map((mark) => mark.label), ['CD', 'MP3', 'HI-RES']);
    expect(marks.first.spoken, 'CD');
    expect(marks.last.spoken, 'FLAC, 24-bit, 96 kHz');
  });

  test('contents survive a round trip, and a server without them', () {
    final json = folders[1].toJson();
    final read = BrowseItem.fromJson(json).catalog!.contents!;
    expect(read.folders, 2);
    expect(read.formats.single.audioCodec, 'mp3');
    expect(read.formats.single.bitsPerSample, isNull);

    (json['catalog'] as Map).remove('contents');
    expect(BrowseItem.fromJson(json).catalog!.contents, isNull);
  });
}
