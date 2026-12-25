import '../utils/playback_utils.dart' show audioFormatLabel;
import 'data_model.dart';
import 'playqueue_events.dart';

enum ReportCategory {
  playback('Playback and audio'),
  library('Library and indexing'),
  sources('Music sources and plugins'),
  storage('Drives and network shares'),
  app('App and controls'),
  connection('Connecting to a streamer'),
  other('Other');

  const ReportCategory(this.label);
  final String label;

  bool get isApp => this == app || this == connection;
  String get repository => isApp ? 'KalinkaAI' : 'KalinkaPlayer';
}

/// Only known values may cross from a server response into a public draft.
/// Never copy a track, URL, device label, DSP preset or error message.
const _steps = {
  'channels',
  'float',
  'fir',
  'peq',
  'preamp',
  'dsd_gain',
  'volume',
  'dither',
  'integer',
  'zero_padding',
  'repack',
  'dsd_to_pcm',
  'resample',
  'encode',
  'sent',
};
const _codecs = {
  'PCM',
  'FLAC',
  'ALAC',
  'WAV',
  'MP3',
  'OGG',
  'OPUS',
  'AAC',
  'DSD',
  'DSF',
  'DFF',
};
const _sources = {
  'localfiles',
  'qobuz',
  'tidal',
  'webradio',
  'spotify',
  'airplay',
  'roon',
};
final _format = RegExp(
  r'^(?:PCM_?|DoP_|DSD_?)?(?:FLOAT|[SFU])?(?:16|24|32|64)?(?:_3)?(?:_LE|_BE)?$',
);

String _audio(String format, int rate, int bits, int channels) => [
  if (format.isNotEmpty && _format.hasMatch(format)) format,
  if (rate > 0) '$rate Hz',
  if (bits > 0) '$bits-bit',
  if (channels > 0) '$channels ch',
].join(' · ');

Map<String, String> _playbackDetails(
  PlayQueueState queue, {
  PlayQueueState? previous,
}) {
  final state = queue.playbackState;
  final audio = state.audioInfo ?? previous?.playbackState.audioInfo;
  final output = audio?.output ?? previous?.playbackState.audioInfo?.output;
  final steps = output?.signalPath?.steps;
  // Renderer rows in a replay are unflagged. Use the ID from the same
  // queue update as the audio, even if the user switches outputs later.
  final renderer = queue.renderers
      ?.where((row) => row.rendererId == queue.currentRendererId)
      .firstOrNull;
  final source =
      queue.playbackControl.pluginId ??
      RegExp(r'^kalinka:([^:]+):')
          .firstMatch(queue.nowPlayingTrack?.id ?? '')?[1];
  final codec = audioFormatLabel(
    state.mimeType ?? previous?.playbackState.mimeType,
    audioCodec: state.audioCodec ?? previous?.playbackState.audioCodec,
  );
  final events = {
    ...?previous?.currentPlaybackEvents,
    ...queue.currentPlaybackEvents,
  };
  final input = audio == null
      ? ''
      : _audio(
          audio.sampleFormat,
          audio.sampleRate,
          audio.bitsPerSample,
          audio.channels,
        );
  final device = output == null
      ? ''
      : _audio(
          output.sampleFormat,
          output.sampleRate,
          output.bitsPerSample,
          output.channels,
        );
  return {
    'Renderer': ?_version(renderer?.softwareVersion),
    if (renderer != null &&
        const {
          'alsa',
          'pipewire',
          'pulse',
          'web',
          'coreaudio',
          'wasapi',
        }.contains(renderer.audioBackend))
      'Audio backend': renderer.audioBackend,
    if (source != null && _sources.contains(source)) 'Source': source,
    if (_codecs.contains(codec)) 'Codec': codec,
    if (input.isNotEmpty) 'Decoded audio': input,
    if (steps != null && steps.isNotEmpty)
      'Signal path': steps
          .take(16)
          .map((step) => _steps.contains(step.kind) ? step.kind : 'other')
          .join(' → '),
    if (device.isNotEmpty) 'Audio output': device,
    if (output != null && output.access != DeviceAccess.unknown)
      'Device access': output.access.name,
    if (events.containsKey('output_underrun'))
      'Output underrun': 'Reported during this play',
    if (events['clipping']?['clipped_samples'] case final int count
        when count > 0)
      'Clipped samples': '$count',
  };
}

/// A snapshot belongs to one incident. Retain no reference to the source
/// objects, which may contain personal data and change before review.
class ReportIncident {
  final ReportCategory category;
  final String description;
  final DateTime? observedAt;
  final Map<String, String> details;

  const ReportIncident._(
    this.category,
    this.description,
    this.observedAt,
    this.details,
  );

  static const connection = ReportIncident._(
    ReportCategory.connection,
    'The app could not connect to the streamer.',
    null,
    {},
  );

