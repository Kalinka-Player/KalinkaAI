import 'dart:typed_data';

/// Called with each window of the level as it plays: the largest sample
/// magnitude and the RMS, left then right, 1.0 being full scale; and its
/// [spectrum], each band's level in half-dB steps below full scale as
/// `Levels.spectrum` has it, empty where the window carries none. The
/// spectrum is a view that lasts only for the call.
typedef LevelVisitor = void Function(
  double peakLeft,
  double peakRight,
  double rmsLeft,
  double rmsRight,
  int lengthUs,
  Uint8List spectrum,
);

/// Plays the level windows the server sends back at the pace they were
/// measured, however they arrive.
///
/// The renderer sends them in batches a little before they are heard, so a
/// window is played the moment its turn comes: the queue is what evens out
/// the batches. A queue grown past [backlog] after a stall is cut back to its
/// newest [target], so the meters catch up rather than lag. Once nothing has
/// come for [grace], silence plays in its place and the needles fall.
///
/// Windows sit in fixed typed arrays: once built, a window costs nothing
/// but the view of its spectrum.
class LevelPlayout {
  /// Windows held at most: well past any [backlog].
  static const _capacity = 128;
  static const _silenceUs = 10000;

  /// The most bands a window's spectrum keeps; one with more keeps none.
  static const maxBands = 64;
  static final _none = Uint8List(0);

  final int targetUs;
  final int backlogUs;
  final int graceUs;

  final _levels = Float32List(_capacity * 4);
  final _lengths = Int32List(_capacity);
  final _spectra = Uint8List(_capacity * maxBands);
  final _bands = Uint8List(_capacity);
  int _first = 0;
  int _count = 0;
  int _queuedUs = 0;

  /// Time owed to the windows, played as they come.
  int _owedUs = 0;

  /// How long nothing has come.
  int _starvedUs = 0;

  LevelPlayout({
    Duration target = const Duration(milliseconds: 40),
    Duration backlog = const Duration(milliseconds: 200),
    Duration grace = const Duration(milliseconds: 150),
  }) : targetUs = target.inMicroseconds,
       backlogUs = backlog.inMicroseconds,
       graceUs = grace.inMicroseconds;

  /// Whether nothing is queued and silence has been playing.
  bool get starved => _count == 0 && _starvedUs >= graceUs;

  /// Queues windows of [windowUs], each with its [peak] and [rms] left then
  /// right and its [spectrum] of [bands], as a Levels message carries them.
  void add(
    int windowUs,
    List<double> peak,
    List<double> rms, [
    List<int> spectrum = const [],
    int bands = 0,
  ]) {
    if (windowUs <= 0) return;
    final windows = peak.length ~/ 2;
    final spectral =
        bands > 0 && bands <= maxBands && spectrum.length >= windows * bands;
    for (var i = 0; i < windows && 2 * i + 1 < rms.length; i++) {
      if (_count == _capacity) _drop();
      final slot = (_first + _count) % _capacity;
      _levels
        ..[slot * 4] = peak[2 * i]
        ..[slot * 4 + 1] = peak[2 * i + 1]
        ..[slot * 4 + 2] = rms[2 * i]
        ..[slot * 4 + 3] = rms[2 * i + 1];
      _lengths[slot] = windowUs;
      if (spectral) {
        _spectra.setRange(
          slot * maxBands,
          slot * maxBands + bands,
          spectrum,
          i * bands,
        );
      }
      _bands[slot] = spectral ? bands : 0;
      _count++;
      _queuedUs += windowUs;
    }
    if (_queuedUs > backlogUs) {
      while (_count > 0 && _queuedUs - _lengths[_first] >= targetUs) {
        _drop();
      }
    }
  }

  /// Plays [elapsedUs]: every window whose turn comes in it goes to [visit],
  /// oldest first, and silence once the windows have run out for long enough.
  void advance(int elapsedUs, LevelVisitor visit) {
    _owedUs += elapsedUs;
    var played = false;
    while (_count > 0 && _owedUs >= _lengths[_first]) {
      final slot = _first;
      final length = _lengths[slot];
      _owedUs -= length;
      _drop();
      played = true;
      visit(
        _levels[slot * 4],
        _levels[slot * 4 + 1],
        _levels[slot * 4 + 2],
        _levels[slot * 4 + 3],
        length,
        _bands[slot] == 0
            ? _none
            : Uint8List.sublistView(
                _spectra,
                slot * maxBands,
                slot * maxBands + _bands[slot],
              ),
      );
    }
    if (_count > 0) {
      _starvedUs = 0;
      return;
    }
    // Since the last window ran out.
    _starvedUs = played ? _owedUs : _starvedUs + elapsedUs;
    if (_starvedUs < graceUs) return;
    while (_owedUs >= _silenceUs) {
      _owedUs -= _silenceUs;
      visit(0, 0, 0, 0, _silenceUs, _none);
    }
  }

  void clear() {
    _first = _count = _queuedUs = _owedUs = _starvedUs = 0;
  }

  void _drop() {
    _queuedUs -= _lengths[_first];
    _first = (_first + 1) % _capacity;
    _count--;
  }
}
