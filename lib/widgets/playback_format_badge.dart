import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/app_state_provider.dart';
import '../providers/bit_perfect_provider.dart';
import '../theme/app_theme.dart';
import 'dsp_readout.dart';

/// What is to be said of the format it stands beside: that the server
/// transcodes the track, and either output clipping or bit-perfect playback.
class PlaybackFormatBadge extends ConsumerWidget {
  final double scale;

  /// Room around the badge, gone with it when it hides. Defaults to 6 before
  /// it, scaled.
  final EdgeInsetsGeometry? margin;

  const PlaybackFormatBadge({super.key, this.scale = 1, this.margin});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clipping = ref.watch(
      playbackEventsProvider.select((events) => clippedSamples(events) > 0),
    );
    final transcoded = ref.watch(
      playerStateProvider.select((s) => s.transcoded != null),
    );
    final marked = clipping || ref.watch(bitPerfectProvider);
    if (!marked && !transcoded) return const SizedBox.shrink();
    final around = margin ?? EdgeInsets.only(left: 6 * scale);
    final mark = Tooltip(
      message: 'Transcoded by the server',
      child: Icon(
        Icons.swap_horiz_rounded,
        size: 14 * scale,
        color: KalinkaColors.textSecondary,
      ),
    );
    if (!marked) return Padding(padding: around, child: mark);
    final color = clipping
        ? KalinkaColors.statusError
        : KalinkaColors.statusOnline;
    final label = clipping
        ? 'Output clipping detected'
        : 'Bit-perfect playback';

    // The gap belongs to the badge: without it the row keeps a hole where a
    // hidden badge would have been.
    final badge = Semantics(
      label: label,
      excludeSemantics: true,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 5 * scale,
          vertical: 2 * scale,
        ),
        decoration: BoxDecoration(
          color: clipping
              ? color.withValues(alpha: 0.12)
              : KalinkaColors.statusOnlineSurface,
          border: Border.all(color: color.withValues(alpha: 0.30)),
          borderRadius: BorderRadius.circular(4 * scale),
        ),
        child: Text(
          clipping ? '!' : '1:1',
          style: KalinkaTextStyles.bitPerfectBadge.copyWith(
            color: clipping ? color : KalinkaColors.statusOnlineLight,
            fontSize: KalinkaTextStyles.bitPerfectBadge.fontSize! * scale,
          ),
        ),
      ),
    );
    return Padding(
      padding: around,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (transcoded) ...[mark, SizedBox(width: 4 * scale)],
          clipping
              ? Tooltip(
                  message: label,
                  excludeFromSemantics: true,
                  child: badge,
                )
              : badge,
        ],
      ),
    );
  }
}
