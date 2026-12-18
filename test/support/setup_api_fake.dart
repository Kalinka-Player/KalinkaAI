import 'package:kalinka/providers/network_setup_api.dart';

/// A supervisor's network setup that answers [response] and records each
/// command, changing [response] as the supervisor would.
class FakeSetupApi extends NetworkSetupApi {
  final Map<String, dynamic> response;
  final List<String> commands = [];
  final List<Map<String, Object>> payloads = [];
  Future<Map<String, dynamic>> Function()? readStatus;
  Future<void> Function(String)? sendCommand;
  FakeSetupApi(this.response) : super(Uri.parse('http://192.168.4.1'));
  @override
  Future<Map<String, dynamic>> status() async =>
      readStatus == null ? response : await readStatus!();
  @override
  Future<void> command(
    String operation, [
    Map<String, Object> fields = const {},
  ]) async {
    commands.add(operation);
    payloads.add(fields);
    await sendCommand?.call(operation);
    if (operation == 'scan') {
      response['setup'] = {...response['setup'] as Map, 'scan_state': 'ready'};
    } else if (operation == 'join') {
      response['setup'] = {...response['setup'] as Map, 'state': 1};
    } else if (operation == 'complete') {
      response['setup'] = {...response['setup'] as Map, 'state': 4};
    } else if (operation == 'change_network') {
      response['setup'] = {'state': 0, 'scan_state': 'idle', 'networks': []};
    } else if (operation == 'set_server_name') {
      response['server_name'] = fields['name'];
    } else if (operation == 'set_host_name') {
      response['host_name'] = fields['name'];
    } else if (operation == 'enable_wifi' || operation == 'disable_wifi') {
      response['wifi_enabled'] = operation == 'enable_wifi';
    }
  }
}
