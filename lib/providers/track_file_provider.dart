import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart';
import 'kalinka_player_api_provider.dart';

/// The track [id] as its source tells it now, for its file's path where the
/// copy at hand has none: a queue or collection kept from before the server
/// sent paths. Null when the source cannot say.
final freshTrackProvider = FutureProvider.autoDispose.family<Track?, String>((
  ref,
  id,
) async {
  try {
    return (await ref.watch(kalinkaProxyProvider).getMetadata(id)).track;
  } catch (_) {
    return null;
  }
});
