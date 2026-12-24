import 'package:material_ui/material_ui.dart';

import '../../data_model/box_network.dart';
import '../../data_model/presentation_schema.dart' show OptionSpec;
import '../../providers/supervisor_api.dart' show boxRefusal;
import '../../theme/app_theme.dart';
import '../../theme/field_decoration.dart';
import '../keyboard/app_keyboard_navigation.dart';
import '../settings_controls/settings_enum_dropdown.dart';
import '../settings_controls/settings_enum_pills.dart';

/// The subnet mask a network of [prefix] bits has, such as `255.255.255.0`.
String subnetMask(int prefix) {
  final bits = (0xffffffff << (32 - prefix)) & 0xffffffff;
  return [24, 16, 8, 0].map((shift) => (bits >> shift) & 255).join('.');
}

/// IPv4 settings being typed in [Ipv4Fields]. Whoever makes one disposes it.
class Ipv4Draft {
  Ipv4Method method;
  int prefix;
  final TextEditingController address;
  final TextEditingController gateway;
  final List<TextEditingController> dns;

  /// Starts on [method], with the fixed fields holding [start].
  Ipv4Draft({
    this.method = Ipv4Method.automatic,
    Ipv4Config start = const Ipv4Config(),
  }) : prefix = start.prefix ?? 24,
       address = TextEditingController(text: start.address),
       gateway = TextEditingController(text: start.gateway),
       dns = [
         TextEditingController(text: start.dns.elementAtOrNull(0)),
         TextEditingController(text: start.dns.elementAtOrNull(1)),
       ];

  bool get fixed => method == Ipv4Method.fixed;

  static String? _text(TextEditingController controller) {
    final text = controller.text.trim();
    return text.isEmpty ? null : text;
  }

  Ipv4Settings get settings => fixed
      ? Ipv4Settings.fixed(
          Ipv4Config(
            address: _text(address),
            prefix: prefix,
            gateway: _text(gateway),
            dns: dns.map(_text).nonNulls.toList(),
          ),
        )
      : const Ipv4Settings.automatic();

  /// What to correct before these settings can be sent, or null.
  String? get problem {
    if (!fixed) return null;
    final config = settings.config;
    if (config.address == null) {
      return 'Enter the address the streamer should use.';
    }
    final code = fixedAddressProblem(config);
    return code == null ? null : boxRefusal(code);
  }

  /// The fixed address once these settings can be sent; null until then, and
  /// for an automatic one.
  String? get readyAddress => problem == null ? settings.config.address : null;

  /// What the streamer goes without as the fixed fields stand, or null.
  String? get warning {
    final config = settings.config;
    final missing = [
      if (config.gateway == null) 'a gateway',
      if (config.dns.isEmpty) 'a DNS server',
    ];
    return fixed && missing.isNotEmpty
        ? 'Without ${missing.join(' or ')}, the streamer cannot reach '
              'streaming services or updates. It still plays music from your '
              'network.'
        : null;
  }

  void dispose() {
    for (final controller in [address, gateway, ...dns]) {
      controller.dispose();
    }
  }
}

/// The choice between an automatic and a fixed address, and the fixed one's
/// fields, editing [draft]; [onChanged] follows each edit.
class Ipv4Fields extends StatelessWidget {
  final Ipv4Draft draft;
  final VoidCallback onChanged;
  final bool readOnly;

  /// Shown in place of the fixed address's fields where the streamer cannot
  /// take one.
  final Widget? unsupported;

  const Ipv4Fields({
    super.key,
    required this.draft,
    required this.onChanged,
    this.readOnly = false,
    this.unsupported,
  });

  static const _automatic = 'Automatic';
  static const _fixed = 'Fixed address';
  static final _prefixes = [
    for (var prefix = 30; prefix >= 8; prefix--)
      OptionSpec(value: '$prefix', label: '${subnetMask(prefix)} (/$prefix)'),
  ];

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
              readOnly: readOnly,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              style: kalinkaFieldText(),
              decoration: kalinkaFieldDecoration(
                hint: 'For example 192.168.1.50',
              ),
              onChanged: (_) => onChanged(),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SettingsEnumPills(
        options: const [_automatic, _fixed],
        selected: draft.fixed ? _fixed : _automatic,
        onChanged: (choice) {
          if (readOnly) return;
          draft.method = choice == _fixed
              ? Ipv4Method.fixed
              : Ipv4Method.automatic;
          onChanged();
        },
      ),
      if (draft.fixed && unsupported != null)
        unsupported!
      else if (draft.fixed) ...[
        const SizedBox(height: 20),
        _field('IP address', draft.address, 'ip-address'),
        const SizedBox(height: 16),
        Text('Subnet mask', style: KalinkaTextStyles.trayRowLabel),
        const SizedBox(height: 8),
        SettingsEnumDropdown(
          options: _prefixes,
          selectedValue: '${draft.prefix}',
          onChanged: (value) {
            draft.prefix = int.parse(value);
            onChanged();
          },
        ),
        const SizedBox(height: 16),
        _field('Gateway', draft.gateway, 'ip-gateway'),
        const SizedBox(height: 16),
        _field('DNS server', draft.dns[0], 'ip-dns-1'),
        const SizedBox(height: 16),
        _field('Second DNS server', draft.dns[1], 'ip-dns-2'),
      ],
    ],
  );
}
