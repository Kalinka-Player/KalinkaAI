import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/kalinka_ws_api.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/box_control_provider.dart';
import 'package:kalinka/providers/kalinka_ws_api_provider.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/renderer_provider.dart';
import 'package:kalinka/providers/search_session_provider.dart';
import 'package:kalinka/providers/shell_nav_provider.dart';
import 'package:kalinka/providers/supervisor_api.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/mini_player.dart';
import 'package:kalinka/widgets/coach_marks_overlay.dart';
import 'package:kalinka/widgets/discovery_screen.dart';
import 'package:kalinka/widgets/now_playing_content.dart';
import 'package:kalinka/widgets/queue_item_row.dart';
import 'package:kalinka/widgets/search/search_session_view.dart';
import 'package:kalinka/widgets/search/search_composer.dart';
import 'package:kalinka/widgets/tap_highlight.dart';
import 'package:kalinka/widgets/shell_navigation.dart';
import 'package:kalinka/widgets/server_sheet.dart';
import 'package:kalinka/widgets/kalinka_bottom_sheet.dart';
import 'package:kalinka/screens/kiosk_screen.dart';
import 'package:kalinka/widgets/kiosk/local_kiosk_host.dart';
import 'package:kalinka/widgets/keyboard/on_screen_keyboard_host.dart';
import 'package:kalinka/widgets/server_chip.dart';
import 'package:kalinka/widgets/section_tab_button.dart';
import 'package:kalinka/widgets/playback_progress_slider.dart';
import 'package:kalinka/widgets/renderer_switcher.dart';
import 'package:kalinka/widgets/transport_button.dart';

import 'support/focus.dart';
import 'support/home_shell.dart';

Future<void> tab(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pumpAndSettle();
}

String? get area =>
    FocusManager.instance.primaryFocus?.nearestScope?.debugLabel;

class _KeyboardApi extends KalinkaWsApi {
  _KeyboardApi(super.ref);
  final queueCommands = <QueueCommand>[];
  final deviceCommands = <DeviceCommand>[];

  @override
  Future<void> sendQueueCommand(QueueCommand command) async =>
      queueCommands.add(command);

  @override
  Future<void> sendDeviceCommand(DeviceCommand command) async =>
      deviceCommands.add(command);
}

class _KeyboardRenderers extends RendererListNotifier {
  @override
  RendererListState build() => const RendererListState(
    loaded: true,
    renderers: [
      RendererInfo(
        rendererId: 'kitchen',
        friendlyName: 'Kitchen',
        status: 'connected',
        active: true,
        selected: true,
      ),
    ],
  );

  @override
  Future<void> refresh() async {}
}

