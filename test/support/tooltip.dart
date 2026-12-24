import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Tooltip;

/// Flutter 3.50's `find.byTooltip` sees a material_ui [Tooltip] through
/// `RawTooltip.semanticsTooltip`. Read the message directly when a control
/// sets `excludeFromSemantics` and supplies its own accessibility label.
Finder findTooltip(String message) => find.byWidgetPredicate(
  (widget) =>
      widget is Tooltip &&
      (widget.message ?? widget.richMessage?.toPlainText()) == message,
  description: 'Tooltip with message "$message"',
);
