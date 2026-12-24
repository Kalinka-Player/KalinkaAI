import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/kalinka_ws_api.dart';
import 'package:kalinka/providers/kalinka_ws_api_provider.dart';
import 'package:kalinka/providers/pinned_catalogs_provider.dart';
import 'package:kalinka/providers/renderer_provider.dart';
import 'package:kalinka/providers/search_session_provider.dart';
import 'package:kalinka/providers/soundcard_provider.dart';
import 'package:kalinka/providers/supervisor_api.dart';
import 'package:kalinka/providers/collections_provider.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/coach_marks_overlay.dart';
import 'package:kalinka/widgets/kalinka_top_bar.dart';
import 'package:kalinka/widgets/kalinka_bottom_sheet.dart';
import 'package:kalinka/widgets/tap_highlight.dart';
import 'package:kalinka/widgets/kalinka_popover.dart';
import 'package:kalinka/widgets/mini_player.dart';
import 'package:kalinka/widgets/now_playing_content.dart';
import 'package:kalinka/widgets/player_queue_view.dart';
import 'package:kalinka/widgets/player_view_switch.dart';
import 'package:kalinka/widgets/queue_zone.dart';
import 'package:kalinka/widgets/renderer_switcher.dart';
import 'package:kalinka/widgets/search/search_composer.dart';
import 'package:kalinka/widgets/search/search_session_view.dart';
import 'package:kalinka/widgets/server_chip.dart';
import 'package:kalinka/widgets/shell_navigation.dart';

import 'support/home_shell.dart';
import 'support/focus.dart';
import 'support/soundcard_fakes.dart';

class _Renderers extends RendererListNotifier {
  @override
  RendererListState build() => const RendererListState(
    loaded: true,
    renderers: [
      RendererInfo(
        rendererId: 'smsl',
        friendlyName: 'SMSL SU-1',
        status: 'connected',
        active: true,
      ),
    ],
  );

  @override
  Future<void> refresh() async {}
}

class _PendingPins extends PinnedCatalogsNotifier {
  @override
  List<PinnedCatalog>? build() => null;

  void loaded() => state = const [];
}

