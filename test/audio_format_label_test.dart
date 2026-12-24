import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/utils/playback_utils.dart';

void main() {
  test('codec takes precedence over a container or manifest MIME type', () {
    for (final (mime, codec, label) in [
      ('application/dash+xml', 'flac', 'FLAC'),
      ('application/dash+xml', 'aac', 'AAC'),
      ('audio/mp4', 'FLAC', 'FLAC'),
      ('audio/mp4', 'mp4a.40.2', 'AAC'),
      ('audio/mp4', 'mp4a.40.5', 'AAC'),
      ('audio/mp4', 'mp4a.40.29', 'AAC'),
      ('audio/mp4', 'mp4a.40.999', 'MP4A.40.999'),
      ('audio/mp4', 'alac', 'ALAC'),
      ('audio/ogg', 'opus', 'OPUS'),
      ('audio/ogg', 'vorbis', 'OGG'),
      (null, 'Vorbis', 'OGG'),
      ('application/dash+xml', '  fLaC  ', 'FLAC'),
      ('application/dash+xml', 'ec-3', 'EC-3'),
      ('application/vnd.kalinka.pcm', 'pcm', 'PCM'),
      (null, 'aac', 'AAC'),
    ]) {
      expect(audioFormatLabel(mime, audioCodec: codec), label);
    }
  });

  test(
    'legacy sources keep their labels, with no guess at an unknown codec',
    () {
      for (final (mime, label) in [
        ('audio/flac', 'FLAC'),
        ('audio/mpeg', 'MP3'),
        ('audio/ogg', 'OGG'),
        ('audio/vorbis', 'OGG'),
        ('audio/mp4', 'MP4'),
        ('application/dash+xml', 'DASH+XML'),
        ('application/vnd.kalinka.pcm', 'PCM'),
        (null, ''),
      ]) {
        for (final codec in [null, '', '  ']) {
          expect(audioFormatLabel(mime, audioCodec: codec), label);
        }
      }
    },
  );

  group('formats of the playing track', () {
    PlaybackState state({
      String? kept,
      int? rate,
      int? bits,
      String? stream = 'audio/flac',
      (int, int)? decoded,
      TranscodedFormat? sent,
    }) => PlaybackState(
      state: PlayerStateType.playing,
      mimeType: stream,
      transcoded: sent,
      currentTrack: Track(
        id: 'kalinka:localfiles:track:1',
        title: 'T',
        duration: 1,
        mimeType: kept,
        sampleRate: rate,
        bitsPerSample: bits,
      ),
      audioInfo: decoded == null
          ? null
          : AudioInfo(sampleRate: decoded.$1, bitsPerSample: decoded.$2),
    );
    const flac = (codec: 'FLAC', quality: '24-bit • 192 kHz');

    test('a transcoded track plays as it is sent, and keeps its original', () {
      for (final (mime, codec, bits, playing) in [
        ('audio/wav', 'pcm', 24, (codec: 'PCM', quality: '24-bit • 48 kHz')),
        ('audio/flac', 'flac', 24, (codec: 'FLAC', quality: '24-bit • 48 kHz')),
        ('audio/ogg', 'vorbis', null, (codec: 'OGG', quality: '48 kHz')),
      ]) {
        final transcoded = state(
          kept: 'audio/flac',
          rate: 192000,
          bits: 24,
          decoded: (192000, 24),
          sent: TranscodedFormat(
            mimeType: mime,
            audioCodec: codec,
            sampleRate: 48000,
            bitsPerSample: bits,
          ),
        );
        expect(playingFormat(transcoded), playing);
        expect(originalFormat(transcoded), flac);
      }
    });

    test('any other plays as it is, though the browser gives no figures', () {
      for (final decoded in [(0, 0), (192000, 24), null]) {
        final direct = state(
          kept: 'audio/flac',
          rate: 192000,
          bits: 24,
          decoded: decoded,
        );
        expect(playingFormat(direct), flac);
        expect(originalFormat(direct), flac);
      }
      expect(playingFormat(state(decoded: (96000, 24))), (
        codec: 'FLAC',
        quality: '24-bit • 96 kHz',
      ));
      expect(playingFormat(state(decoded: (0, 0))), (
        codec: 'FLAC',
        quality: '',
      ));
    });

    test('a track cut from a disc plays as what was cut', () {
      final cut = state(
        kept: 'audio/flac',
        rate: 192000,
        bits: 24,
        stream: 'audio/wav',
      )..audioCodec = 'pcm';
      expect(playingFormat(cut).codec, 'PCM');
      expect(originalFormat(cut).codec, 'FLAC');
    });

    test(
      'a stream opened in another quality than listed goes by the stream',
      () {
        final lowered = state(
          kept: 'audio/flac',
          rate: 192000,
          bits: 24,
          stream: 'audio/mpeg',
          decoded: (44100, 16),
        );
        expect(originalFormat(lowered), (codec: 'MP3', quality: '44.1 kHz'));
        final unstated = state(
          kept: 'audio/flac',
          rate: 192000,
          bits: 24,
          stream: 'audio/mpeg',
          decoded: (0, 0),
        );
        expect(playingFormat(unstated), (codec: 'MP3', quality: ''));
        expect(originalFormat(unstated), (codec: 'MP3', quality: ''));
        final smaller = state(
          kept: 'audio/flac',
          rate: 192000,
          bits: 24,
          decoded: (44100, 16),
        );
        expect(originalFormat(smaller), (
          codec: 'FLAC',
          quality: '16-bit • 44.1 kHz',
        ));
      },
    );

    test('a container does not stand in for the listed codec', () {
      for (final container in ['audio/mp4', 'application/dash+xml']) {
        final wrapped = state(
          kept: 'audio/flac',
          rate: 192000,
          bits: 24,
          stream: container,
        );
        expect(originalFormat(wrapped), flac);
      }
    });

    test('a lossy file has no depth, and DSD goes by its multiple', () {
      expect(playingFormat(state(stream: 'audio/mpeg', decoded: (44100, 16))), (
        codec: 'MP3',
        quality: '44.1 kHz',
      ));
      expect(
        originalFormat(
          state(
            kept: 'audio/x-dsf',
            rate: 2822400,
            bits: 1,
            stream: 'audio/dsd',
          ),
        ),
        (codec: 'DSD64', quality: '2.8 MHz'),
      );
    });

    test('nothing once the queue is cleared', () {
      final cleared = state(
        kept: 'audio/flac',
        rate: 44100,
        stream: null,
        decoded: (0, 0),
      );
      expect(playingFormat(cleared), (codec: '', quality: ''));
      expect(originalFormat(cleared), (codec: '', quality: ''));
    });

    test('what is sent survives JSON, and goes with the next state', () {
      final sent = state(
        sent: const TranscodedFormat(mimeType: 'audio/ogg', sampleRate: 48000),
      );
      final copy = PlaybackState.fromJson(sent.toJson());
      expect(copy.transcoded?.sampleRate, 48000);
      expect(copy.copyWith(state()).transcoded, isNull);
    });
  });

  test('codec survives JSON and local state copies', () {
    final state = PlaybackState.fromJson({
      'state': 'PLAYING',
      'mime_type': 'application/dash+xml',
      'audio_codec': 'flac',
    });
    expect(state.mimeType, 'application/dash+xml');
    expect(state.audioCodec, 'flac');
    expect(PlaybackState.fromJson(state.toJson()).audioCodec, 'flac');
    expect(state.copyWithFields(position: 1000).audioCodec, 'flac');
    expect(state.withoutTrack().audioCodec, 'flac');
    expect(
      PlaybackState.fromJson({'mime_type': 'audio/mpeg'}).audioCodec,
      isNull,
    );
  });
}
