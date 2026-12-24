import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/home/preview_shelf.dart';
import 'package:kalinka/widgets/search_cards/artwork_grid.dart';
import 'package:kalinka/widgets/search_cards/artwork_grid_card.dart';

import 'support/adaptive_home_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // Flutter tests lack a system CJK font. The square forces a fallback to
    // Playfair, reproducing the taller mixed-font line with bundled fonts.
    for (final (family, file) in [
      (KalinkaFonts.sansFamily, 'IBMPlexSans-Medium.ttf'),
      (KalinkaFonts.displayFamily, 'PlayfairDisplay-Regular.ttf'),
    ]) {
      final loader = FontLoader(family);
      loader.addFont(rootBundle.load('assets/fonts/$file'));
      await loader.load();
    }
  });

  final theme = AppTheme.dark();
  final albums = [
    demoAlbum('a', 'Abbey Road', 'The Beatles'),
    demoAlbum('b', '天空 ■ Sky', 'Faye Wong'),
    demoAlbum('c', 'AniMa (rf)', '周杰伦 ■ Jay'),
  ];

  Future<void> pumpShelf(
    WidgetTester tester,
    Widget shelf, {
    double scale = 1,
    double width = 376,
    double? lineHeight,
  }) => tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(
            fontFamilyFallback: const [KalinkaFonts.displayFamily],
          ),
        ),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              textScaler: TextScaler.linear(scale),
              lineHeightScaleFactorOverride: lineHeight,
              disableAnimations: true,
            ),
            child: SizedBox(width: width, child: shelf),
          ),
        ),
      ),
    ),
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets('pinned album captions align across fonts at ${scale}x', (
      tester,
    ) async {
      await pumpShelf(
        tester,
        AdaptiveAlbumPreview(
          items: albums,
          wide: false,
          storageId: 'albums',
          onOpen: (_) {},
        ),
        scale: scale,
      );
      expect(tester.takeException(), isNull);
      double bottom(String text) => tester.getBottomLeft(find.text(text)).dy;
      expect(bottom('天空 ■ Sky'), bottom('Abbey Road'));
      expect(bottom('周杰伦 ■ Jay'), bottom('The Beatles'));
    });
  }

  testWidgets('artist previews use the count that the source can supply', (
    tester,
  ) async {
    await pumpShelf(
      tester,
      PreviewShelf(
        items: [
          for (final artist in [
            Artist(id: 'a', name: 'First', albumCount: 3),
            Artist(id: 'b', name: 'Second', looseTrackCount: 2),
            Artist(id: 'c', name: 'Third'),
          ])
            BrowseItem(
              id: 'kalinka:demo:artist:${artist.id}',
              canBrowse: true,
              canAdd: false,
              artist: artist,
            ),
        ],
        preview: Preview(
          type: PreviewType.imageText,
          contentType: PreviewContentType.artist,
        ),
        storageId: 'artists',
        onOpenItem: (_) {},
      ),
      width: 800,
    );
    expect(find.text('3 albums'), findsOneWidget);
    expect(find.text('2 tracks'), findsOneWidget);
    expect(find.text('Artist'), findsOneWidget);
  });

  testWidgets('cover previews stay within the library album grid size', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final preview = Preview(type: PreviewType.imageText, rowsCount: 1);
    for (final width in [400.0, 936.0, 1280.0, 1920.0, 2560.0]) {
      await tester.binding.setSurfaceSize(Size(width, 600));
      await pumpShelf(
        tester,
        PreviewShelf(
          items: albums,
          preview: preview,
          storageId: 'albums',
          onOpenItem: (_) {},
        ),
        width: width - 32,
      );
      final first = tester.getTopLeft(find.text('Abbey Road'));
      final second = tester.getTopLeft(find.text('天空 ■ Sky'));
      final step = second.dx - first.dx;
      final available = width - 32 + 2 * ArtworkGridCard.inset;
      if (width == 400) {
        expect(available / step, closeTo(2.5, 0.01));
      } else {
        final columns = artworkGridColumns(available, 1, compact: true);
        expect(step, lessThanOrEqualTo(available / columns));
        expect(step - 2 * ArtworkGridCard.inset, inInclusiveRange(140, 176));
      }
    }
  });

  testWidgets('compact line spacing fits two rows before and after loading', (
    tester,
  ) async {
    final preview = Preview(type: PreviewType.imageText, rowsCount: 2);
    await pumpShelf(
      tester,
      PreviewShelfShimmer(preview: preview),
      lineHeight: 1,
    );
    expect(tester.takeException(), isNull);
    final size = tester.getSize(find.byType(PreviewShelfShimmer));

    await pumpShelf(
      tester,
      PreviewShelf(
        items: albums,
        preview: preview,
        storageId: 'albums',
        onOpenItem: (_) {},
      ),
      lineHeight: 1,
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(PreviewShelf)), size);
  });
}
