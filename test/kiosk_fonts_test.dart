import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/bit_perfect_provider.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/kiosk/kiosk_track_text.dart';
import 'package:kalinka/widgets/scrub_bubble.dart';
import 'package:kalinka/widgets/settings_controls/inline_markdown.dart';

void main() {
  test('the display installs CJK fonts even with --no-install-recommends', () {
    final control = File('packaging/kiosk/debian/control').readAsStringSync();
    final depends = control
        .split('\n')
        .singleWhere((l) => l.startsWith('Depends:'));
    expect(
      depends.substring('Depends:'.length).split(',').map((s) => s.trim()),
      contains('fonts-noto-cjk'),
    );
  });

  test('shared Han characters follow the display locale', () {
    for (final (locale, region) in const [
      (Locale('ja'), 'JP'),
      (Locale('ko'), 'KR'),
      (Locale('zh', 'CN'), 'SC'),
      (Locale('zh', 'TW'), 'TC'),
      (Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'), 'TC'),
      (Locale('zh', 'HK'), 'HK'),
      (Locale('zh', 'MO'), 'HK'),
      (Locale('en'), 'SC'),
    ]) {
      final fonts = KalinkaFonts.cjkFallbacks(locale);
      expect(
        fonts[KalinkaFonts.displayFamily]!.first,
        'Noto Serif CJK $region',
      );
      expect(fonts[KalinkaFonts.sansFamily]!.first, 'Noto Sans CJK $region');
      expect(
        fonts[KalinkaFonts.monoFamily]!.first,
        'Noto Sans Mono CJK $region',
      );
    }
  });

  // CI runs this file with and without the flutter-pi build flag.
  final onDisplay =
      const bool.fromEnvironment('KALINKA_FLUTTER_PI') ||
      Platform.environment['KALINKA_LOCAL_DISPLAY'] == 'true';

  testWidgets(
    'track credits and browsing keep Linux fallbacks alongside display fonts',
    (tester) async {
      const lines = KioskTrackLines(
        title: '夜空ノムコウ',
        artist: '김광석',
        album: '音乐会 · 音樂會',
        stream: '本地音乐 · FLAC',
      );
      final theme = AppTheme.dark();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackEventsProvider.overrideWithValue(const {}),
            bitPerfectProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            theme: theme,
            home: const Scaffold(body: KioskTrackText(lines: lines, scale: 1)),
          ),
        ),
      );

      final linux = ThemeData.dark().textTheme.bodyLarge!.fontFamilyFallback!;
      TextStyle style(String label) =>
          tester.widget<Text>(find.text(label)).style!;
      void check(TextStyle style, String primary, String fallback) {
        expect(style.fontFamily, primary);
        final fonts = style.fontFamilyFallback ?? const <String>[];
        if (onDisplay) {
          expect(fonts.first, startsWith(fallback));
          expect(fonts, containsAllInOrder(linux));
        } else {
          expect(fonts, isNot(contains(startsWith('Noto '))));
        }
      }

      check(style(lines.title), KalinkaFonts.displayFamily, 'Noto Serif CJK ');
      check(style(lines.artist!), KalinkaFonts.sansFamily, 'Noto Sans CJK ');
      check(style(lines.album!), KalinkaFonts.sansFamily, 'Noto Sans CJK ');
      check(
        style(lines.stream!),
        KalinkaFonts.monoFamily,
        'Noto Sans Mono CJK ',
      );
      check(
        theme.textTheme.bodyLarge!,
        KalinkaFonts.sansFamily,
        'Noto Sans CJK ',
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'inline paths and library initials keep their display fallbacks',
    (tester) async {
      const path = '/音乐/東京/서울';
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: Column(
              children: [
                InlineMarkdown(
                  text: 'Path `$path`',
                  style: TextStyle(fontFamilyFallback: ['Custom']),
                ),
                ScrubBubble('東'),
              ],
            ),
          ),
        ),
      );
      final code = tester.widget<Text>(find.text(path)).style!;
      final initial = tester.widget<Text>(find.text('東')).style!;
      if (onDisplay) {
        expect(code.fontFamily, KalinkaFonts.monoFamily);
        expect(
          code.fontFamilyFallback,
          containsAll([...?KalinkaFonts.mono().fontFamilyFallback, 'Custom']),
        );
        expect(
          initial.fontFamilyFallback,
          containsAll(KalinkaFonts.sans().fontFamilyFallback!),
        );
      } else {
        expect(code.fontFamilyFallback, ['Menlo', 'Courier New']);
        expect(initial.fontFamilyFallback, contains('Noto Sans CJK SC'));
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}
