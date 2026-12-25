import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/data_model.dart';
import '../../data_model/storage.dart';
import '../../providers/kalinka_player_api_provider.dart';
import '../../providers/search_session_provider.dart';
import '../../providers/storage_devices_provider.dart';
import '../../providers/storage_volumes_provider.dart';
import '../../providers/toast_provider.dart';
import '../../theme/app_theme.dart';
import '../kalinka_button.dart';
import '../kalinka_dialog.dart';
import '../search_cards/action_pill_button.dart';
import '../settings_controls/settings_action_row.dart';
import '../settings_controls/settings_card.dart';
import '../settings_controls/settings_enum_pills.dart';
import '../settings_controls/settings_row.dart';
import '../settings_controls/settings_text_input.dart';
import 'drive_volume_row.dart';

const _connectManually = 'Connect manually';

final _hosts = FutureProvider.autoDispose((ref) {
  ref.watch(storageVolumesProvider.select((v) => v.value));
  return ref.watch(kalinkaProxyProvider).smbHosts();
}, retry: (_, _) => null);

final _guestShares = FutureProvider.autoDispose.family<List<String>, String>(
  (ref, host) => ref.watch(kalinkaProxyProvider).smbShares(SmbLogin(host)),
  retry: (_, _) => null,
);

/// Discovered shares follow the folders the streamer can already open.
class NetworkShares extends ConsumerStatefulWidget {
  const NetworkShares({super.key});

  @override
  ConsumerState<NetworkShares> createState() => _NetworkSharesState();
}

class _NetworkSharesState extends ConsumerState<NetworkShares> {
  Timer? _scan;
  bool _scanTimedOut = false;
  String? _opening;

  @override
  void initState() {
    super.initState();
    _afterScan();
  }

  Future<void> _rescan() async {
    final api = ref.read(kalinkaProxyProvider);
    _scan?.cancel();
    _scan = null;
    setState(() => _scanTimedOut = false);
    ref.invalidate(_guestShares);
    ref.invalidate(_hosts);
    try {
      await api.rescanShares();
    } catch (_) {
      if (mounted) {
        ref
            .read(toastProvider.notifier)
            .show('Could not refresh shares', isError: true);
      }
    }
    if (!mounted || ref.read(kalinkaProxyProvider) != api) return;
    ref.invalidate(storageDevicesProvider);
    _afterScan();
  }

  void _afterScan([int remaining = 10]) {
    _scan?.cancel();
    _scan = Timer(const Duration(seconds: 3), () async {
      final scan = _scan;
      ref.invalidate(_hosts);
      try {
        final result = await (ref.read(storageDevicesProvider).isLoading
            ? ref.read(storageDevicesProvider.future)
            : ref.refresh(storageDevicesProvider.future));
        if (!mounted || scan != _scan || !result.scanning) return;
        if (remaining > 1) {
          _afterScan(remaining - 1);
        } else {
          setState(() => _scanTimedOut = true);
        }
      } catch (_) {
        // The provider exposes the failed scan to the page.
      }
    });
  }

  @override
  void dispose() {
    _scan?.cancel();
    super.dispose();
  }