void main() {
  testWidgets('remote types in Home search, returns to the field and submits', (
    tester,
  ) async {
    final container = await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(0)),
      size: const Size(1440, 900),
      onScreenKeyboard: true,
      wrapNavigator: (navigator) =>
          LocalKioskHost(child: OnScreenKeyboardHost(child: navigator)),
      overrides: [localDisplayKioskProvider.overrideWithValue(true)],
    );
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    container.read(kioskProvider.notifier).exit();
    await tester.pumpAndSettle();
    final entry = find
        .ancestor(
          of: find.byKey(const ValueKey('search-entry-surface')),
          matching: find.byType(TapHighlight),
        )
        .first;
    traversableFocusNodesIn(entry).first.requestFocus();
    await tester.pump();
    await press(LogicalKeyboardKey.enter);
    final keyboard = find.byKey(const ValueKey('on-screen-keyboard'));
    expect(keyboard, findsOneWidget);
    await press(LogicalKeyboardKey.escape);
    expect(keyboard, findsNothing);
    expect(find.byType(SearchComposer), findsOneWidget);
    await press(LogicalKeyboardKey.escape);
    expect(find.byType(SearchComposer), findsNothing);
    expect(focusIsOn(entry), isTrue);
    await press(LogicalKeyboardKey.enter);
    final field = find.descendant(
      of: find.byType(SearchComposer),
      matching: find.byType(TextField),
    );
    final controller = tester.widget<TextField>(field).controller!;
    expect(keyboard, findsOneWidget);
    String? highlighted() => tester
        .widget<Semantics>(
          find
              .descendant(
                of: keyboard,
                matching: find.byWidgetPredicate(
                  (w) => w is Semantics && w.properties.focused == true,
                ),
              )
              .first,
        )
        .properties
        .label;
    expect(highlighted(), 'q');
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.enter);
    await press(LogicalKeyboardKey.arrowRight);
    expect(highlighted(), 'w');
    await press(LogicalKeyboardKey.enter);
    expect(controller.text, 'qw');
    expect(container.read(searchSessionProvider).searchQuery, isEmpty);
    await press(LogicalKeyboardKey.escape);
    expect(keyboard, findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'Text entry navigation',
    );
    await press(LogicalKeyboardKey.arrowRight);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot('Text entry navigation'),
    );
    await press(LogicalKeyboardKey.arrowLeft);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'Text entry navigation',
    );
    expect(find.text('Enter to edit'), findsOneWidget);
    await press(LogicalKeyboardKey.enter);
    expect(keyboard, findsOneWidget);
    expect(controller.text, 'qw');
    // Walk to Go on the actual layout and submit the draft once.
    for (var n = 0; n < 9; n++) {
      await press(LogicalKeyboardKey.arrowRight);
    }
    for (var n = 0; n < 3; n++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    await press(LogicalKeyboardKey.enter);
    expect(container.read(searchSessionProvider).searchQuery, 'qw');
    expect(keyboard, findsNothing);
    expect(find.byType(SearchComposer), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'TV remote reaches the mini-player from the navigation rail without Tab',
    (tester) async {
      await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(3)),
        size: const Size(850, 600),
        overrides: [localDisplayKioskProvider.overrideWithValue(true)],
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(area, 'navigation');
      FocusNode? bottom;
      for (var i = 0; i < 20 && area == 'navigation'; i++) {
        bottom = FocusManager.instance.primaryFocus;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(focusIsOn(find.byType(MiniPlayer)), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, same(bottom));
    },
  );

  testWidgets(
    'arrows connect all three panes and the queue leads down to the mini-player',
    (tester) async {
      final container = await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(5)),
        size: const Size(1440, 900),
        overrides: [
          localDisplayKioskProvider.overrideWithValue(true),
          supervisorApiProvider.overrideWithValue(null),
        ],
      );
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await press(LogicalKeyboardKey.arrowDown);
      expect(area, 'navigation');
      await press(LogicalKeyboardKey.arrowRight);
      expect(area, 'content');
      for (var i = 0; i < 20 && area == 'content'; i++) {
        await press(LogicalKeyboardKey.arrowRight);
      }
      expect(area, 'player');
      final queue = find.widgetWithText(SectionTabButton, 'QUEUE');
      traversableFocusNodesIn(queue).first.requestFocus();
      await tester.pump();
      await press(LogicalKeyboardKey.enter);
      expect(container.read(playerViewProvider), PlayerView.queue);
      expect(focusIsOn(queue), isTrue);
      await press(LogicalKeyboardKey.arrowDown);
      expect(area, 'player');
      FocusNode? bottom;
      for (var i = 0; i < 35 && area == 'player'; i++) {
        bottom = FocusManager.instance.primaryFocus;
        await press(LogicalKeyboardKey.arrowDown);
      }
      expect(area, 'playback');
      await press(LogicalKeyboardKey.arrowUp);
      expect(FocusManager.instance.primaryFocus, same(bottom));
      for (var i = 0; i < 10 && area == 'player'; i++) {
        await press(LogicalKeyboardKey.arrowLeft);
      }
      expect(area, 'content');
      await press(LogicalKeyboardKey.escape);
      expect(area, 'navigation');
    },
  );

  for (final (width, queueVisible) in [
    (1024.0, false),
    (1440.0, false),
    (1440.0, true),
  ]) {
    testWidgets(
      'server picker exposes only visible areas at $width with queue $queueVisible',
      (tester) async {
        final container = await pumpHomeShell(
          tester,
          queue: SettableQueue(queueOf(3)),
          size: Size(width, 900),
        );
        if (queueVisible) {
          container.read(playerViewProvider.notifier).show(PlayerView.queue);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byKey(const ValueKey('navigation-changeServer')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final picker = find.byType(DiscoveryScreen);
        final visited = <String?>{};
        for (var i = 0; i < 8; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          visited.add(area);
          expect(
            focusIsOn(picker) ||
                focusIsOn(find.byType(ShellNavigation)) ||
                (queueVisible && focusIsOn(find.byType(MiniPlayer))),
            isTrue,
          );
        }
        expect(visited, {
          'navigation',
          'content',
          if (queueVisible) 'playback',
        });
        await tester.pump(const Duration(seconds: 8));
      },
    );
  }

  testWidgets('walkthrough owns Tab and activation until dismissed', (
    tester,
  ) async {
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(3)),
      size: const Size(375, 800),
      coachMarksShown: false,
    );
    final tour = find.byType(CoachMarksOverlay);
    await tester.pump();
    expect(focusIsOn(tour), isTrue);
    expect(traversableFocusNodesIn(find.byType(MiniPlayer)), isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Find music'), findsNothing);
    final targets = <FocusNode>{};
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusIsOn(tour), isTrue);
      targets.add(FocusManager.instance.primaryFocus!);
    }
    expect(targets, hasLength(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(tour, findsNothing);
    expect(await tabTo(tester, find.byType(MiniPlayer)), isTrue);
  });

  testWidgets('player sheet shares Tab with its visible rail', (tester) async {
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(3)),
      size: const Size(1024, 600),
    );
    expect(await tabTo(tester, find.byType(MiniPlayer)), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingContent), findsOneWidget);
    final rail = find.byType(ShellNavigation);
    expect(await tabTo(tester, rail, stops: 3), isTrue);
    await tab(tester);
    expect(area, 'player');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tab(tester);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(focusIsOn(rail), isTrue);
    expect(traversableFocusNodesIn(find.byType(SearchSessionView)), isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingContent), findsNothing);
  });
  for (final width in [1024.0, 1440.0, 1920.0]) {
    testWidgets(
      'mini-player arrows reach every control without seeking at $width',
      (tester) async {
        late _KeyboardApi api;
        final container = await pumpHomeShell(
          tester,
          queue: SettableQueue(queueOf(3)),
          size: Size(width, 900),
          overrides: [
            kalinkaWsApiProvider.overrideWith((ref) => api = _KeyboardApi(ref)),
            rendererListProvider.overrideWith(_KeyboardRenderers.new),
            volumeStateProvider.overrideWithValue(
              DeviceVolume(
                currentVolume: 50,
                maxVolume: 100,
                supported: true,
                volumeGain: 0,
              ),
            ),
          ],
        );
        container.read(kalinkaWsApiProvider);
        container.read(playerViewProvider.notifier).show(PlayerView.queue);
        await tester.pumpAndSettle();
        final mini = find.byType(MiniPlayer);
        final progress = find.descendant(
          of: mini,
          matching: find.byType(PlaybackProgressSlider),
        );
        expect(progress, findsOneWidget);
        expect(await tabTo(tester, mini), isTrue);

        for (var i = 0; i < 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pumpAndSettle();
        }
        final targets = traversableFocusNodesIn(mini).toSet();
        final visited = <FocusNode>{};
        for (var i = 0; i < 12; i++) {
          visited.add(FocusManager.instance.primaryFocus!);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pumpAndSettle();
          expect(area, 'playback');
        }
        expect(visited, containsAll(targets));
        expect(api.queueCommands, isEmpty);
        expect(api.deviceCommands, isEmpty);

        final play = find.ancestor(
          of: find.descendant(
            of: mini,
            matching: find.byIcon(Icons.pause_rounded),
          ),
          matching: find.byType(TransportButton),
        );
        for (var i = 0; i < 12 && !focusIsOn(play); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pumpAndSettle();
        }
        expect(focusIsOn(play), isTrue);
        expect(
          tester.getRect(focusOutlineIn(play, KalinkaColors.textMuted)),
          tester.getRect(
            find.descendant(of: play, matching: find.byType(InkWell)),
          ),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(api.queueCommands, [const QueueCommand.pause(paused: true)]);

        for (var i = 0; i < 12 && !focusIsOn(progress); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pumpAndSettle();
        }
        expect(focusIsOn(progress), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(
          api.queueCommands.whereType<SeekCommand>().single.positionMs,
          greaterThan(0),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(focusIsOn(progress), isTrue);

        final output = find.descendant(
          of: mini,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is RendererSwitcherDropdown ||
                widget is RendererSwitcherButton,
          ),
        );
        for (var i = 0; i < 12 && !focusIsOn(output); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pumpAndSettle();
        }
        expect(focusIsOn(output), isTrue);
        expect(api.queueCommands.whereType<SeekCommand>(), hasLength(1));
        expect(api.deviceCommands, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'remote can browse and close the server menu directly after kiosk Home',
    (tester) async {
      await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(0)),
        size: const Size(1440, 900),
        wrapNavigator: (navigator) =>
            LocalKioskHost(child: OnScreenKeyboardHost(child: navigator)),
        overrides: [
          localDisplayKioskProvider.overrideWithValue(true),
          kioskLaunchProvider.overrideWithValue(true),
          configurationAvailableProvider.overrideWithValue(true),
          boxControlProvider.overrideWith(
            (_) async => const BoxControl(
              SupervisorInfo(
                version: 'test',
                protocol: 1,
                minProtocol: 1,
                serverId: 'home-shell',
                actions: {'poweroff'},
              ),
              'home-shell',
            ),
          ),
        ],
      );
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      final home = find.ancestor(
        of: find.byIcon(Icons.home_outlined),
        matching: find.byType(TransportButton),
      );
      expect(home, findsOneWidget);
      await press(LogicalKeyboardKey.arrowUp);
      for (var i = 0; i < 3 && !focusIsOn(home); i++) {
        await press(LogicalKeyboardKey.arrowRight);
      }
      expect(focusIsOn(home), isTrue);
      await press(LogicalKeyboardKey.enter);
      expect(find.byType(KioskScreen), findsNothing);
      await press(LogicalKeyboardKey.escape);
      expect(area, 'navigation');
      await press(LogicalKeyboardKey.tab);
      expect(focusIsOn(find.byType(ServerChip)), isTrue);
      await press(LogicalKeyboardKey.enter);
      expect(focusIsOn(find.widgetWithText(SheetRow, 'Settings')), isTrue);
      expect(find.text('Connect to different server'), findsNothing);
      await press(LogicalKeyboardKey.arrowDown);
      expect(focusIsOn(find.widgetWithText(SheetRow, 'Power off')), isTrue);
      await press(LogicalKeyboardKey.escape);
      expect(find.byType(ServerSheetContent), findsNothing);
      expect(focusIsOn(find.byType(ServerChip)), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'clicking the server chip leaves the rows unfocused until navigation',
    (tester) async {
      await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(0)),
        size: const Size(1440, 900),
        overrides: [
          configurationAvailableProvider.overrideWithValue(true),
          boxControlProvider.overrideWith((_) async => null),
        ],
      );
      final chip = find.byType(ServerChip);
      final settings = find.widgetWithText(SheetRow, 'Settings');
      BoxBorder? settingsBorder() {
        final mark = tester.widget<AnimatedContainer>(
          find.descendant(
            of: settings,
            matching: find.byType(AnimatedContainer),
          ),
        );
        return (mark.decoration as BoxDecoration).border;
      }

      // A mouse click should win even when the user just navigated to the dot.
      expect(await tabTo(tester, chip), isTrue);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final point = tester.getCenter(chip);
      await mouse.addPointer(location: point);
      addTearDown(mouse.removePointer);
      for (final key in [
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.tab,
      ]) {
        await mouse.down(point);
        await mouse.up();
        await tester.pumpAndSettle();
        expect(settings, findsOneWidget);
        expect(focusIsOn(find.byType(SheetRow)), isFalse);
        expect(settingsBorder(), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.pumpAndSettle();
        expect(settingsBorder(), isNull);
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(focusIsOn(settings), isTrue);
        expect(
          settingsBorder(),
          Border.all(color: KalinkaColors.textPrimary, width: 2),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(ServerSheetContent), findsNothing);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  for (final hasSettings in [true, false]) {
    testWidgets(
      'keyboard enters and leaves the server menu with Settings available: $hasSettings',
      (tester) async {
        await pumpHomeShell(
          tester,
          queue: SettableQueue(queueOf(2)),
          size: const Size(1440, 900),
          overrides: [
            configurationAvailableProvider.overrideWithValue(hasSettings),
            boxControlProvider.overrideWith(
              (_) async => const BoxControl(
                SupervisorInfo(
                  version: 'test',
                  protocol: 1,
                  minProtocol: 1,
                  serverId: 'home-shell',
                  actions: {'poweroff'},
                ),
                'home-shell',
              ),
            ),
          ],
        );
        expect(await tabTo(tester, find.byType(ServerChip)), isTrue);
        final caller = FocusManager.instance.primaryFocus;
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        final nextAction = find.widgetWithText(
          SheetRow,
          kIsWeb ? 'Power off' : 'Connect to different server',
        );
        final first = hasSettings
            ? find.widgetWithText(SheetRow, 'Settings')
            : nextAction;
        expect(focusIsOn(first), isTrue);
        if (hasSettings) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          expect(focusIsOn(nextAction), isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pumpAndSettle();
          expect(focusIsOn(first), isTrue);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(ServerSheetContent), findsNothing);
        expect(FocusManager.instance.primaryFocus, same(caller));
      },
    );
  }

  testWidgets('large text keeps area navigation with reduced motion', (
    tester,
  ) async {
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(2)),
      size: const Size(1024, 800),
      textScaler: const TextScaler.linear(3),
      reducedMotion: true,
    );
    for (final expected in ['toolbar', 'content', 'playback', 'toolbar']) {
      await tab(tester);
      expect(area, expected);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'queue arrows reach every row and keep it above the playback bar',
    (tester) async {
      final container = await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(60)),
        size: const Size(1440, 900),
      );
      container.read(playerViewProvider.notifier).show(PlayerView.queue);
      await tester.pumpAndSettle();
      final first = FocusManager.instance.rootScope.descendants.firstWhere(
        (node) =>
            node.canRequestFocus &&
            !node.skipTraversal &&
            node.context
                    ?.findAncestorWidgetOfExactType<QueueItemRow>()
                    ?.index ==
                0,
      );
      first.requestFocus();
      await tester.pump();
      for (var index = 1; index < 60; index++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        final node = FocusManager.instance.primaryFocus!;
        expect(
          node.context?.findAncestorWidgetOfExactType<QueueItemRow>()?.index,
          index,
        );
        expect(
          node.rect.bottom,
          lessThanOrEqualTo(
            tester.getTopLeft(find.byType(MiniPlayer)).dy + 0.1,
          ),
          reason: 'row $index must clear the bar',
        );
      }
    },
  );

  testWidgets('phone player opens from keyboard focus on playback artwork', (
    tester,
  ) async {
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(2)),
      size: const Size(375, 800),
    );
    await tab(tester);
    await tab(tester);
    await tab(tester);
    expect(area, 'playback');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingContent), findsOneWidget);
    await tab(tester);
    expect(area, 'player');
  });

  testWidgets('desktop queue cycles through all five visible shell areas', (
    tester,
  ) async {
    final container = await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(30)),
      size: const Size(1440, 900),
    );
    container.read(playerViewProvider.notifier).show(PlayerView.queue);
    await tester.pumpAndSettle();
    for (var cycle = 0; cycle < 2; cycle++) {
      for (final expected in [
        'navigation',
        'toolbar',
        'content',
        'playback',
        'player',
      ]) {
        await tab(tester);
        expect(area, expected, reason: 'cycle $cycle');
      }
    }
    expect(focusIsOn(find.byType(NowPlayingContent)), isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final size in [
    const Size(375, 800),
    const Size(800, 375),
    const Size(1024, 600),
  ]) {
    testWidgets('compact shell uses only visible areas at $size', (
      tester,
    ) async {
      await pumpHomeShell(tester, queue: SettableQueue(queueOf(2)), size: size);
      final rail = find.byType(ShellNavigation).evaluate().isNotEmpty;
      final expected = [
        if (rail) 'navigation',
        'toolbar',
        'content',
        'playback',
      ];
      for (var cycle = 0; cycle < 2; cycle++) {
        for (final name in expected) {
          await tab(tester);
          expect(area, name);
        }
      }
      expect(focusIsOn(find.byType(MiniPlayer)), isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'changing queue view and resizing drops hidden areas from Tab order',
    (tester) async {
      final container = await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(2)),
        size: const Size(1440, 900),
      );
      container.read(playerViewProvider.notifier).show(PlayerView.queue);
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        await tab(tester);
      }
      expect(area, 'playback');
      container.read(playerViewProvider.notifier).show(PlayerView.nowPlaying);
      await tester.pumpAndSettle();
      final visited = <String?>{};
      for (var i = 0; i < 6; i++) {
        await tab(tester);
        visited.add(area);
      }
      expect(
        visited,
        containsAll(['navigation', 'toolbar', 'content', 'player']),
      );
      expect(visited, isNot(contains('playback')));
      tester.view.physicalSize = const Size(375, 800);
      await tester.pumpAndSettle();
      visited.clear();
      for (var i = 0; i < 5; i++) {
        await tab(tester);
        visited.add(area);
      }
      expect(visited, containsAll(['toolbar', 'content', 'playback']));
      expect(visited, isNot(contains('navigation')));
      expect(visited, isNot(contains('player')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Down enters catalog content and Tab continues through the areas',
    (tester) async {
      final container = await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(2)),
        size: const Size(1440, 900),
      );
      container
          .read(searchSessionProvider.notifier)
          .openCatalog(
            id: 'kalinka:localfiles:catalog:albums',
            title: 'Albums',
          );
      await tester.pumpAndSettle();
      await tab(tester);
      expect(area, 'navigation');
      await tab(tester);
      expect(area, 'toolbar');
      expect(focusIsOn(find.byType(SearchSessionView)), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(area, 'content');
      await tab(tester);
      expect(area, 'player');
      expect(tester.takeException(), isNull);
    },
  );
}
