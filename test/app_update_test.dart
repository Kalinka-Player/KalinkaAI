import 'dart:convert';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kalinka/providers/app_update_provider.dart';
import 'package:kalinka/providers/app_version_provider.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/settings_updates_provider.dart';
import 'package:kalinka/providers/toast_provider.dart';
import 'package:kalinka/providers/update_preview.dart';
import 'package:kalinka/widgets/software_update_row.dart';
import 'package:kalinka/utils/local_platform.dart';
import 'package:package_info_plus/package_info_plus.dart';

PackageInfo installed(String version, {String? store}) => PackageInfo(
  appName: 'Kalinka',
  packageName: 'org.kalinka.kalinka',
  version: version,
  buildNumber: '45',
  installerStore: store,
);

Map<String, Object> release(String tag, String filename) => {
  'draft': false,
  'prerelease': false,
  'tag_name': tag,
  'assets': [
    {'name': filename, 'state': 'uploaded'},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only offer a newer published release with a ready download for this platform', () {
    for (final (platform, asset) in [
      (TargetPlatform.windows, 'kalinka-0.30.0-windows-x64-setup.exe'),
      (TargetPlatform.linux, 'kalinka-linux-x64.tar.gz'),
      (TargetPlatform.macOS, 'kalinka-0.30.0-macos-beta.dmg'),
      (TargetPlatform.android, 'kalinka-android-universal.apk'),
    ]) {
      final published = release('v0.30.0', asset);
      final offer = publishedAppUpdate(
        published,
        platform,
        installed('0.9.9'),
      )!;
      expect(offer.id, 'v0.30.0');
      expect(
        offer.releaseNotes.toString(),
        'https://github.com/Kalinka-Player/KalinkaAI/releases/tag/v0.30.0',
      );
      expect(
        offer.url.toString(),
        'https://github.com/Kalinka-Player/KalinkaAI/releases/download/v0.30.0/$asset',
      );
      for (final current in ['0.30.0', '0.31.0', 'unknown']) {
        expect(
          publishedAppUpdate(published, platform, installed(current)),
          isNull,
        );
      }
      for (final data in [
        {...published, 'prerelease': true},
        {...published, 'draft': true},
        {...published, 'tag_name': 'v1.0.0-rc1'},
        {
          ...published,
          'assets': [
            {'name': asset, 'state': 'starter'},
          ],
        },
        release('v0.30.0', 'unrelated.zip'),
        {'tag_name': 'v1.0.0'},
        null,
      ]) {
        expect(publishedAppUpdate(data, platform, installed('0.9.9')), isNull);
      }
    }
    final offer = publishedAppUpdate(
      release('v1.2.0', 'kalinka-1.2.0.apk'),
      TargetPlatform.android,
      installed('1.0.0', store: 'dev.imranr.obtainium'),
    );
    expect(offer?.url.scheme, 'obtainium');
  });

  testWidgets(
    'desktop checks retry on failure, keep a confirmed update and recheck on resume',
    (tester) async {
      var requests = 0;
      await http.runWithClient(
        () async {
          final container = ProviderContainer(
            overrides: [
              appVersionProvider.overrideWith(
                (ref) async => installed('0.9.0'),
              ),
            ],
          );
          try {
            expect(await container.read(appUpdateProvider.future), isNull);
            await tester.pump(const Duration(minutes: 10));
            expect(requests, 1);
            await tester.pump(const Duration(minutes: 21));
            final offer = await container.read(appUpdateProvider.future);
            expect(offer?.id, 'v0.30.0');
            expect(requests, 2);
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            await tester.pump(const Duration(hours: 7));
            expect(await container.read(appUpdateProvider.future), same(offer));
            expect(requests, 2);
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
            await tester.pump();
            expect(await container.read(appUpdateProvider.future), same(offer));
            expect(requests, 3);
            await tester.pump(const Duration(minutes: 31));
            expect(await container.read(appUpdateProvider.future), isNull);
            expect(requests, 4);
          } finally {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
            container.dispose();
          }
        },
        () => MockClient((request) async {
          expect(
            request.url.path,
            '/repos/Kalinka-Player/KalinkaAI/releases/latest',
          );
          requests++;
          if (requests == 1 || requests == 3) return http.Response('', 503);
          if (requests == 4) return http.Response('', 404);
          return http.Response(
            jsonEncode(release('v0.30.0', 'kalinka-windows-x64-setup.exe')),
            200,
          );
        }),
      );
    },
    skip: kIsWeb,
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'a Play build always checks the account, even when Android has lost the installer name',
    (tester) async {
      const channel = MethodChannel('org.kalinka.kalinka/play_updates');
      final messenger = tester.binding.defaultBinaryMessenger;
      int? available;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'availableVersionCode');
        return available;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      int requests = 0;
      await http.runWithClient(
        () async {
          for (final store in ['com.android.vending', null]) {
            final container = ProviderContainer(
              overrides: [
                appVersionProvider.overrideWith(
                  (ref) async => installed('0.30.0', store: store),
                ),
              ],
            );
            available = null;
            expect(await container.read(appUpdateProvider.future), isNull);
            available = 47;
            final update = await container.refresh(appUpdateProvider.future);
            expect(update?.id, 'play-47');
            expect(
              update?.url.toString(),
              'https://play.google.com/store/apps/details?id=org.kalinka.kalinka',
            );
            container.dispose();
          }
        },
        () => MockClient((_) async {
          requests++;
          return http.Response('', 404);
        }),
      );
      expect(requests, 0);
    },
    skip: kIsWeb,
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'the independent APK can use published releases when the Play channel is absent',
    (tester) async {
      const channel = 'org.kalinka.kalinka/play_updates';
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMessageHandler(channel, null));
      var requests = 0;
      await http.runWithClient(
        () async {
          for (final store in ['com.android.vending', null]) {
            final container = ProviderContainer(
              overrides: [
                appVersionProvider.overrideWith(
                  (ref) async => installed('0.1.0', store: store),
                ),
              ],
            );
            final update = await container.read(appUpdateProvider.future);
            expect(update?.id, store == null ? 'v0.30.0' : null);
            container.dispose();
          }
        },
        () => MockClient((_) async {
          requests++;
          return http.Response(
            jsonEncode(release('v0.30.0', 'kalinka-0.30.0.apk')),
            200,
          );
        }),
      );
      expect(requests, 1);
    },
    skip: kIsWeb,
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'preview respects the platform\'s app update channel',
    (tester) async {
      expect(
        updatePreviewOverrides().isNotEmpty,
        const bool.fromEnvironment('KALINKA_PREVIEW_UPDATES'),
      );
      final first = ProviderContainer.test(
        overrides: updatePreviewOverrides(enabled: true),
      );
      final update = await first.read(appUpdateProvider.future);
      expect(first.read(settingsUpdatesProvider), (
        sources: 1,
        devices: 1,
        system: true,
        app: update != null,
      ));
      if (kIsWeb ||
          first.read(flutterPiProvider) ||
          (defaultTargetPlatform == TargetPlatform.linux && !isLinuxX64)) {
        expect(await first.read(appUpdateProvider.future), isNull);
        await tester.pump();
        return;
      }
      final offer = (await first.read(appUpdateProvider.future))!;
      if (defaultTargetPlatform == TargetPlatform.android) {
        expect(offer.action, 'Open Google Play');
        expect(offer.url.host, 'play.google.com');
      } else {
        expect(offer.action, 'Download update');
        expect(offer.url.toString(), 'https://kalinkaplayer.com/#get');
      }
      await tester.pump();
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'Software updates opens only the requested link and reports launch failures',
    (tester) async {
      final update = publishedAppUpdate(
        release('v2.0.0', 'kalinka-2.0.0-linux-x64.tar.gz'),
        TargetPlatform.linux,
        installed('1.0.0'),
      )!;
      final calls = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.arguments['url'] as String);
        return false;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final container = ProviderContainer.test();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (_, ref, _) => SoftwareUpdateRow.app(update, ref),
              ),
            ),
          ),
        ),
      );
      expect(find.text(update.title), findsOneWidget);
      expect(calls, isEmpty);
      await tester.tap(find.text('Release notes'));
      await tester.pump();
      expect(calls, [update.releaseNotes.toString()]);
      await tester.tap(find.text('Download update'));
      await tester.pump();
      expect(calls, [update.releaseNotes.toString(), update.url.toString()]);
      expect(container.read(toastProvider).last.isError, isTrue);
    },
  );
}
