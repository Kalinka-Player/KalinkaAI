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
  final IndexerStatus status;

  _Api(this.status);

  @override
  Future<IndexerStatus> getIndexerStatus({List<String>? sources}) async =>
      status;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Fixed extends IndexerStatusNotifier {
  final IndexerStatusState fixed;

  _Fixed(this.fixed);

  @override
  IndexerStatusState build() => fixed;
}

class _Connected extends ConnectionStateNotifier {
  @override
  ConnectionStatus build() => ConnectionStatus.connected;
}

/// The status the provider makes of what one server reports for localfiles.
Future<IndexerStatusState> _statusFrom(Map<String, dynamic> localfiles) async {
  SharedPreferences.setMockInitialValues({
    'Kalinka.host': 'server.test',
    'Kalinka.port': 8000,
  });
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      kalinkaProxyProvider.overrideWithValue(
        _Api(IndexerStatus.fromJson({'localfiles': localfiles})),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(indexerStatusProvider.notifier).refresh();
  return container.read(indexerStatusProvider);
}

void main() {
  test('stages group as the listener reads them', () async {
    final status = await _statusFrom({
      'indexing': {'total': 0, 'scanning': true, 'available': true},
      'organizing': {'total': 0},
      'enrichment': {'total': 100, 'done': 100},
      'clap_audio': {'total': 50, 'done': 10, 'pending': 40},
      'clap_text': {'total': 50, 'done': 50},
    });
    final stages = status.stages;
    expect([for (final s in stages) s.stage], IndexerDisplayStage.values);
    // The folder check found nothing new, so only smart search is at work.
    expect([for (final s in stages) s.active], [false, false, false, true]);
    expect([for (final s in stages) s.progressPct], [null, null, null, 60]);
    expect(status.caption, 'Preparing smart search · 60%');
  });

  test('organizing follows finding music under its own name', () async {
    final status = await _statusFrom({
      'indexing': {'total': 10, 'done': 10, 'scanning': true, 'available': true},
      'organizing': {'total': 5, 'done': 2, 'pending': 3},
    });
    expect(status.caption, 'Organizing albums & covers · 40%');
  });

  test('a server that reports no organizing shows none', () async {
    final status = await _statusFrom({
      'indexing': {'total': 10, 'done': 4, 'pending': 6, 'scanning': true},
    });
    expect([for (final s in status.stages) s.stage], [
      IndexerDisplayStage.findingMusic,
    ]);
  });

  Future<void> pump(WidgetTester tester, IndexerStatusState state) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          indexerStatusProvider.overrideWith(() => _Fixed(state)),
          connectionStateProvider.overrideWith(_Connected.new),
        ],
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
    await pump(
      tester,
      const IndexerStatusState(
        stages: [
          IndexerStageProgress(IndexerDisplayStage.findingMusic),
          IndexerStageProgress(
            IndexerDisplayStage.enrichment,
            active: true,
            progressPct: 68,
          ),
          IndexerStageProgress(
            IndexerDisplayStage.smartSearch,
            active: true,
            progressPct: 41,
          ),
        ],
      ),
    );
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

  testWidgets('the ring asks for a frame per step, not per vsync', (
    tester,
  ) async {
    await pump(
      tester,
      const IndexerStatusState(
        stages: [
          IndexerStageProgress(IndexerDisplayStage.findingMusic, active: true),
        ],
      ),
    );
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('an idle pipeline shows nothing', (tester) async {
    await pump(
      tester,
      const IndexerStatusState(
        stages: [IndexerStageProgress(IndexerDisplayStage.findingMusic)],
      ),
    );
    expect(find.text('Updating library'), findsNothing);
  });
}
