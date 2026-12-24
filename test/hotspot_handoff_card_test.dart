import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/utils/streamer_finder.dart';
import 'package:kalinka/widgets/onboarding/hotspot_handoff_card.dart';

void main() {
  final player = Uri.parse('http://living-room.local:8000/?networked=box-1');

  Future<void> mount(WidgetTester tester, {StreamerFinder? finder}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: HotspotHandoffCard(
                ssid: 'Home',
                player: player,
                finder: finder,
              ),
            ),
          ),
        ),
      );

  StreamerFinder finderAnswering(Map<String, String> idsByHost) =>
      StreamerFinder(
        open: (_) async {},
        read: (uri) async => switch (idsByHost[uri.host]) {
          final id? => {'server_id': id, 'name': 'Living Room'},
          null => null,
        },
      );

  testWidgets('without a finder it says where the player is', (tester) async {
    await mount(tester);
    expect(find.text('2 · Open the player at'), findsOneWidget);
    expect(find.text('http://living-room.local:8000'), findsOneWidget);
    expect(find.textContaining('Keep this page open'), findsNothing);
    expect(find.textContaining('Copy'), findsNothing);
  });

  testWidgets('it waits for the hotspot to close, then says where it looks', (
    tester,
  ) async {
    final finder = finderAnswering({});
    addTearDown(finder.dispose);
    await mount(tester, finder: finder);
    expect(
      find.text(
        '2 · Keep this page open: it finds your streamer and opens it. If the page closes, open this address in your browser:',
      ),
      findsOneWidget,
    );
    expect(find.text('http://living-room.local:8000'), findsOneWidget);
    expect(
      find.text('Waiting for the setup network to close…'),
      findsOneWidget,
    );
    finder.find(player, serverId: 'box-1');
    await tester.pump();
    expect(
      find.text('Looking for your streamer at living-room.local…'),
      findsOneWidget,
    );
    expect(find.textContaining('Still looking.'), findsNothing);
    await tester.pump(const Duration(seconds: 46));
    expect(
      find.textContaining(
        'Still looking. Check that this device is back on Home.',
      ),
      findsOneWidget,
    );
    finder.stop();
  });

  testWidgets('it says where it found the streamer, and why there', (
    tester,
  ) async {
    final finder = finderAnswering({'living-room-2.local': 'box-1'});
    addTearDown(finder.dispose);
    await mount(tester, finder: finder);
    finder.find(player, serverId: 'box-1');
    await tester.pump();
    expect(
      find.text(
        'Found your streamer at http://living-room-2.local:8000. Opening it…',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Another device on Home already uses living-room.local, so your streamer took living-room-2.local.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('found by the name it was given, it says no more', (
    tester,
  ) async {
    final finder = finderAnswering({'living-room.local': 'box-1'});
    addTearDown(finder.dispose);
    await mount(tester, finder: finder);
    finder.find(player, serverId: 'box-1');
    await tester.pump();
    expect(
      find.text(
        'Found your streamer at http://living-room.local:8000. Opening it…',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Another device'), findsNothing);
  });
}
