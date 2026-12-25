import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import '../providers/app_state_provider.dart';
import '../providers/bit_perfect_provider.dart';
import '../providers/kiosk_provider.dart';
import '../providers/playback_time_provider.dart';
import '../providers/renderer_provider.dart';
import '../providers/search_session_provider.dart';
import '../providers/source_modules_provider.dart';
import '../providers/toast_provider.dart';
import '../providers/track_file_provider.dart';
import '../theme/app_theme.dart';
import '../utils/click_cursor.dart';
import '../utils/copy_text.dart';
import '../utils/playback_utils.dart';
import 'audio_signal_path.dart';
import 'dsp_readout.dart';
import 'kalinka_button.dart';
import 'kalinka_dialog.dart';
import 'track_file_sheet.dart';

/// One labelled line of the stream-info read-out.
typedef StreamInfoField = ({String label, String value});

/// What the server reports about the stream that is playing, as the dialog
/// lists it. Empty when nothing is loaded.
///
/// A debug read-out, with the same audio format label as the player. A field
/// the server says nothing about is left out rather than shown blank. The two the
/// state cannot answer are passed in: [positionMs], which is extrapolated
/// because the state carries only the last sample, and [bitPerfect], which
/// also needs the volume.
List<StreamInfoField> streamInfoFields(
  PlaybackState state, {
  required int positionMs,
  required int queueLength,
  required bool bitPerfect,
  bool exclusive = false,
}) {
  // currentTrack is sticky by design — it survives Clear All so the transport
  // has something to show. An empty queue has no loaded local stream, but an
  // external source can play independently of the saved queue.
  final track = state.currentTrack;
  if (track == null || (queueLength == 0 && !exclusive)) return const [];

  final audio = state.audioInfo;
  String written(StreamFormat format) =>
      streamAttribution(null, format.codec, format.quality);
  final original = written(originalFormat(state));
  final sent = state.transcoded == null ? '' : written(playingFormat(state));
  final output = audio?.output;
  final durationMs = (audio?.durationMs ?? 0) > 0
      ? audio!.durationMs
      : track.duration * 1000;
  final decoded = audio == null
      ? ''
      : _stream(
          audio.bitsPerSample,
          audio.sampleRate,
          audio.channels,
          audio.sampleFormat,
        );

  return [
    (label: 'Title', value: track.title),
    if (track.album != null) (label: 'Album', value: _album(track.album!)),
    (label: 'ID', value: track.id),
    if (state.state != null) (label: 'State', value: state.state!.toValue()),
    if (state.index != null && !exclusive)
      (label: 'Index', value: '${state.index} / $queueLength'),
    (label: 'Position', value: formatClock(Duration(milliseconds: positionMs))),
    if (durationMs > 0)
      (
        label: 'Duration',
        value: formatClock(Duration(milliseconds: durationMs)),
      ),
    if (original.isNotEmpty) (label: 'Format', value: original),
    if (sent.isNotEmpty) (label: 'Sent as', value: sent),
    if (decoded.isNotEmpty) (label: 'Decoded', value: decoded),
    if (output != null)
      (
        label: 'Output',
        value:
            '${_stream(output.bitsPerSample, output.sampleRate, output.channels, output.sampleFormat)}'
            ' · ${output.access.name}',
      ),
    // The badge's absence is not knowing the samples were altered; only the
    // renderer's own signal path says that.
    if (output != null)
      (
        label: 'Path',
        value: bitPerfect
            ? 'Bit-perfect'
            : output.signalPath?.steps.any((step) => !step.bitPerfect) ?? false
            ? 'Altered'
            : 'Not established',
      ),
    if (state.streamUrl != null) (label: 'URL', value: state.streamUrl!),
  ];
}

String _album(Album album) =>
    album.year != null ? '${album.title} · ${album.year}' : album.title;

String _stream(
  int bitsPerSample,
  int sampleRate,
  int channels,
  String sampleFormat,
) {
  final khz = sampleRate % 1000 == 0
      ? (sampleRate / 1000).toStringAsFixed(0)
      : (sampleRate / 1000).toStringAsFixed(1);
  return [
    if (bitsPerSample > 0) bitDepthLabel(bitsPerSample, sampleFormat),
    if (sampleRate > 0) '$khz kHz',
    if (channels > 0) '$channels ch',
  ].join(' · ');
}

/// Technical read-out of the stream now playing, for when what comes out of
/// the speakers needs explaining. Show via [showKalinkaDialog].
class StreamInfoDialog extends ConsumerStatefulWidget {
  /// Opens the folder of the playing track's file, once the dialog has
  /// closed. Without it the folder opens in browsing.
  final ValueChanged<BrowseItem>? onOpenItem;

  const StreamInfoDialog({super.key, this.onOpenItem});

  @override
  ConsumerState<StreamInfoDialog> createState() => _StreamInfoDialogState();
}

class _StreamInfoDialogState extends ConsumerState<StreamInfoDialog> {
  /// Past this the fields scroll rather than growing the card.
  static const double _maxFieldsHeight = 440;

