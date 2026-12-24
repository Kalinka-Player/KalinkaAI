import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/log_export.dart';
import 'package:kalinka/data_model/playqueue_events.dart';
import 'package:kalinka/data_model/problem_report.dart';
import 'package:kalinka/providers/app_version_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/log_export_provider.dart';
import 'package:kalinka/providers/server_info_provider.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/kalinka_button.dart';
import 'package:kalinka/widgets/kalinka_dialog.dart';
import 'package:kalinka/widgets/log_export_dialog.dart';
import 'package:kalinka/widgets/problem_report_form.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'support/focus.dart';

ProblemReport _draft({
  String description = 'Gap between tracks & noise #1? + %\nOn replay.',
  ReportDiagnostics? diagnostics,
  ReportCategory category = ReportCategory.playback,
}) => ProblemReport(
  category: category,
  happened: description,
  expected: 'No gap',
  when: 'Last 15 minutes',
  diagnostics: diagnostics,
);

void main() {
  test('uses each bug form’s field IDs without signing off for the user', () {
    final info = ReportDiagnostics(
      platform: 'Linux desktop',
      connection: 'connected',
      app: 'v0.34.1-5-g123abc',
      server: '5.15.1',
      supervisor: '1.8.2',
    );
    for (final category in ReportCategory.values) {
      final draft = _draft(diagnostics: info, category: category);
      final uri = Uri.parse(draft.uri.toString());
      final app =
          category == ReportCategory.app ||
          category == ReportCategory.connection;
      expect(uri.scheme, 'https');
      expect(uri.host, 'github.com');
      expect(
        uri.path,
        '/Kalinka-Player/${app ? "KalinkaAI" : "KalinkaPlayer"}/issues/new',
      );
      expect(uri.fragment, isEmpty);
      expect(uri.queryParameters, {
        'template': 'bug_report.yml',
        'title': 'Gap between tracks & noise #1? + %',
        'what-happened': draft.body,
        'kalinka-server-version': '5.15.1',
        if (app) 'app-version': 'v0.34.1-5-g123abc',
      });
      for (final part in [
        draft.happened,
        draft.expected,
        category.label,
        'Last 15 minutes',
        'Linux desktop',
        '1.8.2',
        'v0.34.1-5-g123abc',
        '5.15.1',
      ]) {
        expect(draft.text, contains(part));
      }
    }
  });

  test('only allowlisted diagnostics can reach the link or clipboard', () {
    const secret = 'private-user@example.org';
    final track = Track(
      id: 'kalinka:localfiles:track:$secret',
      title: secret,
      duration: 88,
      performer: Artist(id: secret, name: secret),
    );
    final queue =
        PlayQueueState(
          playbackMode: PlaybackMode.empty,
          trackList: [track],
          currentRendererId: secret,
          renderers: const [
            RendererInfo(
              rendererId: 'other',
              friendlyName: 'Other output',
              status: 'connected',
              softwareVersion: '1.0.1',
              audioBackend: 'alsa',
            ),
            RendererInfo(
              rendererId: secret,
              friendlyName: secret,
              status: 'connected',
              address: secret,
              hostname: secret,
              audioBackend: secret,
              softwareVersion: '2.2.0',
            ),
          ],
          seq: 1,
          playbackState: PlaybackState(
            state: PlayerStateType.error,
            currentTrack: track,
            message: 'server at $secret rejected the request',
            streamUrl: 'https://$secret/token',
            audioCodec: secret,
            audioInfo: AudioInfo(
              sampleFormat: 'DSD',
              sampleRate: 5644800,
              output: const OutputInfo(
                sampleFormat: secret,
                sampleRate: 176400,
                access: DeviceAccess.exclusive,
                signalPath: SignalPath(
                  steps: [
                    SignalStep(kind: 'dsd_to_pcm', summary: secret),
                    SignalStep(kind: 'fir', name: secret),
                    SignalStep(kind: secret),
                  ],
                ),
              ),
            ),
          ),
        ).apply(
          const PlayQueueEvent.playbackEvent(
            kind: 'output_underrun',
            details: {'reason': secret},
            seq: 2,
          ),
          0,
        );
    final incident = ReportIncident.playback(queue);
    expect(incident.description, 'Playback failed.');
    final draft = _draft(
      diagnostics: ReportDiagnostics(
        platform: 'Android',
        connection: 'connected',
        server: '5.1.0-$secret',
        supervisor: '192.168.1.8',
        queue: queue.apply(
          const PlayQueueEvent.currentRendererChanged(
            rendererId: 'other',
            seq: 3,
          ),
          0,
        ),
        incident: incident,
      ),
    );
    final fields = draft.uri.queryParameters;
    for (final part in [
      'DSD',
      '176400 Hz',
      'dsd_to_pcm → fir → other',
      '2.2.0',
      'Output underrun',
      'localfiles',
      'Observed at',
    ]) {
      expect(fields['what-happened'], contains(part));
      expect(draft.text, contains(part));
    }
    for (final value in [draft.text, ...fields.values]) {
      expect(value, isNot(contains('private-user')));
      expect(value, isNot(contains('192.168')));
      expect(value, isNot(contains('1.0.1')));
      expect(value, isNot(contains('alsa')));
    }
  });

  test(
    'bounds encoded URLs without splitting emoji or truncating the copy',
    () {
      final long = '${"🎧" * 256}\nEnd of the report';
      final draft = _draft(description: long);
      expect(draft.needsPaste, isTrue);
      expect(draft.uri.toString().length, lessThanOrEqualTo(2000));
      expect(draft.uri.queryParameters, {
        'template': 'bug_report.yml',
        'title': '🎧' * 96,
      });
      expect(draft.text, contains(long));
      expect(draft.text, isNot(contains('Diagnostics')));
    },
  );

  testWidgets(
    'pointer and keyboard review, copy, retry and finish without double launching',
    (tester) async {
      final result = Completer<bool>();
      final urls = <Uri>[];
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await _open(tester, (uri) {
        urls.add(uri);
        return urls.length == 1 ? result.future : Future.value(true);
      });
      await tester.enterText(find.byType(TextField).first, '   ');
      await tester.pumpAndSettle();
      expect(
        tester.widget<KalinkaButton>(_button('Review report')).enabled,
        isFalse,
      );
      await _tap(tester, find.text('Playback and audio'));
      await _tap(tester, find.text('App and controls'));
      await tester.enterText(
        find.byType(TextField).first,
        'Cannot select my output',
      );
      await tester.enterText(find.byType(TextField).last, 'Switch speakers');
      await tester.pumpAndSettle();
      expect(await tabTo(tester, _button('Review report')), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Open GitHub'), findsOneWidget);
      expect(urls, isEmpty);
      expect(copied, isNull);
      final client = kIsWeb ? 'Web browser' : 'Android';
      expect(find.textContaining('Client · $client'), findsOneWidget);
      await _tap(tester, find.text('Review diagnostics'));
      expect(find.textContaining('Client · $client'), findsNothing);
      final copy = _button('Copy report');
      await tester.ensureVisible(copy);
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final at = tester.getCenter(copy);
      await mouse.moveTo(at);
      await tester.pumpAndSettle();
      await mouse.down(at);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(copied, contains('Switch speakers'));
      expect(copied, contains('Client · $client'));
      expect(copied, contains('0.34.1'));
      expect(copied, contains('5.9.2'));
      expect(urls, isEmpty);
      await _tap(tester, _button('Open GitHub'));
      await _tap(tester, _button('Open GitHub'));
      expect(
        urls.single.queryParameters['what-happened'],
        contains('Switch speakers'),
      );
      expect(urls.single.queryParameters['app-version'], '0.34.1');
      result.complete(false);
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not open GitHub'), findsOneWidget);
      await _tap(tester, _button('Open GitHub'));
      expect(urls, hasLength(2));
      expect(find.textContaining('Finish submitting'), findsOneWidget);
      await _tap(tester, _button('Done'));
      expect(find.byType(ProblemReportForm), findsNothing);
    },
  );

  testWidgets(
    'time selects a separate log export, edits survive and diagnostics are optional',
    (tester) async {
      Uri? opened;
      await _open(tester, (uri) async {
        opened = uri;
        return true;
      });
      await tester.enterText(find.byType(TextField).first, 'Lost output');
      await tester.enterText(find.byType(TextField).last, 'Removed detail');
      await tester.pump();
      await tester.enterText(find.byType(TextField).last, '');
      await _tap(tester, find.text('Not sure'));
      await _tap(tester, find.text('Last 30 minutes'));
      await _tap(tester, _button('Download logs separately'));
      expect(find.byType(LogExportDialog), findsOneWidget);
      expect(
        tester
            .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
            .value,
        'Last 30 minutes',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Lost output'), findsOneWidget);
      await _tap(tester, find.text('Include diagnostics'));
      await _tap(tester, _button('Review report'));
      expect(find.text('Review diagnostics'), findsNothing);
      await _tap(tester, _button('Edit report'));
      expect(find.text('Last 30 minutes'), findsOneWidget);
      expect(opened, isNull);
      await _tap(tester, _button('Review report'));
      await _tap(tester, _button('Open GitHub'));
      expect(
        opened!.queryParameters.keys,
        unorderedEquals(['template', 'title', 'what-happened']),
      );
      expect(
        opened!.queryParameters['what-happened'],
        contains('Last 30 minutes'),
      );
      expect(
        opened!.queryParameters['what-happened'],
        isNot(contains('Diagnostics')),
      );
      expect(
        opened!.queryParameters['what-happened'],
        isNot(contains('Removed detail')),
      );
    },
  );

  testWidgets('phone uses one field and reviews the full text in place', (
    tester,
  ) async {
    Uri? opened;
    await _open(tester, (uri) async {
      opened = uri;
      return true;
    }, size: const Size(390, 844));
    expect(find.byType(KalinkaDialog), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    const description =
        'The volume control is stuck\nIt should follow the slider.';
    await tester.enterText(find.byType(TextField), description);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Report details'));
    await _tap(tester, find.text('Playback and audio'));
    await _tap(tester, find.text('App and controls'));
    await _tap(tester, find.text('Not sure'));
    await _tap(tester, find.text('Last 15 minutes'));
    await _tap(tester, find.text('Include diagnostics'));
    expect(await tabTo(tester, _button('Review report')), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opened, isNull);
    expect(find.byType(KalinkaDialog), findsNothing);
    expect(find.text('Review diagnostics'), findsNothing);
    await _tap(tester, _button('Open GitHub'));
    expect(opened!.path, '/Kalinka-Player/KalinkaAI/issues/new');
    final body = opened!.queryParameters['what-happened']!;
    expect(body, startsWith(description));
    expect(body, contains('Last 15 minutes'));
    expect(body, isNot(contains('Diagnostics')));
    await _tap(tester, _button('Done'));
    expect(find.byType(ProblemReportForm), findsNothing);
  });

  testWidgets('a long report stays selectable and copies in full on retry', (
    tester,
  ) async {
    String? copied;
    var denied = true;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        if (denied) throw PlatformException(code: 'denied');
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await _open(
      tester,
      (_) async => false,
      size: const Size(320, 500),
      scale: 2,
    );
    final text = 'More detail. ' * 160;
    await tester.enterText(find.byType(TextField).first, text);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Include diagnostics'));
    await _tap(tester, _button('Review report'));
    expect(find.textContaining('too long for a link'), findsOneWidget);
    await _tap(tester, _button('Copy report'));
    expect(find.textContaining('Could not copy'), findsOneWidget);
    expect(find.textContaining(text.trim(), findRichText: true), findsWidgets);
    denied = false;
    expect(await tabTo(tester, _button('Copy report')), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Report copied.'), findsOneWidget);
    expect(
      copied,
      '${text.trim()}\n\n**Category** · Playback and audio\n\n**When** · Not sure',
    );
    await _tap(tester, _button('Edit report'));
    expect(find.text(text), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Finder _button(String label) => find.widgetWithText(KalinkaButton, label);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester,
  Future<bool> Function(Uri) open, {
  Size size = const Size(1024, 880),
  double scale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        connectionSettingsProvider.overrideWithBuild(
          (_, _) => const ConnectionSettings(name: 'Test', host: '', port: 0),
        ),
        connectionStateProvider.overrideWithBuild(
          (_, _) => ConnectionStatus.connected,
        ),
        appVersionProvider.overrideWith(
          (_) async => PackageInfo(
            appName: 'Kalinka',
            packageName: 'kalinka',
            version: '0.34.1',
            buildNumber: '52',
          ),
        ),
        serverInfoProvider.overrideWith(
          (_) async => const ServerInfo(version: '5.9.2', latencyMs: 42),
        ),
        logExportProvider.overrideWithBuild(
          (_, _) => const LogExportView(status: LogExportStatus.none),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: scale,
          maxScaleFactor: scale,
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showProblemReport(context, open: open),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, find.text('Open'));
}
