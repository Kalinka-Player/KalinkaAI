import 'dart:js_interop';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:web/web.dart' as web;

import 'copy_text_platform.dart' as platform;

Future<void> copyText(String text) async {
  if (web.window.isSecureContext) return platform.copyText(text);

  // The streamer's HTTP page has no Clipboard API. Run the browser's copy
  // command during the tap, supplying plain text without changing focus.
  copyWithCommand(text, () => web.document.execCommand('copy'));
}

@visibleForTesting
void copyWithCommand(String text, bool Function() runCommand) {
  var supplied = false;
  final onCopy = ((web.ClipboardEvent event) {
    final data = event.clipboardData;
    if (data == null) return;
    data.setData('text/plain', text);
    event.preventDefault();
    supplied = true;
  }).toJS;

  web.document.addEventListener('copy', onCopy);
  try {
    if (!runCommand() || !supplied) {
      throw StateError('The browser did not copy the text.');
    }
  } finally {
    web.document.removeEventListener('copy', onCopy);
  }
}
