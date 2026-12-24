import 'package:material_ui/material_ui.dart' show IconData, Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import '../data_model/kalinka_ws_api.dart';
import '../providers/kalinka_ws_api_provider.dart';

/// Sends the appropriate play/pause command based on the current player state.
///
/// [exclusive] is playback a plugin drives outside the queue: pause and resume
/// go to it, and nothing starts the queue, which would take the output back.
void sendPlayPauseCommand(
  WidgetRef ref,
  PlayerStateType? playerState, {
  bool exclusive = false,
}) {
  final command = playPauseCommand(playerState, exclusive: exclusive);
  if (command != null) {
    ref.read(kalinkaWsApiProvider).sendQueueCommand(command);
  }
}

/// A dedicated Play or Pause key requests a state. A combined key toggles.
QueueCommand? playPauseCommand(
  PlayerStateType? state, {
  required bool exclusive,
  bool? play,
}) {
  if (isPlayPauseDisabled(state, exclusive: exclusive)) return null;
  return switch (state) {
    PlayerStateType.playing when play != true => const QueueCommand.pause(
      paused: true,
    ),
    PlayerStateType.paused when play != false => const QueueCommand.pause(
      paused: false,
    ),
    PlayerStateType.stopped ||
    PlayerStateType.error when play != false => const QueueCommand.play(),
    _ => null,
  };
}

/// Returns the appropriate icon for the current player state.
IconData playPauseIcon(PlayerStateType? playerState, {double? size}) {
  if (playerState == PlayerStateType.playing) {
    return Icons.pause;
  } else if (playerState == PlayerStateType.buffering) {
    return Icons.hourglass_bottom;
  }
  return Icons.play_arrow;
}

/// Returns the appropriate filled icon for the current player state.
IconData playPauseFilledIcon(PlayerStateType? playerState) {
  if (playerState == PlayerStateType.playing) {
    return Icons.pause_circle_filled;
  } else if (playerState == PlayerStateType.buffering) {
    return Icons.hourglass_bottom;
  }
  return Icons.play_circle_filled;
}

/// Whether the play/pause button should be disabled: while buffering, and for
/// [exclusive] playback that is not playing or paused, which only its own app
/// starts.
bool isPlayPauseDisabled(
  PlayerStateType? playerState, {
  bool exclusive = false,
}) {
  if (exclusive) {
    return playerState != PlayerStateType.playing &&
        playerState != PlayerStateType.paused;
  }
  return playerState == PlayerStateType.buffering;
}

