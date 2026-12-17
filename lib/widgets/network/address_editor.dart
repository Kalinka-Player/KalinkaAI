import 'package:flutter/material.dart';

import '../../data_model/box_network.dart';
import '../../data_model/presentation_schema.dart' show OptionSpec;
import '../../theme/app_theme.dart';
import '../../theme/field_decoration.dart';
import '../kalinka_bottom_sheet.dart';
import '../kalinka_button.dart';
import '../keyboard/app_keyboard_navigation.dart';
import '../settings_controls/settings_enum_dropdown.dart';
import '../settings_controls/settings_enum_pills.dart';

/// What an interface is called: its kind, with its own name where the box has
/// more than one of that kind.
String interfaceLabel(BoxInterface iface, List<BoxInterface> all) {
  final label = iface.kind == BoxInterfaceKind.wired ? 'Ethernet' : 'Wi-Fi';
  final alike = all.where((other) => other.kind == iface.kind).length;
  return alike > 1 ? '$label (${iface.name})' : label;
}

/// The subnet mask a network of [prefix] bits has, such as `255.255.255.0`.
String subnetMask(int prefix) {
  final bits = (0xffffffff << (32 - prefix)) & 0xffffffff;
  return [24, 16, 8, 0].map((shift) => (bits >> shift) & 255).join('.');
}

/// Edits how [iface] gets its address. Apply hands the settings to [onApply],
/// which returns why the box refused them, or null once it took them; the
/// sheet then closes.
class AddressEditor extends StatefulWidget {
  final BoxInterface iface;
  final String label;
  final Future<String?> Function(Ipv4Settings) onApply;

  const AddressEditor({
    super.key,
    required this.iface,
    required this.label,
    required this.onApply,
  });

  @override
  State<AddressEditor> createState() => _AddressEditorState();
}

class _AddressEditorState extends State<AddressEditor> {
  static const _automatic = 'Automatic';
  static const _fixed = 'Fixed address';
  static final _prefixes = [
    for (var prefix = 30; prefix >= 8; prefix--)
      OptionSpec(value: '$prefix', label: '${subnetMask(prefix)} (/$prefix)'),
  ];

  late final BoxConnection? _connection = widget.iface.connection;
  late Ipv4Method _method = _connection?.saved.method ?? Ipv4Method.automatic;
  late final Ipv4Config _start = switch (_connection) {
    null => const Ipv4Config(),
    final c when c.saved.method == Ipv4Method.fixed => c.saved.config,
    final c => c.current,
  };
  late final _address = TextEditingController(text: _start.address);
  late int _prefix = _start.prefix ?? 24;
  late final _gateway = TextEditingController(text: _start.gateway);
  late final _dns = [
    TextEditingController(text: _start.dns.elementAtOrNull(0)),
    TextEditingController(text: _start.dns.elementAtOrNull(1)),
  ];
  String? _error;
  bool _applying = false;

  @override
  void dispose() {
    for (final controller in [_address, _gateway, ..._dns]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _text(TextEditingController controller) {
    final text = controller.text.trim();
    return text.isEmpty ? null : text;
  }

  String get _hint {
    final missing = [
      if (_text(_gateway) == null) 'a gateway',
      if (_dns.every((dns) => _text(dns) == null)) 'a DNS server',
    ];
    if (_method == Ipv4Method.fixed && missing.isNotEmpty) {
      return 'Without ${missing.join(' or ')}, the streamer cannot reach '
          'streaming services or updates. It still plays music from your '
          'network.';
    }
    if (!widget.iface.connected) {
      return 'The streamer saves these settings now and uses them when a '
          'cable is connected.';
    }
    if (_method == Ipv4Method.automatic) {
      return 'Your router assigns the address. Kalinka follows the streamer '
          'to it. If it cannot reach it there, the streamer goes back to its '
          'current settings within 3 minutes.';
    }
    return 'Kalinka checks it can reach the streamer at the new address. If '
        'it cannot, the streamer goes back to its current settings within 2 '
        'minutes.';
  }

  Future<void> _apply() async {
    final address = _text(_address);
    if (_method == Ipv4Method.fixed && address == null) {
      setState(() => _error = 'Enter the address the streamer should use.');
      return;
    }
    final settings = _method == Ipv4Method.automatic
        ? const Ipv4Settings.automatic()
        : Ipv4Settings.fixed(
            Ipv4Config(
              address: address,
              prefix: _prefix,
              gateway: _text(_gateway),
              dns: _dns.map(_text).nonNulls.toList(),
            ),
          );
    setState(() {
      _applying = true;
      _error = null;
    });
    final refused = await widget.onApply(settings);
    if (!mounted) return;
    if (refused == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _applying = false;
      _error = refused;
    });
  }

  Widget _field(String label, TextEditingController controller, String key) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: KalinkaTextStyles.trayRowLabel),
          const SizedBox(height: 8),
          AppKeyboardTextEntry(
            child: TextField(
              key: ValueKey(key),
              controller: controller,
              readOnly: _applying,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              style: kalinkaFieldText(),
              decoration: kalinkaFieldDecoration(
                hint: 'For example 192.168.1.50',
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final connection = _connection;
    final current = connection?.current.address;
    final fixed = _method == Ipv4Method.fixed;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(
          title: '${widget.label.toUpperCase()} IP CONFIGURATION',
          summary: widget.iface.connected && connection != null
              ? [
                  connection.ssid ?? connection.name,
                  if (current != null) 'now $current',
                ].join(' · ')
              : 'Not connected',
        ),
        const SheetDivider(),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              kSheetGutter,
              16,
              kSheetGutter,
              16,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsEnumPills(
                  options: const [_automatic, _fixed],
                  selected: fixed ? _fixed : _automatic,
                  onChanged: (choice) => setState(() {
                    _method = choice == _fixed
                        ? Ipv4Method.fixed
                        : Ipv4Method.automatic;
                    _error = null;
                  }),
                ),
                if (fixed) ...[
                  const SizedBox(height: 20),
                  _field('IP address', _address, 'ip-address'),
                  const SizedBox(height: 16),
                  Text('Subnet mask', style: KalinkaTextStyles.trayRowLabel),
                  const SizedBox(height: 8),
                  SettingsEnumDropdown(
                    options: _prefixes,
                    selectedValue: '$_prefix',
                    onChanged: (value) =>
                        setState(() => _prefix = int.parse(value)),
                  ),
                  const SizedBox(height: 16),
                  _field('Gateway', _gateway, 'ip-gateway'),
                  const SizedBox(height: 16),
                  _field('DNS server', _dns[0], 'ip-dns-1'),
                  const SizedBox(height: 16),
                  _field('Second DNS server', _dns[1], 'ip-dns-2'),
                ],
                const SizedBox(height: 16),
                Text(_hint, style: KalinkaTextStyles.trayRowSublabel),
              ],
            ),
          ),
        ),
        // Outside the scrolling form, so a refusal shows however tall it is.
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              kSheetGutter,
              0,
              kSheetGutter,
              12,
            ),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: KalinkaTextStyles.trayRowSublabel.copyWith(
                  color: KalinkaColors.statusError,
                ),
              ),
            ),
          ),
        const SheetDivider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(kSheetGutter, 12, kSheetGutter, 8),
          child: Row(
            children: [
              Expanded(
                child: KalinkaButton(
                  label: 'CANCEL',
                  variant: KalinkaButtonVariant.neutral,
                  fullWidth: true,
                  enabled: !_applying,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KalinkaButton(
                  key: const ValueKey('ip-apply'),
                  label: 'APPLY',
                  fullWidth: true,
                  enabled: !_applying,
                  onTap: _apply,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
