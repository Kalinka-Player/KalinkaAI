import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../providers/display_settings_provider.dart' show MeterStyle;
import '../../theme/app_theme.dart';
import 'meter_ballistics.dart';

/// The RMS level a VU needle reads 0 VU at: −8 dBFS. Music mastered today
/// runs at −16 to −12 dBFS RMS, so its needles swing about −5 VU, and only
/// the loudest masters reach the red, now and then; older, quieter records
/// read about −12 VU. A desk's −18 dBFS would hold most music in the red.
const double vuReference = 0.39810717055349726;

/// What a meter shows now, moved on window by window by the levels played.
class MeterReadings extends ChangeNotifier {
  /// Left then right.
  final List<MeterBallistics> elements;

  /// Seconds each channel's overload lamp stays lit for.
  final List<double> lamps = [0, 0];

  final MeterSkin _skin;
  final List<double> _shown;

  MeterReadings._(this._skin, this.elements)
    : _shown = List.filled(elements.length * 2, double.nan);

  /// Whether nothing moves, nor would without new levels.
  bool get atRest =>
      lamps.every((lamp) => lamp <= 0) && elements.every((e) => e.atRest);

  /// Moves on by one window of [dt] seconds, with its [spectrum] as the
  /// playout hands it over.
  void step(
    double peakLeft,
    double peakRight,
    double rmsLeft,
    double rmsRight,
    Uint8List spectrum,
    double dt,
  ) {
    _skin._feed(this, peakLeft, peakRight, rmsLeft, rmsRight, spectrum, dt);
  }

  /// Repaints if anything moved enough to see since the last time, a held
  /// mark included.
  void publish() {
    var moved = false;
    for (var i = 0; i < elements.length; i++) {
      moved = _show(2 * i, elements[i].value) | moved;
      moved = _show(2 * i + 1, elements[i].held) | moved;
    }
    final lit = lamps[0] > 0 || lamps[1] > 0;
    if (moved || lit != _lit) {
      _lit = lit;
      notifyListeners();
    }
  }

  bool _lit = false;

  /// Whether [value] moved visibly from what [at] last showed, taking it if so.
  bool _show(int at, double value) {
    if ((value - _shown[at]).abs() < _skin._visibleChange) return false;
    _shown[at] = value;
    return true;
  }

  void reset() {
    for (final element in elements) {
      element.reset();
    }
    lamps.fillRange(0, 2, 0);
    publish();
  }
}

/// One look for the meters: the face, drawn once for a size and kept as an
/// image, and what moves over it, drawn every frame.
abstract class MeterSkin {
  const MeterSkin();

  factory MeterSkin.of(MeterStyle style) => switch (style) {
    MeterStyle.classic => const _VuSkin(_VuPalette.classic),
    MeterStyle.night => const _VuSkin(_VuPalette.night),
    MeterStyle.silver => _DialSkin.silver,
    MeterStyle.amber => _DialSkin.amber,
    MeterStyle.green => _DialSkin.green,
    MeterStyle.ladder => const _LadderSkin(),
    MeterStyle.spectrum => const _SpectrumSkin(),
  };

  MeterReadings readings();

  /// Where the face draws within [size]: all its image need hold.
  Rect faceBounds(Size size);

  /// The picture the face is drawn from, if it has one: its asset, and the
  /// width it shows at in [size].
  ({String asset, double width})? artwork(Size size) => null;

  /// Everything that stands still, for [size], from [artwork] decoded as
  /// [MeterSkin.artwork] asked.
  void paintFace(Canvas canvas, Size size, ui.Image? artwork);

  /// Everything that moves, over the face.
  void paintReadings(Canvas canvas, Size size, MeterReadings readings);

  void _feed(
    MeterReadings readings,
    double peakLeft,
    double peakRight,
    double rmsLeft,
    double rmsRight,
    Uint8List spectrum,
    double dt,
  );

  /// The smallest change in an element's value worth a frame.
  double get _visibleChange;
}

/// Two meters of [aspect] in [size]: side by side where that makes them
/// larger, else one above the other.
List<Rect> _pair(Size size, double aspect) {
  final gap = size.shortestSide * 0.05;
  final besideW = math.min(
    (size.width - 3 * gap) / 2,
    (size.height - 2 * gap) * aspect,
  );
  final stackedH = math.min(
    (size.height - 3 * gap) / 2,
    (size.width - 2 * gap) / aspect,
  );
  final center = size.center(Offset.zero);
  if (besideW >= stackedH * aspect) {
    final w = math.max(besideW, 1.0), h = w / aspect;
    return [
      Rect.fromCenter(
        center: center - Offset((w + gap) / 2, 0),
        width: w,
        height: h,
      ),
      Rect.fromCenter(
        center: center + Offset((w + gap) / 2, 0),
        width: w,
        height: h,
      ),
    ];
  }
  final h = math.max(stackedH, 1.0), w = h * aspect;
  return [
    Rect.fromCenter(
      center: center - Offset(0, (h + gap) / 2),
      width: w,
      height: h,
    ),
    Rect.fromCenter(
      center: center + Offset(0, (h + gap) / 2),
      width: w,
      height: h,
    ),
  ];
}

