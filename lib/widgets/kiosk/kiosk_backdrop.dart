import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

/// Paint at display resolution. Enlarging a small raster also enlarges the
/// gradient's dithering, especially on a TV. No artwork or blur is needed.
class KioskBackdrop extends DecoratedBox {
  const KioskBackdrop({super.key})
    : super(
        decoration: const BoxDecoration(gradient: KalinkaColors.kioskGradient),
      );
}
