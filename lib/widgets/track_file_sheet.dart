import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import '../providers/kalinka_player_api_provider.dart';
import '../providers/toast_provider.dart';
import '../theme/app_theme.dart';
import 'kalinka_bottom_sheet.dart';
import 'kalinka_button.dart';

/// Shows where [track]'s file is on the server, to copy the path or open the
/// folder it is in. A sheet on a phone, a small dialog on a wide window.
///
/// Completes with the folder's page when Open folder is chosen, for the
/// caller to open the way its own pane opens pages. [inPanel] puts the
/// toasts over the player's pane. A folder's own page leaves out
/// [openFolder].
Future<BrowseItem?> showTrackFile(
  BuildContext context,
  Track track, {
  bool inPanel = false,
  bool openFolder = true,
}) => showKalinkaBottomSheet<BrowseItem>(
  context: context,
  dialogMaxWidth: 440,
  contentBuilder: (_) =>
      TrackFileDetails(track: track, inPanel: inPanel, openFolder: openFolder),
);

/// The body of [showTrackFile]. Shows nothing for a track without a file.
class TrackFileDetails extends ConsumerStatefulWidget {
  final Track track;
  final bool inPanel;
  final bool openFolder;

  const TrackFileDetails({
    super.key,
    required this.track,
    this.inPanel = false,
    this.openFolder = true,
  });

  @override
  ConsumerState<TrackFileDetails> createState() => _TrackFileDetailsState();
}

class _TrackFileDetailsState extends ConsumerState<TrackFileDetails> {
  bool _opening = false;

  void _copy(String path) {
    Clipboard.setData(ClipboardData(text: path));
    ref
        .read(toastProvider.notifier)
        .show('Path copied', inPanel: widget.inPanel);
    Navigator.of(context).pop();
  }

  Future<void> _openFolder(String folderId) async {
    setState(() => _opening = true);
    final toast = ref.read(toastProvider.notifier);
    try {
      final folder = await ref.read(kalinkaProxyProvider).getMetadata(folderId);
      if (mounted) Navigator.of(context).pop(folder);
    } catch (_) {
      if (!mounted) return;
      setState(() => _opening = false);
      toast.show(
        "Couldn't open the folder",
        isError: true,
        inPanel: widget.inPanel,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.track.filePath;
    if (path == null) return const SizedBox.shrink();
    final folderId = widget.openFolder ? widget.track.folderId : null;
    final cut = path.lastIndexOf('/') + 1;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(title: 'FILE', summary: widget.track.title),
        Padding(
          padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 20),
          // The folders dimmed, so the file's own name stands out of a long
          // path.
          child: SelectableText.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: path.substring(0, cut),
                  style: const TextStyle(color: KalinkaColors.textSecondary),
                ),
                TextSpan(text: path.substring(cut)),
              ],
            ),
            style: KalinkaTextStyles.streamInfoValue,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 16),
          child: Row(
            children: [
              Expanded(
                child: KalinkaButton(
                  label: 'Copy path',
                  fullWidth: true,
                  autofocus: true,
                  onTap: () => _copy(path),
                ),
              ),
              if (folderId != null) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: KalinkaButton(
                    label: 'Open folder',
                    variant: KalinkaButtonVariant.neutral,
                    fullWidth: true,
                    enabled: !_opening,
                    onTap: () => _openFolder(folderId),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
