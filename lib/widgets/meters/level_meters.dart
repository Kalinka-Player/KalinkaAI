import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../generated/kalinka/renderer/v1/renderer.pb.dart' as pb;
import '../../providers/display_settings_provider.dart' show MeterStyle;
import '../../providers/level_feed_provider.dart';
import '../../theme/app_theme.dart';
import 'level_playout.dart';
import 'meter_skins.dart';

/// The levels of what plays, or their spectrum, as [style] draws them.
///
/// Built for a Raspberry Pi driving a 4K panel. The face is drawn once for
/// its size and kept as one image, so a frame draws that and the needles
/// over it; the needles step on a timer at [frameRate] rather than a ticker
/// at every refresh, as Flutter rasterises the whole window for each frame;
/// and the timer stops once they rest with nothing coming.
///
/// Unseen, under a route, a blanked display or a hidden window (whatever
/// turns [TickerMode] off, or the app's lifecycle), they stop altogether and
/// let the feed go, so the renderer stops measuring for them too.
class LevelMeters extends ConsumerStatefulWidget {
  final MeterStyle style;

  /// Frames a second while the needles move.
  final int frameRate;

  const LevelMeters({super.key, required this.style, this.frameRate = 30});

  @override
  ConsumerState<LevelMeters> createState() => _LevelMetersState();
}

class _LevelMetersState extends ConsumerState<LevelMeters> {
  final _playout = LevelPlayout();
  final _clock = clock.stopwatch();
  late MeterSkin _skin;
  late MeterReadings _readings;
  late final LevelVisitor _visit = _step;
  Timer? _timer;
  LevelFeed? _feed;
  VoidCallback? _unlisten;
  ProviderSubscription<LevelFeed>? _subscription;
  late final AppLifecycleListener _lifecycle;
  bool _tickers = true;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _skin = MeterSkin.of(widget.style);
    _readings = _skin.readings();
    _lifecycle = AppLifecycleListener(
      onStateChange: (_) => setState(_showChanged),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickers = TickerMode.valuesOf(context).enabled;
    _showChanged();
  }

  /// Whether anyone can see the meters: their subtree's tickers run and the
  /// window shows.
  bool get _visible {
    final app = WidgetsBinding.instance.lifecycleState;
    return _tickers &&
        (app == null ||
            app == AppLifecycleState.resumed ||
            app == AppLifecycleState.inactive);
  }

  void _showChanged() {
    final shown = _visible;
    if (shown == _shown) return;
    _shown = shown;
    if (shown) {
      _subscribe();
    } else {
      _stop();
    }
  }

  /// Stops stepping, lets the feed go and lays the needles to rest.
  void _stop() {
    _timer?.cancel();
    _timer = null;
    _clock.stop();
    _unlisten?.call();
    _unlisten = null;
    _subscription?.close();
    _subscription = null;
    _feed = null;
    _playout.clear();
    _readings.reset();
  }

  /// To the feed the style needs: the spectrum only for the one that draws it.
  void _subscribe() {
    _subscription?.close();
    final subscription = ref.listenManual(
      levelFeedProvider(widget.style.wantsSpectrum),
      (_, feed) => setState(() => _follow(feed)),
    );
    _subscription = subscription;
    _follow(subscription.read());
  }

  void _follow(LevelFeed feed) {
    _unlisten?.call();
    _playout.clear();
    _feed = feed;
    _unlisten = feed.listen(_onLevels);
  }

  @override
  void didUpdateWidget(LevelMeters old) {
    super.didUpdateWidget(old);
    if (old.frameRate != widget.frameRate && _timer != null) {
      _timer!.cancel();
      _timer = null;
      _run();
    }
    if (old.style == widget.style) return;
    _skin = MeterSkin.of(widget.style);
    _readings.dispose();
    _readings = _skin.readings();
    if (!_shown) return;
    if (old.style.wantsSpectrum != widget.style.wantsSpectrum) _subscribe();
    _run();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _unlisten?.call();
    _subscription?.close();
    _lifecycle.dispose();
    _readings.dispose();
    super.dispose();
  }

  void _onLevels(pb.Levels levels) {
    _playout.add(
      levels.windowUs,
      levels.peak,
      levels.rms,
      levels.spectrum,
      levels.bands,
    );
    _run();
  }

  void _run() {
    if (_timer != null) return;
    _clock
      ..reset()
      ..start();
    _timer = Timer.periodic(
      Duration(microseconds: 1000000 ~/ widget.frameRate),
      _tick,
    );
  }

  void _tick(Timer _) {
    final elapsed = _clock.elapsedMicroseconds;
    _clock.reset();
    _playout.advance(elapsed, _visit);
    _readings.publish();
    if (_playout.starved && _readings.atRest) {
      _timer?.cancel();
      _timer = null;
      _clock.stop();
    }
  }

  void _step(
    double peakLeft,
    double peakRight,
    double rmsLeft,
    double rmsRight,
    int lengthUs,
    Uint8List spectrum,
  ) => _readings.step(
    peakLeft,
    peakRight,
    rmsLeft,
    rmsRight,
    spectrum,
    lengthUs / 1e6,
  );