  bool _copying = false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerStateProvider);
    final bitPerfect = ref.watch(bitPerfectProvider);
    final fields = streamInfoFields(
      state,
      positionMs: ref.watch(playbackTimeMsProvider),
      queueLength: ref.watch(
        playQueueStateStoreProvider.select((s) => s.trackList.length),
      ),
      bitPerfect: bitPerfect,
      exclusive: ref.watch(
        playbackControlProvider.select((c) => c.isExclusive),
      ),
    );

    final sourceId = sourceOfId(state.currentTrack?.id ?? '');
    final stages = fields.isEmpty
        ? const <SignalStage>[]
        : signalStages(
            state,
            ref.watch(volumeStateProvider),
            bitPerfect: bitPerfect,
            source: ref.watch(
              sourceDisplayInfoProvider.select((m) => m[sourceId]?.title),
            ),
            renderer: ref.watch(
              rendererListProvider.select((s) => s.active?.friendlyName),
            ),
            inBrowser: ref.watch(playsInBrowserProvider),
          );
    final readings = stages.isEmpty
        ? const <DspReading>[]
        : dspReadings(
            state.audioInfo?.output?.signalPath,
            ref.watch(playbackEventsProvider),
          );

    final current = fields.isEmpty ? null : state.currentTrack;
    // A track queued before the server sent paths has none; its source
    // still knows.
    final fileTrack = current == null || current.filePath != null
        ? current
        : ref.watch(freshTrackProvider(current.id)).value;
    final file = fileTrack?.filePath;
    final canCopy =
        fields.isNotEmpty &&
        !ref.watch(localDisplayKioskProvider) &&
        !ref.watch(kioskActiveProvider);

    return KalinkaDialog(
      side: KalinkaDialogSide.player,
      // Greyscale, not accent — this reports, it isn't a CTA.
      icon: Icons.route_outlined,
      iconBeside: true,
      iconColor: KalinkaColors.textMuted,
      title: 'Signal path',
      message: fields.isEmpty
          ? 'Nothing is playing.'
          : state.currentTrack?.title,
      content: fields.isEmpty
          ? null
          : _buildFields(
              context,
              fields,
              stages,
              readings,
              file: file == null
                  ? null
                  : _FieldRow((
                      label: 'File',
                      value: file,
                    ), onTap: () => _showFile(fileTrack!)),
            ),
      actions: [
        if (canCopy)
          KalinkaButton(
            label: 'Copy',
            variant: KalinkaButtonVariant.neutral,
            fullWidth: true,
            enabled: !_copying,
            onTap: () => _copy(stages, readings, fields, file),
          ),
        KalinkaButton(
          label: 'Close',
          fullWidth: true,
          onTap: () => Navigator.pop(context),
        ),
      ],
    );
  }

  Future<void> _copy(
    List<SignalStage> stages,
    List<DspReading> readings,
    List<StreamInfoField> fields,
    String? file,
  ) async {
    if (_copying) return;
    setState(() => _copying = true);
    final text = [
      if (stages.isNotEmpty) ...[
        'Signal path',
        for (final stage in stages)
          [
            stage.label,
            if (stage.detail.isNotEmpty) ': ${stage.detail}',
            if (stage.bitPerfect case final kept?) ' [${stepMarkText(kept)}]',
          ].join(),
        for (final reading in readings) '${reading.label}: ${reading.value}',
        '',
      ],
      'Stream details',
      for (final field in fields) '${field.label}: ${field.value}',
      if (file != null) 'File: $file',
    ].join('\n');

    final toast = ref.read(toastProvider.notifier);
    try {
      await copyText(text);
    } catch (_) {
      if (!mounted) return;
      toast.show("Couldn't copy the signal path", isError: true, inPanel: true);
      return;
    } finally {
      if (mounted) setState(() => _copying = false);
    }
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    Navigator.pop(context);
    toast.show('Signal path copied', inPanel: true);
  }

  /// The file's popup over the dialog; a folder chosen there closes both.
  Future<void> _showFile(Track track) async {
    final open =
        widget.onOpenItem ??
        ref.read(searchSessionProvider.notifier).openBrowseItem;
    final folder = await showTrackFile(context, track, inPanel: true);
    if (folder == null || !mounted) return;
    Navigator.pop(context);
    open(folder);
  }

  Widget _buildFields(
    BuildContext context,
    List<StreamInfoField> fields,
    List<SignalStage> stages,
    List<DspReading> readings, {
    Widget? file,
  }) {
    // A share of the window as well as a fixed cap, or a phone held landscape
    // has no room left for the title and the actions.
    final height = MediaQuery.sizeOf(context).height * 0.52;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: height < _maxFieldsHeight ? height : _maxFieldsHeight,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (stages.isNotEmpty) ...[
              AudioSignalPath(stages),
              const SizedBox(height: 12),
            ],
            if (readings.isNotEmpty) ...[
              DspReadout(readings),
              const SizedBox(height: 12),
            ],
            Material(
              type: MaterialType.transparency,
              child: ExpansionTile(
                title: const Text('Stream details'),
                initiallyExpanded: stages.isEmpty,
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                textColor: KalinkaColors.textPrimary,
                collapsedTextColor: KalinkaColors.textSecondary,
                iconColor: KalinkaColors.textSecondary,
                collapsedIconColor: KalinkaColors.textSecondary,
                children: [for (final field in fields) _FieldRow(field), ?file],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FieldRow extends StatelessWidget {
  final StreamInfoField field;

  /// Makes the row a button, marked by a chevron.
  final VoidCallback? onTap;

  const _FieldRow(this.field, {this.onTap});

  @override
  Widget build(BuildContext context) {
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 62,
          child: Text(
            field.label.toUpperCase(),
            style: KalinkaTextStyles.streamInfoLabel,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            field.value,
            style: KalinkaTextStyles.streamInfoValue,
            // Long enough for a CDN URL, short enough that one field cannot
            // push the rest out of view.
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (onTap != null)
          const Padding(
            padding: EdgeInsets.only(left: 4, top: 2),
            child: Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: KalinkaColors.textSecondary,
            ),
          ),
      ],
    );
    final tap = onTap;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: tap == null
          ? row
          : Semantics(
              button: true,
              label: '${field.label} ${field.value}',
              onTapHint: 'copy it or open its folder',
              excludeSemantics: true,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  mouseCursor: clickCursor(interactive: true),
                  onTap: tap,
                  child: row,
                ),
              ),
            ),
    );
  }
}
