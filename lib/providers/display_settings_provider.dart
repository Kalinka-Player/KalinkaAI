import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/display_date_format.dart';
import 'connection_settings_provider.dart';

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

/// Idle behaviour inside full-screen Now Playing. The streamer's own screen
/// instead uses the return and hardware blanking timers in [DisplaySettings].
enum IdleAppearance { dim, blank }

typedef NowPlayingIdle = ({IdleAppearance appearance, int seconds});

class NowPlayingIdleNotifier extends Notifier<NowPlayingIdle> {
  static const appearanceKey = 'Kalinka.display.idleAppearance';
  static const secondsKey = 'Kalinka.display.idleSeconds';

  @override
  NowPlayingIdle build() {
    final prefs = ref.read(sharedPrefsProvider);
    return (
      appearance:
          IdleAppearance.values.asNameMap()[prefs.getString(appearanceKey)] ??
          IdleAppearance.dim,
      seconds: (prefs.getInt(secondsKey) ?? 120).clamp(
        0,
        DisplaySettings.maxSeconds,
      ),
    );
  }

  Future<void> setAppearance(IdleAppearance appearance) async {
    state = (appearance: appearance, seconds: state.seconds);
    await ref
        .read(sharedPrefsProvider)
        .setString(appearanceKey, appearance.name);
  }

  Future<void> setSeconds(int seconds) async {
    final value = seconds.clamp(0, DisplaySettings.maxSeconds);
    state = (appearance: state.appearance, seconds: value);
    await ref.read(sharedPrefsProvider).setInt(secondsKey, value);
  }
}

final nowPlayingIdleProvider =
    NotifierProvider<NowPlayingIdleNotifier, NowPlayingIdle>(
      NowPlayingIdleNotifier.new,
    );

class DisplayDateFormatNotifier extends Notifier<DisplayDateFormat> {
  static const preferenceKey = 'Kalinka.display.dateFormat';

  @override
  DisplayDateFormat build() {
    final name = ref.read(sharedPrefsProvider).getString(preferenceKey);
    return DisplayDateFormat.values.asNameMap()[name] ??
        DisplayDateFormat.dayMonth;
  }

  Future<void> set(DisplayDateFormat format) async {
    state = format;
    await ref.read(sharedPrefsProvider).setString(preferenceKey, format.name);
  }
}

final displayDateFormatProvider =
    NotifierProvider<DisplayDateFormatNotifier, DisplayDateFormat>(
      DisplayDateFormatNotifier.new,
    );

/// Null follows the platform's clock preference. flutter-pi has no platform
/// preference and defaults to a 12-hour clock until one is chosen.
class Use24HourClockNotifier extends Notifier<bool?> {
  static const preferenceKey = 'Kalinka.display.use24HourClock';

  @override
  bool? build() => ref.read(sharedPrefsProvider).getBool(preferenceKey);

  Future<void> set(bool? use24Hour) async {
    state = use24Hour;
    final prefs = ref.read(sharedPrefsProvider);
    if (use24Hour == null) {
      await prefs.remove(preferenceKey);
    } else {
      await prefs.setBool(preferenceKey, use24Hour);
    }
  }
}

final use24HourClockProvider = NotifierProvider<Use24HourClockNotifier, bool?>(
  Use24HourClockNotifier.new,
);

/// Applies to full-screen Now Playing on this device.
class KioskPixelShiftNotifier extends Notifier<bool> {
  static const preferenceKey = 'Kalinka.display.pixelShift';

  @override
  bool build() => ref.read(sharedPrefsProvider).getBool(preferenceKey) ?? true;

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

/// Keep a saved LED choice for the next output that supplies sample peaks.
MeterStyle? visibleMeterStyle(MeterStyle? chosen, List<MeterStyle> offered) {
  if (offered.contains(chosen)) return chosen;
  if (chosen == MeterStyle.ladder && offered.contains(MeterStyle.classic)) {
    return MeterStyle.classic;
  }
  return null;
}

/// What follows [showing] (null for the cover) among the [offered] styles:
/// the cover after the last.
MeterStyle? nextMeterStyle(MeterStyle? showing, List<MeterStyle> offered) {
  final visible = visibleMeterStyle(showing, offered);
  final at = visible == null ? -1 : offered.indexOf(visible);
  return at + 1 < offered.length ? offered[at + 1] : null;
}

final kioskMetersProvider = NotifierProvider<KioskMetersNotifier, MeterStyle?>(
  KioskMetersNotifier.new,
);
