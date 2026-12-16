/// The JSON object at [uri], read across origins, or null when there is none.
/// Only a browser page asks, to find a streamer it lost, so elsewhere there
/// never is one.
Future<Map<String, dynamic>?> fetchJsonObject(Uri uri) async => null;
