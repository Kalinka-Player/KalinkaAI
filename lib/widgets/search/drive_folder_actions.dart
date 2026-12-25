import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/storage.dart';
import '../../providers/kalinka_player_api_provider.dart';
import '../../providers/restart_provider.dart';
import '../../providers/server_info_provider.dart';
import '../../providers/storage_devices_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/source_modules_provider.dart';
import '../../providers/storage_volumes_provider.dart';
import '../../providers/toast_provider.dart';
import '../../theme/app_theme.dart';
import '../demo_read_only_dialog.dart';
import '../kalinka_button.dart';
import '../kalinka_bottom_sheet.dart';
import '../kalinka_dialog.dart';
import '../search_cards/action_pill_button.dart';
import '../settings_controls/settings_row.dart';
import '../settings_controls/settings_toggle.dart';
import '../source_badge.dart';
import '../storage_disconnect.dart';

/// Where a Drives page is on storage, asked again as the volumes change.
/// Null for a page that is not a folder of a volume, and on an older server.
final driveLocationProvider = FutureProvider.autoDispose
    .family<StorageLocation?, String>((ref, entityId) async {
      ref.watch(storageVolumesProvider.select((v) => v.value));
      try {
        return await ref.read(kalinkaProxyProvider).storageLocation(entityId);
      } catch (_) {
        return null;
      }
    });

/// A Drives folder's own actions beside Play all: add it to the library or
/// take it out again, and disconnect a mounted volume at its root. Pills where
/// the row has room for them, else one More pill that offers them in a sheet.
class DriveFolderActions extends ConsumerWidget {
  final String entityId;
  final String title;

