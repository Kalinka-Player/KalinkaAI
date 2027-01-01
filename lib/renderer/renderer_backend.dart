/// Audio backend for one source at a time. Queue behavior lives in the engine.
library;

import 'dart:async';

/// One container a backend decodes, under its renderer-protocol name, with
/// the codecs it decodes inside where the container holds several.
class PlayableContainer {
  final String mediaType;
  final List<String> codecs;

  final bool frameRanges;

  const PlayableContainer(
    this.mediaType, [
    this.codecs = const [],
    this.frameRanges = false,
  ]);
}

/// Half-open, in decoded frames of the original disc.
typedef PlaybackRange = ({int start, int end, int rate});

typedef PlaybackItem = ({
  String uri,
  String mimeType,
  int startOffsetMs,
  PlaybackRange? range,
});

/// A reader clock in frames relative to the current HTTP response.
abstract interface class MusicOutput {
  bool get supportsMusic;
  ({int frame, int queued})? get playout;
}

enum MeterMode { off, levels, spectrum }

/// An output that can measure the audio before software volume.
abstract interface class MeterOutput {
  bool get supportsMetering;
  void setMeterMode(MeterMode mode);
}

abstract interface class RendererAudioBackend {
  /// Every container this backend decodes; empty when it cannot tell.
  List<PlayableContainer> get formats;

  /// The rate the output resamples everything to, or null when unknown.
  int? get mixRateHz;

  /// The queue head after the current source. Null withdraws it.
  void prepareNext(PlaybackItem? item);

  /// Load [uri] and start playing it, replacing whatever was loaded.
  /// [mimeType] is the type the source was declared as, which picks how it
  /// is decoded. [startOffsetMs] begins the source partway in; positions
  /// and seeks are relative to [range]. Only [advance] may take over audio
  /// already scheduled at the end of the preceding track.
  void play({
    required String uri,
    required String mimeType,
    required int startOffsetMs,
    required int generation,
    PlaybackRange? range,
    bool advance = false,
  });

  void pause();

  void resume();

  /// Tear down; nothing is loaded afterwards.
  void stop();

  void seek(int positionMs);

  /// Software gain, 0.0–1.0.
  void setVolume(double fraction);

  int get positionMs;

  bool get isPaused;

  Stream<BackendEvent> get events;

  void dispose();
}

enum BackendErrorKind { network, decode, internal }

sealed class BackendEvent {
  /// Identifies the [play] call this event belongs to. Events from a replaced
  /// media element can arrive late; the engine must ignore an old generation.
  final int generation;

  const BackendEvent(this.generation);
}

/// Audio is audibly progressing (initial start, after a stall or a seek).
class BackendPlaying extends BackendEvent {
  const BackendPlaying(super.generation);
}

/// Playback halted to buffer; a [BackendPlaying] follows when it recovers.
class BackendStalled extends BackendEvent {
  const BackendStalled(super.generation);
}

/// Paused outside the protocol — browser media keys, or a seek that settled
/// while paused. The engine's own pause command does not need this.
class BackendPaused extends BackendEvent {
  const BackendPaused(super.generation);
}

/// The loaded source ran to its end.
class BackendEnded extends BackendEvent {
  const BackendEnded(super.generation);
}

/// The browser output and, when the decoder exposes it, the source format.
class BackendDeviceFormat extends BackendEvent {
  final ({int rate, int channels, int depth})? decoded;
  final int sampleRateHz;
  final int channels;
  final int bitsPerSample;
  final String sampleFormat;

  const BackendDeviceFormat(
    super.generation, {
    this.decoded,
    required this.sampleRateHz,
    required this.channels,
    required this.bitsPerSample,
    required this.sampleFormat,
  });
}

/// The browser's mix rate or ability to measure the current source changed.
class BackendCapabilitiesChanged extends BackendEvent {
  const BackendCapabilitiesChanged() : super(0);
}

/// Consecutive stereo windows, with one optional third-octave spectrum each.
class BackendLevels extends BackendEvent {
  final int windowUs;
  final List<double> peak;
  final List<double> rms;
  final List<int> spectrum;

  const BackendLevels(
    super.generation, {
    required this.windowUs,
    required this.peak,
    required this.rms,
    this.spectrum = const [],
  });
}

/// How long the loaded source runs. Separate from the device, which is known
/// for a live stream whose length never will be.
class BackendDuration extends BackendEvent {
  final int durationMs;

  const BackendDuration(super.generation, {required this.durationMs});
}

/// The loaded source cannot play.
class BackendFailed extends BackendEvent {
  final BackendErrorKind kind;
  final String message;
  const BackendFailed(super.generation, this.kind, this.message);
}

const musicPcmMimeType = 'application/vnd.kalinka.music-pcm';

bool isMusicStream(String mimeType, String uri) {
  if (mimeType == musicPcmMimeType) return true;
  if (mimeType != 'audio/flac' && mimeType != 'audio/ogg') return false;
  final location = Uri.tryParse(uri);
  return location != null &&
      location.path.startsWith('/stream/') &&
      location.queryParameters.containsKey('epoch');
}
