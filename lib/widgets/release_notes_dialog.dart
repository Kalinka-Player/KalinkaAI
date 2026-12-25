import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data_model/release_note.dart';
import '../providers/kiosk_provider.dart';
import '../providers/release_notes_provider.dart';
import '../theme/app_theme.dart';
import '../utils/version_order.dart';
import 'kalinka_dialog.dart';
import 'settings_controls/inline_markdown.dart';
import 'settings_controls/settings_section.dart';

/// The latest releases of the streamer's software and the app, with [release]
/// open, or else the newest one. Read from the streamer, so it works without
/// internet access.
class ReleaseNotesDialog extends ConsumerStatefulWidget {
  final ReleaseNote? release;

  const ReleaseNotesDialog({super.key, this.release});

  @override
  ConsumerState<ReleaseNotesDialog> createState() => _ReleaseNotesDialogState();
}

class _ReleaseNotesDialogState extends ConsumerState<ReleaseNotesDialog> {
  final _opened = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.release == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_opened.currentContext case final opened?) {
        Scrollable.ensureVisible(opened);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final releases = ref.watch(releaseNotesProvider).value ?? const [];
    final open = widget.release?.title ?? releases.firstOrNull?.title;
    final dates = MaterialLocalizations.of(context);

    String summary(ReleaseNote release) {
      final current = ref.watch(installedVersionProvider(release.component));
      return [
        dates.formatShortDate(release.publishedAt.toLocal()),
        if (current != null && isNewerVersion(release.version, current))
          'Not installed yet',
      ].join(' · ');
    }

    return KalinkaDialog(
      side: KalinkaDialogSide.browsing,
      title: 'Release notes',
      showCloseButton: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, release) in releases.indexed)
            SettingsSection(
              key: release.title == open ? _opened : ValueKey(release.title),
              title: release.title,
              summary: summary(release),
              initiallyExpanded: release.title == open,
              showTopBorder: index > 0,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: ReleaseNotesText(
                  release.notes,
                  links: !ref.watch(flutterPiProvider),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The Markdown release notes are written in: headings, bullets and
/// paragraphs around [InlineMarkdown]. Without [links] a link is its label, for
/// a display with no browser to open it in.
class ReleaseNotesText extends StatelessWidget {
  final String notes;
  final bool links;

  const ReleaseNotesText(this.notes, {super.key, this.links = true});

  static final _heading = RegExp(r'^#{1,6}\s+(.*)$');
  static final _bullet = RegExp(r'^\s*[-*]\s+(.*)$');
  static final _link = RegExp(r'\[([^\]]+)\]\([^)]+\)');

  static List<(_Block, String)> _blocks(String notes) {
    final blocks = <(_Block, String)>[];
    var continues = false;
    for (final line in notes.split('\n')) {
      if (line.trim().isEmpty) {
        continues = false;
      } else if (_heading.firstMatch(line) case final match?) {
        blocks.add((_Block.heading, match[1]!));
        continues = false;
      } else if (_bullet.firstMatch(line) case final match?) {
        blocks.add((_Block.bullet, match[1]!));
        continues = true;
      } else if (continues) {
        final (kind, text) = blocks.removeLast();
        blocks.add((kind, '$text ${line.trim()}'));
      } else {
        blocks.add((_Block.paragraph, line.trim()));
        continues = true;
      }
    }
    return blocks;
  }

  @override
  Widget build(BuildContext context) {
    final text = links
        ? notes
        : notes.replaceAllMapped(_link, (match) => match[1]!);
    if (text.trim().isEmpty) {
      return Text(
        'This release was published without notes.',
        style: KalinkaTextStyles.dialogBody,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (kind, content) in _blocks(text))
          switch (kind) {
            _Block.heading => Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              child: Semantics(
                header: true,
                child: Text(content, style: KalinkaTextStyles.trayRowLabel),
              ),
            ),
            _Block.bullet => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Text('•  ', style: KalinkaTextStyles.dialogBody),
                  ),
                  Expanded(child: _inline(content)),
                ],
              ),
            ),
            _Block.paragraph => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _inline(content),
            ),
          },
      ],
    );
  }

  Widget _inline(String text) =>
      InlineMarkdown(text: text, style: KalinkaTextStyles.dialogBody);
}

enum _Block { heading, bullet, paragraph }