  Future<void> _open({
    String host = '',
    String path = '',
    NfsTarget? nfs,
  }) async {
    if (_opening != null) return;
    // A mount event can rebuild the list before the request returns.
    final api = ref.read(kalinkaProxyProvider);
    final visit = ref.read(searchSessionProvider).visitId;
    final session = ref.read(searchSessionProvider.notifier);
    final toast = ref.read(toastProvider.notifier);
    setState(() => _opening = nfs?.address ?? '$host/$path');
    try {
      final item = nfs != null
          ? await api.openNfs(nfs)
          : await showKalinkaDialog<BrowseItem>(
              context: context,
              builder: (_) => _SignIn(api: api, host: host, path: path),
            );
      if (item != null && session.stillVisiting(visit, api)) {
        session.openFolder(item);
      }
    } catch (e) {
      if (session.stillVisiting(visit, api)) {
        toast.show('$e'.replaceFirst('Exception: ', ''), isError: true);
      }
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hosts = ref.watch(_hosts);
    final exports = ref.watch(storageDevicesProvider);
    final rows = <Widget>[
      for (final device in exports.value?.devices ?? const <StorageDevice>[])
        if (device.nfs case final target?
            when device.canMount && device.state != VolumeState.mounted)
          SettingsActionRow(
            label: device.label,
            leading: Icons.lan_outlined,
            sublabel: _opening == target.address
                ? 'Opening…'
                : 'NFS · ${target.address}',
            onTap: () => _open(nfs: target),
          ),
    ];
    for (final entry
        in hosts.value?.hosts.entries ?? const <MapEntry<String, String>>[]) {
      final host = entry.key;
      final authority = host.contains(':') && !host.startsWith('[')
          ? '[$host]'
          : host;
      final name = entry.value.isEmpty ? host : entry.value;
      final shares = ref.watch(_guestShares(host));
      final paths = shares.value ?? const <String>[];
      for (final path in paths) {
        if (hosts.value!.connected.contains('smb://$authority/$path')) continue;
        rows.add(
          SettingsActionRow(
            label: path,
            leading: Icons.lan_outlined,
            sublabel: _opening == '$host/$path' ? 'Opening…' : 'SMB · $name',
            onTap: () => _open(host: host, path: path),
          ),
        );
      }
      if (paths.isEmpty) {
        rows.add(
          SettingsActionRow(
            label: name,
            leading: Icons.dns_outlined,
            sublabel: shares.isLoading
                ? 'Looking for shares…'
                : 'SMB · Sign in or enter a share name',
            onTap: () => _open(host: host),
          ),
        );
      }
    }
    String? message;
    if (_scanTimedOut) {
      message = 'The scan is taking longer than usual. Refresh to check again.';
    } else if (exports.hasError) {
      message = 'Could not check NFS exports. Refresh to try again.';
    } else if (rows.isEmpty) {
      if (hosts.isLoading ||
          exports.isLoading ||
          exports.value?.scanning == true) {
        message = 'Looking for shares…';
      } else {
        message = hosts.hasError
            ? 'Could not look for servers. Try connecting by address.'
            : 'No shares found. Connect by server name or IP address.';
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        DriveSectionHeading(
          title: availableSharesHeading,
          action: Tooltip(
            message: 'Refresh network shares',
            child: ActionPillButton(
              circular: true,
              icon: Icons.refresh_rounded,
              semanticsLabel: 'Refresh network shares',
              onTap: _rescan,
            ),
          ),
        ),
        SettingsCard(
          gutter: 0,
          children: [
            ...rows,
            if (message != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Text(message, style: KalinkaTextStyles.trayRowSublabel),
              ),
            SettingsActionRow(
              key: const ValueKey('connect-smb'),
              label: _connectManually,
              leading: Icons.add_rounded,
              trailing: null,
              onTap: _open,
            ),
          ],
        ),
      ],
    );
  }
}

class _SignIn extends ConsumerStatefulWidget {
  final KalinkaPlayerProxy api;
  final String host;
  final String path;

  const _SignIn({required this.api, required this.host, required this.path});

  @override
  ConsumerState<_SignIn> createState() => _SignInState();
}

class _SignInState extends ConsumerState<_SignIn> {
  late String _host = widget.host;
  late String _path = widget.path;
  late bool _account = widget.host.isNotEmpty && widget.path.isEmpty;
  bool _nfs = false;
  String _username = '';
  String _password = '';
  String? _error;
  List<String> _offered = const [];
  bool _busy = false;

  SmbLogin get _login {
    final address = _host.trim();
    final singleColon = address.indexOf(':') == address.lastIndexOf(':');
    final port = singleColon && address.contains(':')
        ? address.split(':').last
        : null;
    return SmbLogin(
      port == null ? address : address.split(':').first,
      port: port == null ? 445 : int.tryParse(port) ?? 0,
      username: _account ? _username.trim() : null,
      password: _account ? _password : null,
    );
  }

  Future<void> _submit() async {
    if (_busy ||
        ModalRoute.isCurrentOf(context) != true ||
        widget.api != ref.read(kalinkaProxyProvider)) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final path = _path.trim();
      if (!_nfs && path.isEmpty) {
        final shares = await widget.api.smbShares(_login);
        if (!mounted) return;
        setState(() {
          _offered = shares;
          if (shares.isEmpty) {
            _error = 'No shares listed. Enter the share name directly.';
          }
        });
        return;
      }
      final item = _nfs
          ? await widget.api.openNfs(
              NfsTarget(host: _host.trim(), export: path),
            )
          : await widget.api.connectSmb(_login, path);
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, item);
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is SmbFailure
              ? e.message
              : _nfs
              ? '$e'.replaceFirst('Exception: ', '')
              : 'Could not reach the streamer. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(String label, Widget child) => SettingsRow(
    label: label,
    isVertical: true,
    gutter: 0,
    control: child,
    contentPadding: const EdgeInsets.symmetric(vertical: 7),
  );

