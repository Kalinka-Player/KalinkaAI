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

/// A stream's format in two parts: `FLAC` and `24-bit • 96 kHz`, `DSD64` and
/// `2.8 MHz`, `MP3` and `44.1 kHz`. Both are empty where nothing is known.
typedef StreamFormat = ({String codec, String quality});

/// What the output is sent for the playing track, transcoded or not.
StreamFormat playingFormat(PlaybackState state) {
  if (state.transcoded case final sent?) {
    return _streamFormat(
      audioFormatLabel(sent.mimeType, audioCodec: sent.audioCodec),
      sent.sampleRate,
      sent.bitsPerSample,
    );
  }
  if (!_isLoaded(state)) return _streamFormat('', 0, 0);
  final codec = audioFormatLabel(state.mimeType, audioCodec: state.audioCodec);
  // A browser playing a file itself does not know its figures.
  final track = _listedAs(codec, state.currentTrack);
  return _streamFormat(
    codec.isNotEmpty ? codec : trackCodecLabel(track),
    _known(state.audioInfo?.sampleRate) ?? track?.sampleRate,
    _known(state.audioInfo?.bitsPerSample) ?? track?.bitsPerSample,
  );
}

/// What the playing track is kept in, before anything is done to it.
StreamFormat originalFormat(PlaybackState state) {
  if (!_isLoaded(state)) return _streamFormat('', 0, 0);
  final (:codec, :hz, :depth) = _kept(state);
  return _streamFormat(codec, hz, depth);
}

/// The sample rate the playing track is kept at; zero when unknown.
int originalRate(PlaybackState state) => _kept(state).hz ?? 0;

/// What the source leaves out is taken from the stream.
({String codec, int? hz, int? depth}) _kept(PlaybackState state) {
  final opened = audioFormatLabel(state.mimeType, audioCodec: state.audioCodec);
  final track = state.currentTrack;
  final audio = state.audioInfo;
  final kept = trackCodecLabel(track);
  if (_plainCodecs.contains(opened)) {
    final listed = _listedAs(opened, track);
    return (
      codec: opened,
      hz: _known(audio?.sampleRate) ?? listed?.sampleRate,
      depth: _known(audio?.bitsPerSample) ?? listed?.bitsPerSample,
    );
  }
  return (
    codec: kept.isNotEmpty ? kept : opened,
    hz: track?.sampleRate ?? audio?.sampleRate,
    depth: track?.bitsPerSample ?? audio?.bitsPerSample,
  );
}

/// [track], unless its listing is of another codec than was [opened]: it can
/// predate a change of streaming quality.
Track? _listedAs(String opened, Track? track) =>
    !_plainCodecs.contains(opened) || opened == trackCodecLabel(track)
    ? track
    : null;

/// Labels that name a codec, not just a container one may be in.
const _plainCodecs = {'FLAC', 'MP3', 'AAC', 'OPUS'};

/// The codec [track]'s source keeps it in, or empty.
String trackCodecLabel(Track? track) =>
    track == null ? '' : _codecLabel(track.format);

String _codecLabel(StoredFormat format) =>
    audioFormatLabel(format.mimeType, audioCodec: format.audioCodec);

bool _isLoaded(PlaybackState state) =>
    state.mimeType != null ||
    state.audioCodec != null ||
    _known(state.audioInfo?.sampleRate) != null;

/// [figure], unless it is the zero that stands for an unknown one.
int? _known(int? figure) => figure == 0 ? null : figure;

StreamFormat _streamFormat(String codec, int? hz, int? depth) {
  final rate = hz ?? 0;
  final bits = _depth(codec, depth);
  final dsd = bits == 1 || _dsdCodecs.contains(codec);
  return (
    codec: dsd ? _dsdLabel(rate) : codec,
    quality: [
      if (bits > 0 && !dsd) '$bits-bit',
      if (rate > 0) sampleRateLabel(rate),
    ].join(' • '),
  );
}

/// DSD goes by its multiple of the CD's rate.
String _dsdLabel(int rate) =>
    rate > 0 && rate % 44100 == 0 ? 'DSD${rate ~/ 44100}' : 'DSD';

/// A sample's depth, `24-bit` or `32-bit float`.
String bitDepthLabel(int bits, String sampleFormat) =>
    '$bits-bit${sampleFormat.contains('FLOAT') ? ' float' : ''}';

/// A rate in kHz as it is written: `96`, `44.1`.
String _kilohertz(int hz) =>
    (hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1);

/// The format a track's source keeps it in, known before it plays, in
/// full: `FLAC 24/96`, `DSD64`, `MP3`. Empty where the source says nothing.
String trackFormatLabel(Track? track) =>
    track == null ? '' : _formatText(track.format, spoken: false);

/// [trackFormatLabel] in words, for a screen reader: `FLAC, 24-bit, 96 kHz`.
String trackFormatSpoken(Track? track) =>
    track == null ? '' : _formatText(track.format, spoken: true);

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
TrackFormatMark? trackFormatMark(Track? track) =>
    track == null ? null : _formatMark(track.format);

/// The marks for a folder's [formats], one for each word its tracks' rows
/// would show. A mark that stands for several formats gives no figures.
List<TrackFormatMark> formatMarks(Iterable<StoredFormat> formats) {
  final marks = <String, TrackFormatMark>{};
  for (final mark in formats.map(_formatMark).nonNulls) {
    marks.update(
      mark.label,
      (first) => first.detail == mark.detail
          ? first
          : TrackFormatMark(
              label: mark.label,
              grade: mark.grade,
              detail: mark.label,
              spoken: mark.label,
            ),
      ifAbsent: () => mark,
    );
  }
  return marks.values.toList();
}

/// Whether a folder's row has anything to say of its [contents].
bool namesContents(CatalogContents? contents) =>
    contents != null &&
    (contents.folders > 0 ||
        contents.formats.any((format) => _formatMark(format) != null));

TrackFormatMark? _formatMark(StoredFormat format) {
  final detail = _formatText(format, spoken: false);
  if (detail.isEmpty) return null;
  final codec = _codecLabel(format);
  final rate = format.sampleRate ?? 0;
  final bits = _depth(codec, format.bitsPerSample);
  final (label, grade) = _grade(codec, bits, rate);
  return TrackFormatMark(
    label: label,
    grade: grade,
    detail: detail,
    spoken: _formatText(format, spoken: true),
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

String _formatText(StoredFormat format, {required bool spoken}) {
  final codec = _codecLabel(format);
  final rate = format.sampleRate ?? 0;
  final bits = _depth(codec, format.bitsPerSample);
  if (bits == 1 || _dsdCodecs.contains(codec)) return _dsdLabel(rate);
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
