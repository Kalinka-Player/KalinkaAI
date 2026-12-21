/// File playback uses the Web Audio clock. Only a positively identified live
/// stream opens a media element.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'browser_settings.dart';
import 'dsd_media_source.dart';
import 'dsd_media_type.dart';
import 'renderer_backend.dart';
import 'scheduled_audio.dart';

// Plugins can send MIME aliases or a bare container name. Normalize before
// selecting a decoder, including when two queued items share one disc.
String _container(String value) {
  final type = value.split(';').first.trim().toLowerCase();
  return switch (type) {
    'flac' || 'audio/x-flac' || 'application/x-flac' => 'audio/flac',
    'wav' || 'audio/wave' || 'audio/x-wav' || 'audio/vnd.wave' => 'audio/wav',
    'mpc' ||
    'musepack' ||
    'audio/x-mpc' ||
    'audio/musepack' => 'audio/x-musepack',
    _ => type,
  };
}

class HtmlAudioBackend implements RendererAudioBackend, ConfigurableRenderer {
  web.HTMLAudioElement? _live;
  web.AudioContext? _formatContext;
  ScheduledAudio? _scheduled;
  bool get _canSchedule => _formatContext != null && ScheduledAudio.supported;

  final _events = StreamController<BackendEvent>.broadcast();
  final _listeners = <String, JSFunction>{};

  /// Invalidates play() failures from interrupted attempts.
  int _attempt = 0;
  int _generation = 0;
  double _volume = 1;
  bool _playWhenReady = false;
  bool _disposed = false;

  HtmlAudioBackend() {
    try {
      // The default context describes the shared browser output device.
      _formatContext = web.AudioContext();
    } catch (_) {
      _formatContext = null;
    }
  }

  static const _storageKey = 'kalinka.renderer.dsd.v1';

