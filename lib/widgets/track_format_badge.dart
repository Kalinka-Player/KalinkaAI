import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../utils/playback_utils.dart';
import 'track_format_details.dart';

/// The grade of a track's format, after its title: `HI-RES`, `CD`, `DSD`,
/// or a lossy codec's name, in a frame.
///
/// It is on screen for as long as its listing is and marks no decision, so
/// it has no hue: brightness tells the grades apart. Hi-res and DSD get a
/// lit word on a raised fill, lossless a quiet outline, lossy a quieter
/// word. A tap opens what the word stands for, with the figures behind it;
/// under a pointer the figures come up on their own. A track whose source
/// says nothing has no badge, and its row keeps no room for one.
class TrackFormatBadge extends StatelessWidget {
  final TrackFormatMark mark;

  /// On a row that dims its words, as a played queue row does: every grade
  /// takes the quietest look, and the word still says which it is.
  final bool dimmed;

  /// Whether a tap opens [showTrackFormatDetails]. Off for the copy that
  /// heads those details.
  final bool opens;

  const TrackFormatBadge({
    super.key,
    required this.mark,
    this.dimmed = false,
    this.opens = true,
  });

  /// The narrowest row, at the system's text size, whose title shares its
  /// line with a badge: below it the title keeps the whole line.
  static const double minRowWidth = 320;

  /// Between the title and the badge after it.
  static const double gap = 8;

  @override
  Widget build(BuildContext context) {
    final reach = context.dependOnInheritedWidgetOfExactType<_ReachScope>();
    if (!opens || reach?.enabled == false) return _face(hovered: false);
    return _OpeningBadge(key: reach?.badge, badge: this);
  }

  Widget _face({required bool hovered}) {
    final lit =
        !dimmed &&
        (mark.grade == TrackFormatGrade.hiRes ||
            mark.grade == TrackFormatGrade.dsd);
    final quiet =
        dimmed ||
        mark.grade == TrackFormatGrade.lossy ||
        mark.grade == TrackFormatGrade.unknown;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: lit ? KalinkaColors.surfaceElevated : null,
        border: Border.all(
          color: hovered
              ? KalinkaColors.textMuted
              : KalinkaColors.borderDefault,
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        mark.label,
        semanticsLabel: mark.spoken,
        maxLines: 1,
        softWrap: false,
        style: KalinkaTextStyles.trackFormatBadge.copyWith(
          color: lit
              ? KalinkaColors.textPrimary
              : quiet
              ? KalinkaColors.textMuted
              : KalinkaColors.textSecondary,
        ),
      ),
    );
  }
}

class _OpeningBadge extends StatefulWidget {
  final TrackFormatBadge badge;

  const _OpeningBadge({super.key, required this.badge});

  @override
  State<_OpeningBadge> createState() => _OpeningBadgeState();
}

class _OpeningBadgeState extends State<_OpeningBadge> {
  bool _hovered = false;

  void open() => showTrackFormatDetails(context, widget.badge.mark);

  @override
  Widget build(BuildContext context) {
    final mark = widget.badge.mark;
    final face = Semantics(
      button: true,
      label: mark.spoken,
      excludeSemantics: true,
      onTap: open,
      onTapHint: 'explain this format',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: open,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: widget.badge._face(hovered: _hovered),
        ),
      ),
    );
    if (mark.detail == mark.label) return face;
    // A pointer brings the figures up without a click. A touch never does:
    // its tap opens the details, and a long press is the row's own.
    return Tooltip(
      message: mark.detail,
      triggerMode: TooltipTriggerMode.manual,
      excludeFromSemantics: true,
      child: face,
    );
  }
}

/// Lends the badge of the row it wraps a touch target a finger can find.
///
/// The badge is a word in 10dp capitals inside a row whose own tap plays the
/// track, so a near miss would start playback. A touch within [reach] of
/// the badge, on any side, is the badge's instead. Anything else of the
/// row's that lies there, a heart or a drag handle, keeps its own touches:
/// only those the row itself would have taken are claimed.
class TrackFormatBadgeReach extends StatefulWidget {
  /// False while a tap on the row means something else, as it does while
  /// rows are being selected: the badge then opens nothing either.
  final bool enabled;
  final Widget child;

  const TrackFormatBadgeReach({
    super.key,
    this.enabled = true,
    required this.child,
  });

  /// How tall the badge's touch target is, the row allowing.
  static const double height = 48;

  /// How far past the badge's sides a touch still counts as on it.
  static const double sides = 8;

  @override
  State<TrackFormatBadgeReach> createState() => _TrackFormatBadgeReachState();
}

class _TrackFormatBadgeReachState extends State<TrackFormatBadgeReach> {
  final _badge = GlobalKey<_OpeningBadgeState>();

  bool _reaches(Offset position) {
    final box = _badge.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final badge = box.localToGlobal(Offset.zero) & box.size;
    return Rect.fromCenter(
      center: badge.center,
      width: badge.width + 2 * TrackFormatBadgeReach.sides,
      height: math.max(badge.height, TrackFormatBadgeReach.height),
    ).contains(position);
  }

  @override
  Widget build(BuildContext context) => _ReachScope(
    badge: _badge,
    enabled: widget.enabled,
    child: RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      gestures: {
        _ReachTap: GestureRecognizerFactoryWithHandlers<_ReachTap>(
          _ReachTap.new,
          (recognizer) => recognizer
            ..reaches = widget.enabled ? _reaches : null
            ..onTap = () => _badge.currentState?.open(),
        ),
      },
      child: widget.child,
    ),
  );
}

/// A tap that starts within reach of the badge. It sits inside the row's
/// own tap and so wins it; a control deeper in the row wins over this one.
class _ReachTap extends TapGestureRecognizer {
  bool Function(Offset position)? reaches;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      (reaches?.call(event.position) ?? false) && super.isPointerAllowed(event);
}

class _ReachScope extends InheritedWidget {
  final GlobalKey<_OpeningBadgeState> badge;
  final bool enabled;

  const _ReachScope({
    required this.badge,
    required this.enabled,
    required super.child,
  });

  @override
  bool updateShouldNotify(_ReachScope oldWidget) =>
      badge != oldWidget.badge || enabled != oldWidget.enabled;
}
