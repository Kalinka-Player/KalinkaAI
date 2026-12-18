import 'package:dio/dio.dart' show Dio, DioException;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/box_network.dart';
import 'box_control_provider.dart';
import 'connection_settings_provider.dart';
import 'kalinka_player_api_provider.dart' show kalinkaHttpClient;
import 'supervisor_api.dart';

/// The Wi-Fi networks a box's supervisor keeps, and forgetting one.
///
/// [forget] throws [BoxActionException] when the box refuses or cannot be
/// reached; the message is written for the person who asked.
abstract class SavedNetworksApi {
  /// Null when the box does not answer.
  Future<List<SavedWifiNetwork>?> list();

  Future<void> forget(String ssid, BoxIdentity identity);
}

class DioSavedNetworksApi implements SavedNetworksApi {
  DioSavedNetworksApi(this._client);

  final Dio _client;

  @override
  Future<List<SavedWifiNetwork>?> list() async {
    try {
      return SavedWifiNetwork.listFromJson(
        (await _client.get(supervisorPath('saved_networks'))).data,
      );
    } on DioException {
      return null;
    }
  }

  @override
  Future<void> forget(String ssid, BoxIdentity identity) => postBoxAction(
    _client,
    forgetNetworkAction,
    {...identity.toJson(), 'ssid': ssid},
  );
}

/// The saved networks of the connected server's box, or null when it is
/// reached over TLS, as [supervisorApiProvider] is.
final savedNetworksApiProvider = Provider<SavedNetworksApi?>((ref) {
  ref.watch(connectionSettingsProvider.select((s) => s.address));
  final settings = ref.read(connectionSettingsProvider);
  if (!settings.isSet || settings.scheme != 'http') return null;
  return DioSavedNetworksApi(
    kalinkaHttpClient(
      Uri(scheme: 'http', host: settings.host, port: supervisorPort).toString(),
    ),
  );
});

/// The connected server's box's saved Wi-Fi networks; null when it does not
/// keep a list, or does not answer.
final savedNetworksProvider =
    FutureProvider.autoDispose<List<SavedWifiNetwork>?>((ref) async {
      final control = await ref.watch(boxControlProvider.future);
      final api = ref.watch(savedNetworksApiProvider);
      if (control == null || api == null || !control.info.forgetsNetworks) {
        return null;
      }
      return api.list();
    });
