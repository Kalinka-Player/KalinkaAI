import 'package:material_ui/material_ui.dart';

import '../../providers/wifi_setup_controller.dart';
import '../../theme/app_theme.dart';
import '../../utils/click_cursor.dart';
import '../kalinka_back_button.dart';
import '../kalinka_bottom_sheet.dart';
import '../kalinka_button.dart';
import '../onboarding/setup_discovery.dart';
import '../overlay_card.dart';
import '../settings_controls/settings_action_row.dart';
import '../tap_highlight.dart';
import 'wifi_field.dart';

/// Chooses the Wi-Fi network the streamer joins, through [wifi]: the one it is
/// on first, then those it has [saved], then the rest by signal; or one typed
/// by hand. Looks for networks as it opens, keeping those it already knows in
/// view and open to choose meanwhile, and follows a join to its end.
class WifiPickerSheet extends StatefulWidget {
  final WifiSetupController wifi;
  final Set<String> saved;

  const WifiPickerSheet({super.key, required this.wifi, this.saved = const {}});

  @override
  State<WifiPickerSheet> createState() => _WifiPickerSheetState();
}

class _WifiPickerSheetState extends State<WifiPickerSheet> {
  final _form = GlobalKey<FormState>();
  final _ssid = TextEditingController(), _password = TextEditingController();
  bool _choosing = false, _manual = false, _joined = false;

  /// What the last scan found: the streamer forgets it as the next one starts.
  List<Map> _found = const [];

  WifiSetupController get _wifi => widget.wifi;

  /// The network the streamer is on now, by Wi-Fi.
  String? get _current {
    final network = _wifi.network;
    return network['connected'] == true && network['kind'] == 'wifi'
        ? network['ssid'] as String?
        : null;
  }