  const DriveFolderActions({
    super.key,
    required this.entityId,
    required this.title,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final location = ref.watch(driveLocationProvider(entityId)).value;
    if (location == null) return const SizedBox.shrink();
    final library = location.library;
    final id = location.volumeId;
    final device = id != null && location.subpath.isEmpty
        ? _mounted(ref, id)
        : null;
    final disconnect = device?.canDisconnect == true ? device : null;
    if (library == null && disconnect == null) return const SizedBox.shrink();
    final busy =
        disconnect != null &&
        ref.watch(disconnectingProvider.select((ids) => ids.contains(id)));
    final libraryIcon =
        ref.watch(sourceDisplayInfoProvider)[library?.module]?.icon ??
        Icons.library_music_outlined;
    return LayoutBuilder(
      builder: (context, box) {
        final widths = [
          if (library != null)
            ActionPillButton.widthOf(context, _libraryLabel(library)),
          if (disconnect != null) kKalinkaPillTarget,
        ];
        final needed =
            widths.fold(0.0, (sum, w) => sum + w) + 8 * (widths.length - 1);
        final Widget actions = needed <= box.maxWidth
            ? Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  if (library != null) _libraryPill(context, ref, library),
                  if (disconnect != null)
                    disconnectIcon(
                      context,
                      ref,
                      disconnect,
                      busy: busy,
                      key: const ValueKey('drive-eject'),
                    ),
                ],
              )
            : ActionPillButton(
                key: const ValueKey('drive-more'),
                icon: Icons.more_horiz_rounded,
                circular: true,
                semanticsLabel: 'More for $title',
                onTap: () => _showMenu(
                  context,
                  ref,
                  library,
                  disconnect,
                  libraryIcon,
                  busy,
                ),
              );
        return Align(alignment: Alignment.centerLeft, child: actions);
      },
    );
  }

  static String _libraryLabel(LocationLibrary library) =>
      library.holds ? 'In library' : 'Add to library';

  Widget _libraryPill(
    BuildContext context,
    WidgetRef ref,
    LocationLibrary library,
  ) {
    final changeable = !library.holds || library.removable;
    return Tooltip(
      message: !library.holds
          ? 'Add to ${library.title}'
          : library.removable
          ? 'Remove from ${library.title}'
          : 'In ${library.title} with a folder above it',
      child: ActionPillButton(
        key: const ValueKey('drive-library'),
        label: _libraryLabel(library),
        // The library's own tile, as its rows are badged, says which one.
        leading: library.holds
            ? null
            : SourceTile(source: library.module, size: 18),
        icon: library.holds ? Icons.check_rounded : null,
        semanticsLabel: library.holds
            ? 'In ${library.title}'
            : 'Add to ${library.title}',
        enabled: changeable,
        onTap: changeable ? () => _change(context, ref, library) : null,
      ),
    );
  }

  StorageDevice? _mounted(WidgetRef ref, String id) {
    if (ref.watch(storageDevicesSupportedProvider) ||
        ref.watch(smbSupportedProvider)) {
      return ref.watch(mountedDeviceProvider(id));
    }
    // API 0.21 only identifies automatically mounted removable drives.
    for (final volume
        in ref.watch(storageVolumesProvider).value ?? const <StorageVolume>[]) {
      if (volume.id == id && volume.isMounted && volume.isRemovable) {
        return StorageDevice(
          id: id,
          label: volume.label,
          medium: StorageMedium.usb,
          state: volume.state,
          canEject: true,
        );
      }
    }
    return null;
  }

  Future<void> _showMenu(
    BuildContext context,
    WidgetRef ref,
    LocationLibrary? library,
    StorageDevice? device,
    IconData libraryIcon,
    bool busy,
  ) async {
    final api = ref.read(kalinkaProxyProvider);
    final chosen = await showKalinkaBottomSheet<_DriveAction>(
      context: context,
      contentBuilder: (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            title: device == null
                ? 'FOLDER'
                : device.medium == StorageMedium.network
                ? 'SHARE'
                : 'DRIVE',
            summary: title,
          ),
          if (library != null)
            SheetRow(
              key: const ValueKey('drive-menu-library'),
              icon: libraryIcon,
              iconSize: SheetRow.menuIconSize,
              iconBackground: KalinkaColors.surfaceElevated,
              iconColor: KalinkaColors.textSecondary,
              label: library.holds
                  ? 'Remove from ${library.title}'
                  : 'Add to ${library.title}',
              sublabel: !library.holds
                  ? 'Index its music and keep it'
                  : library.removable
                  ? 'Its files stay where they are'
                  : 'In ${library.title} with a folder above it',
              onTap: !library.holds || library.removable
                  ? () => Navigator.pop(sheet, _DriveAction.library)
                  : null,
            ),
          if (library != null && device != null) const SheetDivider(),
          if (device != null)
            SheetRow(
              key: const ValueKey('drive-menu-eject'),
              icon: Icons.eject_rounded,
              iconSize: SheetRow.menuIconSize,
              iconBackground: KalinkaColors.surfaceElevated,
              iconColor: KalinkaColors.textSecondary,
              label: '${device.disconnectLabel} ${device.label}',
              sublabel: device.canEject
                  ? 'So it can be unplugged'
                  : device.summary,
              onTap: busy
                  ? null
                  : () => Navigator.pop(sheet, _DriveAction.disconnect),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
    // Acted on from the page: the sheet's own context goes with the sheet.
    if (chosen == null ||
        !context.mounted ||
        api != ref.read(kalinkaProxyProvider)) {
      return;
    }
    switch (chosen) {
      case _DriveAction.library:
        await _change(context, ref, library!);
      case _DriveAction.disconnect:
        await disconnectStorageDevice(context, ref, device!);
    }
  }

  /// Adds the folder to [library], or takes it out of the library holding it.
  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    LocationLibrary library,
  ) async {
    final adding = !library.holds;
    if (await refusedAsDemo(context, ref)) return;
    if (!context.mounted) return;
    final location = ref.read(driveLocationProvider(entityId)).value;
    final api = ref.read(kalinkaProxyProvider);
    bool? mountAtStart = location?.mountAtStart;
    final confirmed = await showKalinkaDialog<bool>(
      context: context,
      builder: (_) => LibraryChangeDialog(
        folder: title,
        library: library,
        adding: adding,
        smb: location?.smb == true,
        mountAtStart: mountAtStart,
        onMountChanged: (value) => mountAtStart = value,
      ),
    );
    if (confirmed != true ||
        !context.mounted ||
        api != ref.read(kalinkaProxyProvider)) {
      return;
    }
    final toast = ref.read(toastProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      final result = adding
          ? await api.adoptStorage(entityId, mountAtStart: mountAtStart)
          : await api.releaseStorage(entityId);
      if (container.read(kalinkaProxyProvider) != api) return;
      container.invalidate(driveLocationProvider);
      if (container.read(settingsProvider.exists)) {
        await container
            .read(settingsProvider.notifier)
            .libraryChanged(restarting: result.restartRequired);
        if (container.read(kalinkaProxyProvider) != api) return;
      }
      if (result.restartRequired) {
        try {
          await api.restartServer();
        } catch (_) {
          // The server may close the connection as it goes down.
        }
        await container
            .read(restartProvider.notifier)
            .followRestart(
              subtitle: adding
                  ? 'Adding $title to ${library.title}…'
                  : 'Taking $title out of ${library.title}…',
            );
      } else {
        toast.show(
          adding
              ? 'Added to ${library.title}'
              : 'Removed from ${library.title}',
        );
      }
    } catch (e) {
      toast.show('$e'.replaceFirst('Exception: ', ''), isError: true);
    }
  }
}

