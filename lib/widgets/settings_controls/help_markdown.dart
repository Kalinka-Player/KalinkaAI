import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import 'inline_markdown.dart';

/// [InlineMarkdown] plus `- ` lists and headings: lines that are bold as a
/// whole.
class HelpMarkdown extends StatelessWidget {
  final String text;
  final TextStyle style;

  const HelpMarkdown({super.key, required this.text, required this.style});

  static final _heading = RegExp(r'^\*\*([^*]+)\*\*$');

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    final paragraph = <String>[];
    var afterBlank = false;

    void add(Widget child, {required double gap}) {
      if (children.isNotEmpty) {
        children.add(SizedBox(height: afterBlank ? 12 : gap));
      }
      afterBlank = false;
      children.add(child);
    }

    void endParagraph() {
      if (paragraph.isEmpty) return;
      add(InlineMarkdown(text: paragraph.join('\n'), style: style), gap: 4);
      paragraph.clear();
    }

    for (final line in text.trim().split('\n')) {
      final heading = _heading.firstMatch(line.trim());
      if (line.trim().isNotEmpty && heading == null && !line.startsWith('- ')) {
        paragraph.add(line);
        continue;
      }
      endParagraph();
      if (heading != null) {
        add(_headingLine(heading[1]!), gap: 12);
      } else if (line.startsWith('- ')) {
        add(_bullet(line.substring(2)), gap: 4);
      } else {
        afterBlank = true;
      }
    }
    endParagraph();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget _headingLine(String text) => Semantics(
    header: true,
    child: Text(
      text,
      style: style.copyWith(
        color: KalinkaColors.textPrimary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _bullet(String text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, right: 10),
        child: ExcludeSemantics(child: Text('•', style: style)),
      ),
      Expanded(
        child: InlineMarkdown(text: text, style: style),
      ),
    ],
  );
}
