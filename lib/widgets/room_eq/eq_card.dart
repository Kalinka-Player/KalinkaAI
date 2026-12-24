import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../keyboard/ink_focus_outline.dart';
import '../tap_highlight.dart';

enum RoomEqSection { bands, preamp, fir }

/// Keep the same top inset for plain headings and tappable preset headings.
class EqCard extends StatelessWidget {
  const EqCard({
    super.key,
    this.action,
    this.child,
    this.spacing = 8,
    this.fillBody = false,
  }) : assert(action != null || child != null);

  final Widget? action, child;
  final double spacing;

  /// Give the body the space below the heading in equal-height card rows.
  final bool fillBody;
  static const double _contentInset = 16;
  static const double _actionInset = 4;
  static const double _titleInset = 12;
  static const double _actionTop = 8;

  static Widget title(String text) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: _titleInset),
        child: Text(text, style: KalinkaTextStyles.settingsHeading),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final body = child == null
        ? null
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: _contentInset),
            child: child!,
          );
    return Material(
      color: KalinkaColors.surfaceRaised,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: KalinkaColors.borderSubtle),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: spacing,
          children: [
            ?action,
            if (body != null) fillBody ? Flexible(child: body) : body,
          ],
        ),
      ),
    );
  }
}

/// A clickable card heading with room around both the ink and its contents.
class EqCardAction extends StatelessWidget {
  const EqCardAction({
    super.key,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
  });

  final String title;
  final Widget subtitle, trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        EqCard._actionInset,
        EqCard._actionTop,
        EqCard._actionInset,
        0,
      ),
      child: MergeSemantics(
        child: InkWell(
          hoverDuration: Duration.zero,
          onTap: onTap,
          customBorder: shape,
          overlayColor: kalinkaOverlay,
          child: InkFocusOutline(
            shape: shape,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: kMinInteractiveDimension,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: EqCard._contentInset - EqCard._actionInset,
                  vertical: EqCard._titleInset - EqCard._actionTop,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        spacing: 2,
                        children: [
                          Text(title, style: KalinkaTextStyles.settingsHeading),
                          subtitle,
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    trailing,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
