import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../keyboard/keyboard_activation.dart';

/// Toggle switch control for settings, and the only switch they draw.
///
/// 42x24, accent-colored when on, white knob when on.
class SettingsToggle extends StatelessWidget {
  final bool value;

  /// Null leaves the taps to the row around the switch.
  final ValueChanged<bool>? onChanged;

  /// False dims the switch and ignores input: the setting can't change now.
  final bool enabled;

  const SettingsToggle({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final change = enabled ? onChanged : null;
    final activate = change == null ? null : () => change(!value);
    final toggle = GestureDetector(
      onTap: activate,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        width: 42,
        height: 24,
        decoration: BoxDecoration(
          color: value ? KalinkaColors.accent : KalinkaColors.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: value ? KalinkaColors.accent : KalinkaColors.borderDefault,
          ),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 220),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 16,
            height: 16,
            margin: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: value ? Colors.white : KalinkaColors.textSecondary,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
    // One tree whatever the state, so a switch that is briefly disabled while
    // its change saves keeps its focus and animates its knob.
    return KeyboardActivation(
      onActivate: activate,
      borderRadius: BorderRadius.circular(12),
      child: MouseRegion(
        cursor: activate == null ? MouseCursor.defer : SystemMouseCursors.click,
        child: Opacity(opacity: enabled ? 1 : 0.4, child: toggle),
      ),
    );
  }
}