void _label(Canvas canvas, String text, Offset center, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  painter.paint(canvas, center - Offset(painter.width / 2, painter.height / 2));
  painter.dispose();
}

// ── Needle meters ──────────────────────────────────────────────────────────

@immutable
class _VuPalette {
  final List<Color> face;
  final Color vignette;
  final Color glow;
  final Color ink;
  final Color numbers;
  final Color redZone;
  final Color needle;
  final Color needleShadow;
  final Color hood;
  final Color hoodEdge;
  final List<Color> bezel;
  final Color lampOff;
  final Color lampOn;

  const _VuPalette({
    required this.face,
    required this.vignette,
    required this.glow,
    required this.ink,
    required this.numbers,
    required this.redZone,
    required this.needle,
    required this.needleShadow,
    required this.hood,
    required this.hoodEdge,
    required this.bezel,
    required this.lampOff,
    required this.lampOn,
  });

  /// A backlit ivory face in a brass ring, as on a hi-fi deck.
  static const classic = _VuPalette(
    face: [Color(0xFFF4E7C3), Color(0xFFE6CD8E)],
    vignette: Color(0x40704A10),
    glow: Color(0x55FFF3C8),
    ink: Color(0xFF1C1712),
    numbers: Color(0xFF1C1712),
    redZone: Color(0xFFB0281F),
    needle: Color(0xFF15110D),
    needleShadow: Color(0x33000000),
    hood: Color(0xFF1B1A18),
    hoodEdge: Color(0xFF3A3833),
    bezel: [Color(0xFFCDB27A), Color(0xFF6E5530)],
    lampOff: Color(0xFF5A1A14),
    lampOn: Color(0xFFFF4A33),
  );

  /// The app's own dark face: warm white ink, an amber zone over 0 VU, and
  /// berry only on the lamp while it is lit.
  static const night = _VuPalette(
    face: [KalinkaColors.surfaceElevated, KalinkaColors.surfaceRaised],
    vignette: Color(0x66000000),
    glow: Color(0x0FFAF5F0),
    ink: KalinkaColors.textSecondary,
    numbers: KalinkaColors.textPrimary,
    redZone: KalinkaColors.statusPending,
    needle: KalinkaColors.textPrimary,
    needleShadow: Color(0x66000000),
    hood: KalinkaColors.surfaceOverlay,
    hoodEdge: KalinkaColors.borderDefault,
    bezel: [KalinkaColors.borderDefault, KalinkaColors.surfaceBase],
    lampOff: KalinkaColors.accentFaded,
    lampOn: KalinkaColors.accent,
  );
}

/// Two VU meters, side by side where there is width for them, else one above
/// the other.
class _VuSkin extends MeterSkin {
  final _VuPalette palette;

  const _VuSkin(this.palette);

  static const _aspect = 1.7;

  /// Either side of upright, from −∞ to +3 VU.
  static const _sweep = 50 * math.pi / 180;

  /// Where the needle stops past +3 VU.
  static const _peg = 54 * math.pi / 180;

  /// +3 VU, the end of the scale, against the reference.
  static const _full = 1.4125375446227544;

  /// A sample at full scale lights the lamp, for this long: a clip in the
  /// master or one the EQ makes. Masters are limited just short of it, at
  /// −0.1 dBFS or so, and leave it dark.
  static const _lampAt = 0.9988493699365052;
  static const _lampFor = 0.25;

  static const _marks = [-20, -10, -7, -5, -3, -2, -1, 0, 1, 2, 3];

  @override
  double get _visibleChange => 0.0015;

  @override
  MeterReadings readings() =>
      MeterReadings._(this, [VuBallistics(), VuBallistics()]);

  @override
  void _feed(
    MeterReadings readings,
    double peakLeft,
    double peakRight,
    double rmsLeft,
    double rmsRight,
    Uint8List spectrum,
    double dt,
  ) {
    readings.elements[0].step(rmsLeft / vuReference, dt);
    readings.elements[1].step(rmsRight / vuReference, dt);
    for (var ch = 0; ch < 2; ch++) {
      final peak = ch == 0 ? peakLeft : peakRight;
      readings.lamps[ch] = peak >= _lampAt
          ? _lampFor
          : math.max(0, readings.lamps[ch] - dt);
    }
  }

  static double _angle(double ratio) =>
      (-_sweep + 2 * _sweep * ratio / _full).clamp(-_sweep - 0.03, _peg);

  static double _ratio(double vu) => math.pow(10, vu / 20).toDouble();

  List<Rect> _dials(Size size) => _pair(size, _aspect);

  static Rect _face(Rect dial) => dial.deflate(dial.height * 0.045);
  static Offset _pivot(Rect face) =>
      Offset(face.center.dx, face.top + face.height * 0.93);
  static double _radius(Rect face) => face.height * 0.64;
  static Offset _at(Offset pivot, double radius, double angle) =>
      pivot + Offset(math.sin(angle) * radius, -math.cos(angle) * radius);
  static Offset _lamp(Rect face) =>
      Offset(face.right - face.width * 0.1, face.top + face.height * 0.66);

  @override
  Rect faceBounds(Size size) {
    final dials = _dials(size);
    return dials[0].expandToInclude(dials[1]);
  }

