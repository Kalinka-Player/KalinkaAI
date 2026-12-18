import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../tap_highlight.dart';
import 'settings_row.dart' show kSettingsGutter;

/// Collapsible section with chevron and animated content.
///
/// Used as "Advanced toggle row" within cards.
class SettingsSection extends StatefulWidget {
  final String title;
  final Widget child;
  final String? summary;

  /// Open on first build; turning true later opens it again.
  final bool initiallyExpanded;
  final bool showTopBorder;

  /// Space either side of the header, as [SettingsRow.gutter].
  final double gutter;

  const SettingsSection({
    super.key,
    required this.title,
    required this.child,
    this.summary,
    this.initiallyExpanded = false,
    this.showTopBorder = true,
    this.gutter = kSettingsGutter,
  });

  @override
  State<SettingsSection> createState() => _SettingsSectionState();
}

class _SettingsSectionState extends State<SettingsSection> {
  late bool _expanded = widget.initiallyExpanded;
  bool _restored = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_restored && widget.key is PageStorageKey) {
      _restored = true;
      _expanded =
          PageStorage.maybeOf(context)?.readState(context) as bool? ??
          _expanded;
    }
  }

  @override
  void didUpdateWidget(covariant SettingsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Asked open later, e.g. over something newly wrong inside it.
    if (widget.initiallyExpanded && !oldWidget.initiallyExpanded) {
      _expanded = true;
    }
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (widget.key is PageStorageKey) {
      PageStorage.maybeOf(context)?.writeState(context, _expanded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(11);
    return Container(
      decoration: BoxDecoration(
        color: _expanded
            ? KalinkaColors.surfaceElevated
            : KalinkaColors.surfaceRaised,
        borderRadius: radius,
      ),
      // Paint over the surface so opening it never moves the text.
      foregroundDecoration: _expanded
          ? BoxDecoration(
              borderRadius: radius,
              border: const Border(
                left: BorderSide(color: KalinkaColors.accentTint, width: 3),
              ),
            )
          : null,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showTopBorder)
            const Divider(height: 1, color: KalinkaColors.borderSubtle),
          Semantics(
            expanded: _expanded,
            button: true,
            child: TapHighlight(
              animate: false,
              focusable: true,
              onTap: _toggle,
              child: Container(
                constraints: const BoxConstraints(minHeight: 56),
                padding: EdgeInsets.symmetric(
                  horizontal: widget.gutter,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            style: KalinkaTextStyles.trayRowLabel,
                          ),
                          if (!_expanded && widget.summary?.isNotEmpty == true)
                            Text(
                              widget.summary!,
                              style: KalinkaTextStyles.trayRowSublabel,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedRotation(
                      turns: _expanded ? .5 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 23,
                        color: KalinkaColors.accentTint,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            alignment: Alignment.topCenter,
            child: _expanded ? widget.child : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
