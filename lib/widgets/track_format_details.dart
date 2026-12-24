import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../utils/playback_utils.dart';
import 'kalinka_bottom_sheet.dart';
import 'overlay_card.dart';
import 'track_format_badge.dart';

/// Opens what a track's format badge stands for: the grade in words, what
/// that means for the sound, and the figures behind it. A sheet on a phone;
/// on a wide window a small dialog that points at the badge.
Future<void> showTrackFormatDetails(
  BuildContext context,
  TrackFormatMark mark,
) => showKalinkaBottomSheet<void>(
  context: context,
  useBeak: true,
  dialogMaxWidth: 360,
  contentBuilder: (_) => TrackFormatDetails(mark: mark),
);

/// The body of [showTrackFormatDetails].
class TrackFormatDetails extends StatelessWidget {
  final TrackFormatMark mark;

  const TrackFormatDetails({super.key, required this.mark});

  /// The grade as a name: what the badge's one word is short for.
  static String nameOf(TrackFormatMark mark) => switch (mark.grade) {
    TrackFormatGrade.dsd => mark.detail,
    TrackFormatGrade.hiRes => 'Hi-res audio',
    TrackFormatGrade.cd => 'CD quality',
    TrackFormatGrade.lossless => '${mark.codec}, lossless',
    TrackFormatGrade.lossy => '${mark.codec}, lossy',
    TrackFormatGrade.unknown => '${mark.codec}, quality unknown',
  };

  /// What the grade means for the sound.
  static String explain(TrackFormatMark mark) {
    switch (mark.grade) {
      case TrackFormatGrade.dsd:
        final rate = mark.sampleRate;
        final multiple = rate > 0 && rate % 44100 == 0
            ? ' ${mark.detail} samples ${rate ~/ 44100} times as often as a CD.'
            : '';
        return 'One-bit audio sampled millions of times a second, the '
            'format of the Super Audio CD.$multiple';
      case TrackFormatGrade.hiRes:
        return 'Lossless, at a finer resolution than a CD\'s 16-bit, '
            '44.1 kHz. Nothing of the recording is left out.';
      case TrackFormatGrade.cd:
        return 'Lossless, at the resolution of a CD. Nothing of the '
            'recording is left out.';
      case TrackFormatGrade.lossless:
        return 'Nothing of the recording is left out. The source does not '
            'say enough of its resolution to grade it.';
      case TrackFormatGrade.lossy:
        return 'Compressed to save room by leaving out detail the ear is '
            'least likely to miss. It is not an exact copy of the recording.';
      case TrackFormatGrade.unknown:
        return 'The source names the file\'s container and not the audio '
            'inside it, so there is no telling how it was encoded.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final facts = [
      // DSD is named in the heading; its file's container is no codec.
      if (mark.codec.isNotEmpty && mark.grade != TrackFormatGrade.dsd)
        ('Codec', mark.codec),
      if (mark.bitsPerSample > 0) ('Bit depth', '${mark.bitsPerSample}-bit'),
      if (mark.sampleRate > 0)
        ('Sampling rate', sampleRateLabel(mark.sampleRate)),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A sheet's header, with the grade's name beside its × in place of
        // a summary under the label.
        Padding(
          padding: const EdgeInsets.fromLTRB(kSheetGutter, 16, 12, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('AUDIO FORMAT', style: KalinkaTextStyles.sectionLabel),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        TrackFormatBadge(mark: mark, opens: false),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            nameOf(mark),
                            style: KalinkaTextStyles.cardTitle,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              OverlayCloseButton(
                onTap: () => Navigator.of(context).pop(),
                label: 'Close',
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            kSheetGutter,
            10,
            kSheetGutter,
            16,
          ),
          child: Text(explain(mark), style: KalinkaTextStyles.dialogBody),
        ),
        if (facts.isNotEmpty) ...[
          const SheetDivider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              kSheetGutter,
              10,
              kSheetGutter,
              2,
            ),
            child: Column(
              children: [
                for (final (name, value) in facts)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            style: KalinkaTextStyles.dialogBody.copyWith(
                              height: 1.3,
                            ),
                          ),
                        ),
                        Text(
                          value,
                          style: KalinkaTextStyles.trackFormatFigures.copyWith(
                            fontSize: KalinkaTypography.baseSize + 2,
                            color: KalinkaColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
      ],
    );
  }
}
