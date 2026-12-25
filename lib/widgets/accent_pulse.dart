import 'package:flutter/animation.dart' show Curves;
import 'package:flutter/rendering.dart';

import '../theme/app_theme.dart';

const double kAccentPulseBlur = 10;

/// One beat of the crimson pulse that calls attention to something: a glow
/// around [edge] and a ring that leaves it, growing by [growth] as it fades.
/// Both are kept to [outside]. At the end of the beat, [progress] 1, the edge
/// and a faint glow remain.
void paintAccentPulse(
  Canvas canvas, {
  required RRect edge,
  required Path outside,
  required double progress,
  required double growth,
}) {
  final beat = Curves.easeOut.transform(progress);
  final fade = 1 - beat;
  canvas.save();
  canvas.clipPath(outside);
  canvas.drawRRect(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, kAccentPulseBlur)
      ..color = KalinkaColors.accent.withValues(alpha: 0.25 + 0.5 * fade),
  );
  canvas.drawRRect(
    edge.inflate(growth * beat),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = KalinkaColors.accent.withValues(alpha: 0.8 * fade * fade),
  );
  canvas.restore();
  canvas.drawRRect(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = KalinkaColors.accent.withValues(alpha: 0.55 + 0.45 * fade),
  );
}
