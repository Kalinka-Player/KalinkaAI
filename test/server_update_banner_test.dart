import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/server_update_provider.dart';
import 'package:kalinka/providers/upgrade_provider.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/server_update_banner.dart';
import 'package:kalinka/widgets/upgrade_confirm_dialog.dart';

class _Api implements KalinkaPlayerProxy {
  Map<String, dynamic>? info;
  _Api(this.info);
  @override
  Future<Map<String, dynamic>?> getServerUpdateInfo() async => info;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Upgrade extends UpgradeNotifier {
  String? requestedVersion;
  @override
  Future<void> executeUpgrade(ServerUpdateInfo confirmed) async =>
      requestedVersion = confirmed.latestVersion;
}

const _currentBundle = {
  'current_version': '5.9.0',
  'latest_version': '5.9.0',
  'update_available': true,
  'upgrade_supported': true,
};
const _supervisor = {
  'supervisor_current_version': '0.4.0',
  'supervisor_latest_version': '0.5.0',
  'supervisor_update_available': true,
};
const _renderer = {
  'renderer_current_version': '1.2.0',
  'renderer_latest_version': '1.3.0',
  'renderer_update_available': true,
};
const _web = {
  'web_current_version': '0.21.1',
  'web_latest_version': '0.21.2',
  'web_update_available': true,
};

Map<String, dynamic> _package(
  String name,
  String label, {
  String? current = '0.1.0',
  String latest = '0.2.0',
  bool behind = true,
  String? url,
}) => {
  'name': name,
  'label': label,
  'current_version': current,
  'latest_version': latest,
  'update_available': behind,
  'release_url': url ?? 'https://github.com/x/y/releases/tag/$name-v$latest',
};

Future<_Upgrade> _pump(
  WidgetTester tester,
  Map<String, dynamic>? info, {
  Size size = const Size(375, 812),
  double scale = 1,
  _Api? api,
  bool embedded = false,
  bool onDisplay = false,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final upgrade = _Upgrade();
  final container = ProviderContainer(
    overrides: [
      flutterPiProvider.overrideWithValue(onDisplay),
      kalinkaProxyProvider.overrideWithValue(api ?? _Api(info)),
      upgradeProvider.overrideWith(() => upgrade),
    ],
  );
  addTearDown(container.dispose);
  await container.read(serverUpdateProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ServerUpdateBanner(embedded: embedded),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return upgrade;
}

void main() {
  testWidgets('a package this app has never heard of is named like the rest', (
    tester,
  ) async {
    await _pump(tester, {
      ..._currentBundle,
      // The older fields come too, and are not listed twice.
      ..._renderer,
      'packages': [
        _package('kalinka-renderer', 'Renderer'),
        _package('kalinka-transcoder', 'Transcoder'),
        _package('kalinka-web', 'Web player', behind: false),
        _package('kalinka-new', 'Something new', current: null),
      ],
    });
    expect(find.text('Renderer: 0.1.0 → 0.2.0'), findsOneWidget);
    expect(find.text('Transcoder: 0.1.0 → 0.2.0'), findsOneWidget);
    expect(find.text('Something new: 0.2.0'), findsOneWidget);
    expect(find.textContaining('Web player'), findsNothing);
    expect(find.textContaining('1.3.0'), findsNothing);

    final update = ProviderScope.containerOf(
      tester.element(find.byType(ServerUpdateBanner)),
    ).read(serverUpdateProvider).requireValue!;
    expect(update.releaseNotes.keys, [
      'Renderer',
      'Transcoder',
      'Something new',
    ]);
    expect(
      update.releaseNotes['Transcoder'].toString(),
      'https://github.com/x/y/releases/tag/kalinka-transcoder-v0.2.0',
    );
  });

  test('only a web page is offered as release notes', () {
    for (final url in ['javascript:alert(1)', 'file:///etc/passwd', '::']) {
      final package = PackageUpdate.listFrom({
        'packages': [_package('kalinka-x', 'X', url: url)],
      }).single;
      expect(package.releaseNotes, isNull, reason: url);
    }
  });

  testWidgets('Software updates links only the packages that will change', (
    tester,
  ) async {
    final upgrade = await _pump(
      tester,
      {..._currentBundle, ..._web, ..._supervisor, ..._renderer},
      embedded: true,
      size: const Size(320, 800),
      scale: 2,
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ServerUpdateBanner)),
    );
    final notes = container
        .read(serverUpdateProvider)
        .requireValue!
        .releaseNotes;
    expect(notes.map((name, url) => MapEntry(name, url.path)), {
      'Renderer':
          '/Kalinka-Player/KalinkaPlayer/releases/tag/kalinka-renderer-v1.3.0',
      'Supervisor': '/Kalinka-Player/KalinkaPlayer/releases/tag/kalinka-supervisor-v0.5.0',
      'Web player': '/Kalinka-Player/KalinkaAI/releases/tag/v0.21.2',
    });
    expect(find.text('Web player notes'), findsOneWidget);
    expect(find.byIcon(Icons.system_update_alt), findsNothing);
    final review = find.text('Review update');
    await tester.ensureVisible(review);
    await tester.pumpAndSettle();
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('Restart & Update'), findsOneWidget);
    expect(upgrade.requestedVersion, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the integrated display keeps confirmation without browser links',
    (tester) async {
      await _pump(
        tester,
        {..._currentBundle, 'latest_version': '5.10.0'},
        embedded: true,
        onDisplay: true,
      );
      expect(find.text('Review update'), findsOneWidget);
      expect(find.text('Release notes'), findsNothing);
    },
  );

  testWidgets(
    'supervisor update names the component and sends the unchanged bundle target',
    (tester) async {
      final upgrade = await _pump(tester, {..._currentBundle, ..._supervisor});
      expect(find.text('Software updates available'), findsOneWidget);
      expect(find.text('Supervisor: 0.4.0 → 0.5.0'), findsOneWidget);
      expect(find.textContaining('Server:'), findsNothing);
      await tester.tap(find.text('Software updates available'));
      await tester.pumpAndSettle();
      expect(find.text('Update player software?'), findsOneWidget);
      expect(find.text('Supervisor: 0.4.0 → 0.5.0'), findsNWidgets(2));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(upgrade.requestedVersion, isNull);
      await tester.tap(find.text('Software updates available'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restart & Update'));
      await tester.pumpAndSettle();
      expect(upgrade.requestedVersion, '5.9.0');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the confirmation lists the server\'s answer when a re-check '
      'lands while it is open', (tester) async {
    final api = _Api({..._currentBundle, ..._web});
    final upgrade = await _pump(tester, null, api: api);
    await tester.tap(find.text('Software updates available'));
    await tester.pumpAndSettle();
    final inDialog = find.descendant(
      of: find.byType(UpgradeConfirmDialog),
      matching: find.textContaining('Server: 5.9.0 → 5.10.0'),
    );
    expect(inDialog, findsNothing);

    api.info = {..._currentBundle, ..._web, 'latest_version': '5.10.0'};
    ProviderScope.containerOf(tester.element(find.byType(ServerUpdateBanner)))
        .invalidate(serverUpdateProvider);
    await tester.pumpAndSettle();

    expect(inDialog, findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(UpgradeConfirmDialog),
        matching: find.textContaining('Web player: 0.21.1 → 0.21.2'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Restart & Update'));
    await tester.pumpAndSettle();
    expect(upgrade.requestedVersion, '5.10.0');
  });

  for (final (response, expected) in [
    (
      {..._currentBundle, 'latest_version': '5.10.0'},
      ['Server: 5.9.0 → 5.10.0'],
    ),
    ({..._currentBundle, ..._renderer}, ['Renderer: 1.2.0 → 1.3.0']),
    ({..._currentBundle, ..._web}, ['Web player: 0.21.1 → 0.21.2']),
    (
      {
        ..._currentBundle,
        ..._renderer,
        ..._supervisor,
        ..._web,
        'latest_version': '5.10.0',
      },
      [
        'Server: 5.9.0 → 5.10.0',
        'Renderer: 1.2.0 → 1.3.0',
        'Supervisor: 0.4.0 → 0.5.0',
        'Web player: 0.21.1 → 0.21.2',
      ],
    ),
    (
      {..._currentBundle, ..._supervisor, 'supervisor_update_available': false},
      <String>[],
    ),
    (
      {..._currentBundle, ..._supervisor, 'supervisor_latest_version': null},
      ['Supervisor update'],
    ),
  ]) {
    testWidgets('update details respect backend flags: $expected', (
      tester,
    ) async {
      await _pump(tester, response);
      expect(find.text('Software updates available'), findsOneWidget);
      for (final text in expected) {
        expect(find.text(text), findsOneWidget);
      }
      if (expected.isEmpty) {
        expect(find.textContaining('Supervisor:'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('no update target cannot open a broken upgrade action', (
    tester,
  ) async {
    await _pump(tester, {..._currentBundle, 'latest_version': null});
    expect(find.text('Software updates available'), findsOneWidget);
    expect(find.byType(InkWell), findsNothing);
  });

  for (final response in [
    null,
    {..._currentBundle, 'upgrade_supported': false},
  ]) {
    testWidgets('unknown or unsupported updates remain hidden: $response', (
      tester,
    ) async {
      await _pump(tester, response);
      expect(find.text('Software updates available'), findsNothing);
      expect(find.text('Your player is up to date'), findsNothing);
    });
  }

  for (final (size, scale) in [
    (const Size(320, 850), 2.0),
    (const Size(812, 375), 1.0),
  ]) {
    testWidgets('update details and confirmation adapt to $size at $scale', (
      tester,
    ) async {
      await _pump(
        tester,
        {..._currentBundle, ..._renderer, ..._supervisor},
        size: size,
        scale: scale,
      );
      await tester.tap(find.text('Software updates available'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Restart & Update'));
      await tester.pumpAndSettle();
      expect(find.text('Restart & Update').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
