import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The JSON object at [uri], read across origins, or null when nothing
/// answers there in time, the answer is not one, or its origin does not let
/// this page read it.
Future<Map<String, dynamic>?> fetchJsonObject(Uri uri) async {
  final abort = web.AbortController();
  final timeout = Timer(const Duration(seconds: 4), () => abort.abort());
  try {
    final response = await web.window
        .fetch(
          uri.toString().toJS,
          web.RequestInit(cache: 'no-store', signal: abort.signal),
        )
        .toDart;
    if (!response.ok) return null;
    final body = jsonDecode((await response.text().toDart).toDart);
    return body is Map<String, dynamic> ? body : null;
  } catch (_) {
    return null;
  } finally {
    timeout.cancel();
  }
}
