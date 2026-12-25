import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:kalinka/data_model/release_note.dart';
import 'package:kalinka/providers/app_version_provider.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/release_notes_provider.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/release_notes_dialog.dart';

class _Api implements KalinkaPlayerProxy {
  final List<ReleaseNote>? notes;
  _Api(this.notes);
  @override
  Future<List<ReleaseNote>> getReleaseNotes() async =>
      notes ?? (throw Exception('offline'));
  @override
  Future<Map<String, dynamic>?> getServerUpdateInfo() async => {
    'current_version': '5.26.1',
    'latest_version': '5.27.0',
    'update_available': true,
    'renderer_current_version': '0.23.1',
  };
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

ReleaseNote _note(String component, String version, String notes) =>
    ReleaseNote.fromJson({
      'component': component,
      'version': version,
      'published_at': '2026-12-22T12:00:00Z',
      'url': 'https://example.org/$component',
      'notes': notes,
    });

const _markdown = '''
It is faster
than before.

## Fixes

- **Large libraries** stay responsive with
  renderer [0.23.0](https://example.org).
- Second point.''';

Future<void> _pump(
  WidgetTester tester, {
  bool onDisplay = false,
  Size size = const Size(375, 812),
  double scale = 1,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        flutterPiProvider.overrideWithValue(onDisplay),
        appVersionProvider.overrideWith(
          (ref) async => PackageInfo(
            appName: 'Kalinka',
            packageName: 'org.kalinka.kalinka',
            version: '0.34.0',
            buildNumber: '1',
          ),
        ),
        kalinkaProxyProvider.overrideWithValue(
          _Api([
            _note('server', '5.27.0', _markdown),
            _note('renderer', '0.23.1', 'Fixed output.'),
            _note('app', '0.34.1', ''),
          ]),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const Material(child: ReleaseNotesDialog()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

bool _hasLink(WidgetTester tester) {
  var found = false;
  for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
    text.text.visitChildren((span) {
      found |= span is TextSpan && span.recognizer is TapGestureRecognizer;
      return true;
    });
  }
  return found;
}

void main() {
  testWidgets('the newest release is open and the others open on a tap', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.text('It is faster than before.'), findsOneWidget);
    expect(find.text('Fixes'), findsOneWidget);
    expect(
      find.text('Large libraries stay responsive with renderer 0.23.0.'),
      findsOneWidget,
    );
    expect(find.text('Second point.'), findsOneWidget);
    expect(find.text('Fixed output.'), findsNothing);

    await tester.ensureVisible(find.text('Renderer 0.23.1'));
    await tester.tap(find.text('Renderer 0.23.1'));
    await tester.pumpAndSettle();
    expect(find.text('Fixed output.'), findsOneWidget);
  });

  testWidgets('a release newer than what runs says so', (tester) async {
    await _pump(tester);
    expect(find.text('Dec 22, 2026'), findsOneWidget);
    expect(find.text('Dec 22, 2026 · Not installed yet'), findsOneWidget);

    await tester.tap(find.text('Server 5.27.0'));
    await tester.pumpAndSettle();
    expect(find.text('Dec 22, 2026 · Not installed yet'), findsNWidgets(2));
  });

  testWidgets('a release without notes says so', (tester) async {
    await _pump(tester);
    await tester.ensureVisible(find.text('App 0.34.1'));
    await tester.tap(find.text('App 0.34.1'));
    await tester.pumpAndSettle();
    expect(
      find.text('This release was published without notes.'),
      findsOneWidget,
    );
  });

  testWidgets('links are plain text on the built-in display', (tester) async {
    await _pump(tester);
    expect(_hasLink(tester), isTrue);
    await _pump(tester, onDisplay: true, size: const Size(1024, 600));
    expect(_hasLink(tester), isFalse);
    expect(
      find.text('Large libraries stay responsive with renderer 0.23.0.'),
      findsOneWidget,
    );
  });

  testWidgets('large text fits a narrow phone', (tester) async {
    await _pump(tester, size: const Size(320, 568), scale: 2);
    expect(tester.takeException(), isNull);
  });

  test('a failed request leaves nothing to show', () async {
    final container = ProviderContainer(
      overrides: [kalinkaProxyProvider.overrideWithValue(_Api(null))],
    );
    addTearDown(container.dispose);
    container.listen(releaseNotesProvider, (_, _) {});
    expect(await container.read(releaseNotesProvider.future), isEmpty);
  });
}
