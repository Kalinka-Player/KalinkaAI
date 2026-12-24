import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../utils/web_build_target.dart';

// Only the artwork is blurred at thumbnail size. The gradient is painted
// separately at display resolution so its dithering stays fine even on a TV.
const _blurSide = 128;
const _blurSigma = 8.0;

class KioskBackdrop extends StatefulWidget {
  final String? imageUrl;

  /// Use the standby preview's decode when it is already on the screen.
  final int? previewWidth;

  /// Keep the last colours through track hand-offs and an empty standby.
  final bool retain;

  const KioskBackdrop({
    super.key,
    this.imageUrl,
    this.previewWidth,
    this.retain = false,
  });

  @override
  State<KioskBackdrop> createState() => _KioskBackdropState();
}

class _KioskBackdropState extends State<KioskBackdrop> {
  String? _url;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  // skwasm may sample the source texture lazily, after toImage resolves.
  ui.Image? _source;
  RawImage? _cover;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(KioskBackdrop old) {
    super.didUpdateWidget(old);
    _resolve();
  }

  void _resolve() {
    // The artwork URL identifies the blur, independent of track, layout,
    // meter selection and the decode size used for the standby preview.
    final url = widget.imageUrl;
    if (widget.retain || _url == url) return;
    _url = url;
    _unsubscribe();
    if (url == null) {
      _replaceCover(null);
      return;
    }
    final width = widget.previewWidth;
    final provider = width == null
        ? ResizeImage(
            NetworkImage(url),
            width: _blurSide,
            height: _blurSide,
            policy: ResizeImagePolicy.fit,
          )
        : ResizeImage(NetworkImage(url), width: width);
    final stream = provider.resolve(ImageConfiguration.empty);
    _stream = stream;
    // Keep the previous backdrop while the new cover is loading. Only its
    // first frame supplies the background, including for animated artwork.
    _listener = ImageStreamListener(
      (info, _) async {
        try {
          if (_stream != stream) return;
          _stopListening();
          final image = await _blur(info.image);
          if (!mounted || _stream != stream) {
            image.dispose();
            return;
          }
          final source = compiledToWasm ? info.image.clone() : null;
          setState(() => _replaceCover(image, source: source));
        } catch (_) {
          if (mounted && _stream == stream) setState(() => _replaceCover(null));
        } finally {
          info.dispose();
        }
      },
      onError: (_, _) {
        if (!mounted || _stream != stream) return;
        _stopListening();
        setState(() => _replaceCover(null));
      },
    );
    stream.addListener(_listener!);
  }

  void _stopListening() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _listener = null;
  }

  void _unsubscribe() {
    _stopListening();
    _stream = null;
  }

  void _replaceCover(ui.Image? image, {ui.Image? source}) {
    _source?.dispose();
    _source = source;
    _cover?.image?.dispose();
    // Apply opacity while sampling the cached texture. Even a white patch
    // under the credits stays dark without a full-screen filter.
    _cover = image == null
        ? null
        : RawImage(
            image: image,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.low,
            opacity: const AlwaysStoppedAnimation(.15),
          );
  }

  @override
  void dispose() {
    _unsubscribe();
    _replaceCover(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(gradient: KalinkaColors.kioskGradient),
    child: _cover,
  );
}

/// The blurred centre square of [source].
Future<ui.Image> _blur(ui.Image source) async {
  final w = source.width.toDouble();
  final h = source.height.toDouble();
  final crop = w < h ? w : h;
  final recorder = ui.PictureRecorder();
  final bounds = Rect.fromLTWH(
    0,
    0,
    _blurSide.toDouble(),
    _blurSide.toDouble(),
  );
  final canvas = Canvas(recorder);
  canvas.saveLayer(
    bounds,
    Paint()
      ..imageFilter = ui.ImageFilter.blur(
        sigmaX: _blurSigma,
        sigmaY: _blurSigma,
        tileMode: TileMode.clamp,
      ),
  );
  canvas.drawImageRect(
    source,
    Rect.fromCenter(center: Offset(w / 2, h / 2), width: crop, height: crop),
    bounds,
    Paint()..filterQuality = FilterQuality.medium,
  );
  canvas.restore();
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(_blurSide, _blurSide);
  } finally {
    picture.dispose();
  }
}
