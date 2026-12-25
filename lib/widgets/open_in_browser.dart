import 'package:url_launcher/url_launcher.dart';

import '../providers/toast_provider.dart';

/// Opens [url] in the browser, saying so on [toast] when nothing here can.
Future<bool> openInBrowser(Uri url, ToastNotifier toast) async {
  try {
    if (await launchUrl(url, mode: LaunchMode.externalApplication)) return true;
  } catch (_) {
    // The same recovery applies if the launcher throws or returns false.
  }
  toast.show('Could not open the link.', isError: true);
  return false;
}
