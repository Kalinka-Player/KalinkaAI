/// Session, queue, and state machine for the app-hosted renderer.
///
/// Outlives WebSocket connections so a session can survive reconnects.
library;

import 'dart:async';

import 'package:fixnum/fixnum.dart';

import '../generated/kalinka/audio/v1/audio.pb.dart' show AudioFormat;
import '../generated/kalinka/renderer/v1/renderer.pb.dart' as pb;
import 'renderer_backend.dart';

class _Session {
  final String id;
  final String ownerServerId;
  final int? volumeToRestore;

  _Session(this.id, this.ownerServerId, {this.volumeToRestore});

  bool get forceFixedOutput => volumeToRestore != null;
}

/// An envelope addressed to one connection.
class RendererOutbound {
  final Object connection;
  final pb.Envelope envelope;

  const RendererOutbound(this.connection, this.envelope);
}

class RendererEngine {
  final RendererAudioBackend _backend;

  /// How long a session survives without a route to its owner.
  final Duration ownerGrace;

  late final StreamSubscription<BackendEvent> _backendSub;
  // Sync: a reply must hit the wire in the order the protocol promises
  // (SessionOpenResult before the snapshot), not a microtask later.
  final _messages = StreamController<RendererOutbound>.broadcast(sync: true);

  _Session? _session;
  // Owner routes, oldest to newest.
  final List<Object> _attached = [];
  Timer? _graceTimer;
  Timer? _feedback;
  final _clock = Stopwatch()..start();

  MusicOutput? get _music =>
      _backend is MusicOutput ? _backend as MusicOutput : null;

  MeterOutput? get _meter =>
      _backend is MeterOutput ? _backend as MeterOutput : null;
  MeterMode _meterMode = MeterMode.off;

  void _setMeterMode(MeterMode mode) {
    if (mode == _meterMode) return;
    _meterMode = mode;
    _meter?.setMeterMode(mode);
  }

  pb.Playout? get _playout {
    final value = _music?.playout;
    if (value == null || !_continuous) return null;
    return pb.Playout(
      frame: Int64(value.frame),
      queuedFrames: Int64(value.queued),
      monotonicNs: Int64(_clock.elapsedMicroseconds) * 1000,
    );
  }

  bool get _continuous =>
      _current != null && isMusicStream(_current!.mimeType, _current!.uri);

  pb.Source? _current;
  final List<pb.Source> _queued = [];
  pb.PlaybackState _lastState = pb.PlaybackState.PLAYBACK_STATE_STOPPED;
  pb.DeviceInfo? _deviceInfo;
  AudioFormat? _decoded;
  int? _durationMs;

  void _resetFormat() {
    _deviceInfo = null;
    _decoded = null;
    _durationMs = null;
  }

  pb.ErrorInfo? _lastError;
  int _nextGeneration = 0;
  int? _activeGeneration;
  int _volumePercent = 100;

  RendererEngine(
    this._backend, {
    this.ownerGrace = const Duration(seconds: 60),
  }) {
    _backendSub = _backend.events.listen(_onBackendEvent);
  }

  final _capabilitiesChanged = StreamController<void>.broadcast(sync: true);

  Stream<void> get capabilitiesChanged => _capabilitiesChanged.stream;

  /// Targeted protocol messages without a per-connection message_id.
  Stream<RendererOutbound> get messages => _messages.stream;

  /// For Hello and subsequent changes to the output.
  pb.Capabilities get capabilities => pb.Capabilities(
    musicPcm: _music?.supportsMusic == true ? 2 : 0,
    levels: _meter?.supportsMetering == true,
    spectrum: _meter?.supportsMetering == true,
    formats: [
      for (final format in _backend.formats)
        pb.MediaFormat(
          mediaType: format.mediaType,
          codecs: format.codecs,
          frameRanges: format.frameRanges,
        ),
    ],
    outputRatesHz: [?_backend.mixRateHz],
    dsdOutput: pb.DsdOutput(),
  );