  @override
  void paintFace(Canvas canvas, Size size, ui.Image? artwork) {
    final dials = _dials(size);
    for (var ch = 0; ch < 2; ch++) {
      _paintDialFace(canvas, dials[ch], ch == 0 ? 'L' : 'R');
    }
  }

  void _paintDialFace(Canvas canvas, Rect dial, String channel) {
    final p = palette;
    final h = dial.height;
    final bezel = RRect.fromRectAndRadius(dial, Radius.circular(h * 0.07));
    canvas.drawRRect(
      bezel,
      Paint()
        ..shader = ui.Gradient.linear(dial.topLeft, dial.bottomRight, p.bezel),
    );
    final face = _face(dial);
    final faceShape = RRect.fromRectAndRadius(face, Radius.circular(h * 0.04));
    canvas.drawRRect(
      faceShape,
      Paint()
        ..shader = ui.Gradient.linear(
          face.topCenter,
          face.bottomCenter,
          p.face,
        ),
    );
    final pivot = _pivot(face);
    final radius = _radius(face);
    // The lamp behind the face, brightest over the scale.
    canvas.drawRRect(
      faceShape,
      Paint()
        ..shader = ui.Gradient.radial(
          _at(pivot, radius * 0.75, 0),
          face.width * 0.55,
          [p.glow, p.glow.withValues(alpha: 0)],
        ),
    );
    canvas.drawRRect(
      faceShape,
      Paint()
        ..shader = ui.Gradient.radial(
          face.center,
          face.width * 0.62,
          [p.vignette.withValues(alpha: 0), p.vignette],
          [0.55, 1],
        ),
    );

    final ink = Paint()
      ..color = p.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(h * 0.007, 1)
      ..strokeCap = StrokeCap.butt;
    final arc = Rect.fromCircle(center: pivot, radius: radius);
    double sweepOf(double a) => a - math.pi / 2;
    final start = _angle(_ratio(-20));
    final zero = _angle(1);
    final end = _angle(_full);
    canvas.drawArc(arc, sweepOf(start), zero - start, false, ink);
    final red = Paint()
      ..color = p.redZone
      ..style = PaintingStyle.stroke
      ..strokeWidth = h * 0.03;
    canvas.drawArc(
      Rect.fromCircle(center: pivot, radius: radius + h * 0.015),
      sweepOf(zero),
      end - zero,
      false,
      red,
    );

    final numbers = TextStyle(
      fontFamily: KalinkaFonts.sansFamily,
      fontSize: h * 0.075,
      fontWeight: FontWeight.w500,
      color: p.numbers,
      height: 1,
    );
    for (final vu in _marks) {
      final angle = _angle(_ratio(vu.toDouble()));
      final major = vu % 5 == 0 || vu.abs() <= 3;
      canvas.drawLine(
        _at(pivot, radius, angle),
        _at(pivot, radius + h * (major ? 0.07 : 0.045), angle),
        ink..color = vu > 0 ? p.redZone : p.ink,
      );
      _label(
        canvas,
        '${vu.abs()}',
        _at(pivot, radius + h * 0.15, angle),
        vu > 0 ? numbers.copyWith(color: p.redZone) : numbers,
      );
    }
    ink.color = p.ink;
    for (var vu = -9; vu <= 3; vu++) {
      if (_marks.contains(vu)) continue;
      final angle = _angle(_ratio(vu.toDouble()));
      canvas.drawLine(
        _at(pivot, radius, angle),
        _at(pivot, radius + h * 0.035, angle),
        ink,
      );
    }
    final small = numbers.copyWith(fontSize: h * 0.06);
    _label(canvas, '−', _at(pivot, radius + h * 0.15, start - 0.17), small);
    _label(
      canvas,
      '+',
      _at(pivot, radius + h * 0.15, end + 0.1),
      small.copyWith(color: p.redZone),
    );

    // The modulation scale under the dB one.
    final inner = radius * 0.84;
    canvas.drawArc(
      Rect.fromCircle(center: pivot, radius: inner),
      sweepOf(_angle(0)),
      zero - _angle(0),
      false,
      ink..strokeWidth = math.max(h * 0.005, 1),
    );
    for (var percent = 0; percent <= 100; percent += 20) {
      final angle = _angle(percent / 100);
      canvas.drawLine(
        _at(pivot, inner, angle),
        _at(pivot, inner - h * 0.035, angle),
        ink,
      );
    }
    final tiny = numbers.copyWith(fontSize: h * 0.045, color: p.ink);
    _label(canvas, '0', _at(pivot, inner - h * 0.08, _angle(0)), tiny);
    _label(canvas, '50', _at(pivot, inner - h * 0.08, _angle(0.5)), tiny);
    _label(canvas, '100', _at(pivot, inner - h * 0.08, zero), tiny);

    _label(
      canvas,
      'VU',
      Offset(face.center.dx, face.top + face.height * 0.64),
      TextStyle(
        fontFamily: KalinkaFonts.displayFamily,
        fontSize: h * 0.12,
        fontWeight: FontWeight.w500,
        color: p.ink,
        height: 1,
      ),
    );
    _label(
      canvas,
      channel,
      Offset(face.left + face.width * 0.08, face.top + face.height * 0.84),
      numbers.copyWith(fontSize: h * 0.065, color: p.ink),
    );
    final lamp = _lamp(face);
    canvas.drawCircle(lamp, h * 0.028, Paint()..color = p.lampOff);
    _label(
      canvas,
      'PEAK',
      lamp + Offset(0, h * 0.075),
      tiny.copyWith(letterSpacing: h * 0.004),
    );
  }

