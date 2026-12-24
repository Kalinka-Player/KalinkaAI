// Finishing setup pins the output the review shows before Kalinka restarts,
// so playback stays on it rather than on whichever renderer reconnects first.

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart' show RendererInfo;
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/onboarding_provider.dart';
import 'package:kalinka/providers/renderer_host_provider.dart';
import 'package:kalinka/providers/renderer_provider.dart';
import 'package:kalinka/providers/restart_provider.dart';
import 'package:kalinka/providers/settings_provider.dart';
import 'package:kalinka/renderer/renderer_identity.dart';
import 'package:kalinka/screens/onboarding_screen.dart';

import 'support/soundcard_fakes.dart';

const _local = RendererInfo(
  rendererId: 'r-local',
  friendlyName: 'Living room',
  status: 'connected',
  active: true,
);

const _other = RendererInfo(
  rendererId: 'r-rpi4',
  friendlyName: 'RPi4 renderer',
  status: 'connected',
);

/// The list as the wizard last read it; a pin reads it again from [_Server].
class _Outputs extends RendererListNotifier {
  _Outputs(this.shown);

  final RendererListState shown;

  @override
  RendererListState build() => shown;

  @override
  Future<void> refresh() async {
    final rows = await ref.read(kalinkaProxyProvider).listRenderers();
    state = RendererListState(renderers: rows, loaded: true);
  }
}

class _Server extends FakeProxy {
  _Server(super.renderers, this.calls);

  final List<String> calls;

  /// Thrown by the next pin or unpin when set, with [afterRefusal] listed
  /// from then on.
  Object? refusal;
  List<RendererInfo> afterRefusal = const [];

  final volumeTargets = <String>[];

  @override
  Future<void> setActiveRenderer(
    String? rendererId, {
    String? rendererName,
  }) async {
    calls.add(rendererId == null ? 'unpin' : 'pin $rendererId');
    if (refusal case final refusal?) {
      this.refusal = null;
      renderers = afterRefusal;
      throw refusal;
    }
    renderers = [
      for (final r in renderers)
        r.copyWith(
          active: rendererId == null ? r.active : r.rendererId == rendererId,
          selected: r.rendererId == rendererId,
        ),
    ];
  }

  @override
  Future<void> setRendererVolumeControl(
    String rendererId,
    String? module,
  ) async => volumeTargets.add(rendererId);
}

class _Restart extends RestartNotifier {
  _Restart(this.calls, {this.fails = false, this.waits = false});

  final List<String> calls;
  final bool fails;

  /// Still waiting for the server when the user dismisses.
  final bool waits;

  @override
  RestartState build() => const RestartState();

  @override
  Future<void> executeRestart() async {
    calls.add('restart');
    state = waits
        ? const RestartState(isRestarting: true)
        : fails
        ? const RestartState(
            isRestarting: true,
            error: 'Server did not come back after restart.',
          )
        : const RestartState(isRestarting: true, isDone: true);
  }
}