  /// For Hello: the session this renderer is running, if any.
  String get activeSessionId => _session?.id ?? '';
  String get sessionOwnerServerId => _session?.ownerServerId ?? '';

  void dispose() {
    _graceTimer?.cancel();
    _feedback?.cancel();
    _backendSub.cancel();
    _backend.dispose();
    _messages.close();
    _capabilitiesChanged.close();
  }

  // ---------------------------------------------------------------- sessions

  /// Reattach a welcomed connection if it belongs to the session owner.
  void attachConnection(Object connection, String serverId) {
    final session = _session;
    if (session == null ||
        serverId.isEmpty ||
        session.ownerServerId != serverId) {
      return;
    }
    _attached.remove(connection);
    _attached.add(connection);
    _graceTimer?.cancel();
    _graceTimer = null;
    _emitSnapshot(target: connection);
  }

  /// Start the grace period when the last owner route disconnects.
  void detachConnection(Object connection) {
    if (!_attached.remove(connection)) return;
    if (_session == null || _attached.isNotEmpty) return;
    // The server asks again when the session resumes.
    _setMeterMode(MeterMode.off);
    _graceTimer?.cancel();
    _graceTimer = Timer(ownerGrace, () {
      _graceTimer = null;
      if (_session != null && _attached.isEmpty) _endSession();
    });
  }

  void openSession({
    required Object connection,
    required String sessionId,
    required String ownerServerId,
    bool forceFixedOutput = false,
  }) {
    final existing = _session;
    // A repeated open is idempotent only for the owner.
    if (existing != null &&
        (existing.id != sessionId || existing.ownerServerId != ownerServerId)) {
      _emitTo(
        connection,
        pb.Envelope()
          ..sessionOpenResult = (pb.SessionOpenResult()
            ..sessionId = sessionId
            ..accepted = false
            ..error = pb.SessionOpenResult_Error.ERROR_BUSY
            ..detail = 'another playback session is running'
            ..ownerServerId = existing.ownerServerId),
      );
      return;
    }

    if (existing != null) {
      _attached.remove(connection);
      _attached.add(connection);
      _graceTimer?.cancel();
      _graceTimer = null;
      _emitTo(
        connection,
        pb.Envelope()
          ..sessionOpenResult = (pb.SessionOpenResult()
            ..sessionId = sessionId
            ..accepted = true),
      );
      _emitSnapshot(target: connection);
      return;
    }

    final session = _Session(
      sessionId,
      ownerServerId,
      volumeToRestore: forceFixedOutput ? _volumePercent : null,
    );
    if (forceFixedOutput) _applyVolume(100);

    _session = session;
    _attached.add(connection);
    _emitTo(
      connection,
      pb.Envelope()
        ..sessionOpenResult = (pb.SessionOpenResult()
          ..sessionId = sessionId
          ..accepted = true),
    );
    _emitSnapshot(target: connection);
  }

  /// Close only from a connection attached to the session owner.
  void closeSession(
    String sessionId, {
    required Object connection,
    required String requesterServerId,
  }) {
    final session = _session;
    if (session == null ||
        session.id != sessionId ||
        session.ownerServerId != requesterServerId ||
        !_attached.contains(connection)) {
      return;
    }
    _endSession();
    _emitTo(
      connection,
      pb.Envelope()
        ..sessionClosed = (pb.SessionClosed()
          ..sessionId = sessionId
          ..reason = pb.SessionClosed_Reason.REASON_ACK),
    );
  }

  void abandonSession() {
    if (_session == null) return;
    _endSession();
  }

  void _endSession() {
    _setMeterMode(MeterMode.off);
    final volumeToRestore = _session?.volumeToRestore;
    _session = null;
    _feedback?.cancel();
    _graceTimer?.cancel();
    _graceTimer = null;
    _attached.clear();
    _queued.clear();
    _current = null;
    _activeGeneration = null;
    _resetFormat();
    _lastError = null;
    _backend.stop();
    if (volumeToRestore != null) _applyVolume(volumeToRestore);
    _lastState = pb.PlaybackState.PLAYBACK_STATE_STOPPED;
  }

