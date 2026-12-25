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

/// Whether sound goes to an output now, and what keeps it from playing.
class RendererStatus extends StatelessWidget {
  const RendererStatus(this.renderer, {super.key, this.dotOnly = false});
  final RendererInfo renderer;
  final bool dotOnly;

  @override
  Widget build(BuildContext context) {
    final gone = outputDeviceGoneText(renderer);
    final missing = gone != null;
    final (state, icon, color) = !renderer.isConnected
        ? ('Disconnected', Icons.circle_outlined, KalinkaColors.textMuted)
        : renderer.active
        ? ('Active', Icons.circle, KalinkaColors.statusOnline)
        : ('Inactive', Icons.circle, KalinkaColors.textMuted);
    final label = [
      state,
      ?gone,
      if (renderer.isConnected && !renderer.compatible) 'Needs upgrade',
    ].join(' · ');
    final dot = Icon(
      icon,
      size: 8,
      color: missing ? KalinkaColors.statusOffline : color,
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
