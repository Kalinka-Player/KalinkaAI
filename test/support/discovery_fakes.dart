import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/discovery_provider.dart';
import 'package:kalinka/providers/discovery_types.dart';
import 'package:kalinka/widgets/discovery_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Discovery that never scans and finds nothing.
class NothingFound extends DiscoveryNotifier {
  @override
  DiscoveryState build() => const DiscoveryState();

  @override
  Future<void> startScan() async {}

  @override
  Future<void> stopScan() async {}

  @override
  Future<void> rescan() async {}
}

/// The servers page, faded in, with nothing saved and nothing found on the
/// network.
Future<void> pumpEmptyDiscovery(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        discoveryProvider.overrideWith(NothingFound.new),
      ],
      child: MaterialApp(
        home: Scaffold(body: DiscoveryScreen(onClose: () {})),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
}
