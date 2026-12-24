import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/selection_state_provider.dart';
import 'package:kalinka/providers/source_modules_provider.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/utils/playback_utils.dart';
import 'package:kalinka/widgets/search_cards/browse_item_rows.dart';
import 'package:kalinka/widgets/search_cards/row_columns.dart';
import 'package:kalinka/widgets/search_cards/search_track_row.dart';
import 'package:kalinka/widgets/kalinka_popover.dart';
import 'package:kalinka/widgets/track_format_badge.dart';
import 'package:kalinka/widgets/track_format_details.dart';

import 'support/queue_api.dart';

Track _format({String? mime, String? codec, int? rate, int? bits}) => Track(
  id: 'kalinka:x:track:t',
  title: 'A Song',
  duration: 200,
  mimeType: mime,
  audioCodec: codec,
  sampleRate: rate,
  bitsPerSample: bits,
);

BrowseItem _track(
  String id, {
  String? mime,
  int? rate,
  int? bits,
  String artist = 'Northern Lights',
  String? title,
}) => BrowseItem(
  id: 'kalinka:x:track:$id',
  canBrowse: false,
  canAdd: true,
  track: Track(
    id: 'kalinka:x:track:$id',
    title: title ?? 'Song $id',
    duration: 200,
    album: Album(id: 'kalinka:x:album:al', title: 'Evening Sessions'),
    performer: Artist(id: 'kalinka:x:artist:ar', name: artist),
    mimeType: mime,
    sampleRate: rate,
    bitsPerSample: bits,
  ),
);

final _badge = find.byType(TrackFormatBadge);

