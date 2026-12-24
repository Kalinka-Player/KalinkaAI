import 'package:material_ui/material_ui.dart';

import '../kalinka_button.dart';

/// The name or section title stays on the left. At large text sizes the
/// action can use its own line while keeping the same right edge.
class SettingsRenameRow extends StatelessWidget {
  const SettingsRenameRow({
    super.key,
    required this.child,
    required this.onRename,
    required this.tooltip,
    this.buttonKey,
    this.crossAxisAlignment = CrossAxisAlignment.center,
  });

  final Widget child;
  final VoidCallback? onRename;
  final String tooltip;
  final Key? buttonKey;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    if (onRename == null) return child;
    final button = Tooltip(
      message: tooltip,
      child: KalinkaButton(
        key: buttonKey,
        label: 'Rename',
        leading: const Icon(Icons.edit_outlined, size: 16),
        size: KalinkaButtonSize.compact,
        variant: KalinkaButtonVariant.neutral,
        onTap: onRename,
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < MediaQuery.textScalerOf(context).scale(270)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              child,
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: button),
            ],
          );
        }
        return Row(
          crossAxisAlignment: crossAxisAlignment,
          children: [
            Expanded(child: child),
            const SizedBox(width: 12),
            button,
          ],
        );
      },
    );
  }
}
