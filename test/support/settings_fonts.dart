import 'dart:io';

import 'package:flutter/services.dart';

/// Match the widths used to place headings and actions on phones and kiosks.
Future<void> loadSettingsFonts() async {
  for (final (family, files) in [
    (
      'IBM Plex Sans',
      [
        'IBMPlexSans-Regular.ttf',
        'IBMPlexSans-Medium.ttf',
        'IBMPlexSans-SemiBold.ttf',
      ],
    ),
    ('IBM Plex Mono', ['IBMPlexMono-Regular.ttf', 'IBMPlexMono-SemiBold.ttf']),
    ('Playfair Display', ['PlayfairDisplay-Regular.ttf']),
  ]) {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load('assets/fonts/$file'));
    }
    await loader.load();
  }
  final material = File(
    '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (material.existsSync()) {
    await (FontLoader('MaterialIcons')..addFont(
          Future.value(ByteData.sublistView(material.readAsBytesSync())),
        ))
        .load();
  }
}