  // ---------------------------------------------------------------- commands

  void handleCommand({
    required Object connection,
    required String requesterServerId,
    required String sessionId,
    required pb.Command command,
  }) {
    final session = _session;
    if (session == null ||
        session.id != sessionId ||
        session.ownerServerId != requesterServerId ||
        !_attached.contains(connection)) {
      _emitTo(
        connection,
        pb.Envelope()
          ..commandRejected = (pb.CommandRejected()
            ..sessionId = sessionId
            ..command = _controlKind(command)
            ..atUnixMs = _now()
            ..detail = 'not the session this renderer is running'),
      );
      return;
    }
    switch (command.whichOp()) {
      case pb.Command_Op.setSource:
        _queued.clear();
        _start(command.setSource.source);
      case pb.Command_Op.enqueueSource:
        final source = command.enqueueSource.source;
        if (_current == null) {
          _start(source);
        } else {
          _queued.add(source);
          if (_queued.length == 1) _prepareNext();
        }
      case pb.Command_Op.removeSource:
        _remove(command.removeSource.sourceToken);
      case pb.Command_Op.clearQueue:
        _queued.clear();
        if (_current != null) {
          _current = null;
          _activeGeneration = null;
          _resetFormat();
          _lastError = null;
          _backend.stop();
          _emitState(pb.PlaybackState.PLAYBACK_STATE_FINISHED, null);
        }
      case pb.Command_Op.pause:
        if (_current != null) {
          _backend.pause();
          _emitState(
            pb.PlaybackState.PLAYBACK_STATE_PAUSED,
            _current!.sourceToken,
          );
        }
      case pb.Command_Op.resume:
        if (_current != null) {
          _backend.resume();
          _emitState(
            pb.PlaybackState.PLAYBACK_STATE_PLAYING,
            _current!.sourceToken,
          );
        }
      case pb.Command_Op.stop:
        _queued.clear();
        final hadCurrent = _current != null;
        _current = null;
        _activeGeneration = null;
        _resetFormat();
        _lastError = null;
        _backend.stop();
        if (hadCurrent) {
          _emitState(pb.PlaybackState.PLAYBACK_STATE_STOPPED, null);
        }
      case pb.Command_Op.setVolume:
        if (!session.forceFixedOutput) {
          _applyVolume(command.setVolume.percent.clamp(0, 100));
        }
        // Restated even when fixed, so the server never holds a level the
        // renderer refused.
        _emitVolume();
      case pb.Command_Op.requestSnapshot:
        _emitSnapshot(target: connection);
      case pb.Command_Op.seek:
        if (_current != null) {
          final position = command.seek.positionMs.toInt();
          _backend.seek(position);
          // Re-buffering; PLAYING (or PAUSED) follows from the backend.
          _emitState(
            pb.PlaybackState.PLAYBACK_STATE_PREPARING,
            _current!.sourceToken,
            positionMs: position,
          );
        }
      case pb.Command_Op.meterLevels:
        final request = command.meterLevels;
        _setMeterMode(
          !request.enabled || _meter?.supportsMetering != true
              ? MeterMode.off
              : request.spectrum
              ? MeterMode.spectrum
              : MeterMode.levels,
        );
      case pb.Command_Op.notSet:
        break;
    }
  }

  void _remove(String token) {
    if (_current?.sourceToken == token) {
      _current = null;
      if (_queued.isNotEmpty) {
        _start(_queued.removeAt(0), previousToken: token);
      } else {
        _activeGeneration = null;
        _resetFormat();
        _lastError = null;
        _backend.stop();
        _emitState(pb.PlaybackState.PLAYBACK_STATE_FINISHED, token);
      }
    } else {
      final first = _queued.firstOrNull;
      _queued.removeWhere((source) => source.sourceToken == token);
      if (!identical(first, _queued.firstOrNull)) _prepareNext();
    }
  }