  // Check both DSD rate families before exposing a conversion multiple.
  bool _supportsRate(int multiple) {
    try {
      for (final base in [44100, 48000]) {
        web.AudioBuffer(
          web.AudioBufferOptions(
            length: 1,
            numberOfChannels: 1,
            sampleRate: base * multiple,
          ),
        );
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  late final BrowserSettings settings = _settings();

  BrowserSettings _settings() {
    if (!_canSchedule || !canConvertDsd) return BrowserSettings.empty();
    Map<String, String> saved = {};
    try {
      final raw = web.window.localStorage.getItem(_storageKey);
      if (raw != null) saved = Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (_) {
      // Unavailable storage or invalid saved data must not prevent playback.
    }
    return BrowserSettings.dsd(
      rates: {
        for (final n in [1, 2, 4, 8])
          if (_supportsRate(n)) '${n}x',
      },
      saved: saved,
      save: (values) {
        web.window.localStorage.setItem(_storageKey, jsonEncode(values));
        _scheduled?.refreshQueuedDsd();
      },
    );
  }

  // Advertise the worker decoders. HTMLMediaElement.canPlayType cannot tell
  // whether Web Audio can play a file (notably ALAC and Musepack).
  @override
  late final List<PlayableContainer> formats = [
    if (_canSchedule) ...[
      const PlayableContainer('audio/flac', [], true),
      const PlayableContainer('audio/wav', [], true),
      const PlayableContainer('audio/mpeg'),
      const PlayableContainer('audio/ogg', ['vorbis', 'opus', 'flac']),
      const PlayableContainer('audio/mp4', ['aac', 'flac', 'alac', 'opus']),
      const PlayableContainer('audio/aac'),
      const PlayableContainer('audio/x-musepack'),
      if (canConvertDsd) const PlayableContainer('audio/dsd'),
    ],
  ];

  void _playLive(String uri, int generation) {
    if (_disposed || generation != _generation) return;
    _discardSchedule();
    final element = _live = web.HTMLAudioElement()..volume = _volume;
    _listen(element, 'playing', (_) {
      _events.add(BackendPlaying(generation));
    });
    _listen(element, 'waiting', (_) {
      _events.add(BackendStalled(generation));
    });
    _listen(element, 'ended', (_) {
      _events.add(BackendEnded(generation));
    });
    // The element also pauses itself at end of stream; that is BackendEnded.
    _listen(element, 'pause', (_) {
      if (!element.ended) _events.add(BackendPaused(generation));
    });
    _listen(element, 'error', (_) {
      if (element.src.isEmpty) return; // fired by the reset in stop()
      final error = element.error;
      _events.add(
        BackendFailed(
          generation,
          switch (error?.code) {
            web.MediaError.MEDIA_ERR_NETWORK => BackendErrorKind.network,
            web.MediaError.MEDIA_ERR_DECODE ||
            web.MediaError.MEDIA_ERR_SRC_NOT_SUPPORTED =>
              BackendErrorKind.decode,
            _ => BackendErrorKind.internal,
          },
          error?.message.isNotEmpty == true
              ? error!.message
              : 'media error ${error?.code}',
        ),
      );
    });
    element.src = uri;
    if (_playWhenReady) _play(generation);
  }

  void _listen(
    web.HTMLAudioElement element,
    String type,
    void Function(web.Event) handler,
  ) {
    final js = handler.toJS;
    _listeners[type] = js;
    element.addEventListener(type, js);
  }

  void _retireLive() {
    final element = _live;
    if (element == null) return;
    _live = null;
    for (final entry in _listeners.entries) {
      element.removeEventListener(entry.key, entry.value);
    }
    _listeners.clear();
    element.pause();
    element.removeAttribute('src');
    element.load();
  }

  @override
  void prepareNext(PlaybackItem? item) {
    _scheduled?.prepareNext(
      item == null
          ? null
          : (
              uri: item.uri,
              mimeType: _container(item.mimeType),
              range: item.range,
              startOffsetMs: item.startOffsetMs,
            ),
    );
  }

  void _discardSchedule() {
    _scheduled?.dispose();
    _scheduled = null;
  }

  @override
  Stream<BackendEvent> get events => _events.stream;

  @override
  int get positionMs =>
      _scheduled?.positionMs ?? ((_live?.currentTime ?? 0) * 1000).round();

  @override
  bool get isPaused => _scheduled?.isPaused ?? _live?.paused ?? true;

  @override
  void play({
    required String uri,
    required String mimeType,
    required int startOffsetMs,
    required int generation,
    PlaybackRange? range,
    bool advance = false,
  }) {
    _attempt++;
    _playWhenReady = true;
    _generation = generation;
    _retireLive();
    if (!advance) _discardSchedule();
    if (!_canSchedule || (isDsdMediaType(mimeType) && !canConvertDsd)) {
      _events.add(
        BackendFailed(
          generation,
          BackendErrorKind.decode,
          'This browser cannot run the Web Audio decoder',
        ),
      );
      return;
    }
    final player = _scheduled ??= ScheduledAudio(
      _formatContext!,
      _events.add,
      _playLive,
      () => settings.values,
      _volume,
    );
    player.play(
      (
        uri: uri,
        mimeType: _container(mimeType),
        startOffsetMs: startOffsetMs,
        range: range,
      ),
      generation,
      advance: advance,
    );
  }

  @override
  void pause() {
    _attempt++;
    _playWhenReady = false;
    _scheduled?.pause();
    _live?.pause();
  }

  @override
  void resume() {
    _attempt++;
    _playWhenReady = true;
    if (_scheduled != null) {
      _scheduled!.resume();
      return;
    }
    if (_live != null) _play(_generation);
  }

  @override
  void stop() {
    _attempt++;
    _playWhenReady = false;
    _discardSchedule();
    _retireLive();
  }

  @override
  void seek(int positionMs) {
    _scheduled?.seek(positionMs);
  }

  @override
  void setVolume(double fraction) {
    _volume = fraction.clamp(0, 1);
    _live?.volume = _volume;
    _scheduled?.setVolume(_volume);
  }

  /// play() rejects instead of firing 'error' when the browser refuses —
  /// most importantly the autoplay policy, until the user has interacted
  /// with the page.
  void _play(int generation) {
    final attempt = _attempt;
    _live!.play().toDart.then(
      (_) {},
      onError: (Object e) {
        if (attempt != _attempt) return;
        _events.add(
          BackendFailed(
            generation,
            BackendErrorKind.internal,
            'playback refused: $e',
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _attempt++;
    _playWhenReady = false;
    _discardSchedule();
    _retireLive();
    _formatContext?.close();
    _formatContext = null;
    _events.close();
  }
}
