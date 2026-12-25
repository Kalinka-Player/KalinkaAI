import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/kiosk_screen.dart';
import 'screens/network_setup_screen.dart';
import 'screens/music_player_screen.dart';
import 'theme/app_theme.dart';
import 'providers/box_control_provider.dart';
import 'providers/connection_settings_provider.dart';
import 'providers/kiosk_provider.dart';
import 'providers/onboarding_provider.dart';
import 'providers/renderer_host_provider.dart';
import 'providers/media_notification_provider.dart';
import 'providers/network_setup_api.dart';
import 'providers/pinned_server.dart';
import 'providers/saved_servers.dart';
import 'providers/update_preview.dart';
import 'utils/local_platform.dart';
import 'widgets/clock_format_host.dart';
import 'widgets/kalinka_toast_overlay.dart';
import 'widgets/foreground_volume_overlay.dart';
import 'widgets/receiver_approval.dart';
import 'widgets/kiosk/local_kiosk_host.dart';
import 'utils/flutter_pi_keyboard.dart';
import 'widgets/keyboard/focus_follows_keys.dart';
import 'widgets/keyboard/on_screen_keyboard_host.dart';

bool get networkActivation =>
    kIsWeb && Uri.base.queryParameters['setup'] == 'network';

void main() async {
  if (environmentValue('KALINKA_LOCAL_DISPLAY') == 'true') {
    FlutterPiBinding();
  } else {
    WidgetsFlutterBinding.ensureInitialized();
  }
  showFocusOnlyForKeys();

  // Android 15+ always draws behind the system bars; do the same on 10–14
  // so every version gets one layout.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
      ),
    );
  }

  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'IBM Plex Sans',
      'IBM Plex Mono',
    ], await rootBundle.loadString('assets/fonts/OFL-IBMPlex.txt'));
    yield LicenseEntryWithLineBreaks([
      'Playfair Display',
    ], await rootBundle.loadString('assets/fonts/OFL-PlayfairDisplay.txt'));
    yield LicenseEntryWithLineBreaks([
      'Material Design Icons',
      'Material Symbols',
    ], await rootBundle.loadString('assets/fonts/LICENSE-KalinkaIcons.txt'));
    yield LicenseEntryWithLineBreaks([
      'Meter faces',
    ], await rootBundle.loadString('assets/meters/CREDITS.txt'));
  });

  final prefs = await SharedPreferences.getInstance();

  // Tied to one server — the web app to the one serving it, the display on
  // the server's own screen to its host: seed the connection and mark
  // first-run done, there is nothing to discover. That does not skip setup:
  // MusicPlayerScreen still runs the wizard, minus discovery, when the
  // server reports itself unconfigured.
  final server = networkActivation ? null : pinnedServer();
  if (server != null) {
    await prefs.setString(ConnectionSettingsNotifier.sharedPrefName, 'Kalinka');
    await prefs.setString(
      ConnectionSettingsNotifier.sharedPrefHost,
      server.host,
    );
    await prefs.setInt(ConnectionSettingsNotifier.sharedPrefPort, server.port);
    await prefs.setString(
      ConnectionSettingsNotifier.sharedPrefScheme,
      server.scheme,
    );
    await prefs.setBool(OnboardingStatusNotifier.sharedPrefOobeComplete, true);
  }

  runApp(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        ...updatePreviewOverrides(),
      ],
      child: const KalinkaApp(),
    ),
  );
}

class KalinkaApp extends ConsumerWidget {
  const KalinkaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (networkActivation) {
      final base = Uri.base;
      final endpoint = base.replace(
        port: base.host == hotspotAddress ? base.port : 8001,
        path: '/',
        query: null,
        fragment: null,
      );
      return MaterialApp(
        title: 'Kalinka setup',
        theme: AppTheme.dark(),
        debugShowCheckedModeBanner: false,
        builder: (_, child) => OnScreenKeyboardHost(child: child!),
        home: NetworkSetupScreen(endpoint: endpoint),
      );
    }
    ref.watch(rendererHostProvider);
    ref.watch(mediaNotificationProvider);
    ref.watch(rememberServerIdentityProvider);
    ref.watch(rememberUsedServerProvider);
    final localDisplay = ref.watch(localDisplayKioskProvider);
    return MaterialApp(
      title: 'Kalinka',
      theme: AppTheme.dark(),
      debugShowCheckedModeBanner: false,
      builder: (_, child) {
        final app = OnScreenKeyboardHost(
          child: ForegroundVolumeOverlay(
            child: KalinkaToastHost(child: child!),
          ),
        );
        return ClockFormatHost(
          child: localDisplay ? LocalKioskHost(child: app) : app,
        );
      },
      home: const ReceiverApprovalHost(child: _Home()),
    );
  }
}

/// The kiosk display, once there is a server to show — until then the full
/// app, which runs the setup wizard and hands over when it finishes.
class _Home extends ConsumerWidget {
  const _Home();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kiosk =
        !ref.watch(localDisplayKioskProvider) &&
        ref.watch(kioskActiveProvider) &&
        ref.watch(onboardingStatusProvider.select((s) => s.oobeComplete)) &&
        ref.watch(connectionSettingsProvider.select((s) => s.isSet));
    return kiosk ? const KioskScreen() : const MusicPlayerScreen();
  }
}