  PlaybackRange? _range(pb.Source source) {
    if (!source.hasFrameRange()) return null;
    final range = source.frameRange;
    return (
      start: range.startFrame.toInt(),
      end: range.endFrame.toInt(),
      rate: range.sampleRateHz,
    );
  }

  void _prepareNext() {
    final source = _queued.firstOrNull;
    _backend.prepareNext(
      source == null
          ? null
          : (
              uri: source.uri,
              mimeType: source.mimeType,
              startOffsetMs: source.startOffsetMs.toInt(),
              range: _range(source),
            ),
    );
  }

  void _start(pb.Source source, {String? previousToken, bool advance = false}) {
    final previous = previousToken ?? _current?.sourceToken;
    _current = source;
    _resetFormat();
    _lastError = null;
    final generation = ++_nextGeneration;
    _activeGeneration = generation;
    _backend.play(
      uri: source.uri,
      mimeType: source.mimeType,
      startOffsetMs: source.startOffsetMs.toInt(),
      generation: generation,
      range: _range(source),
      advance: advance,
    );
    if (_queued.isNotEmpty) _prepareNext();
    final changed = pb.SourceChanged()
      ..sourceToken = source.sourceToken
      ..atUnixMs = _now();
    if (previous != null) changed.previousSourceToken = previous;
    _emitSession(pb.Envelope()..sourceChanged = changed);
    _emitState(
      pb.PlaybackState.PLAYBACK_STATE_PREPARING,
      source.sourceToken,
      positionMs: source.startOffsetMs.toInt(),
    );
  }

  // ---------------------------------------------------------- backend events

  void _onBackendEvent(BackendEvent event) {
    if (event is BackendCapabilitiesChanged) {
      if (_meter?.supportsMetering != true) _setMeterMode(MeterMode.off);
      _capabilitiesChanged.add(null);
      return;
    }
    if (event.generation != _activeGeneration) return;
    final token = _current?.sourceToken;
    switch (event) {
      case BackendLevels():
        if (_meterMode == MeterMode.off ||
            _lastState != pb.PlaybackState.PLAYBACK_STATE_PLAYING) {
          return;
        }
        final spectrum =
            _meterMode == MeterMode.spectrum && event.spectrum.isNotEmpty;
        _emitSession(
          pb.Envelope()
            ..levels = pb.Levels(
              windowUs: event.windowUs,
              peak: event.peak,
              rms: event.rms,
              bands: spectrum ? 31 : null,
              spectrum: spectrum ? event.spectrum : null,
            ),
        );
      case BackendPlaying():
        if (token != null &&
            _lastState != pb.PlaybackState.PLAYBACK_STATE_PLAYING) {
          _emitState(pb.PlaybackState.PLAYBACK_STATE_PLAYING, token);
        }
      case BackendStalled():
        if (token != null &&
            _lastState == pb.PlaybackState.PLAYBACK_STATE_PLAYING) {
          _emitState(pb.PlaybackState.PLAYBACK_STATE_PREPARING, token);
        }
      case BackendPaused():
        if (token != null &&
            _lastState != pb.PlaybackState.PLAYBACK_STATE_PAUSED) {
          _emitState(pb.PlaybackState.PLAYBACK_STATE_PAUSED, token);
        }
      case BackendDeviceFormat(
        :final decoded,
        :final sampleRateHz,
        :final channels,
        :final bitsPerSample,
        :final sampleFormat,
      ):
        if (token == null || sampleRateHz <= 0) return;
        _decoded = decoded == null
            ? null
            : (AudioFormat()
                ..sampleRateHz = decoded.rate
                ..channels = decoded.channels
                ..bitsPerSample = decoded.depth
                ..sampleFormat = 'PCM');
        _deviceInfo = pb.DeviceInfo()
          ..format = (AudioFormat()
            ..sampleRateHz = sampleRateHz
            ..channels = channels
            ..bitsPerSample = bitsPerSample
            ..sampleFormat = sampleFormat)
          // Web Audio resamples to the context rate and mixes with every
          // other tab; nothing here is ever the card on its own.
          ..access = pb.DeviceAccess.DEVICE_ACCESS_SHARED;
        if (!_continuous ||
            _lastState != pb.PlaybackState.PLAYBACK_STATE_PREPARING) {
          _restate(token);
        }
      case BackendCapabilitiesChanged():
        break;
      case BackendDuration(:final durationMs):
        if (token == null || durationMs < 0) return;
        _durationMs = durationMs;
        _restate(token);
      case BackendEnded():
        if (token == null) return;
        if (_queued.isNotEmpty) {
          _start(_queued.removeAt(0), previousToken: token, advance: true);
        } else {
          _current = null;
          _activeGeneration = null;
          _emitState(pb.PlaybackState.PLAYBACK_STATE_FINISHED, token);
          _resetFormat();
        }
      case BackendFailed(:final kind, :final message):
        final positionMs = _backend.positionMs;
        _current = null;
        _activeGeneration = null;
        _resetFormat();
        _backend.stop();
        final error = pb.ErrorInfo()
          ..source = _errorSource(kind)
          ..message = message;
        if (token != null) error.sourceToken = token;
        final state = pb.PlaybackStateChanged()
          ..state = pb.PlaybackState.PLAYBACK_STATE_ERROR
          ..positionMs = Int64(positionMs)
          ..positionValid = false
          ..atUnixMs = _now()
          ..error = error;
        if (token != null) state.sourceToken = token;
        _lastState = pb.PlaybackState.PLAYBACK_STATE_ERROR;
        _lastError = error;
        _emitSession(pb.Envelope()..playbackStateChanged = state);
    }
  }

