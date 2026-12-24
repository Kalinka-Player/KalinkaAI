import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_state_provider.dart';
import '../../providers/connection_state_provider.dart';
import '../../providers/playback_time_provider.dart';
import '../../theme/app_theme.dart';
import '../../utils/click_cursor.dart';
import '../../utils/playback_utils.dart';
import '../gradient_progress_line.dart';
import '../playback_progress_slider.dart' show OptimisticSeek;
import '../keyboard/app_keyboard_navigation.dart';

/// Full-width progress for a screen read from across the room: the bar,
/// elapsed and total time under it, and a touch zone taller than the bar so
/// a fingertip finds it. Tap or drag anywhere along it to seek, unless the
/// playback cannot seek: the bar is then grey and has no knob. While the
/// server is away, the mini-player's reconnecting line stands in for the bar.
class KioskProgressBar extends ConsumerStatefulWidget {
  final int durationMs;
  final double scale;

  const KioskProgressBar({
    super.key,
    required this.durationMs,
    required this.scale,
  });

  @override
  ConsumerState<KioskProgressBar> createState() => _KioskProgressBarState();
}

class _KioskProgressBarState extends ConsumerState<KioskProgressBar>
    with OptimisticSeek {
  double _dragFraction = 0;

  @override
  int get seekDurationMs => widget.durationMs;

  double _fractionAt(Offset local, double width) =>
      width > 0 ? (local.dx / width).clamp(0.0, 1.0) : 0.0;

  @override
  Widget build(BuildContext context) {
    double s(double v) => v * widget.scale;
    final playbackTimeMs = ref.watch(playbackTimeMsProvider);
    final positionMs = seekAwarePositionMs(playbackTimeMs);
    final progress = seekAwareProgress(playbackTimeMs);
    final durationMs = widget.durationMs;
    final seekable = ref.watch(
      playbackControlProvider.select((c) => c.seekable),
    );
    final lineMode = ref.watch(
      connectionStateProvider.select(progressLineModeFor),
    );
    final away = lineMode != GradientProgressLineMode.normal;
    final canSeek = durationMs > 0 && seekable && !away;

    final timeStyle = KalinkaFonts.sans(
      fontSize: s(16),
      fontWeight: FontWeight.w500,
      color: KalinkaColors.textPrimary,
      height: 1.2,
    ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

    // Include the time labels in the gesture target even on short panels.
    final labelHeight = s(20).clamp(16.0, double.infinity);
    final lineHeight = s(28).clamp(48.0 - labelHeight, double.infinity);
    final labels = SizedBox(
      // Fixed height keeps the per-second label change from relaying out
      // anything around it.
      height: labelHeight,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatClock(Duration(milliseconds: positionMs)),
                style: isSeeking
                    ? timeStyle.copyWith(color: KalinkaColors.accentTint)
                    : timeStyle,
              ),
            ),
          ),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                durationMs > 0
                    ? formatClock(Duration(milliseconds: durationMs))
                    : '',
                style: timeStyle.copyWith(color: _total),
              ),
            ),
          ),
        ],
      ),
    );

    return RepaintBoundary(
      child: Semantics(
        label: 'Playback position',
        value: durationMs <= 0
            ? formatClock(Duration(milliseconds: positionMs))
            : '${formatClock(Duration(milliseconds: positionMs))} of '
                  '${formatClock(Duration(milliseconds: durationMs))}',
        increasedValue: canSeek
            ? '${formatClock(Duration(milliseconds: ((progress + 0.05).clamp(0.0, 1.0) * durationMs).round()))} of '
                  '${formatClock(Duration(milliseconds: durationMs))}'
            : null,
        decreasedValue: canSeek
            ? '${formatClock(Duration(milliseconds: ((progress - 0.05).clamp(0.0, 1.0) * durationMs).round()))} of '
                  '${formatClock(Duration(milliseconds: durationMs))}'
            : null,
        slider: canSeek,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            // The labels are part of the touch zone: the bar is drawn thin
            // but is reached anywhere in the block.
            final slider = IgnorePointer(
              ignoring: !canSeek,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) {
                  final f = _fractionAt(d.localPosition, width);
                  beginSeek(f);
                  commitSeek(f);
                },
                onHorizontalDragStart: (d) {
                  _dragFraction = _fractionAt(d.localPosition, width);
                  beginSeek(_dragFraction);
                },
                onHorizontalDragUpdate: (d) {
                  _dragFraction = _fractionAt(d.localPosition, width);
                  seekTo(_dragFraction);
                },
                onHorizontalDragEnd: (_) => commitSeek(_dragFraction),
                onHorizontalDragCancel: cancelSeek,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // A clock tick needs one frame. Drag updates still follow
                    // every pointer event through OptimisticSeek.
                    if (away)
                      SizedBox(
                        width: width,
                        height: lineHeight,
                        child: Center(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(s(2.5)),
                            child: GradientProgressLine(
                              progress: progress,
                              mode: lineMode,
                              height: s(5),
                            ),
                          ),
                        ),
                      )
                    else
                      CustomPaint(
                        size: Size(width, lineHeight),
                        painter: _BarPainter(
                          progress: progress,
                          thickness: s(isSeeking ? 9 : 5),
                          knobRadius: canSeek ? s(isSeeking ? 12 : 8) : 0,
                          muted: !canSeek,
                        ),
                      ),
                    labels,
                  ],
                ),
              ),
            );
            return MouseRegion(
              cursor: clickCursor(interactive: canSeek),
              child: AppKeyboardSlider.custom(
                onIncrease: canSeek
                    ? () {
                        final next =
                            (seekAwareProgress(
                                      ref.read(playbackTimeMsProvider),
                                    ) +
                                    0.05)
                                .clamp(0.0, 1.0);
                        beginSeek(next);
                        commitSeek(next);
                      }
                    : null,
                onDecrease: canSeek
                    ? () {
                        final next =
                            (seekAwareProgress(
                                      ref.read(playbackTimeMsProvider),
                                    ) -
                                    0.05)
                                .clamp(0.0, 1.0);
                        beginSeek(next);
                        commitSeek(next);
                      }
                    : null,
                // Flutter ends an accepted drag even on pointer cancellation.
                // Clear its preview before onHorizontalDragEnd can commit it.
                child: Listener(
                  onPointerCancel: (_) => cancelSeek(),
                  child: slider,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

final _total = KalinkaColors.textPrimary.withValues(alpha: 0.74);

class _BarPainter extends CustomPainter {
  final double progress;
  final double thickness;
  final double knobRadius;
  final bool muted;

  _BarPainter({
    required this.progress,
    required this.thickness,
    required this.knobRadius,
    required this.muted,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final radius = Radius.circular(thickness / 2);
    final track = Rect.fromLTWH(0, cy - thickness / 2, size.width, thickness);
    canvas.drawRRect(
      RRect.fromRectAndRadius(track, radius),
      Paint()..color = Colors.white.withValues(alpha: 0.24),
    );

    final head = size.width * progress;
    if (head > 0) {
      final fill = RRect.fromRectAndRadius(
        Rect.fromLTWH(0, track.top, head, thickness),
        radius,
      );
      if (muted) {
        canvas.drawRRect(fill, Paint()..color = KalinkaColors.textMuted);
      } else {
        canvas.drawRRect(fill, Paint()..color = KalinkaColors.accentTint);
      }
    }

    if (knobRadius > 0) {
      final inset = knobRadius.clamp(0.0, size.width / 2);
      final centre = Offset(head.clamp(inset, size.width - inset), cy);
      canvas.drawCircle(
        centre,
        knobRadius + 2,
        Paint()..color = Colors.black.withValues(alpha: 0.24),
      );
      canvas.drawCircle(centre, knobRadius, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.progress != progress ||
      old.thickness != thickness ||
      old.knobRadius != knobRadius ||
      old.muted != muted;
}
