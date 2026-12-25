/// What the browser player was set to while it still converted DSD itself.
library;

import 'dart:convert';

const formerDsdStorageKey = 'kalinka.renderer.dsd.v1';

/// The DSD settings chosen in this browser, by path, read from what
/// [formerDsdStorageKey] holds. The server takes them over.
Map<String, String> formerDsdSettings(String? saved) {
  if (saved == null) return const {};
  try {
    return {
      for (final MapEntry(:key, :value) in Map<String, String>.from(
        jsonDecode(saved) as Map,
      ).entries)
        // The browser's default, saved along with any other choice.
        if ((key, value) != ('output.dsd_pcm_rate', '2x')) key: value,
    };
  } catch (_) {
    return const {};
  }
}