  @override
  void paintReadings(Canvas canvas, Size size, MeterReadings readings) {
    final dials = _dials(size);
    final p = palette;
    final needle = Paint()..color = p.needle;
    final shadow = Paint()..color = p.needleShadow;
    for (var ch = 0; ch < 2; ch++) {
      final dial = dials[ch];
      final h = dial.height;
      final face = _face(dial);
      final pivot = _pivot(face);
      final angle = _angle(readings.elements[ch].value);
      final tip = _at(pivot, _radius(face) + h * 0.06, angle);
      final base = _at(pivot, h * 0.1, angle);
      final across = Offset(math.cos(angle), math.sin(angle));
      final path = Path()
        ..moveTo(
          base.dx - across.dx * h * 0.008,
          base.dy - across.dy * h * 0.008,
        )
        ..lineTo(
          tip.dx - across.dx * h * 0.0018,
          tip.dy - across.dy * h * 0.0018,
        )
        ..lineTo(
          tip.dx + across.dx * h * 0.0018,
          tip.dy + across.dy * h * 0.0018,
        )
        ..lineTo(
          base.dx + across.dx * h * 0.008,
          base.dy + across.dy * h * 0.008,
        )
        ..close();
      canvas.drawPath(path.shift(Offset(h * 0.012, h * 0.016)), shadow);
      canvas.drawPath(path, needle);

      final hood = Rect.fromLTRB(
        pivot.dx - h * 0.2,
        pivot.dy - h * 0.1,
        pivot.dx + h * 0.2,
        face.bottom,
      );
      final hoodShape = RRect.fromRectAndCorners(
        hood,
        topLeft: Radius.circular(h * 0.1),
        topRight: Radius.circular(h * 0.1),
        bottomLeft: Radius.circular(h * 0.04),
        bottomRight: Radius.circular(h * 0.04),
      );
      canvas.drawRRect(hoodShape, Paint()..color = p.hood);
      canvas.drawRRect(
        hoodShape,
        Paint()
          ..color = p.hoodEdge
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(h * 0.006, 1),
      );
      if (readings.lamps[ch] > 0) {
        final lamp = _lamp(face);
        canvas.drawCircle(
          lamp,
          h * 0.05,
          Paint()..color = p.lampOn.withValues(alpha: 0.25),
        );
        canvas.drawCircle(lamp, h * 0.028, Paint()..color = p.lampOn);
      }
    }
  }
}

// ── Deck dials ─────────────────────────────────────────────────────────────

/// Where a needle points for [value], a level against the reference, on
/// [scale]: (dB, degrees from upright) marks in rising order, the needle's rest
/// first and its stop last, read straight between them.
@visibleForTesting
double dialAngle(List<(double, double)> scale, double value) {
  final (restDb, rest) = scale.first;
  if (!(value > 0)) return rest * math.pi / 180;
  final db = 20 * math.log(value) / math.ln10;
  if (db <= restDb) return rest * math.pi / 180;
  for (var i = 1; i < scale.length; i++) {
    final (db1, degrees1) = scale[i];
    if (db > db1) continue;
    final (db0, degrees0) = scale[i - 1];
    return (degrees0 + (degrees1 - degrees0) * (db - db0) / (db1 - db0)) *
        math.pi /
        180;
  }
  return scale.last.$2 * math.pi / 180;
}

/// A cassette deck's meter, drawn after a real one: its face a picture, with
/// the needle, the lamp and what covers the needle's root drawn over it.
///
/// Every place and length is in the picture's own units, [art] across.
@immutable
class _Dial {
  final String asset;
  final Size art;

  /// The glass the needle shows under.
  final Rect window;
  final Offset pivot;

  /// How far along the needle it starts to show, and its tip.
  final double tail;
  final double tip;
  final double width;

  /// The needle's colours from [fadeFrom] down to [fadeTo], heights in the
  /// picture: it fades where its root goes under the face.
  final List<Color> needle;
  final double fadeFrom;
  final double fadeTo;
  final Color? shadow;

  /// The printed marks, in [dialAngle]'s terms.
  final List<(double, double)> scale;

  final Offset lamp;
  final double lampRadius;
  final Color lampOff;
  final Color lampOn;

  /// The colour the lamp's and the channel's captions are printed in.
  final Color ink;
  final Offset caption;
  final double captionSize;
  final Offset channel;
  final double channelSize;

  /// What covers the needle's root, drawn over the needle.
  final Path Function()? cover;
  final Color coverColor;

  const _Dial({
    required this.asset,
    required this.art,
    required this.window,
    required this.pivot,
    required this.tail,
    required this.tip,
    required this.width,
    required this.needle,
    required this.fadeFrom,
    required this.fadeTo,
    this.shadow,
    required this.scale,
    required this.lamp,
    required this.lampRadius,
    required this.lampOff,
    required this.lampOn,
    required this.ink,
    required this.caption,
    required this.captionSize,
    required this.channel,
    required this.channelSize,
    this.cover,
    this.coverColor = const Color(0x00000000),
  });

