import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:kalinka/data_model/box_network.dart';
import 'package:kalinka/providers/address_change_provider.dart';
import 'package:kalinka/providers/box_addressing_api.dart';
import 'package:kalinka/providers/supervisor_api.dart';

import 'soundcard_fakes.dart';

/// The answer a Pi 5 on Wi-Fi gives, with its Ethernet unplugged.
const piNetwork = {
  'interfaces': [
    {'interface': 'end0', 'kind': 'wired', 'connection': null},
    {
      'interface': 'wlan0',
      'kind': 'wifi',
      'connection': {
        'name': 'Kalinka setup 3d6aea79',
        'ssid': 'Home',
        'ipv4': {
          'method': 'auto',
          'address': null,
          'prefix': null,
          'gateway': null,
          'dns': [],
        },
        'current': {
          'address': '192.168.50.104',
          'prefix': 24,
          'gateway': '192.168.50.1',
          'dns': ['192.168.50.1'],
        },
      },
    },
  ],
  'change': null,
};

final addressingInfo = supervisorInfo(
  actions: const {'reboot', 'poweroff', setIpv4Action},
);

class FakeAddressing implements BoxAddressingApi {
  FakeAddressing({Object? network = piNetwork}) : reports = [network];

  /// What `/v1/network` answers in turn, the last one for good.
  final List<Object?> reports;
  final set = <(String, Map<String, Object>, BoxIdentity)>[];
  BoxActionException? refusal;
  AddressChangeReply trial = const AddressTrial(
    token: 'token-1',
    address: '192.168.50.60',
    confirmWithin: Duration(seconds: 120),
  );

  /// What each confirmation meets in turn, null for success; the last for good.
  final List<BoxActionException?> confirmations = [null];
  final confirmed = <(String, BoxIdentity)>[];

  @override
  Future<BoxNetwork?> network() async => BoxNetwork.fromJson(
    reports.length > 1 ? reports.removeAt(0) : reports.single,
  );

  @override
  Future<AddressChangeReply> setIpv4(
    String interface,
    Ipv4Settings settings,
    BoxIdentity identity,
  ) async {
    set.add((interface, settings.toJson(), identity));
    if (refusal case final refusal?) throw refusal;
    return trial;
  }

  @override
  Future<void> confirm(String token, BoxIdentity identity) async {
    confirmed.add((token, identity));
    final outcome = confirmations.length > 1
        ? confirmations.removeAt(0)
        : confirmations.single;
    if (outcome != null) throw outcome;
  }
}

const unreachable = BoxActionException('unreachable', 'did not answer');

/// A server at [host] whose box changes its addresses through [here], and
/// answers at its new ones through [there]; the app's waits take no time.
Future<List<Override>> addressingOverrides({
  required FakeAddressing here,
  Map<String, FakeAddressing> there = const {},
  String host = '192.168.50.104',
  SupervisorInfo? info,
  bool browser = false,
  List<Uri>? opened,
}) async => [
  ...soundcardOverrides(
    await boxPrefs({'Kalinka.host': host}),
    box: FakeBox(answers: [info ?? addressingInfo]),
  ),
  boxAddressingProvider.overrideWithValue(here),
  boxAddressingAtProvider.overrideWith((ref, host) => there[host]!),
  addressChangeTimingProvider.overrideWithValue((
    settle: Duration.zero,
    poll: const Duration(milliseconds: 1),
    grace: Duration.zero,
  )),
  confirmsInBrowserProvider.overrideWithValue((_) => browser),
  openPageProvider.overrideWithValue((page) async => opened?.add(page)),
];