  // ----------------------------------------------------------------- output

  /// Neither the device nor the length has a message of its own, so restate
  /// the state they ride on. Never an error state: replaying one would
  /// restate the failure as if it were current.
  void _restate(String token) {
    if (_lastState == pb.PlaybackState.PLAYBACK_STATE_UNSPECIFIED ||
        _lastState == pb.PlaybackState.PLAYBACK_STATE_ERROR) {
      return;
    }
    _emitState(_lastState, token);
  }

  void _emitState(pb.PlaybackState state, String? token, {int? positionMs}) {
    _lastState = state;
    _lastError = null;
    _feedback?.cancel();
    if (_continuous && state == pb.PlaybackState.PLAYBACK_STATE_PLAYING) {
      final generation = _activeGeneration;
      _feedback = Timer(const Duration(milliseconds: 50), () {
        if (generation == _activeGeneration &&
            token == _current?.sourceToken &&
            _lastState == state) {
          _emitState(state, token);
        }
      });
    }
    final playout = _playout;
    final message = pb.PlaybackStateChanged()
      ..state = state
      ..positionMs = Int64(positionMs ?? _backend.positionMs)
      ..positionValid = _positionValid(playout)
      ..atUnixMs = _now();
    if (playout != null && message.positionValid) message.playout = playout;
    if (token != null) message.sourceToken = token;
    final deviceInfo = _deviceInfo;
    if (deviceInfo != null) message.deviceInfo = deviceInfo;
    if (_decoded case final decoded?) message.format = decoded;
    final durationMs = _durationMs;
    if (durationMs != null) message.durationMs = Int64(durationMs);
    _emitSession(pb.Envelope()..playbackStateChanged = message);
  }

  void _emitVolume() {
    _emitSession(
      pb.Envelope()
        ..volumeChanged = (pb.VolumeChanged()
          ..volume = _volumeState()
          ..external = false),
    );
  }

  bool _positionValid(pb.Playout? playout) =>
      (!_continuous || playout != null) &&
      (_lastState == pb.PlaybackState.PLAYBACK_STATE_PLAYING ||
          _lastState == pb.PlaybackState.PLAYBACK_STATE_PAUSED);