  @override
  Widget build(BuildContext context) {
    final feed = _feed;
    return Semantics(
      label: 'Level meters',
      child: Stack(
        fit: StackFit.expand,
        children: [
          MeterFace(
            skin: _skin,
            over: RepaintBoundary(
              child: CustomPaint(
                painter: MeterReadingsPainter(_skin, _readings),
              ),
            ),
          ),
          if (feed != null)
            ListenableBuilder(
              listenable: Listenable.merge([feed.metering, feed.spectrum]),
              builder: (context, _) => switch ((
                feed.metering.value,
                feed.spectrum.value,
              )) {
                (false, _) => const _NoLevels(
                  "This output doesn't report its "
                  'levels',
                ),
                (true, false) when widget.style.wantsSpectrum =>
                  const _NoLevels("This output doesn't report its spectrum"),
                _ => const SizedBox.shrink(),
              },
            ),
        ],
      ),
    );
  }
}

/// Said under the meters while the output playing sends nothing for them.
class _NoLevels extends StatelessWidget {
  final String message;

  const _NoLevels(this.message);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Align(
      alignment: Alignment.bottomCenter,
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: KalinkaFonts.sans(
          fontSize: (box.biggest.shortestSide * 0.045).clamp(12, 36),
          color: KalinkaColors.textSecondary,
        ),
      ),
    ),
  );
}

/// [skin]'s face, drawn once for each size and pixel ratio it is laid out at,
/// with [over] on it once it is drawn.
///
/// A face drawn from a picture waits for the picture, decoded no larger than
/// it shows, so nothing moves over an empty face meanwhile.
class MeterFace extends StatefulWidget {
  final MeterSkin skin;
  final Widget over;

  const MeterFace({super.key, required this.skin, required this.over});

  @override
  State<MeterFace> createState() => _MeterFaceState();
}

class _MeterFaceState extends State<MeterFace> {
  ui.Image? _image;
  Rect _bounds = Rect.zero;
  ({MeterSkin skin, Size size, double ratio})? _drawnFor;

  ui.Image? _artwork;
  ({String asset, int width})? _artworkFor;

  /// A picture that would not load: the face is drawn without it.
  ({String asset, int width})? _failed;

  @override
  void dispose() {
    _image?.dispose();
    _artwork?.dispose();
    _artworkFor = null;
    super.dispose();
  }

  void _draw(Size size, double ratio, AssetBundle bundle) {
    final key = (skin: widget.skin, size: size, ratio: ratio);
    if (_drawnFor == key) return;
    ui.Image? artwork;
    final wanted = widget.skin.artwork(size);
    if (wanted == null && _artworkFor != null) {
      _artwork?.dispose();
      _artwork = null;
      _artworkFor = null;
    }
    if (wanted != null) {
      final load = (
        asset: wanted.asset,
        width: math.max((wanted.width * ratio).ceil(), 1),
      );
      if (_failed == load) {
        artwork = null;
      } else if (_artworkFor != load) {
        _image?.dispose();
        _image = null;
        _drawnFor = null;
        _load(load, bundle);
        return;
      } else {
        artwork = _artwork;
        if (artwork == null) return;
      }
    }
    _drawnFor = key;
    _image?.dispose();
    _image = null;
    final bounds = widget.skin.faceBounds(size).intersect(Offset.zero & size);
    _bounds = bounds;
    final width = (bounds.width * ratio).ceil();
    final height = (bounds.height * ratio).ceil();
    if (width <= 0 || height <= 0) return;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(ratio)
      ..translate(-bounds.left, -bounds.top);
    widget.skin.paintFace(canvas, size, artwork);
    final picture = recorder.endRecording();
    _image = picture.toImageSync(width, height);
    picture.dispose();
    // The face holds all it needs of the picture: let it go, and decode it
    // again for another size.
    if (artwork != null) {
      _artwork?.dispose();
      _artwork = null;
      _artworkFor = null;
    }
  }

  Future<void> _load(
    ({String asset, int width}) load,
    AssetBundle bundle,
  ) async {
    _artworkFor = load;
    _artwork?.dispose();
    _artwork = null;
    ui.Image? image;
    try {
      final data = await bundle.load(load.asset);
      final buffer = await ui.ImmutableBuffer.fromUint8List(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.min(load.width, descriptor.width),
      );
      image = (await codec.getNextFrame()).image;
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'meters',
          context: ErrorDescription('loading the face ${load.asset}'),
        ),
      );
      if (mounted && _artworkFor == load) {
        setState(() {
          _artworkFor = null;
          _failed = load;
        });
      }
      return;
    }
    if (!mounted || _artworkFor != load) {
      image.dispose();
      return;
    }
    setState(() => _artwork = image);
  }

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final bundle = DefaultAssetBundle.of(context);
    // Unseen, it draws nothing new: it draws when shown.
    final shown = TickerMode.valuesOf(context).enabled;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (shown) _draw(constraints.biggest, ratio, bundle);
        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: CustomPaint(
                size: constraints.biggest,
                painter: _FacePainter(_image, _bounds),
              ),
            ),
            if (_image != null) widget.over,
          ],
        );
      },
    );
  }
}

class _FacePainter extends CustomPainter {
  final ui.Image? image;
  final Rect bounds;

  _FacePainter(this.image, this.bounds);

  @override
  void paint(Canvas canvas, Size size) {
    final image = this.image;
    if (image == null) return;
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      bounds,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(_FacePainter old) =>
      old.image != image || old.bounds != bounds;
}

/// What moves on the meters, over their face.
@visibleForTesting
class MeterReadingsPainter extends CustomPainter {
  final MeterSkin skin;
  final MeterReadings readings;

  MeterReadingsPainter(this.skin, this.readings) : super(repaint: readings);

  @override
  void paint(Canvas canvas, Size size) =>
      skin.paintReadings(canvas, size, readings);

  @override
  bool shouldRepaint(MeterReadingsPainter old) =>
      old.skin != skin || old.readings != readings;
}
