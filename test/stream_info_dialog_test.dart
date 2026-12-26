import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/data_model/playqueue_events.dart';
import 'package:kalinka/providers/app_state_provider.dart';
import 'package:kalinka/providers/bit_perfect_provider.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/kiosk_provider.dart';
import 'package:kalinka/providers/playback_time_provider.dart';
import 'package:kalinka/providers/renderer_provider.dart';
import 'package:kalinka/providers/source_modules_provider.dart';
import 'package:kalinka/providers/toast_provider.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/audio_signal_path.dart';
import 'package:kalinka/widgets/kalinka_button.dart';
import 'package:kalinka/widgets/kalinka_dialog.dart';
import 'package:kalinka/widgets/stream_info_dialog.dart';

import 'support/focus.dart';

// The dialog is a debug read-out of /queue/state, so what it must get right is
// which fields it takes from the state and how it renders a value the server
// did not send.

const _file = '/music/Chopin/Nocturnes/42 Sonata.flac';
const _folder = 'kalinka:localfiles:catalog:folder.L211c2lj';

Track _track({String? filePath}) => Track(
  id: 'kalinka:localfiles:track:42',
  title: 'Sonata',
  duration: 296,
  album: Album(
    id: 'kalinka:localfiles:album:7',
    title: 'Nocturnes',
    year: 1899,
  ),
  filePath: filePath,
  folderId: filePath == null ? null : _folder,
);

/// Answers for the playing track as its source tells it now, with [file]
/// for its path, and for the folder that file is in.
class _Api implements KalinkaPlayerProxy {
  _Api({this.file});

  final String? file;

  @override
  Future<BrowseItem> getMetadata(String id) async => BrowseItem.fromJson({
    'id': id,
    'name': 'Nocturnes',
    'can_browse': true,
    'can_add': true,
    if (id.contains(':track:'))
      'track': {
        'id': id,
        'title': 'Sonata',
        'duration': 296,
        'file_path': ?file,
        if (file != null) 'folder_id': _folder,
      },
  });

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

PlaybackState _playing({String? streamUrl, String? filePath}) => PlaybackState(
  state: PlayerStateType.playing,
  currentTrack: _track(filePath: filePath),
  index: 3,
  position: 83000,
  mimeType: 'FLAC',
  audioInfo: AudioInfo(
    sampleRate: 44100,
    bitsPerSample: 16,
    channels: 2,
    durationMs: 296000,
  ),
  streamUrl: streamUrl,
);

String? _valueOf(List<StreamInfoField> fields, String label) {
  for (final field in fields) {
    if (field.label == label) return field.value;
  }
  return null;
}

class _SettableQueueNotifier extends PlayQueueStateStore {
  _SettableQueueNotifier(this._initialState);
  final PlayQueueState _initialState;