/// The playback clock as the app writes it everywhere: `m:ss`, and never a
/// negative one — a position before the start reads as the start.
String formatClock(Duration position) {
  final seconds = position.isNegative ? 0 : position.inSeconds;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// The encoded audio format when supplied, with the legacy MIME fallback for
/// older servers and sources that do not know their codec.
String audioFormatLabel(String? mimeType, {String? audioCodec}) {
  final codec = audioCodec?.trim().toLowerCase();
  if (codec == null || codec.isEmpty) return mimeTypeLabel(mimeType);
  return switch (codec) {
    'mp4a' || 'mp4a.40.2' || 'mp4a.40.5' || 'mp4a.40.29' => 'AAC',
    // Vorbis goes by the name of its files, which is the one it is known by.
    'vorbis' => 'OGG',
    _ => codec.toUpperCase(),
  };
}

/// Short label for a stream's MIME type — `FLAC`, `MP3` — or empty.
String mimeTypeLabel(String? mimeType) {
  if (mimeType == null) return '';
  if (mimeType == 'application/vnd.kalinka.pcm') return 'PCM';
  if (mimeType.contains('flac')) return 'FLAC';
  if (mimeType.contains('wav')) return 'WAV';
  if (mimeType.contains('mp3') || mimeType.contains('mpeg')) return 'MP3';
  if (mimeType.contains('aac')) return 'AAC';
  if (mimeType.contains('ogg') || mimeType.contains('vorbis')) return 'OGG';
  if (mimeType.contains('opus')) return 'OPUS';
  // An unregistered type is named without its `x-`: `audio/x-dsf` is DSF.
  final subtype = mimeType.split('/').last;
  return (subtype.startsWith('x-') ? subtype.substring(2) : subtype)
      .toUpperCase();
}

/// The line both players name a stream by, source first:
/// `Qobuz · FLAC 24-bit • 96 kHz`. Empty when nothing is known.
String streamAttribution(String? source, String mime, String quality) {
  final format = [mime, quality].where((p) => p.isNotEmpty).join(' ');
  return [source ?? '', format].where((p) => p.isNotEmpty).join(' · ');
}

/// Resolution of a stream — `24-bit • 96 kHz` — or empty when unknown.
String audioQualityLabel(AudioInfo? audioInfo) {
  if (audioInfo == null) return '';
  final parts = <String>[];
  if (audioInfo.bitsPerSample > 0) {
    parts.add('${audioInfo.bitsPerSample}-bit');
  }
  final sampleRate = audioInfo.sampleRate;
  if (sampleRate > 0) parts.add('${_kilohertz(sampleRate)} kHz');
  return parts.join(' • ');
}

/// A rate in kHz as it is written: `96`, `44.1`.
String _kilohertz(int hz) =>
    (hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1);

/// The format a track's source keeps it in, known before it plays, in
/// full: `FLAC 24/96`, `DSD64`, `MP3`. Empty where the source says nothing.
String trackFormatLabel(Track? track) => _trackFormat(track, spoken: false);

/// [trackFormatLabel] in words, for a screen reader: `FLAC, 24-bit, 96 kHz`.
String trackFormatSpoken(Track? track) => _trackFormat(track, spoken: true);

/// A sampling rate as it is written: `96 kHz`, `44.1 kHz`, `2.8 MHz`.
String sampleRateLabel(int hz) => hz >= 1000000
    ? '${(hz / 1000000).toStringAsFixed(1)} MHz'
    : '${_kilohertz(hz)} kHz';

/// What a format is, as coarsely as a row marks it.
enum TrackFormatGrade {
  /// One-bit audio at a multiple of the CD's rate.
  dsd,

  /// Lossless past what a CD holds: more than 16 bits, or more than 48 kHz.
  hiRes,

  /// Lossless at a CD's resolution.
  cd,

  /// Lossless, at a resolution its source leaves out.
  lossless,

  /// Samples given up for room.
  lossy,

  /// A container, with nothing said of the audio inside.
  unknown,
}

/// The mark a track's row gives its format: one word for its grade, and the
/// figures behind the word for whoever asks.
class TrackFormatMark {
  /// `HI-RES`, `CD` or `DSD`, or the codec's name where that says more:
  /// `MP3` for a lossy track, `FLAC` for one of unknown resolution.
  final String label;
  final TrackFormatGrade grade;

  /// As [trackFormatLabel] writes it.
  final String detail;

  /// As [trackFormatSpoken] says it.
  final String spoken;

  /// `FLAC`, `MP3`; empty where the source gives figures and no name.
  final String codec;

  /// Zero where the source leaves them out, as a lossy track's depth is.
  final int bitsPerSample;
  final int sampleRate;

  const TrackFormatMark({
    required this.label,
    required this.grade,
    required this.detail,
    required this.spoken,
    this.codec = '',
    this.bitsPerSample = 0,
    this.sampleRate = 0,
  });
}

const _dsdCodecs = {'DSD', 'DSF', 'DFF'};
const _lossyCodecs = {'MP3', 'AAC', 'OGG', 'OPUS', 'WMA', 'MPC', 'MUSEPACK'};
const _losslessCodecs = {'FLAC', 'ALAC', 'WAV', 'AIFF', 'PCM', 'APE', 'WV'};

/// The mark for [track]'s row, null where its source says nothing of its
/// format: a bare row means unknown, never CD quality.
TrackFormatMark? trackFormatMark(Track? track) {
  final detail = trackFormatLabel(track);
  if (track == null || detail.isEmpty) return null;
  final codec = audioFormatLabel(track.mimeType, audioCodec: track.audioCodec);
  final rate = track.sampleRate ?? 0;
  final bits = _depth(codec, track.bitsPerSample);
  final (label, grade) = _grade(codec, bits, rate);
  return TrackFormatMark(
    label: label,
    grade: grade,
    detail: detail,
    spoken: trackFormatSpoken(track),
    codec: codec,
    bitsPerSample: bits,
    sampleRate: rate,
  );
}

/// The depth [codec] keeps its samples at, zero where it keeps none:
/// whatever depth a decoder reports for it, a lossy codec has none.
int _depth(String codec, int? bits) =>
    _lossyCodecs.contains(codec) ? 0 : bits ?? 0;

(String, TrackFormatGrade) _grade(String codec, int bits, int rate) {
  if (bits == 1 || _dsdCodecs.contains(codec)) {
    return ('DSD', TrackFormatGrade.dsd);
  }
  if (_lossyCodecs.contains(codec)) return (codec, TrackFormatGrade.lossy);
  // A rate alone grades only a codec known to lose nothing: a container
  // that names no codec may hold lossy audio at any rate.
  final lossless = bits > 0 || _losslessCodecs.contains(codec);
  if (bits > 16 || lossless && rate > 48000) {
    return ('HI-RES', TrackFormatGrade.hiRes);
  }
  if (bits > 0 && rate > 0) return ('CD', TrackFormatGrade.cd);
  // No resolution to grade it by: the codec is all there is to say.
  return (
    codec,
    _losslessCodecs.contains(codec)
        ? TrackFormatGrade.lossless
        : TrackFormatGrade.unknown,
  );
}

String _trackFormat(Track? track, {required bool spoken}) {
  if (track == null) return '';
  final codec = audioFormatLabel(track.mimeType, audioCodec: track.audioCodec);
  final rate = track.sampleRate ?? 0;
  final bits = _depth(codec, track.bitsPerSample);
  // One bit a sample is DSD, which goes by its multiple of the CD's rate.
  if (bits == 1 || _dsdCodecs.contains(codec)) {
    return rate > 0 && rate % 44100 == 0 ? 'DSD${rate ~/ 44100}' : 'DSD';
  }
  // Figures with no format to name and no grade to give are no word for a
  // row: a rate alone, or a CD's depth with no rate, says nothing to show.
  if (_grade(codec, bits, rate).$1.isEmpty) return '';
  // A lossy track has a rate and no depth, and its codec says enough. Any
  // other source may give a depth or a rate alone, and that much is said.
  final resolution = switch ((bits, rate)) {
    (0, 0) => '',
    (_, 0) => '$bits-bit',
    (0, _) => _lossyCodecs.contains(codec) ? '' : '${_kilohertz(rate)} kHz',
    _ =>
      spoken
          ? '$bits-bit, ${_kilohertz(rate)} kHz'
          : '$bits/${_kilohertz(rate)}',
  };
  return [
    codec,
    resolution,
  ].where((part) => part.isNotEmpty).join(spoken ? ', ' : ' ');
}