  factory ReportIncident.mount({required bool network, DateTime? observedAt}) =>
      ReportIncident._(
        ReportCategory.storage,
        network
            ? 'The network share failed to mount.'
            : 'The drive failed to mount.',
        observedAt,
        const {},
      );

  factory ReportIncident.playback(
    PlayQueueState failed, {
    PlayQueueState? previous,
  }) {
    final playback = failed.playbackState;
    // The server clears play_id on ERROR. Recover the last format and
    // events only for the same queue entry, source and renderer.
    final usePrevious =
        previous != null &&
        previous.currentRendererId == failed.currentRendererId &&
        previous.playbackControl.pluginId == failed.playbackControl.pluginId &&
        previous.nowPlayingTrack?.id == failed.nowPlayingTrack?.id &&
        previous.playbackState.index == playback.index &&
        (playback.playId != null
            ? playback.playId == previous.playbackState.playId
            : failed.nowPlayingTrack != null &&
                  const {
                    PlayerStateType.playing,
                    PlayerStateType.paused,
                    PlayerStateType.buffering,
                  }.contains(previous.playbackState.state));
    return ReportIncident._(
      ReportCategory.playback,
      switch (playback.message?.trim()) {
        'Poll error' || 'Internal error: Poll error' =>
          'Playback failed with an audio device poll error.',
        'Unsupported codec' =>
          'Playback failed with an unsupported codec error.',
        _ => 'Playback failed.',
      },
      DateTime.now().toUtc(),
      Map.unmodifiable(
        _playbackDetails(failed, previous: usePrevious ? previous : null),
      ),
    );
  }
}

String? _version(String? raw) {
  if (raw == null || raw.length > 48) return null;
  return RegExp(
        r'^v?\d+\.\d+\.\d+(?:[-.]?(?:alpha|beta|rc|dev)\.?\d+)?'
        r'(?:(?:-\d+)?-g[0-9a-f]+)?(?:-dirty)?(?:\+(?:\d+|g[0-9a-f]+))?$',
      ).hasMatch(raw)
      ? raw
      : null;
}

class ReportDiagnostics {
  final String? appVersion;
  final String? serverVersion;
  final Map<String, String> details;

  ReportDiagnostics({
    required String platform,
    required String connection,
    String? app,
    String? server,
    String? supervisor,
    ReportIncident? incident,
    PlayQueueState? queue,
  }) : appVersion = _version(app),
       serverVersion = _version(server),
       details = Map.unmodifiable({
         'Client': platform,
         'Connection': connection,
         'Supervisor': ?_version(supervisor),
         if (incident?.observedAt case final time?)
           'Observed at': '${time.toUtc().toIso8601String().split('.').first}Z',
         if (incident != null)
           ...incident.details
         else if (queue != null)
           ..._playbackDetails(queue),
       });
}

/// Immutable from the moment the user enters review. All outgoing text,
/// including the clipboard fallback, comes from this same draft.
class ProblemReport {
  final ReportCategory category;
  final String happened;
  final String expected;
  final String when;
  final ReportDiagnostics? diagnostics;

  ProblemReport({
    required this.category,
    required this.happened,
    required this.expected,
    required this.when,
    this.diagnostics,
  });

  String get title {
    final line = happened.trim().split('\n').first.trim();
    return String.fromCharCodes(line.runes.take(96));
  }

  String get body => [
    happened.trim(),
    if (expected.trim().isNotEmpty)
      '**Expected behaviour**\n${expected.trim()}',
    '**Category** · ${category.label}\n\n**When** · $when',
    if (diagnostics case final info?)
      [
        '**Diagnostics**',
        for (final entry in info.details.entries)
          '- ${entry.key} · ${entry.value}',
        if (!category.isApp && info.appVersion != null)
          '- App version · ${info.appVersion}',
      ].join('\n'),
  ].join('\n\n');

  Map<String, String> get versionFields => {
    if (category.isApp) 'App version': ?diagnostics?.appVersion,
    'Kalinka server version': ?diagnostics?.serverVersion,
  };

  String get text => [
    body,
    for (final entry in versionFields.entries)
      '- ${entry.key} · ${entry.value}',
  ].join('\n');

  // Both repositories disable blank issues. These keys are field IDs in
  // .github/ISSUE_TEMPLATE/bug_report.yml. Leave attestations to the user.
  Uri _form({required bool includeBody}) => Uri.https(
    'github.com',
    '/Kalinka-Player/${category.repository}/issues/new',
    {
      'template': 'bug_report.yml',
      'title': title,
      if (includeBody) 'what-happened': body,
      if (category.isApp) 'app-version': ?diagnostics?.appVersion,
      'kalinka-server-version': ?diagnostics?.serverVersion,
    },
  );

  // Bound the encoded URL, not the number of characters in the editor.
  late final Uri _prefilled = _form(includeBody: true);
  bool get needsPaste => _prefilled.toString().length > 2000;
  Uri get uri => needsPaste ? _form(includeBody: false) : _prefilled;
}
