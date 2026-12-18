import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/box_network.dart';
import '../../providers/address_change_provider.dart';
import '../../providers/connection_settings_provider.dart';
import '../../providers/network_setup_api.dart';
import '../../providers/saved_networks_provider.dart';
import '../../providers/toast_provider.dart';
import '../../providers/wifi_setup_controller.dart';
import '../../theme/app_theme.dart';
import '../../utils/streamer_names.dart';
import '../configuration_appearance.dart';
import '../kalinka_bottom_sheet.dart';
import '../kalinka_button.dart';
import '../kalinka_dialog.dart';
import '../onboarding/setup_discovery.dart';
import '../onboarding/step_network.dart';
import '../settings_controls/settings_action_row.dart';
import '../settings_controls/settings_card.dart';
import '../settings_controls/settings_rename_row.dart';
import '../settings_controls/settings_row.dart';
import '../settings_controls/settings_toggle.dart';
import '../settings_search_anchor.dart';
import '../wifi_country_selector.dart';
import 'address_editor.dart';
import 'saved_networks_sheet.dart';
import 'wifi_picker_sheet.dart';

/// The Network page of the streamer's settings: the connections it has up,
/// then its Ethernet and its Wi-Fi, each with how it gets its address. Nearby
/// networks show only in the picker the Wi-Fi network row opens, but for a
/// streamer still on its setup hotspot, which gets the setup panel instead.
class NetworkSettings extends ConsumerStatefulWidget {
  /// The streamer's supervisor.
  final Uri endpoint;
  final NetworkSetupApi? api;
  final VoidCallback? onServerRenamed;

  /// Set when shown in a pane of the tablet layout.
  final bool inPanel;

  const NetworkSettings({
    super.key,
    required this.endpoint,
    this.api,
    this.onServerRenamed,
    this.inPanel = false,
  });

  @override
  ConsumerState<NetworkSettings> createState() => _NetworkSettingsState();
}

class _NetworkSettingsState extends ConsumerState<NetworkSettings> {
  late WifiSetupController _wifi;

  /// What the interfaces were last read for: one that changes them, such as
  /// a join, needs them read again.
  String? _readFor;

  @override
  void initState() {
    super.initState();
    _wifi = _connect();
  }

  @override
  void didUpdateWidget(NetworkSettings old) {
    super.didUpdateWidget(old);
    if (old.endpoint != widget.endpoint || old.api != widget.api) {
      _disconnect();
      _readFor = null;
      _wifi = _connect();
    }
  }

  @override
  void dispose() {
    _disconnect();
    super.dispose();
  }

  WifiSetupController _connect() =>
      WifiSetupController(
          api:
              widget.api ??
              ref.read(networkSetupApiFactoryProvider)(widget.endpoint),
          prefs: ref.read(sharedPrefsProvider),
          country: localeWifiCountry(
            WidgetsBinding.instance.platformDispatcher.locales,
          ),
          discovers: false,
          onServerRenamed: () => widget.onServerRenamed?.call(),
        )
        ..addListener(_changed)
        ..start();

  void _disconnect() => _wifi
    ..removeListener(_changed)
    ..dispose();

  void _changed() {
    final network = _wifi.network;
    final now = [
      network['connected'],
      network['kind'],
      network['address'],
      network['ssid'],
      _wifi.wifiEnabled,
    ].join('|');
    if (_readFor != null && _readFor != now) {
      ref
        ..invalidate(boxNetworkProvider)
        ..invalidate(savedNetworksProvider);
    }
    _readFor = now;
    setState(() {});
  }

