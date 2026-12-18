import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/display_date_format.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/display_settings_provider.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/on_screen_keyboard_provider.dart';
import 'package:kalinka/utils/display_power_io.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'display defaults and edited timeouts survive a new provider container',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      ProviderContainer container() => ProviderContainer(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      );
      final first = container();
      addTearDown(first.dispose);
      expect(first.read(displaySettingsProvider).kioskSeconds, 30);
      expect(first.read(displaySettingsProvider).blankSeconds, 300);
      await first.read(displaySettingsProvider.notifier).setKioskSeconds(45);
      await first.read(displaySettingsProvider.notifier).setBlankSeconds(0);
      final next = container();
      addTearDown(next.dispose);
      expect(next.read(displaySettingsProvider).kioskSeconds, 45);
      expect(next.read(displaySettingsProvider).blankSeconds, 0);
    },
  );

  test('saved timeouts are bounded; only blanking accepts zero', () async {
    SharedPreferences.setMockInitialValues({
      DisplaySettingsNotifier.kioskKey: 0,
      DisplaySettingsNotifier.blankKey: -30,
    });
    final c = ProviderContainer(
      overrides: [
        sharedPrefsProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
      ],
    );
    addTearDown(c.dispose);
    expect(c.read(displaySettingsProvider).kioskSeconds, 1);
    expect(c.read(displaySettingsProvider).blankSeconds, 0);
    await c.read(displaySettingsProvider.notifier).setBlankSeconds(999999999);
    expect(
      c.read(displaySettingsProvider).blankSeconds,
      DisplaySettings.maxSeconds,
    );
  });

  test(
    'the clock follows the platform until a format is chosen and kept',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      ProviderContainer container() => ProviderContainer(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      );
      final first = container();
      addTearDown(first.dispose);
      expect(first.read(use24HourClockProvider), isNull);
      await first.read(use24HourClockProvider.notifier).set(true);
      expect(first.read(use24HourClockProvider), isTrue);
      expect(prefs.getBool(Use24HourClockNotifier.preferenceKey), isTrue);
      final next = container();
      addTearDown(next.dispose);
      expect(next.read(use24HourClockProvider), isTrue);
      await next.read(use24HourClockProvider.notifier).set(false);
      final last = container();
      addTearDown(last.dispose);
      expect(last.read(use24HourClockProvider), isFalse);
    },
  );

  test(
    'date and full-screen idle choices are local and survive a restart',
    () async {
      SharedPreferences.setMockInitialValues({
        DisplayDateFormatNotifier.preferenceKey: 'unrecognized',
        NowPlayingIdleNotifier.appearanceKey: 'unrecognized',
      });
      final prefs = await SharedPreferences.getInstance();
      ProviderContainer container() => ProviderContainer(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      );
      final first = container();
      addTearDown(first.dispose);
      expect(first.read(displayDateFormatProvider), DisplayDateFormat.dayMonth);
      expect(first.read(nowPlayingIdleProvider), (
        appearance: IdleAppearance.dim,
        seconds: 120,
      ));
      await first
          .read(displayDateFormatProvider.notifier)
          .set(DisplayDateFormat.iso);
      await first
          .read(nowPlayingIdleProvider.notifier)
          .setAppearance(IdleAppearance.blank);
      await first.read(nowPlayingIdleProvider.notifier).setSeconds(0);
      final next = container();
      addTearDown(next.dispose);
      expect(next.read(displayDateFormatProvider), DisplayDateFormat.iso);
      expect(next.read(nowPlayingIdleProvider), (
        appearance: IdleAppearance.blank,
        seconds: 0,
      ));
      expect(next.read(displaySettingsProvider).blankSeconds, 300);
    },
  );

  test(
    'clock and pixel shift apply everywhere, keyboard only on kiosk launches',
    () async {
      SharedPreferences.setMockInitialValues({
        Use24HourClockNotifier.preferenceKey: true,
        KioskPixelShiftNotifier.preferenceKey: false,
        OnScreenKeyboardNotifier.preferenceKey: true,
      });
      final prefs = await SharedPreferences.getInstance();
      ProviderContainer container({required bool kiosk}) => ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          kioskLaunchProvider.overrideWithValue(kiosk),
        ],
      );
      final elsewhere = container(kiosk: false);
      addTearDown(elsewhere.dispose);
      expect(elsewhere.read(use24HourClockProvider), isTrue);
      expect(elsewhere.read(kioskPixelShiftProvider), isFalse);
      expect(elsewhere.read(onScreenKeyboardProvider), isFalse);
      final kiosk = container(kiosk: true);
      addTearDown(kiosk.dispose);
      expect(kiosk.read(use24HourClockProvider), isTrue);
      expect(kiosk.read(kioskPixelShiftProvider), isFalse);
      expect(kiosk.read(onScreenKeyboardProvider), isTrue);
    },
  );

  group('backlight hardware adapter', () {
    late Directory directory;
    late File control;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp(
        'kalinka-display-test-',
      );
      control = File('${directory.path}/bl_power');
      await control.writeAsString('0\n');
    });
    tearDown(() => directory.delete(recursive: true));

    test('capability checks never change power; blank and wake write the ABI values', () async {
      final power = BacklightDisplayPower(control);
      expect(await power.available, isTrue);
      expect(await control.readAsString(), '0\n');
      expect(await power.setBlanked(true), isTrue);
      expect(await control.readAsString(), '4');
      expect(await power.setBlanked(false), isTrue);
      expect(await control.readAsString(), '0');
    });

    test('a wake queued during blanking always wins', () async {
      final power = BacklightDisplayPower(control);
      final off = power.setBlanked(true);
      final on = power.setBlanked(false);
      expect(await off, isTrue);
      expect(await on, isTrue);
      expect(await control.readAsString(), '0');
    });

    test('repeated blanking retains the original power value', () async {
      await control.writeAsString('1');
      final power = BacklightDisplayPower(control);
      await power.setBlanked(true);
      await power.setBlanked(true);
      await power.setBlanked(false);
      expect(await control.readAsString(), '1');
    });

    test('missing and invalid controls fall back without throwing', () async {
      final power = BacklightDisplayPower(control);
      await control.writeAsString('unsupported');
      expect(await power.available, isFalse);
      expect(await power.setBlanked(true), isFalse);
      await control.delete();
      expect(await power.available, isFalse);
      expect(await power.setBlanked(true), isFalse);
    });
  });
}