  /// A VU meter on brushed aluminium, −20 to +6 VU, its needle's root under a
  /// dark hump.
  static const silver = _Dial(
    asset: 'assets/meters/silver.webp',
    art: Size(365.02, 233.63),
    window: Rect.fromLTRB(0.4, 1.43, 363.72, 231.4),
    pivot: Offset(190.76, 253.78),
    tail: 40,
    tip: 230.1,
    width: 3,
    needle: [Color(0xFF683E00), Color(0x40FF9903)],
    fadeFrom: 137.7,
    fadeTo: 217.7,
    shadow: Color(0x38000000),
    scale: [
      (-26, -38.9),
      (-20, -34.5),
      (-10, -24.94),
      (-7, -17.22),
      (-5, -9.76),
      (-3, -1.6),
      (-2, 3.02),
      (-1, 7.26),
      (0, 12.63),
      (1, 17.11),
      (2, 22.13),
      (3, 26.39),
      (6, 34.4),
      (7.2, 37.5),
    ],
    lamp: Offset(262.9, 104.6),
    lampRadius: 4.5,
    lampOff: Color(0xFF5A1A14),
    lampOn: Color(0xFFFF2A1A),
    ink: Color(0xFF000000),
    caption: Offset(262.9, 116.5),
    captionSize: 7,
    channel: Offset(24, 214),
    channelSize: 20,
    cover: _silverHump,
    coverColor: Color(0xFF464646),
  );

  /// A backlit peak/VU meter on black, −40 to +10 dB in orange and red.
  static const amber = _Dial(
    asset: 'assets/meters/amber.webp',
    art: Size(587.03, 180.16),
    window: Rect.fromLTRB(0, 0, 587.03, 179.23),
    pivot: Offset(290.45, 268.92),
    tail: 90,
    tip: 242,
    width: 3.4,
    needle: [Color(0xFFBCBBBB), Color(0x00BCBBBB)],
    fadeFrom: 162,
    fadeTo: 176,
    scale: [
      (-47, -43.5),
      (-40, -39.71),
      (-30, -34.39),
      (-20, -24.95),
      (-15, -16.51),
      (-10, -7.79),
      (-7, 0.31),
      (-5, 6.75),
      (-3, 12.66),
      (0, 21.71),
      (3, 28.68),
      (6, 34.47),
      (10, 40.55),
      (12.5, 44),
    ],
    lamp: Offset(529.1, 146.5),
    lampRadius: 4.5,
    lampOff: Color(0xFF3A1416),
    lampOn: Color(0xFFFF4A3D),
    ink: Color(0xFFF3A58C),
    caption: Offset(529.1, 160.5),
    captionSize: 9,
    channel: Offset(56, 157),
    channelSize: 15,
  );

  /// A backlit peak/VU meter on black, −40 to +8 dB in green and red.
  static const green = _Dial(
    asset: 'assets/meters/green.webp',
    art: Size(579.9, 283.26),
    window: Rect.fromLTRB(9.35, 8.54, 572.15, 274.66),
    pivot: Offset(280.42, 334.25),
    tail: 50,
    tip: 272.3,
    width: 4.535,
    needle: [Color(0xFFECE086), Color(0x00ECE086)],
    fadeFrom: 262,
    fadeTo: 274.66,
    scale: [
      (-45, -41.6),
      (-40, -38.42),
      (-35, -35.41),
      (-30, -31.16),
      (-25, -24.77),
      (-20, -16.78),
      (-15, -9.37),
      (-10, -2.15),
      (-5, 6.04),
      (-3, 9.77),
      (-1, 13.15),
      (0, 16.33),
      (3, 25.54),
      (5, 30.58),
      (8, 40.26),
      (9, 43),
    ],
    lamp: Offset(478, 250.7),
    lampRadius: 6.5,
    lampOff: Color(0xFF3A1210),
    lampOn: Color(0xFFFF4A3D),
    ink: Color(0xFF23C16E),
    caption: Offset(515, 251),
    captionSize: 15,
    channel: Offset(52, 249),
    channelSize: 28,
  );
}

Path _silverHump() => Path()
  ..moveTo(128.85, 231.4)
  ..lineTo(245.53, 231.4)
  ..lineTo(245.53, 230.01)
  ..cubicTo(215.51, 205.35, 176.69, 188.96, 130.62, 228.6)
  ..lineTo(128.85, 230.36)
  ..close();

/// Two deck dials, a needle each on VU ballistics against [vuReference], like
/// [_VuSkin]'s.
class _DialSkin extends MeterSkin {
  final _Dial dial;

  _DialSkin(this.dial);

  static final silver = _DialSkin(_Dial.silver);
  static final amber = _DialSkin(_Dial.amber);
  static final green = _DialSkin(_Dial.green);

  late final double _aspect = dial.art.width / dial.art.height;

  late final Paint _needle = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = dial.width
    ..strokeCap = StrokeCap.round
    ..shader = ui.Gradient.linear(
      Offset(0, dial.fadeFrom),
      Offset(0, dial.fadeTo),
      dial.needle,
    );

