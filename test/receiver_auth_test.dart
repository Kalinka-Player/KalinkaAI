import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/receiver_control.dart';
import 'package:kalinka/providers/catalog_cards_provider.dart';
import 'package:kalinka/providers/catalog_sources_provider.dart';
import 'package:kalinka/providers/collections_provider.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/receiver_provider.dart';
import 'package:kalinka/providers/monotonic_clock_provider.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/failure_note.dart';
import 'package:kalinka/widgets/kalinka_dialog.dart';
import 'package:kalinka/widgets/receiver_approval.dart';
import 'package:kalinka/widgets/receiver_panel.dart';

import 'receiver_controls_test.dart' as f;
import 'support/home_shell.dart';

Map<String, dynamic> pending({
  String method = 'confirmation',
  double seconds = 60,
}) => {
  ...f.row(paired: true),
  'pairing_mode': 'confirm',
  'actions': [
    ...f.row()['actions'] as List,
    {'command': 'answer_pairing', 'available': true},
  ],
  'pairing_request': {
    'request_id': 'approval-1',
    'device_name': 'Pixel 9 Pro',
    'method': method,
    'code': method == 'confirmation' ? '000042' : null,
    'remaining_seconds': seconds,
  },
};

final captureKey = GlobalKey();

Future<void> capture(WidgetTester tester, String name) async {
  final dir = Platform.environment['KALINKA_REVIEW_DIR'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final boundary =
        captureKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> pump(
  WidgetTester tester,
  f.Inventory inventory, {
  Size size = const Size(375, 812),
  double scale = 1,
  Stopwatch? clock,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(await f.prefs()),
        receiversProvider.overrideWith(() => inventory),
        if (clock != null) monotonicClockProvider.overrideWithValue(clock),
      ],
      child: RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: const ReceiverApprovalHost(
            child: Scaffold(body: ConnectSourceButton()),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class PasswordInventory extends f.Inventory {
  PasswordInventory(super.initial);
  int reveals = 0;
  Completer<String>? pendingPassword;
  @override
  Future<String> revealPassword(ReceiverSnapshot receiver) {
    reveals++;
    return pendingPassword?.future ?? Future.value('room-secret');
  }
}

void main() {
  setUpAll(() async {
    for (final (family, file) in [
      ('IBM Plex Sans', 'IBMPlexSans-Regular.ttf'),
      ('IBM Plex Mono', 'IBMPlexMono-Regular.ttf'),
      ('Playfair Display', 'PlayfairDisplay-Regular.ttf'),
    ]) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('assets/fonts/$file'))).load();
    }
    final icons = File(
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (icons.existsSync()) {
      await (FontLoader('MaterialIcons')..addFont(
            Future.value(ByteData.sublistView(icons.readAsBytesSync())),
          ))
          .load();
    }
  });

  testWidgets(
    'Bluetooth lists paired devices directly and pairing needs no app approval',
    (tester) async {
      final inventory = f.Inventory(
        ReceiverInventory(receivers: [ReceiverSnapshot.fromJson(f.row())]),
      );
      await pump(tester, inventory);
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('Bluetooth'), findsOneWidget);
      expect(find.text('Pixel 9 Pro'), findsOneWidget);
      expect(find.text('Paired'), findsOneWidget);
      expect(find.byTooltip('Device options for Pixel 9 Pro'), findsOneWidget);
      expect(find.text('Forget'), findsNothing);
      expect(find.text('Paired devices'), findsOneWidget);
      expect(find.text('Saved devices'), findsNothing);
      expect(find.text('Allow audio'), findsNothing);
      expect(find.text('Remove audio access'), findsNothing);
      final beforePairing = tester.getRect(find.byType(ReceiverPanel));
      inventory.pendingCommand = Completer<void>();
      await tester.tap(find.text('Pair new'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.getRect(find.byType(ReceiverPanel)), beforePairing);
      inventory.pendingCommand!.complete();
      await tester.pumpAndSettle();
      expect(inventory.commands.single, {'command': 'open_pairing'});
      expect(find.byType(ReceiverApproval), findsNothing);
      await capture(tester, 'bluetooth-devices');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Disconnect retains pairing while Forget requires explicit confirmation',
    (tester) async {
      final row = f.row();
      row['sessions'] = [
        {
          'session_id': 'session-1',
          'peer_id': 'phone-1',
          'name': 'Pixel 9 Pro',
          'playing': true,
        },
      ];
      final inventory = f.Inventory(
        ReceiverInventory(receivers: [ReceiverSnapshot.fromJson(row)]),
      );
      await pump(tester, inventory);
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsOneWidget);
      await tester.tap(find.byTooltip('Device options for Pixel 9 Pro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(inventory.commands.single, {
        'command': 'disconnect_audio',
        'session_id': 'session-1',
      });
      await tester.tap(find.byTooltip('Device options for Pixel 9 Pro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Forget'));
      await tester.pumpAndSettle();
      expect(find.text('Forget Pixel 9 Pro?'), findsOneWidget);
      expect(
        find.text('Removes the Bluetooth pairing. Pair again to reconnect.'),
        findsOneWidget,
      );
      await capture(tester, 'bluetooth-forget');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(KalinkaDialog), findsNothing);
      expect(inventory.commands.length, 1);
      await tester.tap(find.byTooltip('Device options for Pixel 9 Pro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Forget'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(KalinkaDialog),
          matching: find.text('Forget'),
        ),
      );
      await tester.pumpAndSettle();
      expect(inventory.commands.last, {
        'command': 'forget_device',
        'peer_id': 'phone-1',
      });
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final action in ['Disconnect', 'Forget']) {
    testWidgets('$action keeps the device row stable while pending', (
      tester,
    ) async {
      final inventory = f.Inventory(
        ReceiverInventory(
          receivers: [
            ReceiverSnapshot.fromJson({
              ...f.row(),
              'peers': [
                ...(f.row()['peers'] as List),
                {'peer_id': 'laptop-1', 'name': 'Laptop', 'paired': true},
              ],
              'sessions': [
                {
                  'session_id': 'session-1',
                  'peer_id': 'phone-1',
                  'name': 'Pixel 9 Pro',
                },
              ],
            }),
          ],
        ),
      );
      await pump(tester, inventory);
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      final before = tester.getRect(find.byType(ReceiverPanel));
      final menu = find.byTooltip('Device options for Pixel 9 Pro');
      final icon = find.descendant(
        of: menu,
        matching: find.byIcon(Icons.more_vert),
      );
      final iconRect = tester.getRect(icon);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      inventory.pendingCommand = Completer<void>();
      await tester.tap(find.text(action));
      if (action == 'Forget') {
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(KalinkaDialog),
            matching: find.text('Forget'),
          ),
        );
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.more_vert), findsOneWidget);
      expect(tester.getRect(find.byType(ReceiverPanel)), before);
      expect(tester.getRect(find.byType(CircularProgressIndicator)), iconRect);
      await capture(tester, 'bluetooth-${action.toLowerCase()}-loading');
      inventory.pendingCommand!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.more_vert), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('mobile Connect stays in source strip and opens a compact list', (
    tester,
  ) async {
    final bluetooth = {
      ...f.row(),
      'effective_name': 'Test',
      'peers': [
        {
          ...(f.row()['peers'] as List).first as Map<String, dynamic>,
          'connected': true,
        },
        {
          'peer_id': 'laptop-1',
          'name': 'Laptop',
          'paired': true,
          'connected': false,
        },
      ],
      'sessions': [
        {
          'session_id': 'session-1',
          'peer_id': 'phone-1',
          'name': 'Pixel 9 Pro',
        },
      ],
    };
    final inventory = f.Inventory(
      ReceiverInventory(
        receivers: [
          ReceiverSnapshot.fromJson(bluetooth),
          ReceiverSnapshot.fromJson({
            ...f.row(),
            'receiver_id': 'airplay',
            'kind': 'airplay',
            'title': 'AirPlay',
            'actions': [],
            'peers': [],
            'password_required': false,
            'password_reveal_available': true,
            'instructions': "Choose this speaker in your device's AirPlay menu on the same network.",
          }),
        ],
      ),
    );
    await pumpHomeShell(
      tester,
      queue: SettableQueue(queueOf(0)),
      receivers: () => inventory,
      size: const Size(375, 812),
      themed: true,
      captureKey: captureKey,
    );
    expect(find.byKey(const ValueKey('connect-source-button')), findsOneWidget);
    expect(find.text('Connect a device'), findsNothing);
    await capture(tester, 'mobile-home');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('Bluetooth'), findsOneWidget);
    expect(find.text('AirPlay'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await capture(tester, 'mobile-connect');
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Paired'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Paired devices')).dy -
          tester
              .getBottomLeft(find.byKey(const ValueKey('receiver-pair-new')))
              .dy,
      inInclusiveRange(16, 24),
    );
    inventory.replace(
      ReceiverInventory(
        receivers: [
          ReceiverSnapshot.fromJson({
            ...bluetooth,
            'pairing': {'window_id': 'window-2', 'remaining_seconds': 103},
          }),
          ...inventory.initial.receivers.skip(1),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pairing · 1:43'), findsOneWidget);
    expect(find.text('Pair new'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Paired devices')).dy -
          tester.getBottomLeft(find.byTooltip('Stop pairing')).dy,
      inInclusiveRange(16, 24),
    );
    await capture(tester, 'mobile-connect-pairing');
    await tester.tap(find.byTooltip('Device options for Laptop'));
    await tester.pumpAndSettle();
    expect(find.text('Forget'), findsOneWidget);
    expect(find.text('Disconnect'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Device options for Pixel 9 Pro'));
    await tester.pumpAndSettle();
    expect(find.text('Forget'), findsOneWidget);
    expect(find.text('Disconnect'), findsOneWidget);
    await capture(tester, 'mobile-device-menu');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  for (final (size, scale) in [
    (const Size(375, 812), 1.0),
    (const Size(320, 700), 2.0),
    (const Size(812, 375), 1.0),
    (const Size(1440, 900), 1.0),
  ]) {
    testWidgets('Connect distinguishes unavailable and empty devices at $size', (
      tester,
    ) async {
      const message =
          'Bluetooth receiver unavailable: no Bluetooth adapter '
          'was found. Check that the adapter is connected and powered on.';
      final unavailable = {
        ...f.row(),
        'state': 'error',
        'message': message,
        'peers': [],
        'actions': [],
      };
      final inventory = f.Inventory(
        ReceiverInventory(receivers: [ReceiverSnapshot.fromJson(unavailable)]),
      );
      if (size.width >= 1280) {
        await pumpHomeShell(
          tester,
          queue: SettableQueue(queueOf(0)),
          receivers: () => inventory,
          size: size,
          themed: true,
          captureKey: captureKey,
        );
      } else {
        await pump(tester, inventory, size: size, scale: scale);
      }
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.textContaining(message, findRichText: true), findsOneWidget);
      expect(find.text('No paired devices'), findsNothing);
      expect(find.text('Paired devices'), findsNothing);
      expect(
        find.ancestor(
          of: find.byType(FailureNote),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(find.byType(FailureNote));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await capture(tester, 'connect-error-${size.width}-$scale');

      // An error need not prevent the backend from reporting and managing bonds.
      inventory.replace(
        ReceiverInventory(
          receivers: [
            ReceiverSnapshot.fromJson({
              ...f.row(),
              'state': 'error',
              'message': message,
            }),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Paired devices'), findsOneWidget);
      expect(find.text('Pixel 9 Pro'), findsOneWidget);
      expect(find.text('No paired devices'), findsNothing);
      final options = find.byTooltip('Device options for Pixel 9 Pro');
      await tester.ensureVisible(options);
      await tester.tap(options);
      await tester.pumpAndSettle();
      expect(find.text('Forget'), findsOneWidget);
      expect(
        tester
            .widget<PopupMenuItem<String>>(
              find.ancestor(
                of: find.text('Forget'),
                matching: find.byType(PopupMenuItem<String>),
              ),
            )
            .enabled,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Only a successful, ready snapshot can establish that there are no bonds.
      inventory.replace(
        ReceiverInventory(
          receivers: [ReceiverSnapshot.fromJson({...f.row(), 'peers': []})],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FailureNote), findsNothing);
      final empty = find.text('No paired devices');
      expect(empty, findsOneWidget);
      expect(tester.widget<Text>(empty).style?.color, KalinkaColors.textMuted);
      await tester.ensureVisible(empty);
      await tester.pumpAndSettle();
      await capture(tester, 'connect-empty-${size.width}-$scale');

      inventory.replace(
        ReceiverInventory(
          receivers: [ReceiverSnapshot.fromJson({...f.row(), 'peers': []})],
          error: 'Could not load receivers. Retry to check their state.',
        ),
      );
      await tester.pumpAndSettle();
      expect(empty, findsNothing);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.byType(FailureNote), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final (size, scale) in [
    (const Size(375, 812), 1.0),
    (const Size(320, 700), 2.0),
    (const Size(812, 375), 1.0),
    (const Size(640, 900), 3.0),
  ]) {
    testWidgets(
      'AirPlay password toggles and clears at $size with $scale text',
      (tester) async {
        final inventory = PasswordInventory(
          ReceiverInventory(
            receivers: [
              ReceiverSnapshot.fromJson({
                ...f.row(),
                'receiver_id': 'airplay',
                'title': 'AirPlay',
                'kind': 'airplay',
                'password_required': true,
                'password_reveal_available': true,
                'actions': [],
                'peers': [],
              }),
            ],
          ),
        );
        await pump(tester, inventory, size: size, scale: scale);
        await tester.tap(find.text('Connect'));
        await tester.pumpAndSettle();
        expect(
          find.text('Password required - click to reveal'),
          findsOneWidget,
        );
        expect(find.text('room-secret'), findsNothing);
        expect(inventory.reveals, 0);
        await capture(tester, 'airplay-password-hidden-${size.width}-$scale');
        await tester.tap(find.text('AirPlay'));
        await tester.pumpAndSettle();
        expect(find.text('room-secret'), findsOneWidget);
        expect(find.byIcon(Icons.expand_less), findsOneWidget);
        expect(find.text('Show password'), findsNothing);
        await capture(tester, 'airplay-password-revealed-${size.width}-$scale');
        await tester.tap(find.text('AirPlay'));
        await tester.pumpAndSettle();
        expect(find.text('room-secret'), findsNothing);
        inventory.pendingPassword = Completer<String>();
        final beforeReveal = tester.getRect(find.byType(ReceiverPanel));
        final chevron = tester.getRect(find.byIcon(Icons.expand_more));
        await tester.tap(find.text('AirPlay'));
        await tester.pump();
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(tester.getRect(find.byType(ReceiverPanel)), beforeReveal);
        expect(tester.getRect(find.byType(CircularProgressIndicator)), chevron);
        await capture(tester, 'airplay-password-loading-${size.width}-$scale');
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        inventory.pendingPassword!.complete('room-secret');
        await tester.pumpAndSettle();
        expect(find.text('room-secret'), findsNothing);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        inventory.pendingPassword = null;
        await tester.tap(find.text('AirPlay'));
        await tester.pumpAndSettle();
        expect(find.text('room-secret'), findsOneWidget);
        final revealCount = inventory.reveals;
        for (final (required, available) in [(false, true), (true, false)]) {
          inventory.replace(
            ReceiverInventory(
              receivers: [
                ReceiverSnapshot.fromJson({
                  ...f.row(),
                  'receiver_id': 'airplay',
                  'title': 'AirPlay',
                  'kind': 'airplay',
                  'password_required': required,
                  'password_reveal_available': available,
                }),
              ],
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('room-secret'), findsNothing);
          expect(
            find.text(required ? 'Password required' : 'No password required'),
            findsOneWidget,
          );
          await tester.tap(find.text('AirPlay'));
          await tester.pumpAndSettle();
          expect(inventory.reveals, revealCount);
        }
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final accept in [true, false]) {
    testWidgets(
      'closed panel surfaces real zero-prefixed code and explicit $accept',
      (tester) async {
        final inventory = f.Inventory(
          ReceiverInventory(receivers: [ReceiverSnapshot.fromJson(pending())]),
        );
        await pump(tester, inventory);
        expect(
          find.text('Check this code matches your device'),
          findsOneWidget,
        );
        expect(find.text('000'), findsOneWidget);
        expect(find.text('042'), findsOneWidget);
        await capture(tester, 'approval-$accept');
        expect(inventory.commands, isEmpty);
        await tester.tap(find.text(accept ? 'Codes match' : 'Reject'));
        await tester.pump();
        expect(inventory.commands.single, {
          'command': 'answer_pairing',
          'request_id': 'approval-1',
          'accept': accept,
        });
        inventory.replace(
          ReceiverInventory(receivers: [ReceiverSnapshot.fromJson(f.row())]),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'cancellation or offline state closes approval without an answer',
    (tester) async {
      final inventory = f.Inventory(
        ReceiverInventory(receivers: [ReceiverSnapshot.fromJson(pending())]),
      );
      await pump(tester, inventory);
      inventory.replace(
        ReceiverInventory(
          receivers: inventory.initial.receivers,
          error: 'Offline',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(inventory.commands, isEmpty);
      // Reconnecting can restore the same still-pending request.
      inventory.replace(inventory.initial);
      await tester.pumpAndSettle();
      expect(find.text('Codes match'), findsOneWidget);
      inventory.replace(
        ReceiverInventory(receivers: [ReceiverSnapshot.fromJson(f.row())]),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'expired request cannot be accepted and code-less approval invents no code',
    (tester) async {
      final inventory = f.Inventory(
        ReceiverInventory(
          receivers: [
            ReceiverSnapshot.fromJson(
              pending(method: 'authorization', seconds: 0),
            ),
          ],
        ),
      );
      await pump(tester, inventory);
      expect(find.text('Codes match'), findsNothing);
      expect(find.text('000'), findsNothing);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(inventory.commands, isEmpty);
      inventory.replace(const ReceiverInventory());
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('pairing ticks every second between delayed server snapshots', (
    tester,
  ) async {
    ReceiverSnapshot snapshot(double seconds, {String id = 'window-1'}) =>
        ReceiverSnapshot.fromJson({
          ...f.row(),
          'pairing': {'window_id': id, 'remaining_seconds': seconds},
        });
    final inventory = f.Inventory(
      ReceiverInventory(receivers: [snapshot(12.9)]),
    );
    final clock = tester.binding.clock.stopwatch()..start();
    await pump(tester, inventory, clock: clock);
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('Pairing · 0:13'), findsOneWidget);
    for (var second = 1; second <= 6; second++) {
      await tester.pump(const Duration(seconds: 1));
      final expected =
          'Pairing · 0:${(13 - second).toString().padLeft(2, '0')}';
      expect(find.text(expected), findsOneWidget);
      if (second.isEven) {
        // Delayed reports must not reset the tick phase or extend this window.
        inventory.replace(
          ReceiverInventory(receivers: [snapshot(13.1 - second)]),
        );
        await tester.pump();
        expect(find.text(expected), findsOneWidget);
      }
    }
    // Earlier server expiry applies immediately, but zero doesn't close it locally.
    inventory.replace(ReceiverInventory(receivers: [snapshot(1.5)]));
    await tester.pump();
    expect(find.text('Pairing · 0:02'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Pairing · 0:01'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Pairing ending…'), findsOneWidget);
    expect(inventory.commands, isEmpty);
    inventory.replace(
      ReceiverInventory(
        receivers: [f.row()].map(ReceiverSnapshot.fromJson).toList(),
      ),
    );
    await tester.pump();
    expect(find.text('Pair new'), findsOneWidget);
    inventory.replace(
      ReceiverInventory(receivers: [snapshot(90, id: 'window-2')]),
    );
    await tester.pump();
    expect(find.text('Pairing · 1:30'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'pairing catches up on resume and hides the timer while offline',
    (tester) async {
      final row = {
        ...f.row(),
        'pairing': {'window_id': 'window-1', 'remaining_seconds': 60},
      };
      final inventory = f.Inventory(
        ReceiverInventory(receivers: [ReceiverSnapshot.fromJson(row)]),
      );
      final clock = tester.binding.clock.stopwatch()..start();
      await pump(tester, inventory, clock: clock);
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('Pairing · 1:00'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(const Duration(seconds: 5));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('Pairing · 0:55'), findsOneWidget);
      inventory.replace(
        ReceiverInventory(
          receivers: inventory.initial.receivers,
          error: 'Offline',
        ),
      );
      await tester.pump();
      expect(find.text('Pairing status unavailable'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      inventory.replace(
        ReceiverInventory(
          receivers: [
            ReceiverSnapshot.fromJson({
              ...row,
              'pairing': {'window_id': 'window-1', 'remaining_seconds': 51.5},
            }),
          ],
        ),
      );
      await tester.pump();
      expect(find.text('Pairing · 0:52'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Pairing · 0:51'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('closing connection sheet leaves the pairing window open', (
    tester,
  ) async {
    final inventory = f.Inventory(
      ReceiverInventory(
        receivers: [ReceiverSnapshot.fromJson(f.row(paired: true))],
      ),
    );
    await pump(tester, inventory);
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Stop pairing'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(inventory.commands, isEmpty);
    expect(find.byTooltip('Stop pairing'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (size, scale) in [
    (const Size(320, 700), 2.0),
    (const Size(812, 375), 1.0),
    (const Size(640, 900), 3.0),
  ]) {
    testWidgets('approval fits $size at $scale text', (tester) async {
      final inventory = f.Inventory(
        ReceiverInventory(receivers: [ReceiverSnapshot.fromJson(pending())]),
      );
      await pump(tester, inventory, size: size, scale: scale);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Reject'));
      expect(find.text('Codes match'), findsOneWidget);
      inventory.replace(const ReceiverInventory());
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final pending in [false, true]) {
    testWidgets(
      'closing Connect clears passwords across interrupted dismissal (pending: $pending)',
      (tester) async {
        final inventory = PasswordInventory(
          ReceiverInventory(
            receivers: [
              ReceiverSnapshot.fromJson({
                ...f.row(),
                'receiver_id': 'airplay',
                'title': 'AirPlay',
                'kind': 'airplay',
                'password_required': true,
                'password_reveal_available': true,
              }),
            ],
          ),
        );
        await pumpHomeShell(
          tester,
          queue: SettableQueue(queueOf(0)),
          receivers: () => inventory,
          size: const Size(1440, 900),
          themed: true,
        );
        final entry = find.byKey(const ValueKey('navigation-connect'));
        await tester.tap(entry);
        await tester.pumpAndSettle();
        if (pending) inventory.pendingPassword = Completer<String>();
        await tester.tap(find.text('AirPlay'));
        await tester.pump();
        expect(find.text('room-secret'), pending ? findsNothing : findsOneWidget);

        await tester.tap(find.byTooltip('Close'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        // The panel is still mounted for its exit animation, but its secret
        // must already be gone before that animation can be interrupted.
        expect(find.byType(ReceiverPanel), findsOneWidget);
        expect(find.text('room-secret'), findsNothing);
        await tester.tap(entry);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        inventory.pendingPassword?.complete('room-secret');
        await tester.pumpAndSettle();
        expect(find.byType(ReceiverPanel), findsOneWidget);
        expect(find.text('room-secret'), findsNothing);
        expect(inventory.reveals, 1);

        // A fresh explicit reveal is required after reopening.
        inventory.pendingPassword = null;
        await tester.tap(find.text('AirPlay'));
        await tester.pumpAndSettle();
        expect(find.text('room-secret'), findsOneWidget);
        expect(inventory.reveals, 2);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'sidebar Connect follows collections and opens all enabled receivers',
    (tester) async {
      final inventory = PasswordInventory(
        ReceiverInventory(
          receivers: [
            ReceiverSnapshot.fromJson(f.row()),
            ReceiverSnapshot.fromJson({
              ...f.row(enabled: false),
              'receiver_id': 'airplay',
              'title': 'AirPlay',
              'kind': 'airplay',
            }),
          ],
        ),
      );
      await pumpHomeShell(
        tester,
        queue: SettableQueue(queueOf(0)),
        receivers: () => inventory,
        size: const Size(1440, 900),
        themed: true,
        captureKey: captureKey,
        collections: const CollectionsShelf(
          plan: CatalogCardPlan(
            id: 'kalinka:collections:catalog:root',
            title: 'Your collections',
            sourceName: 'collections',
          ),
          items: [],
          total: 0,
        ),
        overrides: [
          catalogSourcesProvider.overrideWith(
            (ref) async => [
              for (final name in ['Library', 'Radio'])
                (
                  module: ModuleInfo(
                    name: name,
                    title: name,
                    enabled: true,
                    state: ModuleState.ready,
                  ),
                  root: BrowseItem(
                    id: 'kalinka:$name:catalog:root',
                    canBrowse: true,
                    canAdd: false,
                  ),
                ),
            ],
          ),
        ],
      );
      expect(find.byKey(const ValueKey('connect-source-button')), findsNothing);
      final entry = find.byKey(const ValueKey('navigation-connect'));
      final surface = find.byKey(const ValueKey('receiver-popover-surface'));
      final reveal = find.byKey(const ValueKey('receiver-popover-reveal'));
      FocusNode buttonFocus() => tester.widget<TextButton>(
        find.descendant(of: entry, matching: find.byType(TextButton)),
      ).focusNode!;
      void expectConnectHighlight(bool visible) {
        final highlight = tester.widget<AnimatedContainer>(
          find.descendant(of: entry, matching: find.byType(AnimatedContainer)),
        );
        final decoration = highlight.decoration! as BoxDecoration;
        expect(decoration.color!.a, visible ? 1 : 0);
      }
      Rect revealedRect() => tester.widget<ClipRect>(reveal).clipper!
          .getClip(tester.getSize(reveal));
      void expectPointerAtButton() {
        final popup = tester.getRect(surface);
        final button = tester.getRect(entry);
        final shape = tester.widget<Material>(surface).shape!;
        final path = shape.getOuterPath(Offset.zero & popup.size);
        final pointer = Offset(1, button.center.dy - popup.top);
        expect(popup.left, greaterThan(button.right));
        expect(popup.left - button.right, lessThanOrEqualTo(8));
        expect(path.contains(pointer), isTrue);
        expect(path.contains(pointer.translate(0, 12)), isFalse);
      }
      expect(entry, findsOneWidget);
      expect(find.text('CONNECT'), findsNothing);
      expect(find.text('Bluetooth'), findsNothing);
      expect(find.text('AirPlay'), findsNothing);
      expect(
        find.descendant(of: entry, matching: find.byIcon(kConnectIcon)),
        findsOneWidget,
      );
      final collections = find.byKey(const ValueKey('navigation-collections'));
      final lastSource = find.byKey(const ValueKey('navigation-source-Radio'));
      expect(
        tester.getBottomLeft(lastSource).dy,
        lessThan(tester.getTopLeft(collections).dy),
      );
      expect(
        tester.getBottomLeft(collections).dy,
        lessThan(tester.getTopLeft(entry).dy),
      );
      await capture(tester, 'wide-connect-sidebar');
      expectConnectHighlight(false);
      await tester.tap(entry);
      await tester.pump();
      final panelBounds = tester.getRect(find.byType(ReceiverPanel));
      expect(revealedRect().width, lessThan(tester.getSize(reveal).width));
      await tester.pump(const Duration(milliseconds: 60));
      expect(revealedRect().width, greaterThan(0));
      expect(revealedRect().width, lessThan(tester.getSize(reveal).width));
      expect(tester.getRect(find.byType(ReceiverPanel)), panelBounds);
      await capture(tester, 'wide-connect-opening');
      await tester.pumpAndSettle();
      expectPointerAtButton();
      expectConnectHighlight(true);
      expect(find.text('Play from a device'), findsOneWidget);
      expect(find.text('Bluetooth'), findsOneWidget);
      expect(find.text('AirPlay'), findsNothing);
      expect(find.text('Pair new'), findsOneWidget);
      await capture(tester, 'wide-popover');
      await tester.tap(find.byTooltip('Device options for Pixel 9 Pro'));
      await tester.pumpAndSettle();
      expect(find.text('Forget'), findsOneWidget);
      await tester.tap(find.text('Forget'));
      await tester.pumpAndSettle();
      expect(find.text('Forget Pixel 9 Pro?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(ReceiverPanel), findsOneWidget);
      await tester.tap(find.byTooltip('Device options for Pixel 9 Pro'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(ReceiverPanel)).width,
        lessThanOrEqualTo(380),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(ReceiverPanel), findsNothing);
      expectConnectHighlight(false);
      expect(buttonFocus().hasFocus, isFalse);
      // Keyboard activation and Escape work, and reopening during dismissal
      // does not let a stale animation completion hide the new popup.
      for (var i = 0; i < 30 && !buttonFocus().hasFocus; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(buttonFocus().hasFocus, isTrue);
      expectConnectHighlight(false);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expectConnectHighlight(true);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(buttonFocus().hasFocus, isTrue);
      expectConnectHighlight(false);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(ReceiverPanel), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(ReceiverPanel), findsOneWidget);
      await tester.tapAt(const Offset(900, 800));
      await tester.pumpAndSettle();
      expect(find.byType(ReceiverPanel), findsNothing);
      expectConnectHighlight(false);
      expect(buttonFocus().hasFocus, isFalse);
      inventory.replace(
        ReceiverInventory(
          receivers: [
            ReceiverSnapshot.fromJson(f.row()),
            ReceiverSnapshot.fromJson({
              ...f.row(),
              'receiver_id': 'airplay',
              'title': 'AirPlay',
              'kind': 'airplay',
              'password_required': true,
              'password_reveal_available': true,
            }),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expectPointerAtButton();
      expect(find.text('Bluetooth'), findsOneWidget);
      expect(find.text('AirPlay'), findsOneWidget);
      expect(find.text('Pair new'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pumpAndSettle();
      expect(find.text('room-secret'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, 'wide-airplay-password');
      await tester.tap(find.byIcon(Icons.expand_less));
      await tester.pumpAndSettle();
      expect(find.text('room-secret'), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // The same popup remains usable beside the compact rail with large text.
      tester.view.physicalSize = const Size(1024, 768);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pump();
      // Reduced motion reveals the whole panel in the first frame.
      expect(
        revealedRect().width,
        greaterThanOrEqualTo(tester.getSize(reveal).width),
      );
      await tester.pumpAndSettle();
      expectPointerAtButton();
      expect(find.text('Bluetooth'), findsOneWidget);
      expect(find.text('AirPlay'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, 'compact-connect-popup');
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      // Pointer dismissal and hovering the closed button leave it unselected.
      final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(900, 100));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(entry));
      await tester.pumpAndSettle();
      Tooltip.dismissAllToolTips();
      await tester.pumpAndSettle();
      expectConnectHighlight(false);
      expect(buttonFocus().hasFocus, isFalse);
      await capture(tester, 'compact-connect-closed-hover');
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expectConnectHighlight(true);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(ReceiverPanel), findsNothing);
      expectConnectHighlight(false);
      expect(buttonFocus().hasFocus, isFalse);

      inventory.replace(const ReceiverInventory());
      await tester.pumpAndSettle();
      expect(entry, findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
