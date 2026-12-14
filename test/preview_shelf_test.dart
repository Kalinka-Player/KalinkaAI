import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/home/preview_shelf.dart';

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
            child: SizedBox(width: 376, child: shelf),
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