  @override
  void initState() {
    super.initState();
    _remember();
    _wifi.addListener(_changed);
    // Not now: the scan notifies the page under the sheet, which is mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // A join that ended while no sheet was open still holds the streamer.
      await _wifi.complete();
      if (mounted && !_wifi.busy) await _wifi.startScan();
    });
  }

  @override
  void dispose() {
    _wifi.removeListener(_changed);
    _ssid.dispose();
    _password.dispose();
    super.dispose();
  }

  void _changed() => setState(() {
    _remember();
    // A join that failed goes back to its password, under why it failed.
    if (_joined &&
        !_wifi.connecting &&
        !_wifi.succeeded &&
        !_wifi.sending &&
        !_wifi.changingNetwork) {
      _joined = false;
    }
  });

  void _remember() {
    if (_wifi.networks.isNotEmpty || !_wifi.scanning) {
      _found = [..._wifi.networks];
    }
  }

  void _choose(String? ssid) {
    _wifi.clearMessage();
    setState(() {
      _choosing = true;
      _manual = ssid == null;
      _ssid.text = ssid ?? '';
      _password.clear();
    });
  }

  void _back() {
    _wifi.clearMessage();
    setState(() {
      _choosing = false;
      _manual = false;
      _password.clear();
    });
  }

  Future<void> _join() async {
    if (!_form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (await _wifi.join(_ssid.text, _password.text) && mounted) {
      _password.clear();
      setState(() => _joined = true);
    }
  }

  Future<void> _chooseAnother() async {
    if (await _wifi.changeNetwork() && mounted) {
      setState(() {
        _joined = false;
        _choosing = false;
      });
    }
  }

  /// The networks found, each once at its strongest, in the order they show.
  List<Map> _ordered() {
    final current = _current;
    final found = [..._found]..sort((a, b) => _signal(b).compareTo(_signal(a)));
    final seen = <String>{};
    final networks = [
      for (final network in found)
        if (network['ssid'] case final String ssid
            when ssid.isNotEmpty && seen.add(ssid))
          network,
      if (current != null && !seen.contains(current))
        {'ssid': current, 'security': 'wpa2'},
    ];
    int rank(Map network) => switch (network['ssid']) {
      final ssid when ssid == current => 0,
      final String ssid when widget.saved.contains(ssid) => 1,
      _ when network['security'] == 'wpa2' => 2,
      _ => 3,
    };
    return networks..sort((a, b) {
      final ranked = rank(a).compareTo(rank(b));
      return ranked != 0 ? ranked : _signal(b).compareTo(_signal(a));
    });
  }

  static int _signal(Map network) => switch (network['signal']) {
    final int signal => signal,
    _ => -1000,
  };

  @override
  Widget build(BuildContext context) {
    final joining = _joined && !_wifi.succeeded;
    final (header, summary) = switch ((_joined, _choosing)) {
      (true, _) => ('JOINING A WI-FI NETWORK', ''),
      (_, true) when _manual => ('JOIN ANOTHER NETWORK', ''),
      (_, true) => ('JOIN A WI-FI NETWORK', _ssid.text),
      _ => ('CHOOSE A WI-FI NETWORK', ''),
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(
          title: header,
          summary: summary,
          actions: [
            if (!_joined && !_choosing)
              OverlayIconButton(
                icon: Icons.refresh,
                label: 'Look for networks again',
                onTap: !_wifi.busy && _wifi.validCountry
                    ? _wifi.startScan
                    : null,
              ),
          ],
        ),
        const SheetDivider(),
        SizedBox(
          height: 2,
          child: !_joined && !_choosing && _wifi.scanning && _found.isNotEmpty
              ? const LinearProgressIndicator(
                  minHeight: 2,
                  semanticsLabel: 'Looking for networks',
                )
              : null,
        ),
        if (_wifi.message case final message?)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              kSheetGutter,
              12,
              kSheetGutter,
              0,
            ),
            child: Semantics(
              liveRegion: true,
              child: Text(message, style: KalinkaTextStyles.trayRowSublabel),
            ),
          ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: switch ((_joined, _choosing)) {
              (true, _) => _progress(joining),
              (_, true) => _credentials(),
              _ => _list(),
            },
          ),
        ),
      ],
    );
  }

  Widget _list() {
    final networks = _ordered();
    final current = _current;
    final hint = KalinkaTextStyles.trayRowSublabel;
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(kSheetGutter, 8, kSheetGutter, 8),
      child: Text(text, style: hint),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_wifi.scanning && networks.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: kSheetGutter),
            child: SetupLoadingCard(
              title: 'Finding Wi-Fi networks…',
              subtitle: 'Your streamer is checking for nearby networks.',
            ),
          ),
        for (final network in networks)
          _NetworkRow(
            ssid: network['ssid'] as String,
            signal: network['signal'] is int ? network['signal'] as int : null,
            secured: network['security'] != 'open',
            status: switch (network['ssid']) {
              final ssid when ssid == current => _NetworkStatus.connected,
              final String ssid when widget.saved.contains(ssid) =>
                _NetworkStatus.saved,
              _ when network['security'] != 'wpa2' =>
                _NetworkStatus.unsupported,
              _ => _NetworkStatus.available,
            },
            onTap: _wifi.connecting ? null : _choose,
          ),
        if (!_wifi.validCountry)
          note('Choose the Wi-Fi region on the Network page first.')
        else if (_wifi.scan == WifiScan.failed)
          note('Could not find networks. Look again, or join one by its name.')
        else if (_wifi.scan == WifiScan.ready && networks.isEmpty)
          note('No networks found. Look again, or join one by its name.'),
        SettingsActionRow(
          key: const ValueKey('wifi-join-another'),
          label: 'Join another network…',
          leading: Icons.add,
          onTap: _wifi.connecting ? null : () => _choose(null),
        ),
      ],
    );
  }

  Widget _credentials() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
    child: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_manual)
            WifiField(
              label: 'Network name (SSID)',
              controller: _ssid,
              validate: wifiNameProblem,
              fieldKey: 'network-ssid',
              enabled: !_wifi.sending,
            ),
          WifiField(
            label: 'Wi-Fi password',
            controller: _password,
            validate: wifiPasswordProblem,
            fieldKey: 'network-password',
            password: true,
            enabled: !_wifi.sending,
          ),
          if (_current != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                'If the streamer cannot join it, it goes back to $_current.',
                style: KalinkaTextStyles.trayRowSublabel,
              ),
            ),
          Row(
            children: [
              KalinkaBackButton(
                onPressed: _wifi.sending ? null : _back,
                label: 'Back to networks',
              ),
              const Spacer(),
              KalinkaButton(
                key: const ValueKey('wifi-join'),
                label: _wifi.busy ? 'Please wait…' : 'Connect',
                enabled: !_wifi.busy,
                onTap: _join,
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _progress(bool joining) {
    final target = _wifi.targetSsid ?? _ssid.text;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (joining) ...[
            SetupLoadingCard(
              title: 'Connecting to $target…',
              subtitle:
                  'This device may lose the streamer for a moment while it '
                  'changes networks.',
            ),
            const SizedBox(height: 16),
            KalinkaButton(
              label: 'Choose another network',
              variant: KalinkaButtonVariant.neutral,
              fullWidth: true,
              enabled: !_wifi.sending,
              onTap: _chooseAnother,
            ),
          ] else
            KalinkaButton(
              key: const ValueKey('wifi-done'),
              label: 'Done',
              fullWidth: true,
              onTap: () => Navigator.of(context).pop(),
            ),
        ],
      ),
    );
  }
}

