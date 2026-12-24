import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data_model/presentation_schema.dart' show ConfigIssue;
import '../../theme/app_theme.dart';
import '../settings_search_anchor.dart';
import 'inline_markdown.dart';
import '../configuration_appearance.dart';
import 'issue_notes.dart';
import 'settings_help_button.dart';

/// Space either side of a settings card's rows.
const double kSettingsGutter = 16;

/// A single setting row with label, optional sublabel, and a control widget on
/// the right. A staged row is tinted amber, without changing its layout.
///
/// Use [isVertical] for controls that need full width (enum pills, list editors).
class SettingsRow extends StatelessWidget {
  final String label;

  /// Selectable configuration path shown below the name in Expert settings.
  final String? parameterPath;
  final String? sublabel;
  final String? helpDetails;
  final bool isStaged;
  final Widget _control;
  final bool isVertical;

  /// Set the control beside the description, stacking them in compact panes.
  final bool splitColumns;

  /// A control as small as a switch: in split columns it ends its column, and
  /// stays beside the label rather than stacking under it.
  final bool compactControl;

  /// What the backend said is wrong with this field's staged value, shown
  /// under the control. Left empty by controls that place them per item.
  final List<ConfigIssue> issues;

  /// A button beside the label of a vertical row, acting on the whole of it.
  final Widget? action;

  /// Live state under the help, such as whether what the row turns on works.
  final String? status;

  /// Space either side of the content: [kSettingsGutter] in a settings card,
  /// a sheet's own gutter in a sheet.
  final double gutter;
  final EdgeInsetsGeometry? contentPadding;

  /// False greys the row out and locks the control; its help still opens.
  final bool enabled;

  const SettingsRow({
    super.key,
    required this.label,
    this.parameterPath,
    this.sublabel,
    this.helpDetails,
    this.isStaged = false,
    required this._control,
    this.isVertical = false,
    this.splitColumns = false,
    this.compactControl = false,
    this.issues = const [],
    this.action,
    this.status,
    this.gutter = kSettingsGutter,
    this.contentPadding,
    this.enabled = true,
  });

  // Always wrapped: adding wrappers later would remount the control.
  Widget get control => Semantics(
    enabled: enabled ? null : false,
    child: ExcludeFocus(
      excluding: !enabled,
      child: IgnorePointer(
        ignoring: !enabled,
        child: Opacity(opacity: enabled ? 1 : 0.4, child: _control),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final row = _content(context);
    // Expert fields have their own filter and never receive a global search
    // highlight. Avoid registering every lazily built row with the search scope.
    if (parameterPath != null) return row;
    return SettingsSearchAnchor(label, child: row);
  }

  Widget _content(BuildContext context) {
    return Container(
      color: isStaged
          ? KalinkaColors.statusPending.withValues(alpha: 0.04)
          : Colors.transparent,
      // Painted over the row rather than laid out with it, so staging never
      // shifts the content off its gutter. Keep both decorations present:
      // adding/removing Container wrappers remounts the control and loses focus.
      foregroundDecoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: isStaged ? KalinkaColors.statusPending : Colors.transparent,
          ),
        ),
      ),
      padding:
          contentPadding ??
          EdgeInsets.symmetric(horizontal: gutter, vertical: 12),
      child: splitColumns
          ? Column(
              children: [
                _splitRow(context),
                IssueNotes(issues: issues),
              ],
            )
          : isVertical
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _buildInfoBlock(context)),
                    if (action != null) ...[const SizedBox(width: 12), action!],
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(width: double.infinity, child: control),
                IssueNotes(issues: issues),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: _buildInfoBlock(context)),
                    const SizedBox(width: 12),
                    control,
                  ],
                ),
                IssueNotes(issues: issues),
              ],
            ),
    );
  }

  Widget _splitRow(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
      final wide = constraints.maxWidth >= 520 * scale;
      final gap = wide && parameterPath != null
          ? (constraints.maxWidth * .05).clamp(28.0, 44.0)
          : 12.0;
      // Same Flex > SizedBox > Align path to the control as the wide layout,
      // so crossing the breakpoint never remounts the switch and drops focus.
      if (!wide && compactControl) {
        return Flex(
          direction: Axis.horizontal,
          spacing: gap,
          children: [
            Expanded(child: _buildInfoBlock(context)),
            SizedBox(
              child: Align(alignment: Alignment.centerRight, child: control),
            ),
          ],
        );
      }
      // Give dotted paths more room while keeping the editor usable at
      // tablet widths. Ordinary settings keep their equal columns.
      final available = constraints.maxWidth - gap;
      final editorWidth = parameterPath == null
          ? available / 2
          : math.max(240 * scale, available * .4);
      return Flex(
        direction: wide ? Axis.horizontal : Axis.vertical,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: wide
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        spacing: wide ? gap : 10,
        children: [
          SizedBox(
            width: wide ? available - editorWidth : constraints.maxWidth,
            child: _buildInfoBlock(context),
          ),
          SizedBox(
            width: wide ? editorWidth : constraints.maxWidth,
            child: compactControl
                ? Align(alignment: Alignment.centerRight, child: control)
                : control,
          ),
        ],
      );
    },
  );

  // The expert list shares one SelectionArea. Keep ordinary captions out of
  // the screen-order sort Flutter performs as new paths enter the viewport.
  Widget _caption(Widget child) =>
      parameterPath == null ? child : SelectionContainer.disabled(child: child);

  Widget _buildInfoBlock(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _caption(
          Wrap(
            spacing: 8,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                label,
                style: enabled
                    ? KalinkaTextStyles.trayRowLabel
                    : KalinkaTextStyles.trayRowLabel.copyWith(
                        color: KalinkaColors.textMuted,
                      ),
              ),
              if (helpDetails?.trim().isNotEmpty ?? false)
                SettingsHelpButton(label: label, details: helpDetails!),
              if (isStaged && ConfigurationAppearance.active(context))
                const ChangedSettingLabel(),
            ],
          ),
        ),
        if (parameterPath case final path?) ...[
          const SizedBox(height: 2),
          Text(
            path,
            style: KalinkaFonts.mono(
              fontSize: KalinkaTypography.baseSize,
              color: KalinkaColors.textMuted,
              height: 1.3,
            ),
          ),
        ],
        if (sublabel != null) ...[
          const SizedBox(height: 2),
          _caption(
            InlineMarkdown(
              text: sublabel!,
              style: KalinkaTextStyles.trayRowSublabel,
            ),
          ),
        ],
        if (status != null) ...[
          const SizedBox(height: 6),
          InlineMarkdown(
            text: status!,
            style: KalinkaTextStyles.trayRowSublabel.copyWith(height: 1.4),
          ),
        ],
      ],
    );
  }
}
