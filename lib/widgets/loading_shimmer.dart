import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Shared motion for loading placeholders; reduced motion leaves them still.
class ShimmerPulse extends StatefulWidget {
  final Widget child;

  const ShimmerPulse({super.key, required this.child});

  @override
  State<ShimmerPulse> createState() => _ShimmerPulseState();
}

class _ShimmerPulseState extends State<ShimmerPulse>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  late final _opacity = Tween<double>(
    begin: 0.55,
    end: 1,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: IgnorePointer(
      child: MediaQuery.disableAnimationsOf(context)
          ? widget.child
          : FadeTransition(opacity: _opacity, child: widget.child),
    ),
  );
}

/// A neutral shape shared by row, card and artwork placeholders.
class ShimmerBlock extends StatelessWidget {
  final double? width;
  final double? height;
  final double radius;

  const ShimmerBlock({super.key, this.width, this.height, this.radius = 6});

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: KalinkaColors.surfaceOverlay,
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

/// One line of a caption. Let Flutter lay out the same font and text scale
/// as the label and centre the ink within that line, including its leading.
class ShimmerLine extends StatelessWidget {
  final TextStyle style;
  final double widthFactor;
  final double maxWidth;

  const ShimmerLine(
    this.style, {
    super.key,
    required this.widthFactor,
    this.maxWidth = double.infinity,
  });

  @override
  Widget build(BuildContext context) => Stack(
    alignment: AlignmentDirectional.centerStart,
    children: [
      Text(' ', style: style, maxLines: 1),
      FractionallySizedBox(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: widthFactor,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: ShimmerBlock(
            width: maxWidth,
            height:
                MediaQuery.textScalerOf(context).scale(style.fontSize!) * .72,
            radius: 4,
          ),
        ),
      ),
    ],
  );
}
