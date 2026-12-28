import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/data_model.dart';
import '../../providers/app_state_provider.dart';
import '../../providers/connection_settings_provider.dart';
import '../../providers/connection_state_provider.dart';
import '../../providers/display_power_provider.dart';
import '../../providers/display_settings_provider.dart';
import '../../providers/kiosk_provider.dart';
import '../../providers/onboarding_provider.dart';
import '../../providers/toast_provider.dart';
import '../../screens/kiosk_screen.dart';
import '../../utils/display_power.dart';
import 'kiosk_display_layout.dart';
import 'kiosk_media_keys.dart';

typedef _DisplayState = ({bool enabled, bool kiosk, bool waiting});

final _playbackPreventsBlankingProvider = Provider<bool>((ref) {
  // While the server is away its last state is stale.
  if (ref.watch(connectionStateProvider.select((s) => s.isInterrupted))) {
    return false;
  }
  final playback = ref.watch(playerStateProvider.select((s) => s.state));
  return playback != PlayerStateType.paused &&
      playback != PlayerStateType.stopped;
});

final _displayStateProvider = Provider<_DisplayState>((ref) {
  final state = ref.watch(kioskProvider);
  final ready =
      ref.watch(onboardingStatusProvider.select((s) => s.oobeComplete)) &&
      ref.watch(connectionSettingsProvider.select((s) => s.isSet));
  final enabled = ready && state.lock == KioskLock.server;
  return (
    enabled: enabled,
    kiosk: enabled && state.active,
    waiting: enabled && !state.active,
  );
});

/// The server's display returns to the music, then blanks after local inactivity.
/// Lives above the app Navigator so dialogs, sheets and settings count as use
/// and are covered by the display without losing their state or pending edits.
class LocalKioskHost extends ConsumerStatefulWidget {
  final Widget child;

  const LocalKioskHost({super.key, required this.child});

  @override
  ConsumerState<LocalKioskHost> createState() => _LocalKioskHostState();
}

class _LocalKioskHostState extends ConsumerState<LocalKioskHost> {
  final _browsing = FocusScopeNode(debugLabel: 'Kiosk browsing');
  final _display = FocusScopeNode(debugLabel: 'Kiosk display');
  FocusNode? _browsingControl;
  FocusNode? _displayControl;
  Timer? _idleTimer;
  Timer? _blankTimer;
  late final DisplayPower _power;
  late final _mediaKeys = KioskMediaKeys(ref);
  final _pointers = <int>{};
  final _wakeKeys = <PhysicalKeyboardKey>{};
  bool _blanked = false;
  bool _consumeWakeGesture = false;

  @override
  void initState() {
    super.initState();
    _power = ref.read(displayPowerProvider);
    ref.listenManual(_displayStateProvider, (previous, next) {
      if (!next.enabled) _mediaKeys.cancelSeek();
      // Entering kiosk is not activity: its time comes out of the same
      // blanking countdown, rather than starting another five minutes.
      if (previous?.enabled != next.enabled ||
          (next.waiting && previous?.waiting != true)) {
        _wake();
        _recordActivity();
      } else {
        _scheduleKioskReturn();
      }
      if (previous?.kiosk == next.kiosk) return;
      if (next.kiosk) _rememberFocus();
      if (next.waiting) {
        _displayControl = null;
        _restoreVisibleFocus();
      }
    });
    ref.listenManual(displaySettingsProvider, (_, _) {
      _wake();
      _recordActivity();
    });
    ref.listenManual(_playbackPreventsBlankingProvider, (_, preventsBlanking) {
      if (preventsBlanking) _wake();
      // A pause gets a fresh blanking interval. Playback never changes the
      // separate deadline for returning from Home to the kiosk.
      _armBlankTimer();
    });
    FocusManager.instance.addEarlyKeyEventHandler(_onKeyEvent);
    FocusManager.instance.addLateKeyEventHandler(_onUnhandledBack);
    _recordActivity();
  }

