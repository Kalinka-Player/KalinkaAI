import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/shell_nav_provider.dart';
import '../theme/app_theme.dart';
import 'tap_highlight.dart';

/// Opens Settings for streamer and plugin updates beside the connection control.
class SettingsUpdatesButton extends ConsumerWidget {
  static const size = 48.0;

  final String description;
  const SettingsUpdatesButton({super.key, required this.description});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hint = '$description. Open Settings';
    return SizedBox.square(
      dimension: size,
      child: Tooltip(
        message: hint,
        excludeFromSemantics: true,
        child: IconButton(
          style: kalinkaIconButtonStyle,
          onPressed: () =>
              ref.read(musicSourcesSettingsRequestProvider.notifier).open(),
          icon: Icon(
            Icons.system_update_alt,
            size: 24,
            color: KalinkaColors.accent,
            semanticLabel: hint,
          ),
        ),
      ),
    );
  }
}
