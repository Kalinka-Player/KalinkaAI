import 'dart:async' show Completer, Timer;
import 'dart:io' show HttpRequest, HttpServer, WebSocket, WebSocketTransformer;

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:dio/dio.dart' show DioException, RequestOptions;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kalinka/data_model/data_model.dart' show ModulesAndDevices;
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/discovery_provider.dart';
import 'package:kalinka/providers/discovery_types.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/monotonic_clock_provider.dart';
import 'package:kalinka/providers/playback_time_provider.dart';
import 'package:kalinka/providers/server_endpoints.dart';
import 'package:kalinka/providers/server_failover.dart';
import 'package:kalinka/providers/websocket_provider.dart';
import 'package:kalinka/providers/wire_event_provider.dart'
    show playQueueEventBusProvider;

/// Regression coverage for issue #21: after a background→resume where the event
/// socket silently died, a successful HTTP reachability probe must NOT by
/// itself report the app as `connected`. Only the play-queue WebSocket actually
/// opening (and being replayed) may do that — otherwise the UI shows a green
/// "connected" indicator over an empty, never-repopulated queue.

/// Fake proxy exposing only [listModules]; its result is controlled per-test.
class _FakeApi implements KalinkaPlayerProxy {
  _FakeApi({this.shouldSucceed = true});

  bool shouldSucceed;
  Completer<void>? reply;
  int listModulesCalls = 0;

