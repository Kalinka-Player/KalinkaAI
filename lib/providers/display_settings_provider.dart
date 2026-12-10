import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_settings_provider.dart';
import 'kiosk_provider.dart';

class DisplaySettings {
  final int kioskSeconds;
  final int blankSeconds;

  const DisplaySettings({this.kioskSeconds = 30, this.blankSeconds = 300});

  static const maxSeconds = 86400;

  Duration get kioskTimeout => Duration(seconds: kioskSeconds);
  Duration get blankTimeout => Duration(seconds: blankSeconds);
}

/// Preferences for the display running this UI, independent of server config.
class DisplaySettingsNotifier extends Notifier<DisplaySettings> {
  static const kioskKey = 'Kalinka.display.kioskSeconds';
  static const blankKey = 'Kalinka.display.blankSeconds';

  @override
  DisplaySettings build() {
    final prefs = ref.read(sharedPrefsProvider);
    return DisplaySettings(
      kioskSeconds: (prefs.getInt(kioskKey) ?? 30).clamp(
        1,
        DisplaySettings.maxSeconds,
      ),
      blankSeconds: (prefs.getInt(blankKey) ?? 300).clamp(
        0,
        DisplaySettings.maxSeconds,
      ),
    );
  }

  Future<void> setKioskSeconds(int seconds) async {
    final value = seconds.clamp(1, DisplaySettings.maxSeconds);
    state = DisplaySettings(
      kioskSeconds: value,
      blankSeconds: state.blankSeconds,
    );
    await ref.read(sharedPrefsProvider).setInt(kioskKey, value);
  }

  Future<void> setBlankSeconds(int seconds) async {
    final value = seconds.clamp(0, DisplaySettings.maxSeconds);
    state = DisplaySettings(
      kioskSeconds: state.kioskSeconds,
      blankSeconds: value,
    );
    await ref.read(sharedPrefsProvider).setInt(blankKey, value);
  }
}

final displaySettingsProvider =
    NotifierProvider<DisplaySettingsNotifier, DisplaySettings>(
      DisplaySettingsNotifier.new,
    );

/// Whether this device shows 24-hour time: null until chosen, and on any run
/// but a kiosk launch; while null the platform's own preference applies.
///
/// flutter-pi reports no preference, so the platform alone would leave a
/// streamer's display on 12-hour time whatever its time zone.
class Use24HourClockNotifier extends Notifier<bool?> {
  static const preferenceKey = 'Kalinka.display.use24HourClock';

  @override
  bool? build() => ref.read(displayPreferencesAvailableProvider)
      ? ref.read(sharedPrefsProvider).getBool(preferenceKey)
      : null;

  Future<void> set(bool use24Hour) async {
    state = use24Hour;
    await ref.read(sharedPrefsProvider).setBool(preferenceKey, use24Hour);
  }
}

final use24HourClockProvider = NotifierProvider<Use24HourClockNotifier, bool?>(
  Use24HourClockNotifier.new,
);

/// Applies to Now Playing on this device, including manually opened kiosks;
/// on everywhere but a kiosk launch, where it can be switched off.
class KioskPixelShiftNotifier extends Notifier<bool> {
  static const preferenceKey = 'Kalinka.display.pixelShift';

  @override
  bool build() =>
      !ref.read(displayPreferencesAvailableProvider) ||
      (ref.read(sharedPrefsProvider).getBool(preferenceKey) ?? true);

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    await ref.read(sharedPrefsProvider).setBool(preferenceKey, enabled);
  }
}

final kioskPixelShiftProvider = NotifierProvider<KioskPixelShiftNotifier, bool>(
  KioskPixelShiftNotifier.new,
);

/// The meters this app draws, by the name its preference keeps, in the order
/// a tap steps through them.
enum MeterStyle {
  classic('Classic'),
  night('Night'),
  silver('Silver'),
  amber('Amber'),
  green('Green'),
  ladder('LED'),
  spectrum('Spectrum');

  final String label;
  const MeterStyle(this.label);

  /// Whether it draws the spectrum rather than the levels alone.
  bool get wantsSpectrum => this == spectrum;
}

/// What Now Playing shows on this device: the cover while null, else the
/// meters in that style.
class KioskMetersNotifier extends Notifier<MeterStyle?> {
  static const preferenceKey = 'Kalinka.display.meters';

  @override
  MeterStyle? build() => MeterStyle.values
      .asNameMap()[ref.read(sharedPrefsProvider).getString(preferenceKey)];

  Future<void> set(MeterStyle? style) async {
    state = style;
    final prefs = ref.read(sharedPrefsProvider);
    if (style == null) {
      await prefs.remove(preferenceKey);
    } else {
      await prefs.setString(preferenceKey, style.name);
    }
  }

  /// On from the cover to each of the [offered] styles in turn, then back to
  /// the cover.
  Future<void> next(List<MeterStyle> offered) =>
      set(nextMeterStyle(state, offered));
}

/// What follows [showing] (null for the cover) among the [offered] styles:
/// the cover after the last.
MeterStyle? nextMeterStyle(MeterStyle? showing, List<MeterStyle> offered) {
  final at = showing == null ? -1 : offered.indexOf(showing);
  return at + 1 < offered.length ? offered[at + 1] : null;
}

final kioskMetersProvider = NotifierProvider<KioskMetersNotifier, MeterStyle?>(
  KioskMetersNotifier.new,
);
