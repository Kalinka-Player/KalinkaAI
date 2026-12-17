import 'package:dio/dio.dart' show Dio, DioException;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/box_network.dart';
import 'connection_settings_provider.dart';
import 'kalinka_player_api_provider.dart' show kalinkaHttpClient;
import 'supervisor_api.dart';

/// Saving the profile, or restoring the old one when that fails, takes the
/// supervisor up to 40 seconds.
const _confirmTimeout = Duration(seconds: 45);

/// A box supervisor's addresses: what each connection has, and changing them.
///
/// Every change throws [BoxActionException] when the box refuses or cannot be
/// reached; the message is written for the person who asked.
abstract class BoxAddressingApi {
  /// Null when the box does not answer.
  Future<BoxNetwork?> network();

  /// Puts [settings] on trial on [interface]; the box keeps them only once
  /// [confirm] reaches it at its new address. Ethernet with nothing up saves
  /// them at once instead.
  Future<AddressChangeReply> setIpv4(
    String interface,
    Ipv4Settings settings,
    BoxIdentity identity,
  );

  /// Keeps the fixed address of [token]'s trial. Only counts when sent to the
  /// box at that address; returns once the box has saved it.
  Future<void> confirm(String token, BoxIdentity identity);
}

class DioBoxAddressingApi implements BoxAddressingApi {
  DioBoxAddressingApi(this._client);

  final Dio _client;

  @override
  Future<BoxNetwork?> network() async {
    try {
      return BoxNetwork.fromJson(
        (await _client.get(supervisorPath('network'))).data,
      );
    } on DioException {
      return null;
    }
  }

  @override
  Future<AddressChangeReply> setIpv4(
    String interface,
    Ipv4Settings settings,
    BoxIdentity identity,
  ) async {
    final reply = await postBoxAction(_client, setIpv4Action, {
      ...identity.toJson(),
      'interface': interface,
      ...settings.toJson(),
    });
    return AddressChangeReply.fromJson(reply) ??
        (throw BoxActionException('error', boxRefusal('error')));
  }

  @override
  Future<void> confirm(String token, BoxIdentity identity) => postBoxAction(
    _client,
    'confirm_ipv4',
    {...identity.toJson(), 'token': token},
    receiveTimeout: _confirmTimeout,
  );
}

/// The addresses of the connected server's box, or null when the server is
/// reached over TLS, as [supervisorApiProvider] is.
final boxAddressingProvider = Provider<BoxAddressingApi?>((ref) {
  ref.watch(connectionSettingsProvider.select((s) => s.address));
  final settings = ref.read(connectionSettingsProvider);
  if (!settings.isSet || settings.scheme != 'http') return null;
  return ref.watch(boxAddressingAtProvider(settings.host));
});

/// The addresses of the box at [host], such as the one a box was just moved to.
final boxAddressingAtProvider = Provider.family<BoxAddressingApi, String>(
  (ref, host) => DioBoxAddressingApi(
    kalinkaHttpClient(
      Uri(scheme: 'http', host: host, port: supervisorPort).toString(),
    ),
  ),
);