/// Confirms adding a Drives folder to the library, or taking it out: a
/// decision surface, so its confirming button is the filled one.
class LibraryChangeDialog extends StatelessWidget {
  final String folder;
  final LocationLibrary library;
  final bool adding;
  final bool smb;
  final bool? mountAtStart;
  final ValueChanged<bool>? onMountChanged;

  const LibraryChangeDialog({
    super.key,
    required this.folder,
    required this.library,
    required this.adding,
    this.smb = false,
    this.mountAtStart,
    this.onMountChanged,
  });

  @override
  Widget build(BuildContext context) {
    final restart = !library.restartRequired
        ? ''
        : adding
        ? ' The server restarts to start reading it.'
        : ' The server restarts to stop reading it.';
    return KalinkaDialog(
      side: KalinkaDialogSide.browsing,
      icon: adding ? Icons.library_add_outlined : Icons.folder_off_outlined,
      iconColor: adding ? KalinkaColors.accent : KalinkaColors.actionDelete,
      iconGlyphColor: adding ? KalinkaColors.accentTint : null,
      title: adding
          ? 'Add “$folder” to ${library.title}?'
          : 'Remove “$folder” from ${library.title}?',
      message: mountAtStart != null
          ? adding
                ? 'Kalinka will index this folder. Its music is available while the NFS share is mounted.$restart'
                : 'The music will leave your library. The files and NFS mount settings will stay as they are.$restart'
          : smb
          ? adding
                ? 'Kalinka will index this folder. Any saved password is encrypted on the streamer. The share needs to be online to play its music.$restart'
                : 'The folder and its saved sign-in leave ${library.title}. The files on the share stay where they are.$restart'
          : adding
          ? 'Kalinka will index its music and fill in the details. The drive '
                'needs to stay connected to play it; while it’s unplugged its '
                'tracks show as unavailable.$restart'
          : 'Its tracks leave ${library.title}. The files on the drive stay '
                'as they are, and the folder can still be played from '
                'Drives & shares.$restart',
      content: adding && mountAtStart != null
          ? _RemountChoice(initial: mountAtStart!, onChanged: onMountChanged)
          : null,
      actions: [
        KalinkaButton(
          label: 'Cancel',
          variant: KalinkaButtonVariant.neutral,
          fullWidth: true,
          onTap: () => Navigator.pop(context, false),
        ),
        KalinkaButton(
          label: adding ? 'Add to library' : 'Remove',
          variant: KalinkaButtonVariant.accent,
          fullWidth: true,
          onTap: () => Navigator.pop(context, true),
        ),
      ],
    );
  }
}

class _RemountChoice extends StatefulWidget {
  final bool initial;
  final ValueChanged<bool>? onChanged;

  const _RemountChoice({required this.initial, required this.onChanged});

  @override
  State<_RemountChoice> createState() => _RemountChoiceState();
}

class _RemountChoiceState extends State<_RemountChoice> {
  late bool _value = widget.initial;

  @override
  Widget build(BuildContext context) => SettingsRow(
    label: 'Mount after restart',
    sublabel: _value
        ? 'Reconnect this share automatically.'
        : 'You’ll need to mount this share manually after restarting.',
    gutter: 0,
    control: SettingsToggle(
      key: const ValueKey('nfs-remount'),
      value: _value,
      onChanged: (value) {
        setState(() => _value = value);
        widget.onChanged?.call(value);
      },
    ),
  );
}

enum _DriveAction { library, disconnect }
