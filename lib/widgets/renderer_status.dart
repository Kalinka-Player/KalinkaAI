import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart' show RendererInfo;
import '../providers/renderer_provider.dart';
import '../theme/app_theme.dart';
import '../utils/renderer_fault_text.dart' show outputDeviceGoneText;

/// The subpage belongs to one output's configuration. Keep its identity visible
/// while scrolling, with renderer selection confined to Audio output.
class RendererIndicator extends ConsumerWidget {
  const RendererIndicator({
    super.key,
    required this.rendererId,
    required this.name,
  });

  final String rendererId, name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final renderer = ref.watch(
      rendererListProvider.select(
        (s) => s.renderers.where((r) => r.rendererId == rendererId).firstOrNull,
      ),
    );
    return LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          Icon(
            renderer?.kind == 'web'
                ? Icons.web_asset_rounded
                : Icons.speaker_outlined,
            size: 22,
            color: KalinkaColors.textPrimary,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KalinkaTextStyles.trayRowLabel.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (renderer != null) ...[
            const SizedBox(width: 14),
            RendererStatus(
              renderer,
              dotOnly:
                  box.maxWidth < MediaQuery.textScalerOf(context).scale(260),
            ),
          ],
        ],
      ),
    );
  }
}

class RendererStatus extends StatelessWidget {
  const RendererStatus(this.renderer, {super.key, this.dotOnly = false});
  final RendererInfo renderer;
  final bool dotOnly;

  @override
  Widget build(BuildContext context) {
    final gone = outputDeviceGoneText(renderer);
    final missing = gone != null;
    final label = !renderer.isConnected
        ? 'Offline'
        : gone ?? (renderer.kind == 'web' ? 'Browser playback' : 'Connected');
    final dot = Icon(
      Icons.circle,
      size: 8,
      color: missing
          ? KalinkaColors.statusOffline
          : renderer.isConnected
          ? KalinkaColors.statusOnline
          : KalinkaColors.textMuted,
      semanticLabel: dotOnly ? label : null,
    );
    if (dotOnly) return dot;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        dot,
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            style: missing
                ? KalinkaTextStyles.trayRowSublabel.copyWith(
                    color: KalinkaColors.statusOffline,
                  )
                : KalinkaTextStyles.trayRowSublabel,
          ),
        ),
      ],
    );
  }
}
