import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/renderer/dsd_media_type.dart';

void main() {
  test('every spelling of DSF and DSDIFF is DSD', () {
    for (final type in [
      'audio/dsd',
      'audio/x-dsf',
      'audio/DSF',
      'audio/x-dff; rate=2822400',
      ' audio/dff ',
    ]) {
      expect(isDsdMediaType(type), isTrue, reason: type);
    }
  });

  test('other types are not', () {
    for (final type in ['audio/flac', 'audio/mp4', '', 'application/dsd']) {
      expect(isDsdMediaType(type), isFalse, reason: type);
    }
  });
}