  @override
  PlayQueueState build() => _initialState;
}

class _FakePlaybackTimeNotifier extends PlaybackTimeMsNotifier {
  @override
  int build() => 83000;
}

class _Renderers extends RendererListNotifier {
  @override
  RendererListState build() => const RendererListState();
}

/// A DSD track the renderer converts, as the server reports it.
PlaybackState _converted() => _playing()
  ..mimeType = 'audio/dsf'
  ..audioInfo = AudioInfo.fromJson({
    'sample_format': 'DSD',
    'sample_rate': 2822400,
    'bits_per_sample': 1,
    'channels': 2,
    'duration_ms': 1000,
    'output': {
      'sample_format': 'PCM24_LE',
      'sample_rate': 176400,
      'bits_per_sample': 24,
      'channels': 2,
      'access': 'exclusive',
      'lossless_path': false,
      'signal_path': {
        'steps': [
          {
            'kind': 'dsd_to_pcm',
            'name': 'DSD to PCM',
            'summary': 'DSD64 to 176.4 kHz, 30 kHz filter',
          },
          {'kind': 'dsd_gain', 'name': 'DSD gain', 'summary': '+2.8 dB'},
          {'kind': 'dither', 'name': 'Dither', 'summary': 'TPDF at 24 bits'},
        ],
        'latency_ms': 0.3,
      },
    },
  });

List<Override> _overrides(
  PlaybackState state, {
  Map<String, Map<String, Object?>> events = const {},
  KalinkaPlayerProxy? api,
}) => [
  kalinkaProxyProvider.overrideWithValue(api ?? _Api()),
  playQueueStateStoreProvider.overrideWith(
    () => _SettableQueueNotifier(
      PlayQueueState(
        playbackState: state,
        trackList: [_track()],
        playbackMode: PlaybackMode.empty,
        seq: 0,
      ),
    ),
  ),
  playbackTimeMsProvider.overrideWith(() => _FakePlaybackTimeNotifier()),
  // Stands in for the device store the real verdict reads, which would open a
  // wire connection.
  bitPerfectProvider.overrideWithValue(true),
  volumeStateProvider.overrideWithValue(DeviceVolume.empty),
  sourceDisplayInfoProvider.overrideWithValue(const {}),
  rendererListProvider.overrideWith(_Renderers.new),
  playbackEventsProvider.overrideWithValue(events),
];

void main() {
  group('streamInfoFields', () {
    test('DASH shows the audio codec in stream information', () {
      final state = _playing()
        ..mimeType = 'application/dash+xml'
        ..audioCodec = 'flac';
      final fields = streamInfoFields(
        state,
        positionMs: 0,
        queueLength: 1,
        bitPerfect: false,
      );
      expect(_valueOf(fields, 'Format'), 'FLAC 16-bit • 44.1 kHz');
      expect(state.mimeType, 'application/dash+xml');
    });

    test('external playback has stream info without a local queue', () {
      final state = PlaybackState(
        state: PlayerStateType.playing,
        currentTrack: Track(
          id: 'kalinka:roon:track:42',
          title: 'Roon song',
          duration: 240,
        ),
        index: 3,
        audioInfo: AudioInfo(
          sampleRate: 0,
          bitsPerSample: 0,
          channels: 0,
          output: const OutputInfo(sampleRate: 44100, channels: 2),
        ),
      );
      final fields = streamInfoFields(
        state,
        positionMs: 1000,
        queueLength: 0,
        bitPerfect: false,
        exclusive: true,
      );
      expect(_valueOf(fields, 'Title'), 'Roon song');
      expect(_valueOf(fields, 'Output'), '44.1 kHz · 2 ch · unknown');
      expect(_valueOf(fields, 'Index'), isNull);
      expect(_valueOf(fields, 'Format'), isNull);
      expect(_valueOf(fields, 'Decoded'), isNull);
    });

    test('reports what the state carries', () {
      final fields = streamInfoFields(
        _playing(streamUrl: 'http://10.0.0.1:8000/content/localfiles/42'),
        positionMs: 83000,
        queueLength: 24,
        bitPerfect: false,
      );

      expect(_valueOf(fields, 'Title'), 'Sonata');
      expect(_valueOf(fields, 'Album'), 'Nocturnes · 1899');
      expect(_valueOf(fields, 'ID'), 'kalinka:localfiles:track:42');
      expect(_valueOf(fields, 'State'), 'PLAYING');
      expect(_valueOf(fields, 'Index'), '3 / 24');
      expect(_valueOf(fields, 'Position'), '1:23');
      expect(_valueOf(fields, 'Duration'), '4:56');
      expect(_valueOf(fields, 'Format'), 'FLAC 16-bit • 44.1 kHz');
      expect(_valueOf(fields, 'Decoded'), '16-bit · 44.1 kHz · 2 ch');
      expect(
        _valueOf(fields, 'URL'),
        'http://10.0.0.1:8000/content/localfiles/42',
      );
    });

    test('a position past the last sample is the one passed in', () {
      final fields = streamInfoFields(
        _playing(),
        positionMs: 90000,
        queueLength: 24,
        bitPerfect: false,
      );

      expect(_valueOf(fields, 'Position'), '1:30');
    });

    test('leaves out what the server did not say', () {
      // A server predating stream_url, on a renderer reporting no device.
      final fields = streamInfoFields(
        _playing(),
        positionMs: 0,
        queueLength: 1,
        bitPerfect: false,
      );

      expect(_valueOf(fields, 'URL'), isNull);
      expect(_valueOf(fields, 'Output'), isNull);
    });

    test('an unestablished path is never reported as an altered one', () {
      final state = _playing()
        ..audioInfo!.output = const OutputInfo(
          sampleRate: 48000,
          bitsPerSample: 32,
          channels: 2,
          access: DeviceAccess.shared,
        );

      final fields = streamInfoFields(
        state,
        positionMs: 0,
        queueLength: 1,
        bitPerfect: false,
      );

      expect(_valueOf(fields, 'Path'), 'Not established');
    });

    test('a path the renderer says it altered is reported so', () {
      final fields = streamInfoFields(
        _converted(),
        positionMs: 0,
        queueLength: 1,
        bitPerfect: false,
      );

      expect(_valueOf(fields, 'Path'), 'Altered');
    });

    test('no output device to judge is no verdict at all', () {
      final fields = streamInfoFields(
        _playing(),
        positionMs: 0,
        queueLength: 1,
        bitPerfect: false,
      );

      expect(_valueOf(fields, 'Path'), isNull);
    });

    test('the output device is reported apart from the decoded stream', () {
      final state = _playing()
        ..audioInfo!.output = const OutputInfo(
          sampleRate: 48000,
          bitsPerSample: 32,
          channels: 2,
          access: DeviceAccess.exclusive,
        );

      final fields = streamInfoFields(
        state,
        positionMs: 0,
        queueLength: 1,
        bitPerfect: true,
      );

      expect(_valueOf(fields, 'Decoded'), '16-bit · 44.1 kHz · 2 ch');
      expect(_valueOf(fields, 'Output'), '32-bit · 48 kHz · 2 ch · exclusive');
      expect(_valueOf(fields, 'Path'), 'Bit-perfect');
    });

    test('an emptied queue is nothing playing, sticky track or not', () {
      // Clear All leaves currentTrack behind for the transport to show.
      expect(
        streamInfoFields(
          _playing(),
          positionMs: 0,
          queueLength: 0,
          bitPerfect: false,
        ),
        isEmpty,
      );
    });

    test('nothing loaded is no fields at all', () {
      expect(
        streamInfoFields(
          PlaybackState.empty,
          positionMs: 0,
          queueLength: 0,
          bitPerfect: false,
        ),
        isEmpty,
      );
    });
  });

  group('signalStages', () {
    List<SignalStage> dsdPath(String transport, int rate) {
      final state = _playing()
        ..mimeType = 'audio/dsf'
        ..audioInfo = AudioInfo.fromJson({
          'sample_format': 'DSD',
          'sample_rate': 2822400,
          'bits_per_sample': 1,
          'channels': 2,
          'duration_ms': 1000,
          'output': {
            'sample_format': transport,
            'sample_rate': rate,
            'bits_per_sample': 24,
            'channels': 2,
          },
        });
      return signalStages(state, DeviceVolume.empty);
    }

    test('DoP identifies the carrier without claiming PCM conversion', () {
      final stages = dsdPath('DoP_S24_LE', 176400);
      expect(stages.map((s) => s.label), [
        'Source',
        'Decoded stream',
        'DSD over PCM',
        'Output',
      ]);
      expect(stages[1].detail, contains('DSD64 · 2.8224 MHz'));
      expect(stages[2].detail, contains('176.4 kHz carrier'));
    });
    test('native, converted and unknown transport remain distinct', () {
      expect(dsdPath('DSD_U32_LE', 88200)[2].label, 'Native DSD');
      expect(dsdPath('PCM24_LE', 88200)[2].label, 'DSD to PCM');
      expect(dsdPath('', 88200).map((s) => s.label), [
        'Source',
        'Decoded stream',
        'Output',
      ]);
    });
    test('the renderer\'s steps stand in for the inferred conversion', () {
      final stages = signalStages(_converted(), DeviceVolume.empty);

      expect(stages.map((s) => s.label), [
        'Source',
        'Decoded stream',
        'DSD to PCM',
        'DSD gain',
        'Dither',
        'Output',
      ]);
      expect(stages[2].detail, 'DSD64 to 176.4 kHz, 30 kHz filter');
      expect(stages[3].detail, '+2.8 dB');
      expect(stages[4].detail, 'TPDF at 24 bits');
    });
    test('the renderer\'s steps come before the DSD transport', () {
      final state = _playing()
        ..audioInfo = AudioInfo.fromJson({
          'sample_format': 'DSD',
          'sample_rate': 2822400,
          'bits_per_sample': 1,
          'channels': 2,
          'duration_ms': 1000,
          'output': {
            'sample_format': 'DoP_S24_LE',
            'sample_rate': 176400,
            'signal_path': {
              'steps': [
                {'kind': 'dsd_gain', 'name': 'DSD gain', 'summary': '-3 dB'},
              ],
            },
          },
        });

      final stages = signalStages(state, DeviceVolume.empty);
      expect(stages.map((s) => s.label), [
        'Source',
        'Decoded stream',
        'DSD gain',
        'DSD over PCM',
        'Output',
      ]);
    });
    test('a step that keeps the rate leaves a rate change to be inferred', () {
      final state = _playing()
        ..audioInfo = AudioInfo.fromJson({
          'sample_format': 'PCM_FLOAT32_LE',
          'sample_rate': 44100,
          'bits_per_sample': 32,
          'channels': 2,
          'duration_ms': 1000,
          'output': {
            'sample_format': 'PCM32_LE',
            'sample_rate': 48000,
            'bits_per_sample': 24,
            'channels': 2,
            'signal_path': {
              'steps': [
                {'kind': 'fir', 'name': 'FIR convolution'},
                {'kind': 'peq', 'name': 'Parametric EQ', 'summary': 'R3'},
                {'kind': 'preamp', 'name': 'Preamp', 'summary': '-3 dB'},
                {
                  'kind': 'dither',
                  'name': 'Dither',
                  'summary': 'TPDF at 24 bits',
                },
              ],
            },
          },
        });

      final stages = signalStages(state, DeviceVolume.empty);
      expect(stages.map((s) => s.label), [
        'Source',
        'Decoded stream',
        'FIR convolution',
        'Parametric EQ',
        'Headroom',
        'Dither',
        'Resampling',
        'Output',
      ]);
      expect(stages[3].detail, 'R3');
      expect(stages[4].detail, '-3 dB');
      expect(stages[6].detail, endsWith('kHz to 48 kHz, by the output'));
      expect(stages.where((s) => s.isState).map((s) => s.label), [
        'Source',
        'Decoded stream',
        'Output',
      ]);
    });
    test('a direct FLAC stream shows the decoder and browser separately', () {
      final state = _playing()
        ..mimeType = 'audio/flac'
        ..audioCodec = null
        ..currentTrack = Track(
          id: 'kalinka:qobuz:track:1',
          title: 'T',
          duration: 1,
        )
        ..audioInfo = AudioInfo.fromJson({
          'sample_format': 'PCM',
          'sample_rate': 96000,
          'bits_per_sample': 24,
          'channels': 2,
          'duration_ms': 1000,
          'output': {
            'sample_format': 'FLOAT32',
            'sample_rate': 48000,
            'bits_per_sample': 32,
            'channels': 2,
            'access': 'shared',
          },
        });
      final stages = signalStages(state, DeviceVolume.empty, inBrowser: true);
      expect(stages.map((s) => s.label), [
        'Source',
        'Decoded stream',
        'Resampling',
        'Output',
      ]);
      expect(stages.first.detail, contains('24-bit'));
      expect(stages.first.detail, contains('96 kHz'));
      expect(stages[2].detail, '96 kHz to 48 kHz, by the browser');
    });
    for (final (rate, changed) in [
      (44100, '44.1 kHz to 48 kHz, by the browser'),
      (48000, null),
    ]) {
      test('a $rate Hz file a browser plays itself shows its rate change', () {
        final state = _playing()
          ..mimeType = 'audio/mpeg'
          ..audioCodec = 'mp3'
          ..currentTrack = Track(
            id: 'kalinka:localfiles:track:1',
            title: 'T',
            duration: 1,
            mimeType: 'audio/mpeg',
            audioCodec: 'mp3',
            sampleRate: rate,
          )
          ..audioInfo = AudioInfo.fromJson({
            'sample_format': '',
            'sample_rate': 0,
            'bits_per_sample': 0,
            'channels': 0,
            'duration_ms': 1000,
            'output': {
              'sample_format': 'FLOAT32',
              'sample_rate': 48000,
              'bits_per_sample': 32,
              'channels': 2,
            },
          });
        final stages = signalStages(state, DeviceVolume.empty, inBrowser: true);
        expect(stages.map((s) => s.label), [
          'Source',
          if (changed != null) 'Resampling',
          'Output',
        ]);
        if (changed != null) expect(stages[1].detail, changed);
      });
    }
    for (final (own, asked, codec, resampled, changed) in [
      (192000, 192000, 'pcm', null, '192 kHz to 48 kHz, by the browser'),
      (
        192000,
        44100,
        'flac',
        '192 kHz to 44.1 kHz',
        '44.1 kHz to 48 kHz, by the browser',
      ),
      (
        44100,
        192000,
        'pcm',
        '44.1 kHz to 192 kHz',
        '192 kHz to 48 kHz, by the browser',
      ),
      (192000, 48000, 'vorbis', '192 kHz to 48 kHz', null),
    ]) {
      test('$own Hz sent as $codec at $asked shows every step', () {
        final encoded = codec != 'pcm';
        final state = _playing()
          ..transcoded = TranscodedFormat(
            mimeType: 'audio/wav',
            audioCodec: codec,
            sampleRate: asked,
            bitsPerSample: 24,
          )
          ..audioInfo = AudioInfo.fromJson({
            'sample_format': 'PCM24_LE',
            'sample_rate': own,
            'bits_per_sample': 24,
            'channels': 2,
            'duration_ms': 1000,
            'output': {
              'sample_format': 'FLOAT32',
              'sample_rate': 48000,
              'bits_per_sample': 32,
              'channels': 2,
              'signal_path': {
                'steps': [
                  if (resampled != null)
                    {
                      'kind': 'resample',
                      'name': 'Resampling',
                      'summary': resampled,
                    },
                  if (encoded)
                    {
                      'kind': 'encode',
                      'name': 'Encoding',
                      'bit_perfect': codec == 'flac',
                    },
                  {
                    'kind': 'sent',
                    'name': 'Sent to renderer',
                    'bit_perfect': true,
                  },
                  if (encoded)
                    {
                      'kind': 'decode',
                      'name': 'Decoded by renderer',
                      'summary': codec == 'flac'
                          ? 'FLAC to PCM'
                          : 'Ogg Vorbis to PCM',
                      'bit_perfect': codec == 'flac',
                    },
                ],
              },
            },
          });

        final stages = signalStages(state, DeviceVolume.empty, inBrowser: true);
        expect(stages.map((s) => s.label), [
          'Source',
          'Decoded by transcoder',
          if (resampled != null) 'Resampling',
          if (encoded) 'Encoding',
          'Sent to browser',
          if (encoded) 'Decoded by browser',
          if (changed != null) 'Resampling',
          'Output',
        ]);
        expect(
          stages.where((s) => s.label == 'Resampling').map((s) => s.detail),
          [?resampled, ?changed],
        );
        expect(stages.where((s) => s.isState).map((s) => s.label), [
          'Source',
          'Decoded by transcoder',
          'Sent to browser',
          if (encoded) 'Decoded by browser',
          'Output',
        ]);
        expect(
          stages.where((s) => s.label == 'Encoding').map((s) => s.bitPerfect),
          [if (encoded) codec == 'flac'],
        );
      });
    }

    test('a step of a kind the app does not know still shows', () {
      final state = _playing()
        ..audioInfo!.output = OutputInfo.fromJson({
          'sample_format': 'PCM32_LE',
          'sample_rate': 96000,
          'signal_path': {
            'steps': [
              {'kind': 'upsample', 'name': 'Upsampling', 'summary': 'to 96k'},
              {'kind': 'crossfeed'},
            ],
          },
        });

      final stages = signalStages(state, DeviceVolume.empty);
      expect(stages.map((s) => s.label), [
        'Source',
        'Decoded stream',
        'Upsampling',
        'crossfeed',
        'Output',
      ]);
      expect(stages[2].detail, 'to 96k');
    });
    test('each step carries its mark, and the endpoints none', () {
      final state = _playing()
        ..audioInfo!.output = OutputInfo.fromJson({
          'sample_format': 'PCM32_LE',
          'sample_rate': 44100,
          'signal_path': {
            'steps': [
              {
                'kind': 'zero_padding',
                'name': 'Zero-padding',
                'bit_perfect': true,
              },
              {'kind': 'peq', 'name': 'Parametric EQ'},
            ],
          },
        });

      final stages = signalStages(state, DeviceVolume.empty);
      expect(
        {for (final s in stages) s.label: s.bitPerfect},
        {
          'Source': null,
          'Decoded stream': null,
          'Zero-padding': true,
          'Parametric EQ': false,
          'Output': null,
        },
      );
    });
    test('the renderer\'s volume step follows the slider', () {
      final state = _playing()
        ..audioInfo!.output = OutputInfo.fromJson({
          'sample_rate': 44100,
          'signal_path': {
            'steps': [
              {
                'kind': 'volume',
                'name': 'Software volume',
                'summary': 'At full: samples untouched',
                'bit_perfect': true,
              },
            ],
          },
        });
      DeviceVolume volume(int level) => DeviceVolume(
        currentVolume: level,
        maxVolume: 100,
        volumeGain: 0,
        supported: true,
        backend: VolumeBackend.software,
      );
      final lowered = signalStages(state, volume(40));
      expect(
        lowered
            .where((s) => s.label == 'Software volume')
            .map((s) => (s.detail, s.bitPerfect)),
        [('40 / 100', false)],
        reason: 'one step, the app\'s own not added beside it',
      );
      expect(
        signalStages(
          state,
          volume(100),
        ).firstWhere((s) => s.kind == 'volume').bitPerfect,
        isTrue,
      );
    });
    test('software gain appears only below unity', () {
      final state = _playing()
        ..audioInfo!.output = const OutputInfo(sampleRate: 44100);
      DeviceVolume volume(int level) => DeviceVolume(
        currentVolume: level,
        maxVolume: 100,
        volumeGain: 0,
        supported: true,
        backend: VolumeBackend.software,
      );
      expect(
        signalStages(state, volume(40)).map((s) => s.label),
        contains('Software volume'),
      );
      expect(
        signalStages(state, volume(100)).map((s) => s.label),
        isNot(contains('Software volume')),
      );
    });
  });

  group('StreamInfoDialog', () {
    testWidgets('lists the stream fields', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(
            _playing(streamUrl: 'https://cdn.test/42.flac'),
          ),
          child: const MaterialApp(home: Scaffold(body: StreamInfoDialog())),
        ),
      );
      await tester.pump();

      expect(find.text('Signal path'), findsOneWidget);
      expect(find.text('Decoded stream'), findsOneWidget);
      await tester.ensureVisible(find.text('Stream details'));
      await tester.tap(find.text('Stream details'));
      await tester.pumpAndSettle();
      expect(find.text('URL'), findsOneWidget);
      expect(find.text('https://cdn.test/42.flac'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
    });

    testWidgets('shows the steps and, once the track clips, the count', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(
            _converted(),
            events: const {
              'clipping': {'clipped_samples': 1200},
            },
          ),
          child: const MaterialApp(home: Scaffold(body: StreamInfoDialog())),
        ),
      );
      await tester.pump();

      expect(find.text('DSD gain'), findsOneWidget);
      expect(find.text('TPDF at 24 bits'), findsOneWidget);
      expect(find.text('DSP LATENCY'), findsOneWidget);
      expect(find.text('0.3 ms'), findsOneWidget);
      expect(find.text('CLIPPED'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('1200')).style?.color,
        KalinkaColors.statusError,
      );
    });

    testWidgets('a processed track that has not clipped shows no count', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(
            _converted(),
            events: const {
              'output_underrun': {'frames': 512},
            },
          ),
          child: const MaterialApp(home: Scaffold(body: StreamInfoDialog())),
        ),
      );
      await tester.pump();

      expect(find.text('DSP LATENCY'), findsOneWidget);
      expect(find.text('CLIPPED'), findsNothing);
      expect(find.text('0'), findsNothing);
    });

    testWidgets('an older server shows no DSP figures', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(_playing()),
          child: const MaterialApp(home: Scaffold(body: StreamInfoDialog())),
        ),
      );
      await tester.pump();

      expect(find.text('Decoded stream'), findsOneWidget);
      expect(find.text('DSP LATENCY'), findsNothing);
      expect(find.text('CLIPPED'), findsNothing);
    });

    /// The dialog over a page, as Now Playing opens it; folders it opens
    /// land in [opened].
    Future<ProviderContainer> openDialog(
      WidgetTester tester,
      List<Override> overrides, {
      List<BrowseItem>? opened,
      bool expandDetails = true,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: overrides,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showKalinkaDialog<void>(
                    context: context,
                    builder: (_) => StreamInfoDialog(
                      onOpenItem: (item) => opened?.add(item),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      if (expandDetails) {
        await tester.ensureVisible(find.text('Stream details'));
        await tester.tap(find.text('Stream details'));
        await tester.pumpAndSettle();
      }
      return ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
    }

    void mockClipboard(
      WidgetTester tester,
      Future<void> Function(String) write,
    ) {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          await write((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
    }

    testWidgets('Copy includes the path, DSP and collapsed stream details '
        'and waits for the clipboard', (tester) async {
      final writes = <String>[];
      final pending = Completer<void>();
      mockClipboard(tester, (text) {
        writes.add(text);
        return pending.future;
      });
      final container = await openDialog(
        tester,
        _overrides(
          _converted()..streamUrl = 'https://cdn.test/42.flac',
          api: _Api(file: _file),
          events: const {
            'clipping': {'clipped_samples': 1200},
          },
        ),
        expandDetails: false,
      );
      expect(find.text('FILE'), findsNothing);
      await tester.tap(find.text('Copy'));
      await tester.pump();
      expect(find.text('Signal path'), findsOneWidget);
      expect(container.read(toastProvider), isEmpty);
      await tester.tap(find.text('Copy'));
      expect(writes, hasLength(1));
      expect(
        writes.single.split('\n'),
        containsAllInOrder([
          'Signal path',
          'Source: DSD64 2.8 MHz',
          'Decoded stream: DSD64 · 2.8224 MHz · Stereo',
          'DSD to PCM: DSD64 to 176.4 kHz, 30 kHz filter [≈ Altered]',
          'DSD gain: +2.8 dB [≈ Altered]',
          'Dither: TPDF at 24 bits [≈ Altered]',
          startsWith('Output: 176.4 kHz'),
          'DSP latency: 0.3 ms',
          'Clipped: 1200',
          '',
          'Stream details',
          'Title: Sonata',
          'Album: Nocturnes · 1899',
          'ID: kalinka:localfiles:track:42',
          'Position: 1:23',
          'Format: DSD64 2.8 MHz',
          'URL: https://cdn.test/42.flac',
          'File: $_file',
        ]),
      );

      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('Signal path'), findsNothing);
      expect(
        container.read(toastProvider).single.message,
        'Signal path copied',
      );
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a refused copy leaves the dialog open for a keyboard retry', (
      tester,
    ) async {
      var attempts = 0;
      mockClipboard(tester, (text) async {
        if (++attempts == 1) throw PlatformException(code: 'copy_fail');
      });
      final container = await openDialog(tester, _overrides(_playing()));
      await tester.tap(find.text('Copy'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(container.read(toastProvider).single.isError, isTrue);
      final copy = find.widgetWithText(KalinkaButton, 'Copy');
      expect(await tabTo(tester, copy), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('Signal path'), findsNothing);
      expect(container.read(toastProvider).last.isError, isFalse);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('kiosk mode hides Copy and keeps Close', (tester) async {
      final container = await openDialog(tester, _overrides(_playing()));
      final kiosk = container.read(kioskProvider.notifier);
      kiosk.enter();
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsNothing);
      expect(find.text('Close'), findsOneWidget);
      kiosk.exit();
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget);
    });

    testWidgets('the built-in display also hides Copy while browsing', (
      tester,
    ) async {
      final container = await openDialog(tester, [
        ..._overrides(_playing()),
        localDisplayKioskProvider.overrideWithValue(true),
      ]);
      container.read(kioskProvider.notifier).exit();
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Signal path'), findsNothing);
    });

    testWidgets('lists the file among the stream details, and opens its '
        'folder once the dialog closes', (tester) async {
      final opened = <BrowseItem>[];
      await openDialog(
        tester,
        _overrides(_playing(filePath: _file)),
        opened: opened,
      );

      expect(find.text('FILE'), findsOneWidget);
      await tester.ensureVisible(find.text(_file));
      await tester.tap(find.text(_file));
      await tester.pumpAndSettle();
      expect(find.text('Copy path'), findsOneWidget);

      await tester.tap(find.text('Open folder'));
      await tester.pumpAndSettle();
      expect(opened.single.name, 'Nocturnes');
      expect(find.text('Signal path'), findsNothing);
    });

    testWidgets('a track queued before the server sent paths gets its file '
        'from its source', (tester) async {
      await openDialog(tester, _overrides(_playing(), api: _Api(file: _file)));

      expect(find.text('FILE'), findsOneWidget);
      expect(find.text(_file), findsOneWidget);
    });

    testWidgets('a track that is no file has no file row', (tester) async {
      await openDialog(tester, _overrides(_playing()));

      expect(find.text('URL'), findsNothing);
      expect(find.text('ID'), findsOneWidget);
      expect(find.text('FILE'), findsNothing);
    });

    testWidgets('says so when nothing is playing', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(PlaybackState.empty),
          child: const MaterialApp(home: Scaffold(body: StreamInfoDialog())),
        ),
      );
      await tester.pump();

      expect(find.text('Nothing is playing.'), findsOneWidget);
      expect(find.text('Copy'), findsNothing);
    });
  });
}