  void _toast(String message, {bool isError = false}) => ref
      .read(toastProvider.notifier)
      .show(message, isError: isError, inPanel: widget.inPanel);

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      _toast('Copied $text');
    } on PlatformException {
      _toast('Could not copy', isError: true);
    }
  }

  Future<void> _pickNetwork() async {
    final saved = ref.read(savedNetworksProvider).value ?? const [];
    await showKalinkaBottomSheet<void>(
      context: context,
      dialogMaxWidth: kKalinkaContentMaxWidth,
      mayFillScreen: true,
      contentBuilder: (_) => WifiPickerSheet(
        wifi: _wifi,
        saved: {for (final network in saved) network.ssid},
      ),
    );
    if (!mounted) return;
    ref.invalidate(savedNetworksProvider);
    await _wifi.complete();
  }

  Future<void> _savedNetworks() => showKalinkaBottomSheet<void>(
    context: context,
    dialogMaxWidth: kKalinkaContentMaxWidth,
    mayFillScreen: true,
    contentBuilder: (_) => const SavedNetworksSheet(),
  );

  Future<void> _editAddress(BoxInterface iface, List<BoxInterface> all) =>
      showKalinkaBottomSheet<void>(
        context: context,
        dialogMaxWidth: kKalinkaContentMaxWidth,
        mayFillScreen: true,
        contentBuilder: (_) => AddressEditor(
          iface: iface,
          label: interfaceLabel(iface, all),
          onApply: (settings) => ref
              .read(addressChangeProvider.notifier)
              .apply(iface, settings, inPanel: widget.inPanel),
        ),
      );

  Future<void> _switchWifi(bool on, String? wired) async {
    if (!on) {
      final confirmed = await showKalinkaDialog<bool>(
        context: context,
        builder: (dialog) => KalinkaDialog(
          side: KalinkaDialogSide.browsing,
          icon: Icons.wifi_off,
          title: 'Switch Wi-Fi off?',
          message: [
            'Devices that reach the streamer over Wi-Fi lose it until Wi-Fi '
                'is back on.',
            if (wired != null)
              'It stays on Ethernet, at $wired.'
            else
              'It stays on Ethernet.',
          ].join(' '),
          actions: [
            KalinkaButton(
              label: 'Cancel',
              variant: KalinkaButtonVariant.neutral,
              fullWidth: true,
              onTap: () => Navigator.pop(dialog, false),
            ),
            KalinkaButton(
              key: const ValueKey('wifi-off-confirm'),
              label: 'Switch off',
              fullWidth: true,
              onTap: () => Navigator.pop(dialog, true),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final refused = await _wifi.switchWifi(on);
    if (!mounted) return;
    if (refused != null) {
      _toast(refused, isError: true);
    } else {
      ref.invalidate(boxNetworkProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _wifi.data;
    if (data == null) {
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: ConfigurationAppearance.gutter(context),
        ),
        child: switch (_wifi.message) {
          final message? => Text(
            message,
            style: KalinkaTextStyles.trayRowSublabel,
          ),
          null => const SetupLoadingCard(
            title: 'Looking for your streamer…',
            subtitle:
                'Keep your streamer powered on and stay connected to its '
                'network.',
            loading: false,
          ),
        },
      );
    }
    if (_wifi.hotspot) {
      // The panel brings its own 20dp inset.
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: ConfigurationAppearance.gutter(context) - 20,
        ),
        child: NetworkSetupPanel(
          key: ValueKey(widget.endpoint),
          endpoint: widget.endpoint,
          onServerRenamed: widget.onServerRenamed,
        ),
      );
    }
    final addresses = ref.watch(boxNetworkProvider).value;
    final interfaces = addresses?.interfaces ?? const <BoxInterface>[];
    final progress = ref.watch(addressChangeProvider);
    final changing = progress != null || (addresses?.changing ?? false);
    final saved = ref.watch(savedNetworksProvider).value;
    final network = _wifi.network;
    final wired = interfaces
        .where((i) => i.kind == BoxInterfaceKind.wired)
        .toList();
    final wireless = interfaces
        .where((i) => i.kind == BoxInterfaceKind.wifi)
        .toList();
    final offersWifi = data['available'] == true;
    final links = <_Link?>[..._links(interfaces, network)];
    if (links.isEmpty) links.add(null);
    final wiredAddress = wired
        .map((i) => i.connected ? i.connection?.current.address : null)
        .nonNulls
        .firstOrNull;

    Widget heading(String text) => Padding(
      padding: ConfigurationAppearance.sectionPadding(context),
      child: Semantics(
        header: true,
        child: SettingsSearchAnchor.heading(
          text,
          child: Text(text, style: KalinkaTextStyles.settingsHeading),
        ),
      ),
    );

    Widget addressRow(BoxInterface iface) => SettingsSearchAnchor(
      iface.addressAnchor,
      child: SettingsActionRow(
        key: ValueKey(iface.addressAnchor),
        label:
            wired.length > 1 && iface.kind == BoxInterfaceKind.wired ||
                wireless.length > 1 && iface.kind == BoxInterfaceKind.wifi
            ? 'IP configuration (${iface.name})'
            : 'IP configuration',
        sublabel: _describeAddress(iface, progress),
        onTap: iface.changeable && !changing
            ? () => _editAddress(iface, interfaces)
            : null,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
          children: [
            for (final link in links) _ConnectionRow(link: link, onCopy: _copy),
            if (data['host_name'] != null)
              _LocalAddressRow(
                host: '${hostNameOf(data)}.local',
                onCopy: _copy,
                onRename:
                    data['server_name'] != null ||
                        data['host_name_editable'] == true
                    ? () => renameStreamer(context, _wifi)
                    : null,
              ),
          ],
        ),
        if (wired.isNotEmpty || network['kind'] == 'wired') ...[
          heading('Ethernet'),
          SettingsCard(
            children: [
              if (wired.isEmpty)
                const _InfoRow(label: 'Connection', value: 'Connected'),
              for (final iface in wired) ...[
                _InfoRow(
                  label: wired.length > 1
                      ? 'Connection (${iface.name})'
                      : 'Connection',
                  value: iface.connected ? 'Connected' : 'Not connected',
                ),
                addressRow(iface),
              ],
            ],
          ),
        ],
        if (offersWifi || wireless.isNotEmpty) ...[
          heading('Wi-Fi'),
          SettingsCard(
            children: [
              if (offersWifi)
                _WifiSwitchRow(
                  on: _wifi.wifiEnabled,
                  canSwitchOff: _wifi.wifiCanDisable,
                  enabled: !_wifi.busy,
                  onChanged: (on) => _switchWifi(on, wiredAddress),
                ),
              if (_wifi.wifiEnabled) ...[
                if (offersWifi)
                  SettingsActionRow(
                    key: const ValueKey('wifi-network'),
                    label: 'Network',
                    sublabel: switch (network) {
                      {'kind': 'wifi', 'ssid': final String ssid}
                          when ssid.isNotEmpty =>
                        ssid,
                      _ => 'Not connected',
                    },
                    onTap: _wifi.busy ? null : _pickNetwork,
                  ),
                for (final iface in wireless) addressRow(iface),
                if (offersWifi)
                  WifiCountrySelector(
                    key: const ValueKey('network-country'),
                    country: _wifi.country,
                    hint: 'Sets which Wi-Fi channels the streamer may use.',
                    onChanged: _wifi.busy ? null : _wifi.chooseCountry,
                  ),
                if (saved != null)
                  SettingsActionRow(
                    key: const ValueKey('wifi-saved'),
                    label: 'Saved networks',
                    sublabel: switch (saved.length) {
                      0 => 'None',
                      1 => '1 network',
                      final n => '$n networks',
                    },
                    onTap: _savedNetworks,
                  ),
              ],
            ],
          ),
        ],
        if (data['available'] == false && wireless.isEmpty)
          Padding(
            padding: ConfigurationAppearance.sectionPadding(context),
            child: Text(
              'This streamer does not offer Wi-Fi setup.',
              style: KalinkaTextStyles.trayRowSublabel,
            ),
          ),
      ],
    );
  }

  /// Each connection the streamer has up, Ethernet first; the one its status
  /// names where it cannot list them all, as before set_ipv4.
  static List<_Link> _links(List<BoxInterface> interfaces, Map network) {
    final up = [
      for (final iface in interfaces)
        if (iface.connected)
          (
            wired: iface.kind == BoxInterfaceKind.wired,
            name: iface.connection?.ssid,
            address: iface.connection?.current.address,
          ),
    ]..sort((a, b) => (a.wired ? 0 : 1).compareTo(b.wired ? 0 : 1));
    if (up.isNotEmpty || network['connected'] != true) return up;
    return [
      (
        wired: network['kind'] == 'wired',
        name: network['ssid'] as String?,
        address: network['address'] as String?,
      ),
    ];
  }

  String _describeAddress(BoxInterface iface, AddressChangeProgress? progress) {
    if (progress?.interface == iface.name) {
      return switch (progress!.settings) {
        Ipv4Settings(method: Ipv4Method.fixed, :final config) =>
          'Moving to ${config.address}…',
        _ => 'Asking the router for an address…',
      };
    }
    return switch (iface) {
      BoxInterface(connected: true, connection: null) =>
        'Set by the streamer’s setup',
      BoxInterface(kind: BoxInterfaceKind.wifi, connected: false) =>
        'Join a network first',
      BoxInterface(
        connection: BoxConnection(
          saved: Ipv4Settings(method: Ipv4Method.fixed, :final config),
        ),
      ) =>
        'Fixed · ${config.address}',
      _ => 'Automatic',
    };
  }
}

/// A connection the streamer has up: by Ethernet, or the Wi-Fi network [name].
typedef _Link = ({bool wired, String? name, String? address});

/// One connection the streamer has up, with its address to copy; none at all
/// says so, and how to give it one.
class _ConnectionRow extends StatelessWidget {
  final _Link? link;
  final ValueChanged<String> onCopy;

  const _ConnectionRow({required this.link, required this.onCopy});

  @override
  Widget build(BuildContext context) {
    final secondary = KalinkaTextStyles.trayRowSublabel;
    final kind = link?.wired == true ? 'Ethernet' : 'Wi-Fi';
    final title = switch (link) {
      null => 'Not connected',
      (wired: true, name: _, address: _) => 'Ethernet',
      (wired: false, name: final name?, address: _) when name.isNotEmpty =>
        name,
      _ => 'Wi-Fi',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              link == null
                  ? Icons.wifi_off
                  : link!.wired
                  ? Icons.settings_ethernet
                  : Icons.wifi,
              size: 30,
              color: KalinkaColors.textSecondary,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: KalinkaTextStyles.trayRowLabel.copyWith(
                    fontSize: KalinkaTypography.baseSize + 6,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                if (link == null)
                  Text(
                    'Connect an Ethernet cable or choose a Wi-Fi network.',
                    style: secondary,
                  )
                else
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: KalinkaColors.statusOnline,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text('Connected', style: secondary),
                    ],
                  ),
                if (link?.address case final address?) ...[
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          '$kind · $address',
                          style: secondary.copyWith(
                            fontSize: KalinkaTypography.baseSize + 2,
                          ),
                        ),
                      ),
                      _CopyButton(
                        label: 'Copy the $kind address',
                        onTap: () => onCopy(address),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The streamer's name on the local network, to copy or change.
class _LocalAddressRow extends StatelessWidget {
  final String host;
  final ValueChanged<String> onCopy;
  final VoidCallback? onRename;

  const _LocalAddressRow({
    required this.host,
    required this.onCopy,
    required this.onRename,
  });

  @override
  Widget build(BuildContext context) => SettingsSearchAnchor(
    'Local address',
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: SettingsRenameRow(
        buttonKey: const ValueKey('streamer-rename'),
        tooltip: 'Rename the streamer',
        onRename: onRename,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Local address', style: KalinkaTextStyles.trayRowLabel),
                  const SizedBox(height: 2),
                  Text(host, style: KalinkaTextStyles.trayRowSublabel),
                ],
              ),
            ),
            _CopyButton(
              label: 'Copy the local address',
              onTap: () => onCopy(host),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CopyButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _CopyButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onTap,
    visualDensity: VisualDensity.compact,
    icon: const Icon(
      Icons.copy_rounded,
      size: 16,
      color: KalinkaColors.textSecondary,
    ),
  );
}

/// A row that only says how something is.
class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: KalinkaTextStyles.trayRowLabel),
          const SizedBox(height: 2),
          Text(value, style: KalinkaTextStyles.trayRowSublabel),
        ],
      ),
    ),
  );
}

/// Wi-Fi on or off. Off is offered only to a device that keeps the streamer
/// over Ethernet, which the streamer itself decides.
class _WifiSwitchRow extends StatelessWidget {
  final bool on;
  final bool canSwitchOff;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  const _WifiSwitchRow({
    required this.on,
    required this.canSwitchOff,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final switchable = enabled && (!on || canSwitchOff);
    return MergeSemantics(
      child: SettingsRow(
        label: 'Enable Wi-Fi',
        sublabel: on && !canSwitchOff
            ? 'To switch it off, reach the streamer over Ethernet.'
            : null,
        control: Semantics(
          toggled: on,
          enabled: switchable,
          child: SettingsToggle(
            key: const ValueKey('wifi-switch'),
            value: on,
            enabled: switchable,
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }
}