  late final Paint? _shadow = switch (dial.shadow) {
    final shadow? =>
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = dial.width
        ..strokeCap = StrokeCap.round
        ..color = shadow,
    null => null,
  };

  late final Path? _cover = dial.cover?.call();
  late final Paint _coverPaint = Paint()..color = dial.coverColor;
  late final Paint _lampOn = Paint()..color = dial.lampOn;
  late final Paint _lampGlow = Paint()
    ..color = dial.lampOn.withValues(alpha: 0.25);

  /// The needle's root to its tip shifted by, in the picture, for its shadow.
  static const _shadowOffset = Offset(1.2, 2);

  @override
  double get _visibleChange => 0.0004;

  @override
  MeterReadings readings() =>
      MeterReadings._(this, [VuBallistics(), VuBallistics()]);

  @override
  void _feed(
    MeterReadings readings,
    double peakLeft,
    double peakRight,
    double rmsLeft,
    double rmsRight,
    Uint8List spectrum,
    double dt,
  ) {
    readings.elements[0].step(rmsLeft / vuReference, dt);
    readings.elements[1].step(rmsRight / vuReference, dt);
    for (var ch = 0; ch < 2; ch++) {
      final peak = ch == 0 ? peakLeft : peakRight;
      readings.lamps[ch] = peak >= _VuSkin._lampAt
          ? _VuSkin._lampFor
          : math.max(0, readings.lamps[ch] - dt);
    }
  }

  List<Rect> _dials(Size size) => _pair(size, _aspect);

  /// Draws in the picture's units within [dial].
  void _toArt(Canvas canvas, Rect dial) {
    canvas.translate(dial.left, dial.top);
    final scale = dial.width / this.dial.art.width;
    canvas.scale(scale, scale);
  }

  @override
  Rect faceBounds(Size size) {
    final dials = _dials(size);
    return dials[0].expandToInclude(dials[1]);
  }

  @override
  ({String asset, double width}) artwork(Size size) =>
      (asset: dial.asset, width: _dials(size)[0].width);

  @override
  void paintFace(Canvas canvas, Size size, ui.Image? artwork) {
    final d = dial;
    final picture = Paint()..filterQuality = FilterQuality.medium;
    final caption = TextStyle(
      fontFamily: KalinkaFonts.sansFamily,
      fontSize: d.captionSize,
      fontWeight: FontWeight.w500,
      color: d.ink,
      height: 1,
      letterSpacing: d.captionSize * 0.08,
    );
    final dials = _dials(size);
    for (var ch = 0; ch < 2; ch++) {
      if (artwork != null) {
        final source =
            Offset.zero &
            Size(artwork.width.toDouble(), artwork.height.toDouble());
        canvas.drawImageRect(artwork, source, dials[ch], picture);
      }
      canvas.save();
      _toArt(canvas, dials[ch]);
      canvas.drawCircle(d.lamp, d.lampRadius, Paint()..color = d.lampOff);
      _label(canvas, 'PEAK', d.caption, caption);
      _label(
        canvas,
        ch == 0 ? 'L' : 'R',
        d.channel,
        caption.copyWith(fontSize: d.channelSize, letterSpacing: 0),
      );
      canvas.restore();
    }
  }

  @override
  void paintReadings(Canvas canvas, Size size, MeterReadings readings) {
    final d = dial;
    final dials = _dials(size);
    for (var ch = 0; ch < 2; ch++) {
      canvas.save();
      _toArt(canvas, dials[ch]);
      final angle = dialAngle(d.scale, readings.elements[ch].value);
      final along = Offset(math.sin(angle), -math.cos(angle));
      final root = d.pivot + along * d.tail;
      final tip = d.pivot + along * d.tip;
      canvas.save();
      canvas.clipRect(d.window);
      final shadow = _shadow;
      if (shadow != null) {
        canvas.drawLine(root + _shadowOffset, tip + _shadowOffset, shadow);
      }
      canvas.drawLine(root, tip, _needle);
      canvas.restore();
      final cover = _cover;
      if (cover != null) canvas.drawPath(cover, _coverPaint);
      if (readings.lamps[ch] > 0) {
        canvas.drawCircle(d.lamp, d.lampRadius * 1.8, _lampGlow);
        canvas.drawCircle(d.lamp, d.lampRadius, _lampOn);
      }
      canvas.restore();
    }
  }
}

// ── LED ladder ─────────────────────────────────────────────────────────────

/// Two peak bars of LED segments, −48 to 0 dBFS, each holding its highest
/// segment lit for a moment.
class _LadderSkin extends MeterSkin {
  const _LadderSkin();

  static const _floor = -48.0;
  static const _segments = 40;
  static const _step = -_floor / _segments;
  static const _marks = [-48, -36, -24, -18, -12, -9, -6, -3, 0];

  static const _unlit = KalinkaColors.surfaceElevated;
  static const _normal = KalinkaColors.textPrimary;
  static const _high = KalinkaColors.statusPending;
  static const _over = KalinkaColors.accent;

  @override
  double get _visibleChange => 0.05;