/// Opens the wizard on its review step and taps Start. [ownId] is the
/// renderer this app hosts, as on web.
Future<void> _start(
  WidgetTester tester, {
  required RendererListState shown,
  required _Server server,
  String? ownId,
  bool restartFails = false,
  bool restartWaits = false,
}) async {
  final prefs = await boxPrefs({
    OobeResumeNotifier.sharedPref: jsonEncode({
      'name': 'Kalinka',
      'scheme': 'http',
      'host': 'kalinka.local',
      'port': 8000,
      'step': 7,
      'version': 2,
    }),
  });
  final container = ProviderContainer(
    overrides: [
      ...soundcardOverrides(prefs, box: FakeBox(), proxy: server),
      rendererListProvider.overrideWith(() => _Outputs(shown)),
      rendererIdentityProvider.overrideWith(
        (ref) => ownId == null
            ? Completer<RendererIdentity>().future
            : Future.value(
                RendererIdentity(
                  rendererId: ownId,
                  instanceId: 'instance',
                  friendlyName: 'Firefox on Linux',
                  softwareVersion: '1.0.0',
                  os: 'web',
                ),
              ),
      ),
      restartProvider.overrideWith(
        () => _Restart(server.calls, fails: restartFails, waits: restartWaits),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(settingsProvider.notifier).loadConfig();
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(navigatorKey: navigator, home: const SizedBox()),
    ),
  );
  unawaited(
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const OnboardingScreen(startAtSetup: true),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.text('Almost there'), findsOne);

  await tester.ensureVisible(find.text('Start listening'));
  await tester.tap(find.text('Start listening'));
  // The overlay spins until a failed restart is dismissed.
  await tester.pump();
  await tester.pump();
}

/// Starts setup and lets it finish: the restart overlay closes itself, and
/// the wizard with it.
Future<void> _finishSetup(
  WidgetTester tester, {
  required RendererListState shown,
  required _Server server,
  String? ownId,
}) async {
  await _start(tester, shown: shown, server: server, ownId: ownId);
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
  expect(find.byType(OnboardingScreen), findsNothing);
}

/// Starts setup with a restart that fails, and dismisses the overlay.
Future<void> _failSetup(
  WidgetTester tester, {
  required RendererListState shown,
  required _Server server,
}) async {
  await _start(tester, shown: shown, server: server, restartFails: true);
  await tester.tap(find.text('Dismiss'));
  await tester.pumpAndSettle();
  expect(find.text('Almost there'), findsOne);
}

void main() {
  testWidgets('pins the output it showed, then restarts', (tester) async {
    final calls = <String>[];
    final server = _Server([_local, _other], calls);

    await _finishSetup(
      tester,
      shown: const RendererListState(renderers: [_local, _other], loaded: true),
      server: server,
    );

    expect(calls, ['pin r-local', 'restart']);
    expect(server.volumeTargets, ['r-local']);
  });

  testWidgets('leaves an output that is pinned already alone', (tester) async {
    final calls = <String>[];
    final pinned = _local.copyWith(selected: true);
    final server = _Server([pinned, _other], calls);

    await _finishSetup(
      tester,
      shown: RendererListState(renderers: [pinned, _other], loaded: true),
      server: server,
    );

    expect(calls, ['restart']);
    expect(server.volumeTargets, ['r-local']);
  });

  for (final (what, shown, ownId) in [
    (
      'a server without renderers',
      const RendererListState(supported: false),
      null,
    ),
    (
      'no output playing',
      const RendererListState(renderers: [_other], loaded: true),
      null,
    ),
    (
      'an output that dropped',
      RendererListState(
        renderers: [
          const RendererInfo(
            rendererId: 'r-local',
            friendlyName: 'Living room',
            status: 'offline',
            active: true,
          ),
        ],
        loaded: true,
      ),
      null,
    ),
    (
      'the browser setup runs in',
      const RendererListState(renderers: [_local, _other], loaded: true),
      'r-local',
    ),
  ]) {
    testWidgets('pins nothing for $what, and still restarts', (tester) async {
      final calls = <String>[];
      // What playback uses once the server is back, for the volume attach.
      final server = _Server([_other.copyWith(active: true)], calls);

      await _finishSetup(tester, shown: shown, server: server, ownId: ownId);

      expect(calls, ['restart']);
    });
  }

  testWidgets('restarts anyway when the pin is refused, and hands volume to '
      'the output it showed', (tester) async {
    final calls = <String>[];
    final server = _Server([_local, _other], calls)
      ..refusal = const RendererSwitchException('Couldn’t switch output')
      ..afterRefusal = [_other.copyWith(active: true)];

    await _finishSetup(
      tester,
      shown: const RendererListState(renderers: [_local, _other], loaded: true),
      server: server,
    );

    expect(calls, ['pin r-local', 'restart']);
    expect(server.volumeTargets, ['r-local']);
  });

  testWidgets('unpins the output again when the restart fails', (tester) async {
    final calls = <String>[];
    final server = _Server([_local, _other], calls);

    await _failSetup(
      tester,
      shown: const RendererListState(renderers: [_local, _other], loaded: true),
      server: server,
    );

    expect(calls, ['pin r-local', 'restart', 'unpin']);
    expect(server.renderers.where((r) => r.selected), isEmpty);
    expect(server.volumeTargets, isEmpty);
  });

  testWidgets('unpins a pin that landed but timed out when the restart '
      'fails', (tester) async {
    final calls = <String>[];
    final server = _Server([_local, _other], calls)
      ..refusal = TimeoutException('pin')
      ..afterRefusal = [_local.copyWith(selected: true), _other];

    await _failSetup(
      tester,
      shown: const RendererListState(renderers: [_local, _other], loaded: true),
      server: server,
    );

    expect(calls, ['pin r-local', 'restart', 'unpin']);
    expect(server.renderers.where((r) => r.selected), isEmpty);
  });

  testWidgets('tries the unpin again when it failed and the next restart '
      'fails too', (tester) async {
    final calls = <String>[];
    final server = _Server([_local, _other], calls);

    await _start(
      tester,
      shown: const RendererListState(renderers: [_local, _other], loaded: true),
      server: server,
      restartFails: true,
    );
    server
      ..refusal = TimeoutException('unpin')
      ..afterRefusal = server.renderers;
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Start listening'));
    await tester.tap(find.text('Start listening'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();

    expect(calls, ['pin r-local', 'restart', 'unpin', 'restart', 'unpin']);
    expect(server.renderers.where((r) => r.selected), isEmpty);
  });

  testWidgets('keeps the pin when the user leaves while the server '
      'restarts', (tester) async {
    final calls = <String>[];
    final server = _Server([_local, _other], calls);

    await _start(
      tester,
      shown: const RendererListState(renderers: [_local, _other], loaded: true),
      server: server,
      restartWaits: true,
    );
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();

    expect(calls, ['pin r-local', 'restart']);
    expect(server.renderers.where((r) => r.selected).map((r) => r.rendererId), [
      'r-local',
    ]);
  });

  testWidgets('sends no unpin for a pin the server refused when the restart '
      'fails', (tester) async {
    final calls = <String>[];
    final server = _Server([_local, _other], calls)
      ..refusal = const RendererSwitchException('Couldn’t switch output')
      ..afterRefusal = [_local, _other];

    await _failSetup(
      tester,
      shown: const RendererListState(renderers: [_local, _other], loaded: true),
      server: server,
    );

    expect(calls, ['pin r-local', 'restart']);
  });

  testWidgets('keeps the output the user picked after an unpin failed', (
    tester,
  ) async {
    final calls = <String>[];
    final server = _Server([_local, _other], calls);

    await _start(
      tester,
      shown: const RendererListState(renderers: [_local, _other], loaded: true),
      server: server,
      restartFails: true,
    );
    server
      ..refusal = TimeoutException('unpin')
      ..afterRefusal = server.renderers;
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();

    // What a tap on Audio output does.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(OnboardingScreen)),
    );
    await container.read(rendererListProvider.notifier).select('r-rpi4');
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Start listening'));
    await tester.tap(find.text('Start listening'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();

    expect(calls, ['pin r-local', 'restart', 'unpin', 'pin r-rpi4', 'restart']);
    expect(server.renderers.where((r) => r.selected).map((r) => r.rendererId), [
      'r-rpi4',
    ]);
  });

  testWidgets('keeps a pin the user made when the restart fails', (
    tester,
  ) async {
    final calls = <String>[];
    final pinned = _local.copyWith(selected: true);
    final server = _Server([pinned, _other], calls);

    await _failSetup(
      tester,
      shown: RendererListState(renderers: [pinned, _other], loaded: true),
      server: server,
    );

    expect(calls, ['restart']);
  });
}
