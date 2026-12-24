import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../playback_format_badge.dart';
import '../source_badge.dart' show SourceTile;

/// What the display says about a track.
@immutable
class KioskTrackLines {
  final String title;
  final String? artist;
  final String? album;

  /// Where the stream comes from and what it is, as the player says it:
  /// `Qobuz · FLAC 24-bit • 96 kHz`.
  final String? stream;

  /// The source whose tile leads [stream], where the player shows its badge.
  final String? source;

  const KioskTrackLines({
    required this.title,
    required this.artist,
    this.album,
    this.stream,
    this.source,
  });
}

/// The same credits sit beside a cover or underneath any of the visualisers.
/// With long text the block grows into the visualisation's space first.
class KioskTrackText extends StatelessWidget {
  const KioskTrackText({
    super.key,
    required this.lines,
    required this.scale,
    this.centred = false,
    this.compact = false,
  });

  final KioskTrackLines lines;
  final double scale;
  final bool centred;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    double s(double value) => scale * value;
    final artist = lines.artist;
    final album = lines.album;
    final stream = lines.stream;
    final source = lines.source;
    final soft = KalinkaColors.textPrimary.withValues(alpha: 0.76);
    final align = centred ? TextAlign.center : TextAlign.start;
    final credit = KalinkaFonts.sans(
      fontSize: s(compact ? 24 : 29),
      height: 1.2,
      fontWeight: FontWeight.w600,
      color: KalinkaColors.textPrimary,
    );
    return LayoutBuilder(
      builder: (context, box) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: centred ? Alignment.center : Alignment.centerLeft,
        child: SizedBox(
          width: box.maxWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: centred
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              SizedBox(height: s(10)),
              Text(
                lines.title,
                textAlign: align,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: KalinkaFonts.display(
                  fontSize: s(compact ? 38 : 48),
                  height: 1.15,
                  fontWeight: FontWeight.w500,
                  color: KalinkaColors.frost,
                ),
              ),
              if (artist != null || album != null) ...[
                SizedBox(height: s(compact ? 10 : 20)),
                if (compact)
                  Text.rich(
                    TextSpan(
                      style: credit,
                      children: [
                        if (artist != null) TextSpan(text: artist),
                        if (album != null)
                          TextSpan(
                            text: artist == null ? album : ' · $album',
                            style: credit.copyWith(
                              color: soft,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: align,
                  )
                else ...[
                  if (artist != null)
                    Text(
                      artist,
                      style: credit,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: align,
                    ),
                  if (album != null) ...[
                    if (artist != null) SizedBox(height: s(8)),
                    Text(
                      album,
                      textAlign: align,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: KalinkaFonts.sans(
                        fontSize: s(24),
                        height: 1.2,
                        color: soft,
                      ),
                    ),
                  ],
                ],
              ],
              if (stream != null || source != null) ...[
                SizedBox(height: s(compact ? 12 : 25)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (source != null) ...[
                      SourceTile(source: source, size: s(20)),
                      if (stream != null) SizedBox(width: s(8)),
                    ],
                    if (stream != null)
                      Flexible(
                        child: Text(
                          stream,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: KalinkaFonts.mono(
                            fontSize: s(16),
                            height: 1.25,
                            color: soft,
                          ),
                        ),
                      ),
                    PlaybackFormatBadge(scale: scale),
                  ],
                ),
              ] else
                PlaybackFormatBadge(scale: scale, margin: EdgeInsets.zero),
              SizedBox(height: s(compact ? 24 : 12)),
            ],
          ),
        ),
      ),
    );
  }
}