enum _NetworkStatus { connected, saved, available, unsupported }

/// One network found: how strong it is, whether it is locked, and whether
/// the streamer is on it or has it saved.
class _NetworkRow extends StatelessWidget {
  final String ssid;
  final int? signal;
  final bool secured;
  final _NetworkStatus status;
  final ValueChanged<String>? onTap;

  const _NetworkRow({
    required this.ssid,
    required this.signal,
    required this.secured,
    required this.status,
    required this.onTap,
  });

  /// Bars as the streamer's own scan reports strength, from −100 to −50.
  IconData get _bars => switch (signal) {
    null => Icons.wifi,
    final s when s >= -60 => Icons.signal_wifi_4_bar,
    final s when s >= -70 => Icons.network_wifi_3_bar,
    final s when s >= -80 => Icons.network_wifi_2_bar,
    _ => Icons.network_wifi_1_bar,
  };

  String get _strength => switch (signal) {
    null => '',
    final s when s >= -60 => 'strong signal',
    final s when s >= -75 => 'fair signal',
    _ => 'weak signal',
  };

  String? get _sublabel => switch (status) {
    _NetworkStatus.connected => 'Connected',
    _NetworkStatus.saved => 'Saved',
    _NetworkStatus.unsupported => 'This network type is not supported',
    _NetworkStatus.available => null,
  };

  @override
  Widget build(BuildContext context) {
    final tap = switch (status) {
      _NetworkStatus.connected || _NetworkStatus.unsupported => null,
      _ => onTap,
    };
    final dim = status == _NetworkStatus.unsupported;
    final iconColor = dim
        ? KalinkaColors.textMuted
        : KalinkaColors.textSecondary;
    return Semantics(
      button: tap != null,
      label: [
        ssid,
        ?_sublabel,
        if (_strength.isNotEmpty) _strength,
        if (secured) 'secured',
      ].join(', '),
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          hoverDuration: Duration.zero,
          onTap: tap == null ? null : () => tap(ssid),
          mouseCursor: clickCursor(interactive: tap != null),
          overlayColor: kalinkaOverlay,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSheetGutter,
              vertical: 12,
            ),
            child: Row(
              children: [
                Icon(_bars, size: 22, color: iconColor),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ssid,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: KalinkaTextStyles.trayRowLabel.copyWith(
                          color: dim ? KalinkaColors.textMuted : null,
                        ),
                      ),
                      if (_sublabel case final sublabel?) ...[
                        const SizedBox(height: 2),
                        Text(
                          sublabel,
                          style: KalinkaTextStyles.trayRowSublabel,
                        ),
                      ],
                    ],
                  ),
                ),
                if (secured) ...[
                  const SizedBox(width: 10),
                  Icon(Icons.lock_outline, size: 16, color: iconColor),
                ],
                const SizedBox(width: 10),
                switch (status) {
                  _NetworkStatus.connected => const Icon(
                    Icons.check,
                    size: 20,
                    color: KalinkaColors.statusOnline,
                  ),
                  _NetworkStatus.unsupported => const SizedBox(width: 20),
                  _ => Icon(Icons.chevron_right, size: 20, color: iconColor),
                },
              ],
            ),
          ),
        ),
      ),
    );
  }
}
