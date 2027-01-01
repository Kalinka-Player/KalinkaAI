/// File playback uses the Web Audio clock. Only a positively identified live
/// stream opens a media element.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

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

class HtmlAudioBackend
    implements RendererAudioBackend, MusicOutput, MeterOutput {
  @override
  bool get supportsMusic => _canSchedule;

  @override
  ({int frame, int queued})? get playout => _scheduled?.playout;

  web.HTMLAudioElement? _live;
  web.AudioContext? _formatContext;
  web.MediaDevices? _mediaDevices;
  int? _mixRateHz;
  ScheduledAudio? _scheduled;
  bool get _canSchedule => _formatContext != null && ScheduledAudio.supported;

  MeterMode _meterMode = MeterMode.off;
  bool _meterFailed = false;

  @override
  bool get supportsMetering => _canSchedule && !_meterFailed && _live == null;

  @override
  void setMeterMode(MeterMode mode) {
    _meterMode = mode;
    _scheduled?.setMeterMode(mode);
  }

  void _meterUnavailable() {
    _meterFailed = true;
    setMeterMode(MeterMode.off);
    _events.add(const BackendCapabilitiesChanged());
  }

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
      final context = _formatContext = web.AudioContext();
      _mixRateHz = context.sampleRate.round();
    } catch (_) {
      _formatContext = null;
    }
    if (_formatContext != null) {
      _watchDevices();
      // Switching the device in the system settings leaves and re-enters the
      // window, which pages without `devicechange` can notice.
      web.window.addEventListener('focus', _onDeviceChange);
    }
  }

  void _watchDevices() {
    // Missing on pages not served over HTTPS.
    final devices = (web.window.navigator as JSObject)
        .getProperty<web.MediaDevices?>('mediaDevices'.toJS);
    if (devices == null) return;
    _mediaDevices = devices;
    devices.addEventListener('devicechange', _onDeviceChange);
  }

  late final JSFunction _onDeviceChange = ((
    web.Event _,
  ) => refreshMixRate()).toJS;

  /// A context keeps the rate it was made at, so a new one is asked.
  void refreshMixRate() {
    if (_disposed) return;
    final web.AudioContext current;
    try {
      current = web.AudioContext();
    } catch (_) {
      return;
    }
    final rate = current.sampleRate.round();
    current.close();
    if (rate == _mixRateHz) return;
    _mixRateHz = rate;
    _events.add(const BackendCapabilitiesChanged());
  }

  @override
  int? get mixRateHz => _mixRateHz;

  // Advertise the worker decoders. HTMLMediaElement.canPlayType cannot tell
  // whether Web Audio can play a file (notably ALAC and Musepack). DSD is left
  // out, so that the server sends it converted instead of whole.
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
    ],
  ];

  void _playLive(String uri, int generation) {
    if (_disposed || generation != _generation) return;
    _discardSchedule();
    final element = _live = web.HTMLAudioElement()..volume = _volume;
    _events.add(const BackendCapabilitiesChanged());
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
    if (!_disposed) _events.add(const BackendCapabilitiesChanged());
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
    final music = isMusicStream(mimeType, uri);
    if (!advance && !music) _discardSchedule();
    if (!_canSchedule) {
      _events.add(
        BackendFailed(
          generation,
          BackendErrorKind.decode,
          'This browser cannot run the Web Audio decoder',
        ),
      );
      return;
    }
    // Pages served over plain HTTP are not told of device changes, and one
    // can happen without leaving the window.
    if (!music || _scheduled == null) refreshMixRate();
    final player = _scheduled ??= ScheduledAudio(
      _formatContext!,
      _events.add,
      _playLive,
      _volume,
      onMeterError: _meterUnavailable,
    )..setMeterMode(_meterMode);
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
    _mediaDevices?.removeEventListener('devicechange', _onDeviceChange);
    web.window.removeEventListener('focus', _onDeviceChange);
    _formatContext?.close();
    _formatContext = null;
    _events.close();
  }
}
