import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/click_cursor.dart';
import 'keyboard/keyboard_activation.dart';
import 'swipe_to_delete_row.dart';

/// Server rows side by side in one rounded card, as settings lists them.
class ServerCard extends StatelessWidget {
  final List<Widget> rows;

  const ServerCard({super.key, required this.rows});

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: KalinkaColors.surfaceRaised,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: KalinkaColors.borderDefault),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0)
            const Divider(
              height: 1,
              thickness: 1,
              color: KalinkaColors.borderSubtle,
            ),
          row,
        ],
      ],
    ),
  );
}

/// One server: its tile, its name over [details], and [trailing]. A tap
/// connects; [onForget], where a server can be forgotten, answers a swipe, a
/// long press and a secondary click once [confirmForget] agrees.
class ServerRow extends StatefulWidget {
  final String name;
  final List<Widget> details;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onForget;
  final Future<bool> Function()? confirmForget;

  const ServerRow({
    super.key,
    required this.name,
    this.details = const [],
    this.trailing,
    this.onTap,
    this.onForget,
    this.confirmForget,
  });

  /// A line under the name, in the row's quieter type.
  static Widget detail(String text, {Color? color}) => Text(
    text,
    style: KalinkaTextStyles.trayRowSublabel.copyWith(
      fontSize: KalinkaTypography.baseSize + 2,
      color: color,
    ),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );

  @override
  State<ServerRow> createState() => _ServerRowState();
}

class _ServerRowState extends State<ServerRow> {
  bool _hovered = false;

  void _setHover(bool value) {
    if (value != _hovered) setState(() => _hovered = value);
  }

  Future<void> _forget() async {
    final confirm = widget.confirmForget;
    if (confirm != null && !await confirm()) return;
    if (mounted) widget.onForget?.call();
  }

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onTap;
    final forget = widget.onForget;
    final onForget = forget == null ? null : _forget;
    final row = MouseRegion(
      cursor: clickCursor(interactive: onTap != null),
      onEnter: (_) => _setHover(true),
      onExit: (_) => _setHover(false),
      child: KeyboardActivation(
        onActivate: onTap,
        child: GestureDetector(
          onTap: onTap,
          onLongPress: onForget,
          onSecondaryTap: onForget,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 150),
            padding: const EdgeInsets.fromLTRB(13, 13, 15, 13),
            color: _hovered && onTap != null
                ? KalinkaColors.surfaceElevated
                : KalinkaColors.surfaceRaised,
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: KalinkaColors.surfaceOverlay,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.dns_outlined,
                    size: 18,
                    color: KalinkaColors.textSecondary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.name,
                        style: KalinkaTextStyles.trayRowLabel.copyWith(
                          fontSize: KalinkaTypography.baseSize + 3,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      for (final (i, detail) in widget.details.indexed) ...[
                        SizedBox(height: i == 0 ? 3 : 2),
                        detail,
                      ],
                    ],
                  ),
                ),
                if (widget.trailing case final trailing?) ...[
                  const SizedBox(width: 8),
                  trailing,
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (forget == null) return row;
    return SwipeToDeleteRow(
      confirmDelete: widget.confirmForget,
      onDelete: forget,
      deleteLabel: 'Forget server',
      color: KalinkaColors.surfaceRaised,
      child: row,
    );
  }
}

/// Whether a saved server answers, as its row says.
enum ServerReach { checking, online, offline }

/// "[address] · Online", with the status dot; Checking… while that is not
/// known.
class ServerReachLine extends StatelessWidget {
  final String address;
  final ServerReach reach;

  /// The word for [ServerReach.online]: Connected for the server in use.
  final String onlineLabel;

  const ServerReachLine({
    super.key,
    required this.address,
    required this.reach,
    this.onlineLabel = 'Online',
  });

  @override
  Widget build(BuildContext context) {
    final style = KalinkaTextStyles.trayRowSublabel.copyWith(
      fontSize: KalinkaTypography.baseSize + 2,
    );
    final (dot, label) = switch (reach) {
      ServerReach.checking => (null, 'Checking…'),
      ServerReach.online => (KalinkaColors.statusOnline, onlineLabel),
      ServerReach.offline => (KalinkaColors.statusOffline, 'Not answering'),
    };
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$address · '),
          if (dot != null) ...[
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
            ),
            const TextSpan(text: ' '),
          ],
          TextSpan(
            text: label,
            style: reach == ServerReach.online
                ? null
                : const TextStyle(color: KalinkaColors.textMuted),
          ),
        ],
      ),
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// Marks the server the app is set to.
class CurrentServerPill extends StatelessWidget {
  const CurrentServerPill({super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: KalinkaColors.surfaceElevated,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: KalinkaColors.borderDefault),
    ),
    child: Text(
      'CURRENT',
      style: KalinkaTextStyles.tagPill.copyWith(
        color: KalinkaColors.textMuted,
        fontSize: KalinkaTypography.baseSize,
        letterSpacing: 0.8,
      ),
    ),
  );
}

/// Signal strength 0-3 as four rising bars.
class ServerSignalBars extends StatelessWidget {
  final int strength;

  const ServerSignalBars(this.strength, {super.key});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: List.generate(4, (i) {
      final heights = [5.0, 8.0, 11.0, 14.0];
      final isActive = i < strength;
      return Container(
        width: 3,
        height: heights[i],
        margin: const EdgeInsets.only(left: 2),
        decoration: BoxDecoration(
          color: isActive
              ? KalinkaColors.textSecondary
              : KalinkaColors.textMuted,
          borderRadius: BorderRadius.circular(1.5),
        ),
      );
    }),
  );
}
