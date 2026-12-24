@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/utils/copy_text_web.dart';
import 'package:web/web.dart' as web;

// A browser copy event with its own data, leaving the system clipboard alone.
web.ClipboardEvent _copyEvent() => web.ClipboardEvent(
  'copy',
  web.ClipboardEventInit(cancelable: true, clipboardData: web.DataTransfer()),
);

void main() {
  test('the HTTP fallback supplies plain text for just one copy', () {
    const text =
        'Signal path\nGain: −3 dB [≈ Altered]\n\nStream details\nTitle: Étude';
    final event = _copyEvent();
    copyWithCommand(text, () {
      web.document.dispatchEvent(event);
      return true;
    });

    expect(event.defaultPrevented, isTrue);
    expect(event.clipboardData!.getData('text/plain'), text);
    expect(web.document.dispatchEvent(_copyEvent()), isTrue);
  });

  test(
    'a blocked command or a missing copy event leaves later copies alone',
    () {
      for (final result in [false, true]) {
        expect(() => copyWithCommand('report', () => result), throwsStateError);
        expect(web.document.dispatchEvent(_copyEvent()), isTrue);
      }
    },
  );
}
