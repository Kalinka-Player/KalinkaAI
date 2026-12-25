import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/indexer_status_provider.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/widgets/search/library_activity.dart';

class _Api implements KalinkaPlayerProxy {
  late IndexerStatus status;

  @override
  Future<IndexerStatus> getIndexerStatus({List<String>? sources}) async =>
      status;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Connected extends ConnectionStateNotifier {
  @override
  ConnectionStatus build() => ConnectionStatus.connected;
}

void main() {
  late _Api api;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'Kalinka.host': 'server.test',
      'Kalinka.port': 8000,
    });
    final prefs = await SharedPreferences.getInstance();
    api = _Api();
    container = ProviderContainer(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        kalinkaProxyProvider.overrideWithValue(api),
        connectionStateProvider.overrideWith(_Connected.new),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<IndexerStatusState> poll(Map<String, dynamic> localfiles) async {
    api.status = IndexerStatus.fromJson({'localfiles': localfiles});
    await container.read(indexerStatusProvider.notifier).refresh();
    return container.read(indexerStatusProvider);
  }

  test('stages group as the listener reads them', () async {
    final status = await poll({
      'indexing': {'total': 0, 'scanning': true, 'available': true},
      'organizing': {'total': 0},
      'enrichment': {'total': 100, 'done': 100},
      'clap_audio': {'total': 50, 'done': 10, 'pending': 40},
      'clap_text': {'total': 50, 'done': 50},
    });
    final stages = status.stages;
    expect([for (final s in stages) s.stage], IndexerDisplayStage.values);
    expect(
      [for (final s in stages) s.phase],
      [
        IndexerStagePhase.waiting,
        IndexerStagePhase.waiting,
        IndexerStagePhase.waiting,
        IndexerStagePhase.active,
      ],
    );
    expect([for (final s in stages) s.progressPct], [null, null, null, 60]);
    expect(status.caption, 'Preparing smart search · 60%');
  });

  test(
    'organizing is still waiting between the file and album counts',
    () async {
      final status = await poll({
        'indexing': {'total': 10, 'done': 10, 'scanning': true},
        'organizing': {'total': 0},
        'enrichment': {'total': 10, 'pending': 10},
      });
      expect(
        [for (final s in status.stages) s.phase],
        [
          IndexerStagePhase.done,
          IndexerStagePhase.waiting,
          IndexerStagePhase.active,
        ],
      );
      expect(status.caption, 'Adding artwork & details · 0%');
    },
  );

  test('a queued rescan preserves the running scan’s progress', () async {
    final status = await poll({
      'indexing': {
        'total': 10,
        'done': 10,
        'scanning': true,
        'scan_pending': true,
      },
      'organizing': {'total': 5, 'done': 2, 'pending': 3},
    });
    expect(status.stages.first.phase, IndexerStagePhase.done);
    expect(status.caption, 'Organizing albums & covers · 40%');
  });

  test('artist pictures can still change after organizing finishes', () async {
    final status = await poll({
      'indexing': {'total': 10, 'done': 10, 'scanning': true},
      'organizing': {'total': 5, 'done': 5},
      'enrichment': {'total': 100, 'done': 100},
      'clap_audio': {'total': 10, 'pending': 3},
    });
    expect(status.stages.map((s) => s.phase), [
      IndexerStagePhase.done,
      IndexerStagePhase.done,
      IndexerStagePhase.waiting,
      IndexerStagePhase.active,
    ]);
  });

  test(
    'a server without scan metadata still shows later work as waiting',
    () async {
      final status = await poll({
        'indexing': {'total': 10, 'done': 4, 'pending': 6},
        'enrichment': {'total': 100, 'done': 100},
      });
      expect(
        [for (final s in status.stages) s.stage],
        [IndexerDisplayStage.findingMusic, IndexerDisplayStage.enrichment],
      );
      expect(status.stages.last.phase, IndexerStagePhase.waiting);
    },
  );

  Future<void> pump(
    WidgetTester tester,
    Map<String, dynamic> localfiles,
  ) async {
    await poll(localfiles);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: Column(children: [LibraryActivityLine()]),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('Details lists each stage', (tester) async {
    await pump(tester, {
      'indexing': {'total': 0},
      'enrichment': {'total': 100, 'done': 68, 'pending': 32},
      'clap_audio': {'total': 100, 'done': 41, 'pending': 59},
    });
    expect(find.text('Updating library'), findsOneWidget);
    expect(find.text('Library activity'), findsNothing);
    await tester.tap(find.text('Updating library'));
    await tester.pump();
    expect(find.text('Library activity'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    expect(find.text('68%'), findsOneWidget);
    expect(find.text('41%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
    await tester.tapAt(const Offset(4, 590));
    await tester.pump();
    expect(find.text('Library activity'), findsNothing);
  });

  testWidgets('a scan only ticks stages that cannot receive more work', (
    tester,
  ) async {
    final artwork = find.widgetWithText(Row, 'Adding artwork & details');
    const covered = {'total': 100, 'done': 100};
    await pump(tester, {
      'indexing': {'total': 10, 'done': 4, 'pending': 6, 'scanning': true},
      'organizing': {'total': 0},
      'enrichment': covered,
      'clap_audio': covered,
    });
    await tester.tap(find.text('Updating library'));
    await tester.pump();
    expect(find.text('40%'), findsOneWidget);
    expect(find.text('Done'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(find.text('Waiting'), findsNWidgets(3));
    expect(
      find.descendant(of: artwork, matching: find.text('Waiting')),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await poll({
      'indexing': {'total': 10, 'done': 10, 'scanning': true},
      'organizing': {'total': 5, 'done': 1, 'pending': 4},
      'enrichment': {'total': 10, 'pending': 10},
      'clap_audio': covered,
    });
    await tester.pump();
    expect(find.text('Done'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.text('20%'), findsOneWidget);
    expect(
      find.descendant(of: artwork, matching: find.text('0%')),
      findsOneWidget,
    );
    expect(find.text('Waiting'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));

    const searching = {
      'indexing': {'total': 0},
      'organizing': {'total': 0},
      'enrichment': covered,
      'clap_audio': {'total': 10, 'done': 9, 'in_progress': 1},
    };
    await poll(searching);
    await tester.pump();
    expect(find.text('Waiting'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(3));
    expect(find.text('90%'), findsOneWidget);

    // A new scan can be queued while every count is still unchanged.
    await poll({
      ...searching,
      'indexing': {'total': 0, 'scan_pending': true},
    });
    await tester.pump();
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(find.text('Waiting'), findsNWidgets(3));
    expect(find.text('90%'), findsOneWidget);
  });

  testWidgets('the open panel survives a gap before organizing starts', (
    tester,
  ) async {
    await pump(tester, {
      'indexing': {'total': 10, 'done': 9, 'pending': 1, 'scanning': true},
      'organizing': {'total': 0},
    });
    await tester.tap(find.text('Updating library'));
    await tester.pump();

    const filesRead = {'total': 10, 'done': 10, 'scanning': true};
    await poll({
      'indexing': filesRead,
      'organizing': {'total': 0},
    });
    await tester.pump();
    expect(find.text('Waiting'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await poll({
      'indexing': filesRead,
      'organizing': {'total': 5, 'pending': 5},
    });
    await tester.pump();
    expect(find.text('0%'), findsOneWidget);

    await poll({
      'indexing': {'total': 0},
      'organizing': {'total': 0},
    });
    await tester.pump();
    expect(find.text('Library activity'), findsNothing);
    expect(find.text('Updating library'), findsNothing);
  });

  testWidgets('the ring asks for a frame per step, not per vsync', (
    tester,
  ) async {
    await pump(tester, {
      'indexing': {'total': 10, 'pending': 10},
    });
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('an idle pipeline shows nothing', (tester) async {
    await pump(tester, {
      'indexing': {'total': 0, 'scanning': true},
      'organizing': {'total': 0},
      'enrichment': {'total': 100, 'done': 100},
    });
    expect(find.text('Updating library'), findsNothing);
  });
}