  @override
  MeterReadings readings() => MeterReadings._(this, [
    PeakBallistics(floorDb: _floor),
    PeakBallistics(floorDb: _floor),
  ]);

  @override
  void _feed(
    MeterReadings readings,
    double peakLeft,
    double peakRight,
    double rmsLeft,
    double rmsRight,
    Uint8List spectrum,
    double dt,
  ) {
    readings.elements[0].step(peakLeft, dt);
    readings.elements[1].step(peakRight, dt);
  }

  static Color _colorAt(int segment) {
    final db = _floor + (segment + 0.5) * _step;
    if (db >= -3) return _over;
    if (db >= -12) return _high;
    return _normal;
  }

  /// The bars, and the room for the channel letters left of them.
  ({List<Rect> bars, double letters}) _layout(Size size) {
    final barHeight = math.min(size.height * 0.8 / 3.4, size.width * 0.05);
    final letters = barHeight * 1.2;
    final width = size.width * 0.88 - letters;
    final left = (size.width - width + letters) / 2;
    final top = (size.height - barHeight * 3.4) / 2;
    return (
      bars: [
        Rect.fromLTWH(left, top, width, barHeight),
        Rect.fromLTWH(left, top + barHeight * 2.4, width, barHeight),
      ],
      letters: letters,
    );
  }

  static Rect _segment(Rect bar, int i) {
    final pitch = bar.width / _segments;
    return Rect.fromLTWH(
      bar.left + i * pitch,
      bar.top,
      pitch * 0.78,
      bar.height,
    );
  }

  @override
  Rect faceBounds(Size size) {
    final layout = _layout(size);
    final first = layout.bars[0];
    return Rect.fromLTRB(
      first.left - layout.letters,
      first.top,
      first.right + first.height,
      layout.bars[1].bottom,
    );
  }

  @override
  void paintFace(Canvas canvas, Size size, ui.Image? artwork) {
    final layout = _layout(size);
    final unlit = Paint()..color = _unlit;
    final h = layout.bars[0].height;
    final letter = TextStyle(
      fontFamily: KalinkaFonts.sansFamily,
      fontSize: h * 0.55,
      fontWeight: FontWeight.w600,
      color: KalinkaColors.textSecondary,
      height: 1,
    );
    for (var ch = 0; ch < 2; ch++) {
      final bar = layout.bars[ch];
      for (var i = 0; i < _segments; i++) {
        canvas.drawRect(_segment(bar, i), unlit);
      }
      _label(
        canvas,
        ch == 0 ? 'L' : 'R',
        Offset(bar.left - layout.letters / 2, bar.center.dy),
        letter,
      );
    }
    final scale = letter.copyWith(
      fontSize: h * 0.4,
      fontWeight: FontWeight.w500,
      color: KalinkaColors.textMuted,
    );
    final bar = layout.bars[0];
    final mid = (layout.bars[0].bottom + layout.bars[1].top) / 2;
    for (final db in _marks) {
      final x =
          bar.left +
          (db - _floor) / -_floor * bar.width -
          bar.width / _segments * 0.11;
      _label(canvas, db == 0 ? '0 dB' : '$db', Offset(x, mid), scale);
    }
  }

  @override
  void paintReadings(Canvas canvas, Size size, MeterReadings readings) {
    final layout = _layout(size);
    final paint = Paint();
    for (var ch = 0; ch < 2; ch++) {
      final bar = layout.bars[ch];
      final ballistics = readings.elements[ch] as PeakBallistics;
      final lit = ((ballistics.value - _floor) / _step).floor();
      for (var i = 0; i < math.min(lit, _segments); i++) {
        canvas.drawRect(_segment(bar, i), paint..color = _colorAt(i));
      }
      final held = ((ballistics.held - _floor) / _step).floor() - 1;
      if (held >= lit && held >= 0 && held < _segments) {
        canvas.drawRect(_segment(bar, held), paint..color = _colorAt(held));
      }
    }
  }
}

// ── Spectrum ───────────────────────────────────────────────────────────────

/// The 31 third-octave bands from 20 Hz to 20 kHz as columns of segments, a
/// mark holding each band's peak a moment above it. Neutral throughout, grey
/// low on the scale and brightening up it, as the bands move all session and
/// none of them is an alarm.
@immutable
class _SpectrumSkin extends MeterSkin {
  const _SpectrumSkin();

  static const _bands = 31;
  static const _floor = -60.0;
  static const _segments = 30;
  static const _step = -_floor / _segments;
  static const _dbMarks = [0, -12, -24, -36, -48];

  /// The bands labelled below, by index: 20 Hz to 20 kHz, the two ends
  /// included, at 1, 2 and 5 of each decade.
  static const _hzMarks = {
    0: '20',
    4: '50',
    7: '100',
    10: '200',
    14: '500',
    17: '1k',
    20: '2k',
    24: '5k',
    27: '10k',
    30: '20k',
  };

  static const _unlit = KalinkaColors.surfaceElevated;

  /// Lit from berry at the floor to warm ivory at full scale, the progress
  /// bar's gradient.
  static const _low = KalinkaColors.accent;
  static const _high = KalinkaColors.gold;

  /// Room for every lit segment and mark, two triangles each, reused frame
  /// after frame.
  static final _vertices = Float32List(_bands * (_segments + 1) * 12);