  void _rememberFocus() {
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || focused is FocusScopeNode) return;
    if (focused.ancestors.contains(_browsing)) {
      _browsingControl = focused;
    } else if (focused.ancestors.contains(_display)) {
      _displayControl = focused;
    }
  }

  void _restoreVisibleFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _blanked) return;
      final state = ref.read(_displayStateProvider);
      if (!state.enabled) return;
      // The idle timer may have opened Now Playing while the screen was black.
      final scope = state.kiosk ? _display : _browsing;
      final previous = state.kiosk ? _displayControl : _browsingControl;
      bool available(FocusNode? node) =>
          node != null &&
          node is! FocusScopeNode &&
          node.context?.mounted == true &&
          node.ancestors.contains(scope) &&
          node.canRequestFocus &&
          ModalRoute.isCurrentOf(node.context!) == true;

      if (available(FocusManager.instance.primaryFocus)) return;
      if (available(previous)) {
        previous!.requestFocus();
        return;
      }
      final controls = scope.traversalDescendants.where(available);
      if (controls.isNotEmpty) {
        ReadingOrderTraversalPolicy()
            .sortDescendants(controls, scope)
            .first
            .requestFocus();
      }
    });
  }

  void _scheduleKioskReturn() {
    _idleTimer?.cancel();
    if (!ref.read(_displayStateProvider).waiting || _pointers.isNotEmpty) {
      return;
    }
    _idleTimer = Timer(ref.read(displaySettingsProvider).kioskTimeout, () {
      ref.read(kioskProvider.notifier).enter();
    });
  }

  void _recordActivity() {
    _scheduleKioskReturn();
    _armBlankTimer();
  }

  void _armBlankTimer() {
    _blankTimer?.cancel();
    final timeout = ref.read(displaySettingsProvider).blankTimeout;
    if (!ref.read(_displayStateProvider).enabled ||
        _pointers.isNotEmpty ||
        _blanked ||
        timeout == Duration.zero ||
        ref.read(_playbackPreventsBlankingProvider)) {
      return;
    }
    _blankTimer = Timer(timeout, () {
      _rememberFocus();
      setState(() => _blanked = true);
      unawaited(_power.setBlanked(true));
    });
  }

  void _wake() {
    if (!_blanked) return;
    setState(() => _blanked = false);
    unawaited(_power.setBlanked(false));
    _restoreVisibleFocus();
  }

  // Dedicated transport is independent of focus. A navigation key that wakes
  // the screen must not also type into or activate a hidden control.
  KeyEventResult _onKeyEvent(KeyEvent event) {
    if (event.synthesized) return KeyEventResult.ignored;
    final enabled = ref.read(_displayStateProvider).enabled;
    if (enabled &&
        event is KeyRepeatEvent &&
        (event.logicalKey == LogicalKeyboardKey.escape ||
            event.logicalKey == LogicalKeyboardKey.enter)) {
      return KeyEventResult.handled;
    }
    if (enabled && _mediaKeys.handle(event)) {
      if (event is KeyDownEvent) {
        _wake();
        _recordActivity();
      }
      return KeyEventResult.handled;
    }
    if (_blanked || _wakeKeys.contains(event.physicalKey)) {
      if (event is KeyUpEvent) {
        _wakeKeys.remove(event.physicalKey);
      } else {
        _wakeKeys.add(event.physicalKey);
      }
      _wake();
      _recordActivity();
      return KeyEventResult.handled;
    }
    _recordActivity();
    return KeyEventResult.ignored;
  }

  // Editors, popup routes and the on-screen keyboard get Escape first.
  KeyEventResult _onUnhandledBack(KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.escape ||
        event is! KeyDownEvent ||
        event.synthesized ||
        !ref.read(_displayStateProvider).waiting) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus?.context;
    final navigator = focus == null ? null : Navigator.maybeOf(focus);
    if (navigator == null) return KeyEventResult.ignored;
    unawaited(navigator.maybePop());
    return KeyEventResult.handled;
  }

  void _pointerDown(PointerEvent event) {
    _pointers.add(event.pointer);
    if (_blanked) _consumeWakeGesture = true;
    _wake();
    _recordActivity();
  }

  void _pointerUp(PointerEvent event) {
    _pointers.remove(event.pointer);
    if (_consumeWakeGesture && _pointers.isEmpty) {
      setState(() => _consumeWakeGesture = false);
    }
    _recordActivity();
  }

  void _pointerActivity(PointerEvent event) {
    _wake();
    _recordActivity();
  }

  @override
  void dispose() {
    _mediaKeys.cancelSeek();
    _idleTimer?.cancel();
    _blankTimer?.cancel();
    FocusManager.instance.removeEarlyKeyEventHandler(_onKeyEvent);
    FocusManager.instance.removeLateKeyEventHandler(_onUnhandledBack);
    unawaited(_power.setBlanked(false));
    _browsing.dispose();
    _display.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final kiosk = ref.watch(_displayStateProvider).kiosk;
    final display = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _pointerDown,
      onPointerUp: _pointerUp,
      onPointerCancel: _pointerUp,
      onPointerMove: _pointerActivity,
      onPointerHover: _pointerActivity,
      onPointerSignal: _pointerActivity,
      onPointerPanZoomStart: _pointerDown,
      onPointerPanZoomUpdate: _pointerActivity,
      onPointerPanZoomEnd: _pointerUp,
      // Switch in one frame: no full-screen clipping, scaling or offscreen
      // texture during a transition on the server's display.
      child: IgnorePointer(
        ignoring: _consumeWakeGesture,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: kiosk || _blanked,
              child: TickerMode(
                enabled: !kiosk && !_blanked,
                child: ExcludeFocus(
                  excluding: kiosk || _blanked,
                  child: FocusScope(node: _browsing, child: widget.child),
                ),
              ),
            ),
            if (kiosk)
              // A separate route gives the display its own Back and focus
              // scope, independent of the app's open dialogs.
              Offstage(
                offstage: _blanked,
                child: TickerMode(
                  enabled: !_blanked,
                  child: ExcludeFocus(
                    excluding: _blanked,
                    child: FocusScope(
                      node: _display,
                      child: HeroControllerScope.none(
                        child: Navigator(
                          onGenerateRoute: (_) => MaterialPageRoute<void>(
                            // The app and its toast host are offstage. Keep
                            // the display's feedback separate from Home.
                            builder: (_) => ProviderScope(
                              overrides: [
                                toastProvider.overrideWith(ToastNotifier.new),
                              ],
                              child: const KioskScreen(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_blanked)
              Positioned.fill(
                child: Semantics(
                  label: 'Display asleep. Touch or press a button to wake.',
                  child: const MouseRegion(
                    cursor: SystemMouseCursors.none,
                    child: ColoredBox(
                      key: ValueKey('display-blanked'),
                      color: Colors.black,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return KioskDisplayLayout(
      diagonalInches: ref.watch(kioskDisplayDiagonalInchesProvider),
      child: display,
    );
  }
}
