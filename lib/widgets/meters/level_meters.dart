import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../generated/kalinka/renderer/v1/renderer.pb.dart' as pb;
import '../../providers/display_settings_provider.dart' show MeterStyle;
import '../../providers/level_feed_provider.dart';
import '../../theme/app_theme.dart';
import '../../utils/refresh_pacer.dart';
import '../../utils/web_build_target.dart';
import 'level_playout.dart';
import 'meter_skins.dart';

/// The levels of what plays, or their spectrum, as [style] draws them.
///
/// Built for a Raspberry Pi driving a 4K panel. The face is drawn once for
/// its size and kept as one image, so a frame draws that and the needles
/// over it. The needles step with the screen's refreshes (RefreshPacer), at
/// most [maxFrameRate] times a second, and stop once they rest with nothing
/// coming.
///
/// Unseen, under a route, a blanked display or a hidden window (whatever
/// turns [TickerMode] off, or the app's lifecycle), they stop altogether and
/// let the feed go, so the renderer stops measuring for them too.
class LevelMeters extends ConsumerStatefulWidget {
  final MeterStyle style;

  /// Frames a second the needles step at, at most.
  final int maxFrameRate;

  /// Keep the static face visible while paused without holding a feed.
  final bool active;

  const LevelMeters({
    super.key,
    required this.style,
    this.maxFrameRate = 60,
    this.active = true,
  });

  @override
  ConsumerState<LevelMeters> createState() => _LevelMetersState();
}

class _LevelMetersState extends ConsumerState<LevelMeters>
    with WidgetsBindingObserver {
  final _playout = LevelPlayout();
  late MeterSkin _skin;
  late MeterReadings _readings;
  late final LevelVisitor _visit = _step;
  late final _pacer = RefreshPacer(_tick);
  LevelFeed? _feed;
  VoidCallback? _unlisten;
  ProviderSubscription<LevelFeed>? _subscription;
  late final AppLifecycleListener _lifecycle;
  bool _tickers = true;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    _pace();
    _showChanged();
  }

  /// A display's refresh rate arrives as a metrics change.
  @override
  void didChangeMetrics() => _pace();

  void _pace() => _pacer.pace(
    hertz: View.maybeOf(context)?.display.refreshRate ?? 0,
    maxRate: widget.maxFrameRate,
  );

  /// Whether anyone can see the meters: their subtree's tickers run and the
  /// window shows.
  bool get _visible {
    final app = WidgetsBinding.instance.lifecycleState;
    return widget.active &&
        _tickers &&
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
    _pacer.stop();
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
    if (old.maxFrameRate != widget.maxFrameRate) _pace();
    if (old.active != widget.active) _showChanged();
    if (old.style == widget.style) return;
    _skin = MeterSkin.of(widget.style);
    _readings.dispose();
    _readings = _skin.readings();
    if (!_shown) return;
    if (old.active && old.style.wantsSpectrum != widget.style.wantsSpectrum) {
      _subscribe();
    }
    _run();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pacer.stop();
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

  void _run() => _pacer.start();

  bool _tick(Duration elapsed) {
    _playout.advance(elapsed.inMicroseconds, _visit);
    _readings.publish();
    return !(_playout.starved && _readings.atRest);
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
/// A face drawn from a picture waits for the picture so nothing moves over
/// an empty face meanwhile.
class MeterFace extends StatefulWidget {
  final MeterSkin skin;
  final Widget over;

  const MeterFace({super.key, required this.skin, required this.over});

  @override
  State<MeterFace> createState() => _MeterFaceState();
}

typedef _ArtworkRequest = ({String asset, int? width});

class _MeterFaceState extends State<MeterFace> {
  ui.Image? _image;
  Rect _bounds = Rect.zero;
  ({MeterSkin skin, Size size, double ratio})? _drawnFor;

  ui.Image? _artwork;
  _ArtworkRequest? _artworkFor;
  int _loadGeneration = 0;

  /// A picture that would not load: the face is drawn without it.
  _ArtworkRequest? _failed;

  @override
  void dispose() {
    _image?.dispose();
    _discardArtwork();
    super.dispose();
  }

  void _discardArtwork() {
    _loadGeneration++;
    _artwork?.dispose();
    _artwork = null;
    _artworkFor = null;
  }

  void _draw(Size size, double ratio, AssetBundle bundle) {
    final key = (skin: widget.skin, size: size, ratio: ratio);
    if (_drawnFor == key) return;
    final wanted = widget.skin.artwork(size);
    final load = wanted == null
        ? null
        : (
            asset: wanted.asset,
            width: wasmSafeCacheSize(
              math.max((wanted.width * ratio).ceil(), 1),
            ),
          );
    if (load != _artworkFor) _discardArtwork();
    if (load != null && load != _failed && _artwork == null) {
      if (_artworkFor == null) {
        _image?.dispose();
        _image = null;
        _drawnFor = null;
        _load(load, bundle);
      }
      return;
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
    widget.skin.paintFace(canvas, size, _artwork);
    final picture = recorder.endRecording();
    _image = picture.toImageSync(width, height);
    picture.dispose();
    // skwasm can still sample the source when it renders the cached face.
    // Keep it until the skin changes and reuse it across resizes.
    if (!compiledToWasm) _discardArtwork();
  }

  Future<void> _load(_ArtworkRequest load, AssetBundle bundle) async {
    _artworkFor = load;
    // Returning to the same skin can start another load with the same key.
    final generation = _loadGeneration;
    final ui.Image image;
    try {
      final data = await bundle.load(load.asset);
      if (generation != _loadGeneration) return;
      // Let the codec cap the size. Reading an encoded ImageDescriptor's
      // width throws on the web.
      final codec = await ui.instantiateImageCodec(
        Uint8List.sublistView(data),
        targetWidth: load.width,
        allowUpscaling: false,
      );
      try {
        image = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } catch (error, stack) {
      if (generation != _loadGeneration) return;
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'meters',
          context: ErrorDescription('loading the face ${load.asset}'),
        ),
      );
      setState(() {
        _artworkFor = null;
        _failed = load;
      });
      return;
    }
    if (generation != _loadGeneration) {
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