  @override
  double get _visibleChange => _step / 4;

  @override
  MeterReadings readings() => MeterReadings._(this, [
    for (var band = 0; band < _bands; band++)
      PeakBallistics(floorDb: _floor, fallDbPerSecond: 30, hold: 0.6),
  ]);

  @override
  void _feed(
    MeterReadings readings,
    double peakLeft,
    double peakRight,
    double rmsLeft,
    double rmsRight,
    Uint8List spectrum,
    double dt,
  ) {
    for (var band = 0; band < _bands; band++) {
      (readings.elements[band] as PeakBallistics).stepDb(
        band < spectrum.length ? spectrum[band] / -2 : double.negativeInfinity,
        dt,
      );
    }
  }

  /// The columns, and the room left of them for the dB scale and below them
  /// for the frequencies.
  ({Rect columns, double scale, double hz}) _layout(Size size) {
    final scale = math.min(size.width, size.height * 2) * 0.05;
    final hz = scale * 0.7;
    final width = math.min(size.width * 0.9 - scale, size.height * 1.9);
    final height = math.min(size.height * 0.86 - hz, width * 0.5);
    final left = (size.width - width + scale) / 2;
    final top = (size.height - height - hz) / 2;
    return (
      columns: Rect.fromLTWH(left, top, width, height),
      scale: scale,
      hz: hz,
    );
  }

  static double _pitch(Rect columns) => columns.width / _bands;
  static double _rise(Rect columns) => columns.height / _segments;

  /// Segment [i] of [band], counted from the bottom.
  static Rect _segment(Rect columns, int band, int i) {
    final pitch = _pitch(columns), rise = _rise(columns);
    return Rect.fromLTWH(
      columns.left + band * pitch,
      columns.bottom - (i + 1) * rise,
      pitch * 0.74,
      rise * 0.68,
    );
  }

  @override
  Rect faceBounds(Size size) {
    final layout = _layout(size);
    final c = layout.columns;
    // Past the last column, for its label.
    return Rect.fromLTRB(
      c.left - layout.scale,
      c.top - _rise(c),
      c.right + layout.hz,
      c.bottom + layout.hz,
    );
  }

  @override
  void paintFace(Canvas canvas, Size size, ui.Image? artwork) {
    final layout = _layout(size);
    final c = layout.columns;
    final unlit = Paint()..color = _unlit;
    for (var band = 0; band < _bands; band++) {
      for (var i = 0; i < _segments; i++) {
        canvas.drawRect(_segment(c, band, i), unlit);
      }
    }
    final text = TextStyle(
      fontFamily: KalinkaFonts.sansFamily,
      fontSize: layout.hz * 0.6,
      fontWeight: FontWeight.w500,
      color: KalinkaColors.textMuted,
      height: 1,
    );
    final halfBar = _pitch(c) * 0.37;
    final hzRow = c.bottom + layout.hz * 0.6;
    for (final MapEntry(key: band, value: label) in _hzMarks.entries) {
      _label(
        canvas,
        label,
        Offset(c.left + band * _pitch(c) + halfBar, hzRow),
        text,
      );
    }
    // Under the dB scale, naming the row as "0 dB" names the column.
    _label(canvas, 'Hz', Offset(c.left - layout.scale / 2, hzRow), text);
    final rise = _rise(c);
    for (final db in _dbMarks) {
      // Level with the segment that lights at it.
      final i = ((db - _floor) / _step).round();
      final y = c.bottom - i * rise + rise * 0.66;
      _label(
        canvas,
        db == 0 ? '0 dB' : '$db',
        Offset(c.left - layout.scale / 2, y),
        text,
      );
    }
  }

  @override
  void paintReadings(Canvas canvas, Size size, MeterReadings readings) {
    final c = _layout(size).columns;
    final v = _vertices;
    var n = 0;
    void add(int band, int i) {
      final r = _segment(c, band, i);
      v
        ..[n] = r.left
        ..[n + 1] = r.top
        ..[n + 2] = r.right
        ..[n + 3] = r.top
        ..[n + 4] = r.left
        ..[n + 5] = r.bottom
        ..[n + 6] = r.right
        ..[n + 7] = r.top
        ..[n + 8] = r.right
        ..[n + 9] = r.bottom
        ..[n + 10] = r.left
        ..[n + 11] = r.bottom;
      n += 12;
    }

    for (var band = 0; band < _bands; band++) {
      final ballistics = readings.elements[band] as PeakBallistics;
      final lit = math.min(
        ((ballistics.value - _floor) / _step).floor(),
        _segments,
      );
      for (var i = 0; i < lit; i++) {
        add(band, i);
      }
      final held = ((ballistics.held - _floor) / _step).floor() - 1;
      if (held >= lit && held >= 0 && held < _segments) add(band, held);
    }
    if (n == 0) return;
    // Every lit segment in one draw.
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(v, 0, n),
    );
    canvas.drawVertices(
      vertices,
      BlendMode.srcOver,
      Paint()
        ..shader = ui.Gradient.linear(
          c.bottomLeft,
          c.topLeft,
          const [_low, _high],
          const [0.15, 0.85],
        ),
    );
    vertices.dispose();
  }
}