TrackFormatMark _mark(Track track) => trackFormatMark(track)!;

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  final directory = Platform.environment['KALINKA_REVIEW_DIR'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 3);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$directory/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  group('what a source says of a format, in full', () {
    test('a lossless track says its codec and resolution', () {
      final track = _format(mime: 'audio/flac', rate: 96000, bits: 24);
      expect(trackFormatLabel(track), 'FLAC 24/96');
      expect(trackFormatSpoken(track), 'FLAC, 24-bit, 96 kHz');
    });

    test('a rate that is no whole kHz keeps its fraction', () {
      final track = _format(mime: 'audio/flac', rate: 44100, bits: 16);
      expect(trackFormatLabel(track), 'FLAC 16/44.1');
    });

    test('a lossy track has no depth, and says its codec', () {
      expect(trackFormatLabel(_format(mime: 'audio/mpeg', rate: 44100)), 'MP3');
    });

    test('the codec is named over its container', () {
      final track = _format(
        mime: 'audio/mp4',
        codec: 'alac',
        rate: 192000,
        bits: 24,
      );
      expect(trackFormatLabel(track), 'ALAC 24/192');
    });

    test('DSD goes by its multiple of the CD rate', () {
      expect(
        trackFormatLabel(_format(mime: 'audio/dsf', rate: 2822400, bits: 1)),
        'DSD64',
      );
      expect(trackFormatLabel(_format(codec: 'dsd', rate: 11289600)), 'DSD256');
      expect(trackFormatLabel(_format(mime: 'audio/dsf')), 'DSD');
    });

    test('a source that says nothing leaves nothing to show', () {
      expect(trackFormatLabel(_format()), '');
      expect(trackFormatLabel(null), '');
      expect(trackFormatSpoken(_format()), '');
    });

    test('a track reads its format from the server, and writes it back', () {
      final track = Track.fromJson({
        'id': 'kalinka:x:track:t',
        'title': 'A Song',
        'duration': 200,
        'mime_type': 'audio/flac',
        'audio_codec': 'flac',
        'sample_rate': 88200,
        'bits_per_sample': 24,
      });
      expect(trackFormatLabel(track), 'FLAC 24/88.2');
      expect(trackFormatLabel(Track.fromJson(track.toJson())), 'FLAC 24/88.2');
      expect(
        trackFormatLabel(track.copyWith(unavailable: true)),
        'FLAC 24/88.2',
      );
    });

    test('an older server sends none of it', () {
      final track = Track.fromJson({
        'id': 'kalinka:x:track:t',
        'title': 'A Song',
        'duration': 200,
        'sample_rate': 0,
      });
      expect(track.sampleRate, isNull);
      expect(trackFormatLabel(track), '');
      expect(trackFormatMark(track), isNull);
    });
  });

  group('the grade a row marks a format with', () {
    test('more than a CD holds is hi-res, by depth or by rate', () {
      for (final (rate, bits) in [(96000, 24), (44100, 24), (96000, 16)]) {
        final mark = _mark(_format(mime: 'audio/flac', rate: rate, bits: bits));
        expect(mark.label, 'HI-RES', reason: '$bits/$rate');
        expect(mark.grade, TrackFormatGrade.hiRes);
      }
      final mark = _mark(_format(mime: 'audio/flac', rate: 192000, bits: 24));
      expect(mark.detail, 'FLAC 24/192');
      expect(mark.spoken, 'FLAC, 24-bit, 192 kHz');
      expect(mark.codec, 'FLAC');
      expect(mark.bitsPerSample, 24);
      expect(mark.sampleRate, 192000);
    });

    test('a depth with no rate grades a track and is all its detail says', () {
      // As a service that grades its tracks without naming their rate.
      final mark = _mark(_format(codec: 'flac', bits: 24));
      expect(mark.label, 'HI-RES');
      expect(mark.grade, TrackFormatGrade.hiRes);
      expect(mark.detail, 'FLAC 24-bit');
      expect(mark.spoken, 'FLAC, 24-bit');
      expect(mark.sampleRate, 0);
      // Sixteen bits at no stated rate is not known to be a CD's.
      final plain = _mark(_format(codec: 'flac', bits: 16));
      expect(plain.label, 'FLAC');
      expect(plain.grade, TrackFormatGrade.lossless);
      expect(plain.detail, 'FLAC 16-bit');
    });

    test('a lossless rate with no depth still grades and shows the track', () {
      // As a UPnP resource that declares its rate and not its depth.
      final fine = _mark(_format(codec: 'flac', rate: 96000));
      expect(fine.label, 'HI-RES');
      expect(fine.grade, TrackFormatGrade.hiRes);
      expect(fine.detail, 'FLAC 96 kHz');
      expect(fine.spoken, 'FLAC, 96 kHz');
      // At a CD's rate the depth is what would tell CD from hi-res.
      final plain = _mark(_format(codec: 'pcm', rate: 44100));
      expect(plain.label, 'PCM');
      expect(plain.grade, TrackFormatGrade.lossless);
      expect(plain.detail, 'PCM 44.1 kHz');
    });

    test('figures with no format to name mark a row only where they grade', () {
      // A source may leave out whichever fields it does not know.
      for (final track in [_format(rate: 44100), _format(bits: 16)]) {
        expect(trackFormatMark(track), isNull);
        expect(trackFormatLabel(track), isEmpty);
        expect(trackFormatSpoken(track), isEmpty);
      }
      final fine = _mark(_format(bits: 24));
      expect(fine.label, 'HI-RES');
      expect(fine.detail, '24-bit');
      final cd = _mark(_format(rate: 44100, bits: 16));
      expect(cd.label, 'CD');
      expect(cd.detail, '16/44.1');
    });

    test('a rate grades nothing in a container that names no codec', () {
      final mark = _mark(_format(mime: 'audio/mp4', rate: 96000));
      expect(mark.label, 'MP4');
      expect(mark.grade, TrackFormatGrade.unknown);
      expect(mark.detail, 'MP4 96 kHz');
    });

    test('lossless at a CD\'s resolution is CD, up to 48 kHz', () {
      for (final rate in [44100, 48000]) {
        final mark = _mark(_format(codec: 'alac', rate: rate, bits: 16));
        expect(mark.label, 'CD', reason: '$rate');
        expect(mark.grade, TrackFormatGrade.cd);
      }
    });

    test('DSD is its own word, whatever its rate', () {
      for (final track in [
        _format(mime: 'audio/dsf', rate: 2822400, bits: 1),
        _format(codec: 'dsd', rate: 11289600),
        _format(mime: 'audio/dsf'),
      ]) {
        expect(_mark(track).label, 'DSD');
        expect(_mark(track).grade, TrackFormatGrade.dsd);
      }
      expect(
        _mark(_format(mime: 'audio/dsf', rate: 2822400, bits: 1)).detail,
        'DSD64',
      );
    });

    test('a lossy track is named by its codec, not always MP3', () {
      for (final (mime, codec, label) in [
        ('audio/mpeg', null, 'MP3'),
        ('audio/mp4', 'mp4a.40.2', 'AAC'),
        ('audio/ogg', 'opus', 'OPUS'),
        ('audio/ogg', null, 'OGG'),
      ]) {
        final mark = _mark(_format(mime: mime, codec: codec, rate: 44100));
        expect(mark.label, label);
        expect(mark.grade, TrackFormatGrade.lossy);
      }
    });

    test('a depth some decoder reports does not make a lossy track CD', () {
      final mark = _mark(_format(mime: 'audio/mpeg', rate: 44100, bits: 16));
      expect(mark.label, 'MP3');
      expect(mark.grade, TrackFormatGrade.lossy);
      // Nor is it a depth to show.
      expect(mark.detail, 'MP3');
      expect(mark.spoken, 'MP3');
      expect(mark.bitsPerSample, 0);
    });

    test('a library\'s own names for its formats are graded as they are', () {
      // As the server's index names them, codec and media type.
      for (final (mime, codec, rate, bits, label, grade, detail) in [
        (
          'audio/flac',
          'flac',
          96000,
          24,
          'HI-RES',
          TrackFormatGrade.hiRes,
          'FLAC 24/96',
        ),
        (
          'audio/mp4',
          'alac',
          44100,
          16,
          'CD',
          TrackFormatGrade.cd,
          'ALAC 16/44.1',
        ),
        (
          'audio/wav',
          'pcm',
          44100,
          16,
          'CD',
          TrackFormatGrade.cd,
          'PCM 16/44.1',
        ),
        (
          'audio/x-dsf',
          'dsd',
          2822400,
          1,
          'DSD',
          TrackFormatGrade.dsd,
          'DSD64',
        ),
        (
          'audio/x-dff',
          'dsd',
          5644800,
          1,
          'DSD',
          TrackFormatGrade.dsd,
          'DSD128',
        ),
        (
          'audio/ogg',
          'vorbis',
          44100,
          null,
          'OGG',
          TrackFormatGrade.lossy,
          'OGG',
        ),
        ('audio/mp4', 'aac', 44100, null, 'AAC', TrackFormatGrade.lossy, 'AAC'),
        (
          'audio/x-musepack',
          'musepack',
          44100,
          null,
          'MUSEPACK',
          TrackFormatGrade.lossy,
          'MUSEPACK',
        ),
      ]) {
        final mark = _mark(
          _format(mime: mime, codec: codec, rate: rate, bits: bits),
        );
        expect(mark.label, label, reason: '$mime $codec');
        expect(mark.grade, grade, reason: '$mime $codec');
        expect(mark.detail, detail, reason: '$mime $codec');
      }
    });

    test(
      'an entry indexed before its codec was kept goes by its file type',
      () {
        final dsf = _mark(_format(mime: 'audio/x-dsf'));
        expect(dsf.label, 'DSD');
        expect(dsf.grade, TrackFormatGrade.dsd);
        final mpc = _mark(_format(mime: 'audio/x-musepack'));
        expect(mpc.label, 'MUSEPACK');
        expect(mpc.grade, TrackFormatGrade.lossy);
      },
    );

    test('with no resolution to grade by, the codec is the word', () {
      final flac = _mark(_format(mime: 'audio/flac'));
      expect(flac.label, 'FLAC');
      expect(flac.grade, TrackFormatGrade.lossless);
      // A rate alone does not say how deep the samples are.
      expect(_mark(_format(mime: 'audio/flac', rate: 44100)).label, 'FLAC');
      // Nothing is known of a bare container, so nothing is claimed for it.
      final bare = _mark(_format(mime: 'audio/mp4'));
      expect(bare.label, 'MP4');
      expect(bare.grade, TrackFormatGrade.unknown);
    });

    test('a source that says nothing gets no mark', () {
      expect(trackFormatMark(_format()), isNull);
      expect(trackFormatMark(null), isNull);
    });
  });

  group('what a tap on the badge explains', () {
    test('a rate is written in the unit that suits it', () {
      expect(sampleRateLabel(96000), '96 kHz');
      expect(sampleRateLabel(44100), '44.1 kHz');
      expect(sampleRateLabel(2822400), '2.8 MHz');
    });

    test('each grade has a name and a meaning', () {
      final hiRes = _mark(_format(mime: 'audio/flac', rate: 96000, bits: 24));
      expect(TrackFormatDetails.nameOf(hiRes), 'Hi-res audio');
      expect(TrackFormatDetails.explain(hiRes), contains('finer resolution'));

      final cd = _mark(_format(mime: 'audio/flac', rate: 44100, bits: 16));
      expect(TrackFormatDetails.nameOf(cd), 'CD quality');
      expect(TrackFormatDetails.explain(cd), contains('resolution of a CD'));

      final dsd = _mark(_format(mime: 'audio/dsf', rate: 2822400, bits: 1));
      expect(TrackFormatDetails.nameOf(dsd), 'DSD64');
      expect(
        TrackFormatDetails.explain(dsd),
        contains('DSD64 samples 64 times as often as a CD'),
      );
      // With no rate to go by, nothing is said of how often it samples.
      expect(
        TrackFormatDetails.explain(_mark(_format(mime: 'audio/dsf'))),
        isNot(contains('times as often')),
      );

      final mp3 = _mark(_format(mime: 'audio/mpeg', rate: 44100));
      expect(TrackFormatDetails.nameOf(mp3), 'MP3, lossy');
      expect(TrackFormatDetails.explain(mp3), contains('not an exact copy'));

      final flac = _mark(_format(mime: 'audio/flac'));
      expect(TrackFormatDetails.nameOf(flac), 'FLAC, lossless');
      expect(TrackFormatDetails.explain(flac), contains('does not say'));

      final bare = _mark(_format(mime: 'audio/mp4'));
      expect(TrackFormatDetails.nameOf(bare), 'MP4, quality unknown');
      expect(TrackFormatDetails.explain(bare), contains('container'));
    });
  });

  testWidgets('a control within the badge\'s reach keeps its own touches', (
    tester,
  ) async {
    final mark = _mark(_format(mime: 'audio/flac', rate: 96000, bits: 24));
    var row = 0;
    var control = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => row++,
              child: TrackFormatBadgeReach(
                child: SizedBox(
                  height: 60,
                  child: Row(
                    children: [
                      const SizedBox(width: 80),
                      TrackFormatBadge(mark: mark),
                      // As a heart sits against a long title's badge.
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => control++,
                        child: const SizedBox.square(dimension: 48),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final badge = tester.getRect(find.byType(TrackFormatBadge));
    final sheet = find.text('AUDIO FORMAT');

    // Inside the other control, though within the badge's reach.
    await tester.tapAt(badge.centerRight + const Offset(4, 0));
    await tester.pumpAndSettle();
    expect(control, 1);
    expect(sheet, findsNothing);

    // On the row's own ground beside the badge: the badge's.
    await tester.tapAt(badge.centerLeft - const Offset(4, 0));
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    expect(row, 0);
    expect(control, 1);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    // Out of its reach: the row's.
    await tester.tapAt(badge.centerLeft - const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(row, 1);
  });

  group('on a track row', () {
    late SharedPreferences prefs;
    late QueueApi api;

    setUpAll(() async {
      // The badge's width is its glyphs', which Ahem's squares would overstate.
      for (final (family, file) in [
        ('IBM Plex Sans', 'IBMPlexSans'),
        ('IBM Plex Mono', 'IBMPlexMono'),
      ]) {
        final loader = FontLoader(family);
        for (final weight in ['Regular', 'Medium', 'SemiBold']) {
          loader.addFont(rootBundle.load('assets/fonts/$file-$weight.ttf'));
        }
        await loader.load();
      }
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      api = QueueApi();
    });

    Future<void> pumpRows(
      WidgetTester tester,
      List<BrowseItem> items, {
      required double width,
      double textScale = 1,
      bool formats = true,
      String? capture,
      Future<void> Function()? beforeCapture,
    }) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      // A picture for review shows a dialog's shadow as the app draws it,
      // not as the solid block tests paint in its place.
      final pictured =
          capture != null && Platform.environment['KALINKA_REVIEW_DIR'] != null;
      if (pictured) debugDisableShadows = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            kalinkaProxyProvider.overrideWithValue(api),
            playerStateProvider.overrideWithValue(PlaybackState.empty),
            sourceModulesProvider.overrideWith((ref) => const <ModuleInfo>[]),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
                disableAnimations: true,
              ),
              child: RepaintBoundary(key: key, child: child!),
            ),
            home: Scaffold(
              backgroundColor: KalinkaColors.background,
              body: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: formats
                      ? BrowseItemRows(items: items, labelled: false)
                      : RowColumnsListing(
                          details: true,
                          formats: false,
                          child: BrowseItemRows.buildRow(
                            items.first,
                            labelled: false,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await beforeCapture?.call();
      if (capture != null) await _capture(tester, key, capture);
      if (pictured) debugDisableShadows = true;
    }

    const longTitle =
        'A title long enough to run the whole width of a phone row';
    final mixed = [
      _track('a', mime: 'audio/flac', rate: 96000, bits: 24),
      _track(
        'b',
        title: longTitle,
        mime: 'audio/flac',
        rate: 44100,
        bits: 16,
        artist: 'The Long-Winded Orchestra of the Northern Territories',
      ),
      _track('c', mime: 'audio/mpeg', rate: 44100),
      _track('d', mime: 'audio/dsf', rate: 2822400, bits: 1),
      _track('e'),
    ];

    Finder rowOf(String title) => find.ancestor(
      of: find.text(title),
      matching: find.byType(SearchTrackRow),
    );
    Finder badgeOf(String id) =>
        find.descendant(of: rowOf('Song $id'), matching: _badge);
    final sheet = find.text('AUDIO FORMAT');

    testWidgets('a phone row follows its title with the grade', (tester) async {
      await pumpRows(tester, mixed, width: 390, capture: 'format-badge-phone');

      for (final label in ['HI-RES', 'CD', 'MP3', 'DSD']) {
        expect(find.text(label), findsOneWidget);
      }
      // A track whose source says nothing has no badge.
      expect(_badge, findsNWidgets(4));
      expect(badgeOf('e'), findsNothing);

      // On the title's line, right after the title.
      final title = tester.getRect(find.text('Song a'));
      final badge = tester.getRect(badgeOf('a'));
      expect(badge.left, title.right + TrackFormatBadge.gap);
      expect(badge.center.dy, closeTo(title.center.dy, 1.5));

      // The line under it is the artist's alone, from the title's edge.
      final artist = tester.getRect(
        find.textContaining('Northern Lights').first,
      );
      expect(artist.left, title.left);
      expect(artist.top, greaterThan(badge.bottom - 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a long title gives way to the badge', (tester) async {
      await pumpRows(tester, mixed, width: 390);

      final title = tester.getRect(find.text(longTitle));
      final badge = tester.getRect(
        find.descendant(of: rowOf(longTitle), matching: _badge),
      );
      final time = tester.getRect(find.text('3:20').at(1));
      expect(badge.left, title.right + TrackFormatBadge.gap);
      expect(badge.right, lessThanOrEqualTo(time.left));
      expect(title.width, greaterThan(150));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the badge adds no height, and leaves the artist\'s line be', (
      tester,
    ) async {
      await pumpRows(tester, [_track('a')], width: 390);
      final bare = tester.getRect(find.text('Song a'));
      final bareArtist = tester.getRect(find.textContaining('Northern'));
      final bareRow = tester.getSize(find.byType(BrowseItemRows));

      await pumpRows(tester, [
        _track('a', mime: 'audio/flac', rate: 96000, bits: 24),
      ], width: 390);
      expect(_badge, findsOneWidget);
      expect(tester.getRect(find.text('Song a')), bare);
      expect(tester.getRect(find.textContaining('Northern')), bareArtist);
      expect(tester.getSize(find.byType(BrowseItemRows)), bareRow);
    });

    testWidgets('brightness tells the grades apart, and no hue does', (
      tester,
    ) async {
      await pumpRows(tester, mixed, width: 390);

      Color word(String label) =>
          tester.widget<Text>(find.text(label)).style!.color!;
      Color? fill(String label) {
        final box = tester.widget<Container>(
          find
              .ancestor(of: find.text(label), matching: find.byType(Container))
              .first,
        );
        return (box.decoration! as BoxDecoration).color;
      }

      expect(word('HI-RES'), KalinkaColors.textPrimary);
      expect(word('DSD'), KalinkaColors.textPrimary);
      expect(word('CD'), KalinkaColors.textSecondary);
      expect(word('MP3'), KalinkaColors.textMuted);
      expect(fill('HI-RES'), KalinkaColors.surfaceElevated);
      expect(fill('CD'), isNull);
      expect(fill('MP3'), isNull);
    });

    testWidgets('a wide row keeps the badge after its title', (tester) async {
      await pumpRows(tester, mixed, width: 760, capture: 'format-badge-wide');

      expect(_badge, findsNWidgets(4));
      final title = tester.getRect(find.text('Song a'));
      expect(
        tester.getRect(badgeOf('a')).left,
        title.right + TrackFormatBadge.gap,
      );
      expect(find.textContaining('24/96'), findsNothing);
    });

    testWidgets('with the artist in a column, the row stays one line', (
      tester,
    ) async {
      await pumpRows(tester, [mixed.last], width: 1100);
      final bare = tester.getSize(find.byType(BrowseItemRows));

      await pumpRows(tester, [mixed.first], width: 1100);
      expect(tester.getSize(find.byType(BrowseItemRows)), bare);
      final title = tester.getRect(find.text('Song a'));
      final badge = tester.getRect(badgeOf('a'));
      expect(badge.left, title.right + TrackFormatBadge.gap);
      expect(badge.center.dy, closeTo(title.center.dy, 1.5));

      await pumpRows(tester, mixed, width: 1100, capture: 'format-badge-table');
      expect(tester.takeException(), isNull);
    });

    testWidgets('the widest rows add the figures beside the source', (
      tester,
    ) async {
      await pumpRows(
        tester,
        mixed,
        width: 1300,
        capture: 'format-badge-widest',
      );

      expect(_badge, findsNWidgets(4));
      for (final figures in ['FLAC 24/96', 'FLAC 16/44.1', 'DSD64']) {
        expect(
          find.descendant(
            of: find.byType(RowColumnCells),
            matching: find.text(figures),
          ),
          findsOneWidget,
        );
      }
      expect(
        tester.getTopLeft(find.text('FLAC 24/96')).dx,
        greaterThan(tester.getTopLeft(find.text('Evening Sessions').first).dx),
      );
    });

    testWidgets('a tap on the badge explains the format, and plays nothing', (
      tester,
    ) async {
      await pumpRows(
        tester,
        mixed,
        width: 390,
        capture: 'format-details-phone',
        beforeCapture: () async {
          await tester.tap(badgeOf('a'));
          await tester.pumpAndSettle();
        },
      );

      expect(sheet, findsOneWidget);
      expect(find.text('Hi-res audio'), findsOneWidget);
      expect(find.textContaining('finer resolution'), findsOneWidget);
      for (final (name, value) in [
        ('Codec', 'FLAC'),
        ('Bit depth', '24-bit'),
        ('Sampling rate', '96 kHz'),
      ]) {
        expect(find.text(name), findsOneWidget);
        expect(find.text(value), findsOneWidget);
      }
      // The copy that heads the details opens nothing more.
      expect(find.text('HI-RES'), findsNWidgets(2));
      expect(api.replaced, isEmpty);

      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(api.replaced, isEmpty);
    });

    testWidgets('a lossy track\'s details have no depth to give', (
      tester,
    ) async {
      await pumpRows(tester, mixed, width: 390);
      await tester.tap(badgeOf('c'));
      await tester.pumpAndSettle();

      expect(find.text('MP3, lossy'), findsOneWidget);
      expect(find.text('44.1 kHz'), findsOneWidget);
      expect(find.text('Bit depth'), findsNothing);
    });

    testWidgets('a hi-res track of no stated rate has a depth alone', (
      tester,
    ) async {
      await pumpRows(tester, [
        _track('a', mime: 'audio/flac', bits: 24),
      ], width: 390);
      await tester.tap(badgeOf('a'));
      await tester.pumpAndSettle();

      expect(find.text('Hi-res audio'), findsOneWidget);
      expect(find.text('24-bit'), findsOneWidget);
      expect(find.text('Sampling rate'), findsNothing);
    });

    testWidgets('a touch that just misses the badge is still the badge\'s', (
      tester,
    ) async {
      await pumpRows(tester, mixed, width: 390);
      final badge = tester.getRect(badgeOf('a'));

      for (final near in [
        badge.bottomCenter + const Offset(0, 12),
        badge.topCenter - const Offset(0, 6),
        badge.centerRight + const Offset(6, 0),
      ]) {
        expect(badge.contains(near), isFalse);
        await tester.tapAt(near);
        await tester.pumpAndSettle();
        expect(sheet, findsOneWidget, reason: '$near');
        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();
      }
      expect(api.replaced, isEmpty);
    });

    testWidgets('a tap anywhere else on the row still plays it', (
      tester,
    ) async {
      await pumpRows(tester, mixed, width: 390);
      final badge = tester.getRect(badgeOf('a'));

      // Under the title's first letters, well left of the badge.
      await tester.tapAt(
        tester
                .getRect(find.textContaining('Northern Lights').first)
                .centerLeft +
            const Offset(4, 0),
      );
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(api.replaced, hasLength(1));

      // Past the badge's reach on its own line.
      await tester.tapAt(badge.centerRight + const Offset(40, 0));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(api.replaced, hasLength(2));
    });

    testWidgets('a long press on the badge is still the row\'s', (
      tester,
    ) async {
      await pumpRows(tester, mixed, width: 390);
      await tester.longPress(badgeOf('a'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(api.replaced, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('while rows are being picked, the badge picks its row', (
      tester,
    ) async {
      await pumpRows(tester, mixed, width: 390);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(BrowseItemRows)),
      );
      container
          .read(selectionStateProvider.notifier)
          .enterSelectionMode(mixed[2].id);
      await tester.pump();

      await tester.tap(badgeOf('a'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(
        container.read(selectionStateProvider).selectedIds,
        contains(mixed.first.id),
      );
      expect(api.replaced, isEmpty);
    });

    testWidgets('on a wide window the details point at the badge', (
      tester,
    ) async {
      await pumpRows(
        tester,
        mixed,
        width: 1100,
        capture: 'format-details-wide',
        beforeCapture: () async {
          await tester.tap(badgeOf('d'));
          await tester.pumpAndSettle();
        },
      );

      final surface = find.byKey(KalinkaAnchoredSurface.surfaceKey);
      expect(surface, findsOneWidget);
      expect(find.text('DSD64'), findsOneWidget);
      expect(find.text('1-bit'), findsOneWidget);
      expect(find.text('2.8 MHz'), findsOneWidget);
      // Under its badge, and no wider than a note needs to be.
      final badge = tester.getRect(badgeOf('d'));
      final card = tester.getRect(surface);
      expect(card.top, greaterThanOrEqualTo(badge.bottom));
      expect(card.left, lessThan(badge.center.dx));
      expect(card.right, greaterThan(badge.center.dx));
      expect(card.width, lessThanOrEqualTo(360));
      expect(api.replaced, isEmpty);
    });

    testWidgets('a pointer over the badge brings up the figures', (
      tester,
    ) async {
      await pumpRows(tester, mixed, width: 390);
      expect(find.text('FLAC 24/96'), findsNothing);

      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(badgeOf('a')));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('FLAC 24/96'), findsOneWidget);

      // A badge that already says all there is has nothing to add.
      expect(
        find.descendant(of: badgeOf('c'), matching: find.byType(Tooltip)),
        findsNothing,
      );
    });

    testWidgets('a row too narrow to share the line keeps it for the title', (
      tester,
    ) async {
      await pumpRows(tester, mixed, width: 300);
      expect(_badge, findsNothing);
    });

    testWidgets('larger text keeps a phone row\'s line for the title', (
      tester,
    ) async {
      await pumpRows(tester, mixed, width: 390, textScale: 1.5);
      expect(_badge, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'a listing whose heading says the format repeats it on no row',
      (tester) async {
        await pumpRows(tester, mixed, width: 390, formats: false);
        expect(_badge, findsNothing);
      },
    );

    testWidgets('the badge is a button that reads out the figures', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpRows(tester, [
        _track('a', mime: 'audio/flac', rate: 96000, bits: 24),
      ], width: 390);
      final node = tester.getSemantics(
        find.bySemanticsLabel(RegExp('FLAC, 24-bit, 96 kHz')),
      );
      expect(node.flagsCollection.isButton, isTrue);
      semantics.dispose();
    });
  });
}