  @override
  Future<ModulesAndDevices> listModules() async {
    listModulesCalls++;
    await reply?.future;
    if (!shouldSucceed) {
      throw DioException(
        requestOptions: RequestOptions(path: '/server/modules'),
      );
    }
    return ModulesAndDevices(inputModules: const [], devices: const []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Lifecycle starting at `resumed` so the reconnect path runs without a real
/// AppLifecycleListener (which would need a full widget binding).
class _ResumedLifecycle extends AppLifecycleNotifier {
  @override
  AppLifecycleState build() => AppLifecycleState.resumed;

  void set(AppLifecycleState next) => state = next;
}

/// mDNS that announces [found] two seconds into each scan.
class _Browse extends DiscoveryNotifier {
  _Browse([this.found = const []]);

  final List<DiscoveredServer> found;
  int scans = 0;

  @override
  DiscoveryState build() => const DiscoveryState();

  @override
  Future<void> startScan() async {
    scans++;
    state = const DiscoveryState(isScanning: true);
    Timer(const Duration(seconds: 2), () {
      if (ref.mounted) state = DiscoveryState(servers: found);
    });
  }

  @override
  Future<void> stopScan() async {}

  @override
  Future<void> rescan() => startScan();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> makeContainer(_FakeApi api) async {
    SharedPreferences.setMockInitialValues({
      'Kalinka.host': 'localhost',
      'Kalinka.port': 8080,
      'Kalinka.name': 'Test',
    });
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        kalinkaProxyProvider.overrideWithValue(api),
        appLifecycleProvider.overrideWith(_ResumedLifecycle.new),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test(
    'a successful HTTP probe alone does not report connected (issue #21)',
    () async {
      final api = _FakeApi(shouldSucceed: true);
      final container = await makeContainer(api);

      final notifier = container.read(connectionStateProvider.notifier);
      final epochBefore = container.read(retryEpochProvider);

      notifier.startReconnecting();
      expect(
        container.read(connectionStateProvider),
        ConnectionStatus.reconnecting,
      );

      notifier.retryNow();
      await pumpEventQueue();

      // The probe reached the server (so the socket rebuild is triggered)...
      expect(api.listModulesCalls, greaterThan(0));
      expect(container.read(retryEpochProvider), greaterThan(epochBefore));

      // ...but connectivity is still owned by the (absent) event socket, so we
      // stay reconnecting rather than falsely flipping to connected.
      expect(
        container.read(connectionStateProvider),
        ConnectionStatus.reconnecting,
      );
    },
  );

  test('a failed HTTP probe does not report connected', () async {
    final api = _FakeApi(shouldSucceed: false);
    final container = await makeContainer(api);

    final notifier = container.read(connectionStateProvider.notifier);
    notifier.startReconnecting();
    notifier.retryNow();
    await pumpEventQueue();

    expect(
      container.read(connectionStateProvider),
      isNot(ConnectionStatus.connected),
    );
  });

  group('escalation to offline (issue #67)', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'Kalinka.host': 'localhost',
        'Kalinka.port': 8080,
        'Kalinka.name': 'Test',
      });
      prefs = await SharedPreferences.getInstance();
    });

    // Drive elapsed retry time separately from wall-clock timestamps.
    ProviderContainer fakeClockContainer(
      FakeAsync async,
      _FakeApi api, {
      required bool kiosk,
      DateTime Function()? wallClock,
    }) {
      final start = DateTime(2026, 10, 3);
      final stopwatch = async.getClock(start).stopwatch()..start();
      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          kalinkaProxyProvider.overrideWithValue(api),
          appLifecycleProvider.overrideWith(_ResumedLifecycle.new),
          kioskLaunchProvider.overrideWithValue(kiosk),
          monotonicClockProvider.overrideWithValue(stopwatch),
          connectionStateProvider.overrideWith(
            () => ConnectionStateNotifier(
              now: wallClock ?? () => start.add(async.elapsed),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('the display keeps probing until the server answers', () {
      fakeAsync((async) {
        final api = _FakeApi(shouldSucceed: false);
        final container = fakeClockContainer(async, api, kiosk: true);
        final epochBefore = container.read(retryEpochProvider);

        container.read(connectionStateProvider.notifier).startReconnecting();
        async.elapse(const Duration(seconds: 60));

        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.reconnecting,
        );
        final calls = api.listModulesCalls;
        expect(calls, greaterThanOrEqualTo(12));
        async.elapse(const Duration(seconds: 10));
        expect(api.listModulesCalls, greaterThan(calls));
        expect(container.read(retryEpochProvider), epochBefore);

        api.shouldSucceed = true;
        async.elapse(const Duration(seconds: 5));
        expect(container.read(retryEpochProvider), greaterThan(epochBefore));
      });
    });

    test('off the display, failures past 30s go offline and stop probing', () {
      fakeAsync((async) {
        final api = _FakeApi(shouldSucceed: false);
        final container = fakeClockContainer(async, api, kiosk: false);

        container.read(connectionStateProvider.notifier).startReconnecting();
        async.elapse(const Duration(seconds: 35));

        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.offline,
        );
        final calls = api.listModulesCalls;
        async.elapse(const Duration(seconds: 30));
        expect(api.listModulesCalls, calls);
      });
    });

    test('opening the display while offline starts probing again', () {
      fakeAsync((async) {
        final api = _FakeApi(shouldSucceed: false);
        final container = fakeClockContainer(async, api, kiosk: false);

        container.read(connectionStateProvider.notifier).startReconnecting();
        async.elapse(const Duration(seconds: 35));
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.offline,
        );
        final calls = api.listModulesCalls;

        container.read(kioskProvider.notifier).enter();
        async.flushMicrotasks();

        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.reconnecting,
        );
        expect(api.listModulesCalls, calls + 1);

        async.elapse(const Duration(seconds: 60));
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.reconnecting,
        );
        expect(api.listModulesCalls, greaterThan(calls + 1));
      });
    });

    for (final shift in [const Duration(hours: 1), const Duration(hours: -1)]) {
      test('a ${shift.inHours}h wall-clock jump preserves the 30s window', () {
        fakeAsync((async) {
          var adjustment = Duration.zero;
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(
            async,
            api,
            kiosk: false,
            wallClock: () => DateTime(2026).add(async.elapsed).add(adjustment),
          );
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.startReconnecting();
          async.elapse(const Duration(seconds: 5));

          adjustment = shift;
          async.elapse(const Duration(seconds: 20));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );
          expect(notifier.escalationReached, isFalse);

          async.elapse(const Duration(seconds: 5));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.offline,
          );
          expect(notifier.escalationReached, isTrue);
        });
      });
    }

    for (final disconnect in [false, true]) {
      test(
        'a late failed probe leaves ${disconnect ? 'a disconnect' : 'a new connection attempt'} alone',
        () {
          fakeAsync((async) {
            final api = _FakeApi(shouldSucceed: false)
              ..reply = Completer<void>();
            final container = fakeClockContainer(async, api, kiosk: false);
            final notifier = container.read(connectionStateProvider.notifier);
            notifier.startReconnecting();
            async.elapse(const Duration(seconds: 35));
            expect(api.listModulesCalls, 1);

            if (disconnect) {
              notifier.disconnected();
            } else {
              notifier.connecting();
            }
            api.reply!.complete();
            async.flushMicrotasks();
            expect(
              container.read(connectionStateProvider),
              disconnect ? ConnectionStatus.none : ConnectionStatus.connecting,
            );
            async.elapse(const Duration(seconds: 10));
            expect(api.listModulesCalls, 1);
          });
        },
      );
    }

    test('a new outage gets a fresh 30s window after connecting', () {
      fakeAsync((async) {
        final api = _FakeApi(shouldSucceed: false);
        final container = fakeClockContainer(async, api, kiosk: false);
        final notifier = container.read(connectionStateProvider.notifier);
        notifier.startReconnecting();
        async.elapse(const Duration(seconds: 25));

        notifier.connected();
        expect(notifier.escalationReached, isFalse);
        async.elapse(const Duration(seconds: 60));
        notifier.startReconnecting();
        async.elapse(const Duration(seconds: 25));
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.reconnecting,
        );
        expect(notifier.escalationReached, isFalse);

        async.elapse(const Duration(seconds: 5));
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.offline,
        );
      });
    });

    test('resume still counts suspend time when the monotonic clock stops', () {
      fakeAsync((async) {
        var suspendedFor = Duration.zero;
        final api = _FakeApi();
        final container = fakeClockContainer(
          async,
          api,
          kiosk: false,
          wallClock: () => DateTime(2026).add(async.elapsed).add(suspendedFor),
        );
        final lifecycle =
            container.read(appLifecycleProvider.notifier) as _ResumedLifecycle;
        container.read(connectionStateProvider.notifier).connected();
        final epoch = container.read(retryEpochProvider);

        lifecycle.set(AppLifecycleState.paused);
        suspendedFor = const Duration(seconds: 30);
        lifecycle.set(AppLifecycleState.resumed);
        expect(container.read(retryEpochProvider), epoch + 1);
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.connected,
        );
      });
    });

    test('opening the display in the background waits for resume', () {
      fakeAsync((async) {
        final api = _FakeApi(shouldSucceed: false);
        final container = fakeClockContainer(async, api, kiosk: false);
        final lifecycle =
            container.read(appLifecycleProvider.notifier) as _ResumedLifecycle;

        container.read(connectionStateProvider.notifier).startReconnecting();
        async.elapse(const Duration(seconds: 35));
        final timers = async.periodicTimerCount;
        final calls = api.listModulesCalls;

        lifecycle.set(AppLifecycleState.paused);
        container.read(kioskProvider.notifier).enter();
        async.elapse(const Duration(seconds: 30));
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.reconnecting,
        );
        expect(async.periodicTimerCount, timers);
        expect(api.listModulesCalls, calls);

        lifecycle.set(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(async.periodicTimerCount, timers + 1);
        expect(api.listModulesCalls, calls + 1);
      });
    });

    test('a slow probe is not joined by another every tick', () {
      fakeAsync((async) {
        final api = _FakeApi(shouldSucceed: false)..reply = Completer<void>();
        final container = fakeClockContainer(async, api, kiosk: true);

        container.read(connectionStateProvider.notifier).startReconnecting();
        async.elapse(const Duration(seconds: 30));
        expect(api.listModulesCalls, 1);

        api.reply!.complete();
        async.elapse(const Duration(seconds: 5));
        expect(api.listModulesCalls, 2);
      });
    });

    group('while the server picker is open (#181)', () {
      test('nothing probes or rebuilds the socket until it closes', () {
        fakeAsync((async) {
          final api = _FakeApi();
          final container = fakeClockContainer(async, api, kiosk: false);
          final lifecycle = container.read(
            appLifecycleProvider.notifier,
          ) as _ResumedLifecycle;
          final notifier = container.read(connectionStateProvider.notifier);
          final epoch = container.read(retryEpochProvider);
          final timers = async.periodicTimerCount;

          final pause = notifier.pauseReconnect();
          notifier.startReconnecting();
          async.elapse(const Duration(seconds: 20));
          lifecycle.set(AppLifecycleState.paused);
          lifecycle.set(AppLifecycleState.resumed);
          async.elapse(const Duration(seconds: 20));

          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );
          expect(api.listModulesCalls, 0);
          expect(container.read(retryEpochProvider), epoch);
          expect(async.periodicTimerCount, timers);

          pause.release();
          async.flushMicrotasks();
          expect(api.listModulesCalls, 1);
          expect(container.read(retryEpochProvider), epoch + 1);
          expect(async.periodicTimerCount, timers + 1);
          async.elapse(const Duration(seconds: 5));
          expect(api.listModulesCalls, 2);
        });
      });

      test('closing it brings an offline server back to reconnecting', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(async, api, kiosk: false);
          final lifecycle = container.read(
            appLifecycleProvider.notifier,
          ) as _ResumedLifecycle;
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.startReconnecting();
          async.elapse(const Duration(seconds: 35));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.offline,
          );
          final calls = api.listModulesCalls;

          final pause = notifier.pauseReconnect();
          lifecycle.set(AppLifecycleState.paused);
          lifecycle.set(AppLifecycleState.resumed);
          async.elapse(const Duration(seconds: 30));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.offline,
          );
          expect(api.listModulesCalls, calls);

          pause.release();
          async.flushMicrotasks();
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );
          expect(api.listModulesCalls, calls + 1);
          async.elapse(const Duration(seconds: 5));
          expect(api.listModulesCalls, calls + 2);
        });
      });

      test('time spent in it does not count towards going offline', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.startReconnecting();
          async.elapse(const Duration(seconds: 10));

          final pause = notifier.pauseReconnect();
          async.elapse(const Duration(seconds: 60));
          pause.release();
          async.elapse(const Duration(seconds: 25));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );

          async.elapse(const Duration(seconds: 10));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.offline,
          );
        });
      });

      test('a probe sent before it opened does not rebuild the socket', () {
        fakeAsync((async) {
          final api = _FakeApi()..reply = Completer<void>();
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          final epoch = container.read(retryEpochProvider);
          notifier.startReconnecting();
          async.elapse(const Duration(seconds: 5));
          expect(api.listModulesCalls, 1);

          notifier.pauseReconnect();
          api.reply!.complete();
          async.flushMicrotasks();

          expect(container.read(retryEpochProvider), epoch);
        });
      });

      test('a probe sent before it opened failing does not go offline', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false)..reply = Completer<void>();
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.startReconnecting();
          async.elapse(const Duration(seconds: 35));
          expect(api.listModulesCalls, 1);

          final pause = notifier.pauseReconnect();
          api.reply!.complete();
          async.flushMicrotasks();
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );

          pause.release();
          async.flushMicrotasks();
          expect(api.listModulesCalls, 2);
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );
        });
      });

      test('closing it in the background waits for the app to return', () {
        fakeAsync((async) {
          final api = _FakeApi();
          final container = fakeClockContainer(async, api, kiosk: false);
          final lifecycle = container.read(
            appLifecycleProvider.notifier,
          ) as _ResumedLifecycle;
          final notifier = container.read(connectionStateProvider.notifier);
          final timers = async.periodicTimerCount;
          notifier.startReconnecting();
          final pause = notifier.pauseReconnect();
          lifecycle.set(AppLifecycleState.paused);

          pause.release();
          async.elapse(const Duration(seconds: 20));
          expect(api.listModulesCalls, 0);
          expect(async.periodicTimerCount, timers);

          lifecycle.set(AppLifecycleState.resumed);
          async.flushMicrotasks();
          expect(api.listModulesCalls, 1);
          async.elapse(const Duration(seconds: 5));
          expect(api.listModulesCalls, 2);
        });
      });

      test('closing it does not send a second probe beside a waiting one', () {
        fakeAsync((async) {
          final api = _FakeApi()..reply = Completer<void>();
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          final epoch = container.read(retryEpochProvider);
          notifier.startReconnecting();
          async.elapse(const Duration(seconds: 5));
          notifier.pauseReconnect().release();
          async.flushMicrotasks();
          expect(api.listModulesCalls, 1);

          api.reply!.complete();
          async.flushMicrotasks();
          expect(container.read(retryEpochProvider), epoch + 1);
        });
      });

      test('a retry asked for meanwhile runs once it closes', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.startReconnecting();
          async.elapse(const Duration(seconds: 35));
          notifier.markEscalationDismissed();
          final calls = api.listModulesCalls;
          final timers = async.periodicTimerCount;

          final pause = notifier.pauseReconnect();
          notifier.retryNow();
          async.elapse(const Duration(seconds: 10));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.offline,
          );
          expect(api.listModulesCalls, calls);
          expect(async.periodicTimerCount, timers);

          pause.release();
          async.flushMicrotasks();
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );
          expect(api.listModulesCalls, calls + 1);
          expect(notifier.escalationDismissed, isFalse);
          async.elapse(const Duration(seconds: 5));
          expect(api.listModulesCalls, calls + 2);
        });
      });

      test('closing it without a retry keeps the card dismissed', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.startReconnecting();
          async.elapse(const Duration(seconds: 35));
          notifier.markEscalationDismissed();

          notifier.pauseReconnect().release();
          async.flushMicrotasks();
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );
          expect(notifier.escalationDismissed, isTrue);
        });
      });

      test('the display opening meanwhile leaves offline until it closes', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.startReconnecting();
          async.elapse(const Duration(seconds: 35));
          final calls = api.listModulesCalls;

          final pause = notifier.pauseReconnect();
          container.read(kioskProvider.notifier).enter();
          async.elapse(const Duration(seconds: 10));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.offline,
          );
          expect(api.listModulesCalls, calls);

          pause.release();
          async.elapse(const Duration(seconds: 60));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );
          expect(api.listModulesCalls, greaterThan(calls + 10));
        });
      });

      test('it holds until every hold is released, each once', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          final first = notifier.pauseReconnect();
          final second = notifier.pauseReconnect();
          notifier.startReconnecting();

          first.release();
          first.release();
          async.elapse(const Duration(seconds: 10));
          expect(api.listModulesCalls, 0);

          second.release();
          async.flushMicrotasks();
          expect(api.listModulesCalls, 1);
        });
      });
    });

    group('after the box is powered off (#162)', () {
      for (final dropFirst in [false, true]) {
        test(
          'goes offline at once and stays there${dropFirst ? ' when the socket closed first' : ''}',
          () {
            fakeAsync((async) {
              final api = _FakeApi(shouldSucceed: false);
              final container = fakeClockContainer(async, api, kiosk: false);
              final notifier = container.read(connectionStateProvider.notifier);
              notifier.connected();
              if (dropFirst) notifier.startReconnecting();

              notifier.poweredOff();
              expect(
                container.read(connectionStateProvider),
                ConnectionStatus.offline,
              );
              expect(notifier.boxPoweredOff, isTrue);
              expect(notifier.escalationReached, isTrue);
              expect(async.periodicTimerCount, 0);

              // The box's socket closing as it shuts down.
              notifier.startReconnecting();
              async.elapse(const Duration(seconds: 60));
              expect(
                container.read(connectionStateProvider),
                ConnectionStatus.offline,
              );
              expect(notifier.escalationReached, isTrue);
              expect(api.listModulesCalls, 0);
            });
          },
        );
      }

      test('the display keeps probing until the box is back', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(async, api, kiosk: true);
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.connected();
          notifier.startReconnecting();

          notifier.poweredOff();
          async.elapse(const Duration(seconds: 60));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );
          expect(notifier.boxPoweredOff, isFalse);
          expect(api.listModulesCalls, greaterThanOrEqualTo(12));
        });
      });

      test('Retry gives the box a fresh 30s window', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.connected();
          notifier.poweredOff();
          notifier.markEscalationDismissed();
          async.elapse(const Duration(seconds: 10));

          notifier.retryNow();
          async.flushMicrotasks();
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );
          expect(notifier.boxPoweredOff, isFalse);
          expect(notifier.escalationReached, isFalse);
          expect(notifier.escalationDismissed, isFalse);
          expect(api.listModulesCalls, 1);

          async.elapse(const Duration(seconds: 25));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );
          expect(notifier.escalationReached, isFalse);
          async.elapse(const Duration(seconds: 5));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.offline,
          );
          expect(notifier.boxPoweredOff, isFalse);
        });
      });

      for (final exit in ['connected', 'connecting', 'disconnected']) {
        test('$exit clears it, so a later outage is not taken for it', () {
          fakeAsync((async) {
            final api = _FakeApi(shouldSucceed: false);
            final container = fakeClockContainer(async, api, kiosk: false);
            final notifier = container.read(connectionStateProvider.notifier);
            notifier.connected();
            notifier.poweredOff();

            switch (exit) {
              case 'connected':
                notifier.connected();
              case 'connecting':
                notifier.connecting();
              default:
                notifier.disconnected();
            }
            expect(notifier.boxPoweredOff, isFalse);
            expect(notifier.escalationReached, isFalse);

            notifier.startReconnecting();
            expect(notifier.escalationReached, isFalse);
            async.elapse(const Duration(seconds: 25));
            expect(
              container.read(connectionStateProvider),
              ConnectionStatus.reconnecting,
            );
          });
        });
      }

      for (final on in [false, true]) {
        test(
          'coming back to the app asks the box once${on ? ', and reconnects to it once on' : ''}',
          () {
            fakeAsync((async) {
              final api = _FakeApi(shouldSucceed: on);
              final container = fakeClockContainer(async, api, kiosk: false);
              final lifecycle = container.read(
                appLifecycleProvider.notifier,
              ) as _ResumedLifecycle;
              final notifier = container.read(connectionStateProvider.notifier);
              final epoch = container.read(retryEpochProvider);
              notifier.connected();
              notifier.poweredOff();

              lifecycle.set(AppLifecycleState.paused);
              async.elapse(const Duration(minutes: 5));
              lifecycle.set(AppLifecycleState.resumed);
              async.flushMicrotasks();
              expect(api.listModulesCalls, 1);

              if (on) {
                expect(
                  container.read(connectionStateProvider),
                  ConnectionStatus.reconnecting,
                );
                expect(notifier.boxPoweredOff, isFalse);
                expect(notifier.escalationReached, isFalse);
                expect(container.read(retryEpochProvider), epoch + 1);
                expect(async.periodicTimerCount, 1);
              } else {
                async.elapse(const Duration(seconds: 60));
                expect(
                  container.read(connectionStateProvider),
                  ConnectionStatus.offline,
                );
                expect(notifier.boxPoweredOff, isTrue);
                expect(notifier.escalationReached, isTrue);
                expect(api.listModulesCalls, 1);
                expect(container.read(retryEpochProvider), epoch);
              }
            });
          },
        );
      }

      test('closing the picker asks the box once and keeps it off', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.connected();
          notifier.poweredOff();

          notifier.pauseReconnect().release();
          async.elapse(const Duration(seconds: 60));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.offline,
          );
          expect(notifier.boxPoweredOff, isTrue);
          expect(api.listModulesCalls, 1);
        });
      });

      test('a Retry asked in the picker reconnects once it closes', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.connected();
          notifier.poweredOff();

          final pause = notifier.pauseReconnect();
          notifier.retryNow();
          pause.release();
          async.flushMicrotasks();
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.reconnecting,
          );
          expect(notifier.boxPoweredOff, isFalse);
          async.elapse(const Duration(seconds: 5));
          expect(api.listModulesCalls, 2);
        });
      });

      test('a Retry while the box is asked is not undone by its answer', () {
        fakeAsync((async) {
          final api = _FakeApi()..reply = Completer<void>();
          final container = fakeClockContainer(async, api, kiosk: false);
          final lifecycle = container.read(
            appLifecycleProvider.notifier,
          ) as _ResumedLifecycle;
          final notifier = container.read(connectionStateProvider.notifier);
          final epoch = container.read(retryEpochProvider);
          notifier.connected();
          notifier.poweredOff();
          lifecycle.set(AppLifecycleState.paused);
          lifecycle.set(AppLifecycleState.resumed);
          expect(api.listModulesCalls, 1);

          notifier.retryNow();
          api.reply!.complete();
          async.flushMicrotasks();
          // Only the Retry's own probe rebuilds the socket.
          expect(container.read(retryEpochProvider), epoch + 1);
          expect(async.periodicTimerCount, 1);
        });
      });

      test('powering off once already offline still tells listeners', () {
        fakeAsync((async) {
          final api = _FakeApi(shouldSucceed: false);
          final container = fakeClockContainer(async, api, kiosk: false);
          final notifier = container.read(connectionStateProvider.notifier);
          notifier.startReconnecting();
          async.elapse(const Duration(seconds: 35));
          expect(
            container.read(connectionStateProvider),
            ConnectionStatus.offline,
          );
          final seen = <ConnectionStatus>[];
          container.listen(
            connectionStateProvider,
            (_, next) => seen.add(next),
          );

          notifier.poweredOff();
          expect(seen, [ConnectionStatus.offline]);
          expect(notifier.boxPoweredOff, isTrue);
        });
      });
    });
  });

  group('following the server to another address (#158)', () {
    const cable = '192.168.50.103';
    const wifi = '192.168.50.104';
    const lease = '192.168.50.120';

    /// What the server at each host says it is; a host left out does not
    /// answer.
    late Map<String, String?> ids;
    late Map<String, _FakeApi> servers;
    late List<String> asked;
    late _Browse browse;
    Completer<void>? answers;

    setUp(() {
      ids = {};
      servers = {
        cable: _FakeApi(shouldSucceed: false),
        wifi: _FakeApi(),
        lease: _FakeApi(),
      };
      asked = [];
      browse = _Browse();
      answers = null;
    });

    Future<SharedPreferences> connectedAt(
      String host, {
      String? id = 'core-1',
      List<String> saved = const [],
    }) async {
      SharedPreferences.setMockInitialValues({
        'Kalinka.host': host,
        'Kalinka.port': 8000,
        'Kalinka.name': 'Living room',
        'Kalinka.serverIdAt.$host:8000': ?id,
      });
      final prefs = await SharedPreferences.getInstance();
      if (id != null && saved.isNotEmpty) {
        ServerEndpointStore(prefs).remember(id, [
          for (final h in saved) (scheme: 'http', host: h, port: 8000),
        ]);
      }
      return prefs;
    }

    ProviderContainer following(
      FakeAsync async,
      SharedPreferences prefs, {
      bool kiosk = false,
    }) {
      final start = DateTime(2026, 10, 24, 19, 22, 31);
      final stopwatch = async.getClock(start).stopwatch()..start();
      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          kalinkaProxyProvider.overrideWith(
            (ref) => servers[ref.watch(connectionSettingsProvider).host]!,
          ),
          appLifecycleProvider.overrideWith(_ResumedLifecycle.new),
          kioskLaunchProvider.overrideWithValue(kiosk),
          monotonicClockProvider.overrideWithValue(stopwatch),
          connectionStateProvider.overrideWith(
            () => ConnectionStateNotifier(now: () => start.add(async.elapsed)),
          ),
          serverIdProbeProvider.overrideWithValue((address) async {
            asked.add(address.host);
            await answers?.future;
            if (!ids.containsKey(address.host)) {
              throw DioException(
                requestOptions: RequestOptions(path: '/renderer/sessions'),
              );
            }
            return ids[address.host];
          }),
          discoveryProvider.overrideWith(() => browse),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('moves to a saved address answering as the same server', () async {
      final prefs = await connectedAt(cable, saved: [cable, wifi]);
      ids = {wifi: 'core-1'};
      fakeAsync((async) {
        final container = following(async, prefs);
        final notifier = container.read(connectionStateProvider.notifier);
        final epoch = container.read(retryEpochProvider);
        notifier.startReconnecting();

        async.elapse(const Duration(seconds: 14));
        expect(container.read(connectionSettingsProvider).host, cable);
        expect(asked, isEmpty);

        // The third failed probe.
        async.elapse(const Duration(seconds: 1));
        expect(asked, [wifi]);
        final settings = container.read(connectionSettingsProvider);
        expect(settings.host, wifi);
        expect(settings.name, 'Living room');
        expect(prefs.getString('Kalinka.host'), wifi);
        expect(prefs.getString('Kalinka.serverIdAt.$wifi:8000'), 'core-1');

        async.elapse(const Duration(seconds: 5));
        expect(servers[cable]!.listModulesCalls, 3);
        expect(servers[wifi]!.listModulesCalls, 1);
        expect(container.read(retryEpochProvider), epoch + 1);
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.reconnecting,
        );

        // The queue socket opening there.
        notifier.connected();
        async.elapse(const Duration(seconds: 30));
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.connected,
        );
        expect(notifier.escalationReached, isFalse);
      });
    });

    for (final other in ['core-2', null]) {
      test(
        'never moves to an address answering as ${other ?? 'a server without an id'}',
        () async {
          final prefs = await connectedAt(cable, saved: [cable, wifi]);
          ids = {wifi: other};
          fakeAsync((async) {
            final container = following(async, prefs);
            container
                .read(connectionStateProvider.notifier)
                .startReconnecting();
            async.elapse(const Duration(seconds: 32));

            // After the 3rd and 6th failed probe; offline once the second
            // search ends, not at the next probe.
            expect(asked, [wifi, wifi]);
            expect(container.read(connectionSettingsProvider).host, cable);
            expect(prefs.getString('Kalinka.host'), cable);
            expect(servers[wifi]!.listModulesCalls, 0);
            expect(
              container.read(connectionStateProvider),
              ConnectionStatus.offline,
            );
          });
        },
      );
    }

    test('moves to a new address the server announces', () async {
      final prefs = await connectedAt(cable);
      browse = _Browse([
        const DiscoveredServer(
          name: 'Kitchen',
          host: '192.168.50.130',
          port: 8000,
          serverId: 'core-2',
        ),
        const DiscoveredServer(
          name: 'Living room',
          host: lease,
          port: 8000,
          serverId: 'core-1',
          endpoints: [ServerEndpoint(host: lease, port: 8000, latencyMs: 3)],
        ),
      ]);
      ids = {lease: 'core-1', '192.168.50.130': 'core-2'};
      fakeAsync((async) {
        final container = following(async, prefs);
        container.read(connectionStateProvider.notifier).startReconnecting();

        async.elapse(const Duration(seconds: 15));
        expect(browse.scans, 1);
        expect(container.read(connectionSettingsProvider).host, cable);

        async.elapse(const Duration(seconds: 2));
        expect(asked, [lease]);
        expect(container.read(connectionSettingsProvider).host, lease);
        expect(prefs.getString('Kalinka.host'), lease);
        expect(
          ServerEndpointStore(prefs).endpointsOf('core-1').first.host,
          lease,
        );

        async.elapse(const Duration(seconds: 3));
        expect(servers[lease]!.listModulesCalls, 1);
      });
    });

    test('joins a browse already running rather than restarting it', () async {
      final prefs = await connectedAt(cable);
      browse = _Browse([
        const DiscoveredServer(
          name: 'Living room',
          host: lease,
          port: 8000,
          serverId: 'core-1',
        ),
      ]);
      ids = {lease: 'core-1'};
      fakeAsync((async) {
        final container = following(async, prefs);
        container.read(connectionStateProvider.notifier).startReconnecting();

        // Another screen browses a second before the third failed probe.
        async.elapse(const Duration(seconds: 14));
        container.read(discoveryProvider.notifier).startScan();
        async.elapse(const Duration(seconds: 1));
        expect(browse.scans, 1);
        expect(container.read(discoveryProvider).isScanning, isTrue);

        async.elapse(const Duration(seconds: 1));
        expect(browse.scans, 1);
        expect(asked, [lease]);
        expect(container.read(connectionSettingsProvider).host, lease);
      });
    });

    test('a server without an id reconnects as it always has', () async {
      final prefs = await connectedAt(cable, id: null);
      ids = {wifi: 'core-1'};
      fakeAsync((async) {
        final container = following(async, prefs);
        container.read(connectionStateProvider.notifier).startReconnecting();
        async.elapse(const Duration(seconds: 35));

        expect(asked, isEmpty);
        expect(browse.scans, 0);
        expect(container.read(connectionSettingsProvider).host, cable);
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.offline,
        );
      });
    });

    test('the server recorded at the address is not followed once a server '
        'without an id answered there', () async {
      final prefs = await connectedAt(cable, saved: [cable, wifi]);
      ServerEndpointStore(prefs)
          .unidentifiedAt((scheme: 'http', host: cable, port: 8000));
      ids = {wifi: 'core-1'};
      fakeAsync((async) {
        final container = following(async, prefs);
        container.read(connectionStateProvider.notifier).startReconnecting();
        async.elapse(const Duration(seconds: 35));

        expect(asked, isEmpty);
        expect(browse.scans, 0);
        expect(container.read(connectionSettingsProvider).host, cable);
        expect(prefs.getString('Kalinka.serverIdAt.$cable:8000'), 'core-1');
      });
    });

    test('an answer while the picker is open is not followed', () async {
      final prefs = await connectedAt(cable, saved: [cable, wifi]);
      ids = {wifi: 'core-1'};
      fakeAsync((async) {
        answers = Completer<void>();
        final container = following(async, prefs);
        final notifier = container.read(connectionStateProvider.notifier);
        notifier.startReconnecting();
        async.elapse(const Duration(seconds: 15));
        expect(asked, [wifi]);

        final pause = notifier.pauseReconnect();
        answers!.complete();
        async.elapse(const Duration(seconds: 1));
        expect(container.read(connectionSettingsProvider).host, cable);

        pause.release();
        async.flushMicrotasks();
        expect(container.read(connectionSettingsProvider).host, cable);

        // Looked for again once three more probes fail.
        async.elapse(const Duration(seconds: 9));
        expect(container.read(connectionSettingsProvider).host, cable);
        async.elapse(const Duration(seconds: 1));
        expect(asked, [wifi, wifi]);
        expect(container.read(connectionSettingsProvider).host, wifi);
      });
    });

    test(
      'an answer for the address picked again meanwhile is not followed',
      () async {
        final prefs = await connectedAt(cable, saved: [cable, wifi]);
        ids = {wifi: 'core-1'};
        fakeAsync((async) {
          answers = Completer<void>();
          final container = following(async, prefs);
          container.read(connectionStateProvider.notifier).startReconnecting();
          async.elapse(const Duration(seconds: 15));
          expect(asked, [wifi]);

          container.read(connectionSettingsProvider.notifier)
            ..setDeviceEphemeral('Kitchen', lease, 8000)
            ..setDeviceEphemeral('Living room', cable, 8000);
          answers!.complete();
          async.elapse(const Duration(seconds: 1));
          expect(container.read(connectionSettingsProvider).host, cable);
        });
      },
    );

    test('a session-only connection moves without saving it', () async {
      final prefs = await connectedAt(cable, saved: [cable, wifi]);
      ids = {wifi: 'core-1'};
      fakeAsync((async) {
        final container = following(async, prefs);
        container
            .read(connectionSettingsProvider.notifier)
            .setDeviceEphemeral('Setup', cable, 8000);
        container.read(connectionStateProvider.notifier).startReconnecting();
        async.elapse(const Duration(seconds: 15));

        expect(container.read(connectionSettingsProvider).host, wifi);
        expect(prefs.getString('Kalinka.host'), cable);
      });
    });

    test('the display looks for its server less and less often', () async {
      final prefs = await connectedAt(cable, saved: [cable, wifi]);
      fakeAsync((async) {
        final container = following(async, prefs, kiosk: true);
        container.read(connectionStateProvider.notifier).startReconnecting();

        async.elapse(const Duration(seconds: 100));
        // After the 3rd, 6th and 12th failed probe.
        expect(browse.scans, 3);
        expect(asked, [wifi, wifi, wifi]);
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.reconnecting,
        );
      });
    });

    test(
      'the display looks for its server at least every five minutes',
      () async {
        final prefs = await connectedAt(cable, saved: [cable, wifi]);
        fakeAsync((async) {
          final container = following(async, prefs, kiosk: true);
          container.read(connectionStateProvider.notifier).startReconnecting();

          // The 96th failed probe, eight minutes in.
          async.elapse(const Duration(minutes: 8, seconds: 1));
          expect(browse.scans, 6);
          async.elapse(const Duration(minutes: 5));
          expect(browse.scans, 7);
          async.elapse(const Duration(minutes: 5));
          expect(browse.scans, 8);
        });
      },
    );

    test('going offline waits for a search under way', () async {
      final prefs = await connectedAt(cable, saved: [cable, wifi]);
      ids = {wifi: 'core-1'};
      fakeAsync((async) {
        final container = following(async, prefs);
        final notifier = container.read(connectionStateProvider.notifier);
        notifier.startReconnecting();

        // The third probe hangs until 24s, so the search outlasts the window.
        async.elapse(const Duration(seconds: 12));
        final hang = servers[cable]!.reply = Completer<void>();
        answers = Completer<void>();
        async.elapse(const Duration(seconds: 12));
        hang.complete();
        async.flushMicrotasks();
        expect(asked, [wifi]);

        async.elapse(const Duration(seconds: 6));
        expect(notifier.escalationReached, isTrue);
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.reconnecting,
        );

        answers!.complete();
        async.elapse(Duration.zero);
        expect(container.read(connectionSettingsProvider).host, wifi);
        expect(notifier.escalationReached, isFalse);

        // The new address gets a window of its own.
        servers[wifi]!.shouldSucceed = false;
        async.elapse(const Duration(seconds: 5));
        expect(servers[wifi]!.listModulesCalls, 1);
        expect(
          container.read(connectionStateProvider),
          ConnectionStatus.reconnecting,
        );
      });
    });
  });

  // Issue #21, second failure mode (Copilot review): the play-queue socket is
  // the single source of truth for `connected`. An auxiliary socket (e.g.
  // /device/ws, opened lazily on first now-playing) accepting a connection must
  // NOT flip the global state to `connected`, or the app shows a green
  // indicator over a queue the device socket never carries.
  group('only the queue socket owns the connected state', () {
    late HttpServer server;
    final open = <WebSocket>[];

    setUp(() async {
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((HttpRequest req) async {
        if (WebSocketTransformer.isUpgradeRequest(req)) {
          open.add(
            await WebSocketTransformer.upgrade(req),
          ); // accept, stay open
        } else {
          req.response.statusCode = 404;
          await req.response.close();
        }
      });
    });

    tearDown(() async {
      for (final ws in open) {
        await ws.close();
      }
      await server.close(force: true);
    });

    Future<ProviderContainer> connectedContainer() async {
      SharedPreferences.setMockInitialValues({
        'Kalinka.host': '127.0.0.1',
        'Kalinka.port': server.port,
        'Kalinka.name': 'Test',
      });
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          appLifecycleProvider.overrideWith(_ResumedLifecycle.new),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('device socket connecting does not report connected', () async {
      final container = await connectedContainer();

      await container.read(deviceWebSocketProvider.future);
      await pumpEventQueue();

      expect(
        container.read(connectionStateProvider),
        isNot(ConnectionStatus.connected),
      );
    });

    test('queue socket connecting does report connected', () async {
      final container = await connectedContainer();

      await container.read(queueWebSocketProvider.future);
      await pumpEventQueue();

      expect(
        container.read(connectionStateProvider),
        ConnectionStatus.connected,
      );
    });

    // A box still accepts sockets for a moment after it accepts a power-off.
    test('a queue socket opening across a power-off leaves it off', () async {
      final container = await connectedContainer();
      final notifier = container.read(connectionStateProvider.notifier);

      final socket = container.read(queueWebSocketProvider.future);
      notifier.poweredOff();
      await socket;
      await pumpEventQueue();

      expect(container.read(connectionStateProvider), ConnectionStatus.offline);
      expect(notifier.boxPoweredOff, isTrue);
    });

    // A resume after a long background replaces a live socket. Its stream
    // ending is not a drop, which would flash `reconnecting` on every return.
    test('replacing a healthy queue socket stays connected', () async {
      final container = await connectedContainer();
      container.listen(playQueueEventBusProvider, (_, _) {});
      await container.read(queueWebSocketProvider.future);
      await pumpEventQueue();
      final seen = <ConnectionStatus>[];
      container.listen(connectionStateProvider, (_, next) => seen.add(next));

      container.read(retryEpochProvider.notifier).increment();
      // Rebuilt by the scheduler, as on resume, then the old socket's close
      // handshake finishes.
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(seen, isNot(contains(ConnectionStatus.reconnecting)));
      expect(
        container.read(connectionStateProvider),
        ConnectionStatus.connected,
      );
    });
  });
}