  @override
  Widget build(BuildContext context) {
    final list = !_nfs && _path.trim().isEmpty;
    final current = widget.api == ref.watch(kalinkaProxyProvider);
    final ready =
        current &&
        _host.trim().isNotEmpty &&
        (_nfs
            ? _path.trim().startsWith('/')
            : (!_account || _username.trim().isNotEmpty));
    final error = current
        ? _error
        : 'The streamer changed. Reopen this dialog to sign in.';
    return PopScope<BrowseItem>(
      canPop: !_busy,
      child: KalinkaDialog(
        side: KalinkaDialogSide.browsing,
        icon: Icons.lan_outlined,
        iconBeside: true,
        title: widget.host.isEmpty ? _connectManually : 'Connect to share',
        message: _nfs
            ? 'Enter the NFS export path. The server must allow access from this streamer.'
            : 'Use guest access or a NAS account.',
        content: AbsorbPointer(
          absorbing: _busy,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.host.isEmpty)
                _field(
                  'Protocol',
                  SettingsEnumPills(
                    options: const ['SMB', 'NFS'],
                    selected: _nfs ? 'NFS' : 'SMB',
                    onChanged: (value) => setState(() {
                      _nfs = value == 'NFS';
                      _path = '';
                      _password = '';
                      _error = null;
                      _offered = const [];
                    }),
                  ),
                ),
              _field(
                'Server',
                SettingsTextInput(
                  key: const ValueKey('smb-host'),
                  value: _host,
                  hintText: 'nas.local or 192.168.1.20',
                  autofocus: _host.isEmpty,
                  onChanged: (host) => setState(() {
                    _host = host;
                    _error = null;
                    _password = '';
                    _offered = const [];
                  }),
                ),
              ),
              if (!_nfs)
                _field(
                  'Sign in',
                  SettingsEnumPills(
                    options: const ['Guest', 'Account'],
                    selected: _account ? 'Account' : 'Guest',
                    onChanged: (mode) => setState(() {
                      _account = mode == 'Account';
                      _offered = const [];
                      _error = null;
                      _password = '';
                    }),
                  ),
                ),
              if (!_nfs && _account) ...[
                _field(
                  'User name',
                  SettingsTextInput(
                    key: const ValueKey('smb-user'),
                    value: _username,
                    onChanged: (user) => setState(() {
                      _username = user;
                      _password = '';
                      _offered = const [];
                    }),
                  ),
                ),
                _field(
                  'Password',
                  SettingsTextInput(
                    key: const ValueKey('smb-password'),
                    value: _password,
                    obscureText: true,
                    onChanged: (password) =>
                        setState(() => _password = password),
                  ),
                ),
              ],
              _field(
                _nfs ? 'Export' : 'Share or folder',
                SettingsTextInput(
                  key: const ValueKey('smb-path'),
                  value: _path,
                  hintText: _nfs ? '/volume1/music' : 'Music or Music/Jazz',
                  onChanged: (path) => setState(() => _path = path),
                ),
              ),
              if (_offered.isNotEmpty)
                SettingsCard(
                  gutter: 0,
                  children: [
                    for (final share in _offered)
                      SettingsActionRow(
                        label: share,
                        leading: Icons.folder_outlined,
                        onTap: () {
                          setState(() => _path = share);
                          _submit();
                        },
                      ),
                  ],
                ),
              if (error != null)
                Text(
                  error,
                  style: KalinkaTextStyles.trayRowSublabel.copyWith(
                    color: KalinkaColors.statusError,
                  ),
                ),
              if (!_nfs && _account)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Sign-in is saved only for library folders.',
                    style: KalinkaTextStyles.trayRowSublabel,
                  ),
                ),
            ],
          ),
        ),
        actions: [
          KalinkaButton(
            label: 'Cancel',
            variant: KalinkaButtonVariant.neutral,
            fullWidth: true,
            enabled: !_busy,
            onTap: () => Navigator.maybePop(context),
          ),
          KalinkaButton(
            key: const ValueKey('smb-go'),
            label: _busy
                ? 'Connecting…'
                : list
                ? 'List shares'
                : 'Open',
            fullWidth: true,
            enabled: ready && !_busy,
            onTap: _submit,
          ),
        ],
      ),
    );
  }
}