/// Records whether the system back left the app.
List<String> _recordSystemCalls() {
  final calls = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    calls.add(call.method);
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

final _queueView = find.byType(PlayerQueueView);

/// One side of the player's view switch.
Finder _side(String label) => find.descendant(
  of: find.byType(PlayerViewSwitch),
  matching: find.text(label),
);

/// The mini-player over the player's queue, not the one under Home.
final _queueMiniPlayer = find.descendant(
  of: find.byType(QueueMiniPlayer),
  matching: find.byType(MiniPlayer),
);

/// Opens the phone player from Home's mini-player and turns it to the queue.
Future<void> _openQueue(WidgetTester tester) async {
  await tester.tap(find.byType(MiniPlayer));
  await tester.pumpAndSettle();
  await tester.tap(_side('QUEUE'));
  await tester.pumpAndSettle();
}

class _RecordingWsApi extends KalinkaWsApi {
  _RecordingWsApi(super.ref);

  final List<QueueCommand> sent = [];

  @override
  Future<void> sendQueueCommand(QueueCommand command) async {
    sent.add(command);
  }
}

void main() {
  testWidgets('the app opens on Home, the queue in the player', (tester) async {
    await pumpHomeShell(tester, queue: SettableQueue(queueOf(4)));

    expect(find.byType(SearchSessionView), findsOneWidget);
    expect(find.byType(KalinkaTopBar), findsOneWidget);
    expect(find.byType(QueueZone), findsNothing);
  });

  testWidgets('the player turns to its queue; back closes it', (tester) async {
    final calls = _recordSystemCalls();
    await pumpHomeShell(tester, queue: SettableQueue(queueOf(4, index: 1)));

    await _openQueue(tester);
    expect(_queueView, findsOneWidget);
    expect(find.byTooltip('Queue options'), findsOneWidget);
    expect(_queueMiniPlayer, findsOneWidget);
    // The queue keeps only the way out and the switch back.
    expect(find.byIcon(Icons.fullscreen_rounded), findsNothing);
    expect(_side('PLAYING'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingContent), findsNothing);
    expect(calls, isNot(contains('SystemNavigator.pop')));
  });

  testWidgets('the queue\'s menu holds the queue actions', (tester) async {
    await pumpHomeShell(tester, queue: SettableQueue(queueOf(3, index: 1)));
    await _openQueue(tester);

    await tester.tap(find.byTooltip('Queue options'));
    await tester.pumpAndSettle();
    expect(find.text('Clear queue'), findsOneWidget);
    expect(find.text('Clear played'), findsOneWidget);
  });

  testWidgets('remote can set repeat and open Save this queue', (tester) async {
    late _RecordingWsApi ws;
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(3)),
      overrides: [
        collectionChoicesProvider.overrideWith((ref) async => const []),
        kalinkaWsApiProvider.overrideWith((ref) => ws = _RecordingWsApi(ref)),
      ],
    );
    await _openQueue(tester);
    final menu = find.byTooltip('Queue options');
    traversableFocusNodesIn(menu).single.requestFocus();
    await tester.pump();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    await press(LogicalKeyboardKey.enter);
    expect(focusIsOn(find.widgetWithText(SheetRow, 'Shuffle')), isTrue);
    Finder repeat(String label) => find
        .ancestor(of: find.text(label), matching: find.byType(TapHighlight))
        .first;
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(focusIsOn(repeat('Off')), isTrue);
    for (final label in ['All', 'One']) {
      await press(LogicalKeyboardKey.arrowRight);
      expect(focusIsOn(repeat(label)), isTrue);
      await press(LogicalKeyboardKey.enter);
      expect(
        ws.sent.last,
        QueueCommand.setPlaybackMode(
          shuffle: false,
          repeatAll: label == 'All',
          repeatSingle: label == 'One',
        ),
      );
    }
    await press(LogicalKeyboardKey.arrowDown);
    expect(focusIsOn(repeat('Save this queue')), isTrue);
    await press(LogicalKeyboardKey.enter);
    expect(find.text('Create new collection'), findsOneWidget);
    await press(LogicalKeyboardKey.escape);
    expect(focusIsOn(menu), isTrue);
  });

  testWidgets('the queue\'s menu turns shuffle on', (tester) async {
    late _RecordingWsApi ws;
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(3)),
      overrides: [
        kalinkaWsApiProvider.overrideWith((ref) => ws = _RecordingWsApi(ref)),
      ],
    );
    await _openQueue(tester);
    await tester.tap(find.byTooltip('Queue options'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byWidgetPredicate(
        (w) =>
            w is AnimatedContainer &&
            w.constraints ==
                const BoxConstraints.tightFor(width: 42, height: 24),
      ),
    );
    await tester.pump();
    expect(
      ws.sent,
      contains(
        const QueueCommand.setPlaybackMode(
          shuffle: true,
          repeatAll: false,
          repeatSingle: false,
        ),
      ),
    );
  });

  testWidgets('the player switches between the track and its queue', (
    tester,
  ) async {
    await pumpHomeShell(tester, queue: SettableQueue(queueOf(3)));

    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerViewSwitch), findsOneWidget);
    expect(_queueView, findsNothing);
    expect(_queueMiniPlayer.hitTestable(), findsNothing);

    await tester.tap(_side('QUEUE'));
    await tester.pumpAndSettle();
    expect(_queueView, findsOneWidget);

    await tester.tap(_side('PLAYING'));
    await tester.pumpAndSettle();
    expect(_queueView, findsNothing);
    expect(find.byType(PlayerViewSwitch), findsOneWidget);

    // The queue's mini-player is a way back too.
    await tester.tap(_side('QUEUE'));
    await tester.pumpAndSettle();
    await tester.tap(_queueMiniPlayer);
    await tester.pumpAndSettle();
    expect(_queueView, findsNothing);
  });

  testWidgets('the view switch says which side is on', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpHomeShell(tester, queue: SettableQueue(queueOf(3)));
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();

    expect(
      tester.getSemantics(find.bySemanticsLabel('Now playing')),
      isSemantics(isButton: true, isSelected: true),
    );
    await tester.tap(_side('QUEUE'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.bySemanticsLabel('Now playing')),
      isSemantics(isButton: true, isSelected: false),
    );
    semantics.dispose();
  });

  testWidgets('player and queue fit a short landscape window', (tester) async {
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(3)),
      size: const Size(812, 375),
    );
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(_side('QUEUE'));
    await tester.pumpAndSettle();
    expect(_queueView, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('enlarged player keeps its playback controls reachable', (
    tester,
  ) async {
    final container = await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(3)),
      size: const Size(375, 812),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: NowPlayingContent(showOverlayHeader: true, onClose: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byIcon(Icons.skip_next_rounded),
      200,
      scrollable: find.byType(Scrollable),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.skip_next_rounded).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the mini-player opens on the track, whatever was shown last', (
    tester,
  ) async {
    await pumpHomeShell(tester, queue: SettableQueue(queueOf(3)));
    await _openQueue(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingContent), findsOneWidget);
    expect(_queueView, findsNothing);
  });

  testWidgets('back at Home\'s top level leaves the app', (tester) async {
    final calls = _recordSystemCalls();
    await pumpHomeShell(tester, queue: SettableQueue(queueOf(2)));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls, contains('SystemNavigator.pop'));
  });

  testWidgets('back from a catalog page unwinds Home first', (tester) async {
    final calls = _recordSystemCalls();
    final container = await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(2)),
    );
    container
        .read(searchSessionProvider.notifier)
        .openCatalog(id: 'kalinka:localfiles:catalog:albums', title: 'Albums');
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(container.read(searchSessionProvider).catalogPage.isRoot, isTrue);
    expect(calls, isNot(contains('SystemNavigator.pop')));
  });

  testWidgets('the empty queue leads back to search', (tester) async {
    final container = await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(0)),
    );
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    await tester.tap(_side('QUEUE'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Find music'));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingContent), findsNothing);
    expect(find.byType(SearchComposer), findsOneWidget);
    expect(container.read(searchEntryModeProvider), isTrue);
  });

  testWidgets('on a wide window the queue takes the player panel', (
    tester,
  ) async {
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(3)),
      size: const Size(1280, 800),
    );

    await tester.tap(_side('QUEUE'));
    await tester.pumpAndSettle();
    expect(_queueView, findsOneWidget);
    expect(
      tester.getRect(_queueView).left,
      greaterThanOrEqualTo(
        tester.getRect(find.byType(SearchSessionView)).right,
      ),
    );
    // A panel, not a sheet: Home stays usable beside it.
    expect(find.byType(SearchSessionView).hitTestable(), findsOneWidget);

    await tester.tap(_side('PLAYING'));
    await tester.pumpAndSettle();
    expect(_queueView, findsNothing);
    expect(find.byType(PlayerViewSwitch), findsOneWidget);
  });

  testWidgets(
    'the panes share one top bar, and their divider starts below it',
    (tester) async {
      await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(3)),
        size: const Size(1400, 900),
      );

      // One wordmark, leading browsing's half at the window's start.
      final wordmark = find.byType(KalinkaWordmark);
      expect(wordmark, findsOneWidget);
      final player = tester.getRect(find.byType(NowPlayingContent));
      expect(player.right, 1400);
      expect(tester.getRect(wordmark).right, lessThan(player.left));

      // The view tabs and the connection chip share a centre line.
      final tabs = tester.getCenter(_side('PLAYING')).dy;
      final chip = tester.getCenter(find.byType(ServerChip)).dy;
      expect(tabs, closeTo(chip, 2));

      // Nothing divides the panes across the bar itself.
      final divider = find.byWidgetPredicate(
        (w) =>
            w is Positioned &&
            w.width == 1 &&
            w.left ==
                player.left -
                    kalinkaNavigationRailWidth(1400, windowHeight: 900) -
                    1 &&
            (w.top ?? 0) > 0,
      );
      expect(divider, findsOneWidget);
      expect(
        tester.widget<Positioned>(divider).top,
        greaterThanOrEqualTo(kKalinkaTopBarHeight),
      );
      // And it paints: a hairline down to the foot of the window.
      final line = tester.getRect(
        find.descendant(of: divider, matching: find.byType(ColoredBox)),
      );
      expect(line.width, 1);
      expect(line.bottom, 900);
    },
  );

  testWidgets('a wide window bounds the player; the queue bar spans it', (
    tester,
  ) async {
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(3)),
      size: const Size(1600, 900),
    );

    // Browsing takes the room the player does not need, the player the
    // window's right.
    final player = tester.getRect(find.byType(NowPlayingContent));
    expect(player.width, 440);
    expect(player.right, 1600);
    final browsing = tester.getRect(find.byType(SearchSessionView));
    expect(browsing.left, 200);
    expect(browsing.right, 1159);

    await tester.tap(_side('QUEUE'));
    await tester.pumpAndSettle();
    final bar = tester.getRect(_queueMiniPlayer);
    // Under the rail too, edge to edge.
    expect(bar.left, 0);
    expect(bar.right, 1600);
    // Browsing and the rail end above the bar rather than running under it.
    expect(
      tester.getRect(find.byType(SearchSessionView)).bottom,
      lessThanOrEqualTo(bar.top + 1),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('navigation-rail'))).bottom,
      lessThanOrEqualTo(bar.top + 1),
    );
  });

  testWidgets(
    'the output picker uses a window-sized popover from player and bar',
    (tester) async {
      await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(3)),
        size: const Size(1400, 900),
        overrides: [rendererListProvider.overrideWith(_Renderers.new)],
      );
      void expectPopover() {
        expect(find.byType(KalinkaAnchoredSurface), findsOneWidget);
        expect(find.byType(BottomSheet), findsNothing);
        expect(
          tester
                  .widget<ModalBarrier>(find.byType(ModalBarrier).last)
                  .color
                  ?.a ??
              0,
          0,
        );
        final surface = tester.getRect(
          find.byKey(KalinkaAnchoredSurface.surfaceKey),
        );
        expect(surface.left, greaterThanOrEqualTo(12));
        expect(surface.right, lessThanOrEqualTo(1388));
      }

      await tester.tap(find.text('SMSL SU-1'));
      await tester.pumpAndSettle();
      expectPopover();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(RendererPickerContent), findsNothing);

      await tester.tap(_side('QUEUE'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: _queueMiniPlayer, matching: find.text('SMSL SU-1')),
      );
      await tester.pumpAndSettle();
      expectPopover();
    },
  );

  testWidgets('a box restarting for its sound card holds the mini-player and '
      'the rail only until it answers', (tester) async {
    final box = FakeBox(
      restarts: true,
      answers: [null, supervisorInfo()],
      reports: [soundcardReport()],
    );
    final target = SoundcardBox(
      api: box,
      identity: const BoxIdentity(serverId: 'box-1'),
      rendererId: 'smsl',
    );
    final container = await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(2)),
      size: const Size(800, 800),
      overrides: [soundcardPollProvider.overrideWithValue(Duration.zero)],
    );
    final down = box.holdInfo = Completer<void>();
    final card = box.holdReport = Completer<void>();
    bool railEnabled() =>
        tester.widget<ShellNavigation>(find.byType(ShellNavigation)).enabled;

    unawaited(
      container
          .read(soundcardChangeProvider(target).notifier)
          .apply(soundcardOptions[1]),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MiniPlayer), findsNothing);
    expect(railEnabled(), isFalse);

    down.complete();
    await tester.pumpAndSettle();
    expect(
      container.read(soundcardChangeProvider(target)),
      SoundcardStep.switching,
    );
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(railEnabled(), isTrue);

    card.complete();
    await tester.pumpAndSettle();
    expect(container.read(soundcardChangeProvider(target)), SoundcardStep.idle);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the first-run tour starts at the search entry', (tester) async {
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(2)),
      coachMarksShown: false,
    );
    expect(find.byType(CoachMarksOverlay), findsOneWidget);
    expect(find.text('Find music'), findsOneWidget);
  });

  testWidgets('the tour waits until Home can place its search entry', (
    tester,
  ) async {
    final container = await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(2)),
      coachMarksShown: false,
      overrides: [pinnedCatalogsProvider.overrideWith(_PendingPins.new)],
    );
    expect(find.byType(CoachMarksOverlay), findsNothing);
    expect(find.byKey(const ValueKey('search-entry-surface')), findsNothing);

    (container.read(pinnedCatalogsProvider.notifier) as _PendingPins).loaded();
    await tester.pump();
    await tester.pump();
    expect(find.byType(CoachMarksOverlay), findsOneWidget);
    expect(find.text('Find music'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-entry-surface')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (size, keepOff) in const [
    // Upright there is room clear of the whole pulse around the entry.
    (Size(360, 800), 38.0),
    // Sideways the wide entry leaves room clear of its cutout only.
    (Size(800, 360), 6.0),
  ]) {
    testWidgets('at $size the first tip keeps off the search entry', (
      tester,
    ) async {
      await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(2)),
        size: size,
        coachMarksShown: false,
      );
      final entry = tester.getRect(
        find.byKey(const ValueKey('search-entry-surface')),
      );
      final card = tester.getRect(
        find
            .ancestor(
              of: find.text('Find music'),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(
        card.overlaps(entry.inflate(keepOff)),
        isFalse,
        reason: 'card $card, entry $entry',
      );
      expect(card.bottom, lessThanOrEqualTo(size.height));
      expect(
        tester.getRect(find.text('Next')).bottom,
        lessThanOrEqualTo(card.bottom),
      );
    });
  }
}