  void _emitSnapshot({Object? target}) {
    final playout = _playout;
    final snapshot = pb.StateSnapshot()
      ..playbackState = _lastState
      ..positionMs = Int64(_backend.positionMs)
      ..positionValid = _positionValid(playout)
      ..capturedAtUnixMs = _now()
      ..volume = _volumeState()
      ..queuedSourceTokens.addAll([for (final s in _queued) s.sourceToken]);
    final current = _current;
    if (playout != null && snapshot.positionValid) snapshot.playout = playout;
    if (current != null) snapshot.currentSource = current;
    final deviceInfo = _deviceInfo;
    if (deviceInfo != null) snapshot.deviceInfo = deviceInfo;
    if (_decoded case final decoded?) snapshot.format = decoded;
    final durationMs = _durationMs;
    if (durationMs != null) snapshot.durationMs = Int64(durationMs);
    final error = _lastError;
    if (error != null) snapshot.error = error;
    _emitSession(pb.Envelope()..stateSnapshot = snapshot, target: target);
  }

  void _emitSession(pb.Envelope envelope, {Object? target}) {
    final session = _session;
    if (session == null) return;
    envelope.sessionId = session.id;
    target ??= _attached.isEmpty ? null : _attached.last;
    _emitTo(target, envelope);
  }

  void _emitTo(Object? target, pb.Envelope envelope) {
    if (target == null || _messages.isClosed) return;
    _messages.add(RendererOutbound(target, envelope));
  }

  void _applyVolume(int percent) {
    _volumePercent = percent;
    _backend.setVolume(percent / 100);
  }

  pb.VolumeState _volumeState() => pb.VolumeState()
    ..supported = !(_session?.forceFixedOutput ?? false)
    ..current = _volumePercent
    ..max = 100
    ..backend = (_session?.forceFixedOutput ?? false)
        ? pb.VolumeBackend.VOLUME_BACKEND_NONE
        : pb.VolumeBackend.VOLUME_BACKEND_SOFTWARE;

  static Int64 _now() => Int64(DateTime.now().millisecondsSinceEpoch);

  static pb.ErrorSource _errorSource(BackendErrorKind kind) => switch (kind) {
    BackendErrorKind.network => pb.ErrorSource.ERROR_SOURCE_HTTP_STREAM,
    BackendErrorKind.decode => pb.ErrorSource.ERROR_SOURCE_DECODER,
    BackendErrorKind.internal => pb.ErrorSource.ERROR_SOURCE_RENDERER_INTERNAL,
  };

  static pb.ControlKind _controlKind(pb.Command command) => switch (command
      .whichOp()) {
    pb.Command_Op.setSource => pb.ControlKind.CONTROL_KIND_SET_SOURCE,
    pb.Command_Op.enqueueSource => pb.ControlKind.CONTROL_KIND_ENQUEUE_SOURCE,
    pb.Command_Op.removeSource => pb.ControlKind.CONTROL_KIND_REMOVE_SOURCE,
    pb.Command_Op.clearQueue => pb.ControlKind.CONTROL_KIND_CLEAR_QUEUE,
    pb.Command_Op.resume => pb.ControlKind.CONTROL_KIND_RESUME,
    pb.Command_Op.pause => pb.ControlKind.CONTROL_KIND_PAUSE,
    pb.Command_Op.stop => pb.ControlKind.CONTROL_KIND_STOP,
    pb.Command_Op.setVolume => pb.ControlKind.CONTROL_KIND_SET_VOLUME,
    pb.Command_Op.requestSnapshot =>
      pb.ControlKind.CONTROL_KIND_REQUEST_SNAPSHOT,
    pb.Command_Op.seek => pb.ControlKind.CONTROL_KIND_SEEK,
    pb.Command_Op.meterLevels => pb.ControlKind.CONTROL_KIND_METER_LEVELS,
    pb.Command_Op.notSet => pb.ControlKind.CONTROL_KIND_UNSPECIFIED,
  };
}
