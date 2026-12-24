import 'package:material_ui/material_ui.dart';

import '../../data_model/box_network.dart';
import '../../theme/app_theme.dart';
import '../kalinka_bottom_sheet.dart';
import '../kalinka_button.dart';
import 'ipv4_fields.dart';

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
  late final BoxConnection? _connection = widget.iface.connection;
  late final _draft = Ipv4Draft(
    method: _connection?.saved.method ?? Ipv4Method.automatic,
    start: switch (_connection) {
      null => const Ipv4Config(),
      final c when c.saved.method == Ipv4Method.fixed => c.saved.config,
      final c => c.current,
    },
  );
  String? _error;
  bool _applying = false;

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  String get _hint {
    if (_draft.warning case final warning?) return warning;
    if (widget.iface.cable && !widget.iface.connected) {
      return 'The streamer uses these settings on its Ethernet connection '
          'right away.';
    }
    if (!widget.iface.connected) {
      return 'The streamer saves these settings now and uses them when a '
          'cable is connected.';
    }
    if (!_draft.fixed) {
      return 'Your router assigns the address. Kalinka follows the streamer '
          'to it. If it cannot reach it there, the streamer goes back to its '
          'current settings within 3 minutes.';
    }
    return 'Kalinka checks it can reach the streamer at the new address. If '
        'it cannot, the streamer goes back to its current settings within 2 '
        'minutes.';
  }

  Future<void> _apply() async {
    if (_draft.problem case final problem?) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _applying = true;
      _error = null;
    });
    final refused = await widget.onApply(_draft.settings);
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

  @override
  Widget build(BuildContext context) {
    final connection = _connection;
    final current = connection?.current.address;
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
                Ipv4Fields(
                  draft: _draft,
                  readOnly: _applying,
                  onChanged: () => setState(() => _error = null),
                ),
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
