import 'dart:math' as math;

/// Where a moving meter element stands, from the levels it is fed.
abstract class MeterBallistics {
  /// The reading, in the unit the meter's scale is drawn in.
  double get value;

  /// A mark it holds above [value], in the same unit: [value] where it holds
  /// none.
  double get held;

  /// Whether it has come to rest and nothing more would move it.
  bool get atRest;

  /// Moves on by [dt] seconds towards [input].
  void step(double input, double dt);

  void reset();
}

/// A VU meter's needle: a damped spring that reaches 99 % of a step in
/// 300 ms and overshoots it by about 1.5 %, as IEC 60268-17 has it.
///
/// Fed the RMS against the meter's reference level, so 1.0 reads 0 VU.
class VuBallistics implements MeterBallistics {
  static const _omega = 13.0;
  static const _damping = 0.8;
  static const _subStep = 0.005;

  double _position = 0;
  double _velocity = 0;

  @override
  double get value => _position;

  @override
  double get held => _position;

  @override
  bool get atRest => _position.abs() < 1e-4 && _velocity.abs() < 1e-3;

  @override
  void step(double input, double dt) {
    var left = dt;
    while (left > 1e-9) {
      final h = math.min(left, _subStep);
      final pull =
          _omega * _omega * (input - _position) -
          2 * _damping * _omega * _velocity;
      _velocity += pull * h;
      _position += _velocity * h;
      left -= h;
    }
    if (_position < 0) {
      _position = 0;
      _velocity = math.max(_velocity, 0);
    }
  }

  @override
  void reset() => _position = _velocity = 0;
}

/// A peak programme meter's bar, in dB: it rises at once to each peak and
/// falls at [fallDbPerSecond], with a marker that holds the highest peak for
/// [hold] before it falls the same way.
class PeakBallistics implements MeterBallistics {
  final double floorDb;
  final double fallDbPerSecond;
  final double hold;

  double _db;
  double _heldDb;
  double _heldFor = 0;

  PeakBallistics({
    this.floorDb = -60,
    this.fallDbPerSecond = 20 / 1.7,
    this.hold = 1.5,
  }) : _db = floorDb,
       _heldDb = floorDb;

  /// The bar's height, in dB.
  @override
  double get value => _db;

  /// The held peak, in dB.
  @override
  double get held => _heldDb;

  @override
  bool get atRest => _db <= floorDb && _heldDb <= floorDb;

  /// [input] is a linear peak, 1.0 being full scale.
  @override
  void step(double input, double dt) => stepDb(
    input > 0 ? 20 * math.log(input) / math.ln10 : double.negativeInfinity,
    dt,
  );

  /// Moves on by [dt] seconds towards a peak of [input] dB.
  void stepDb(double input, double dt) {
    final db = math.max(input, floorDb);
    final fallen = _db - fallDbPerSecond * dt;
    _db = math.max(db, math.max(fallen, floorDb));
    if (_db >= _heldDb) {
      _heldDb = _db;
      _heldFor = 0;
    } else if ((_heldFor += dt) > hold) {
      _heldDb = math.max(_heldDb - fallDbPerSecond * dt, _db);
    }
  }

  @override
  void reset() {
    _db = _heldDb = floorDb;
    _heldFor = 0;
  }
}
