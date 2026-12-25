import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kalinka/data_model/presentation_schema.dart';
import 'package:kalinka/data_model/storage.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/settings_provider.dart';
import 'package:kalinka/providers/demo_mode.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/source_modules_provider.dart';
import 'package:kalinka/providers/server_info_provider.dart';
import 'package:kalinka/providers/storage_devices_provider.dart';
import 'package:kalinka/providers/storage_volumes_provider.dart';
import 'package:kalinka/widgets/search/drive_folder_actions.dart';
import 'package:kalinka/widgets/search_cards/action_pill_button.dart';

const _sources = 'input_modules.localfiles.music_sources';

class _Api implements KalinkaPlayerProxy {
  bool saved = false;
  Map<String, dynamic>? changes;

  @override
  Future<PresentationSchema> getSettingsSchema() async =>
      const PresentationSchema(schemaVersion: 'v1', pages: []);

  @override
  Future<Map<String, dynamic>> getSettings() async => {
    'values': {
      _sources: [
        {'id': 'disk'},
        if (saved) {'id': 'smb'},
      ],
    },
    'secrets_set': [if (saved) '$_sources.smb.authentication.password'],
  };

  @override
  Future<Set<String>?> saveSettings({
    required String schemaVersion,
    required Map<String, dynamic> changes,
  }) async {
    this.changes = changes;
    return null;
  }

  @override
  Future<AdoptResult> releaseStorage(String entityId) async {
    saved = false;
    return const AdoptResult(module: 'localfiles', restartRequired: false);
  }

  final adoptions = <bool?>[];

  @override
  Future<AdoptResult> adoptStorage(
    String entityId, {
    bool? mountAtStart,
  }) async {
    saved = true;
    adoptions.add(mountAtStart);
    return const AdoptResult(module: 'localfiles', restartRequired: false);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _stick = StorageVolume(
  id: '3A1F',
  kind: VolumeKind.removable,
  label: 'SANDISK',
  mountPoint: '/media/kalinka/3A1F',
);

LocationLibrary _library({bool holds = false, bool removable = false}) =>
    LocationLibrary(
      module: 'localfiles',
      title: 'My Library',
      holds: holds,
      libraryEmpty: false,
      removable: removable,
      restartRequired: true,
    );

ActionPillButton _libraryButton(WidgetTester tester) => tester
    .widget<ActionPillButton>(find.byKey(const ValueKey('drive-library')));

class _Volumes extends StorageVolumesNotifier {
  @override
  Future<List<StorageVolume>> build() async => const [_stick];
}

Future<void> _pump(
  WidgetTester tester,
  StorageLocation? location, {
  double width = 600,
  _Api? api,
  StorageDevice? device,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        kalinkaProxyProvider.overrideWithValue(api ?? _Api()),
        connectionSettingsProvider.overrideWithBuild(
          (ref, notifier) =>
              const ConnectionSettings(name: 'box', host: 'box', port: 8000),
        ),
        storageVolumesProvider.overrideWith(_Volumes.new),
        storageDevicesSupportedProvider.overrideWithValue(device != null),
        smbSupportedProvider.overrideWithValue(false),
        if (device != null)
          mountedDeviceProvider(device.id).overrideWithValue(device),
        driveLocationProvider.overrideWith((ref, id) async => location),
        demoModeProvider.overrideWithValue(false),
        sourceDisplayInfoProvider.overrideWithValue(const {}),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: const DriveFolderActions(
                entityId: 'kalinka:drives:catalog:root',
                title: 'Jazz',
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final adding in [true, false]) {
    testWidgets(
      'editing a disk after ${adding ? "adding" : "removing"} a share keeps the library change',
      (tester) async {
        final api = _Api()..saved = !adding;
        await _pump(
          tester,
          StorageLocation(
            path: '/media/kalinka/share/Jazz',
            smb: true,
            library: _library(holds: !adding, removable: !adding),
          ),
          api: api,
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byType(DriveFolderActions)),
          listen: false,
        );
        final settings = container.read(settingsProvider.notifier);
        await settings.loadConfig();
        await tester.tap(find.byKey(const ValueKey('drive-library')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(adding ? 'Add to library' : 'Remove').last);
        await tester.pumpAndSettle();
        final state = container.read(settingsProvider);
        expect(
          state.secretsSet.contains('$_sources.smb.authentication.password'),
          adding,
        );
        final sources = [...state.values[_sources] as List];
        sources.first = {'id': 'disk', 'label': 'Edited'};
        settings.stageChange(_sources, sources);
        await settings.applyChanges();
        expect(api.changes![_sources], [
          {'id': 'disk', 'label': 'Edited'},
          if (adding) {'id': 'smb'},
        ]);
        await tester.pump(const Duration(seconds: 3));
      },
    );
  }

  testWidgets('NFS adoption lets the listener keep the startup mount off', (
    tester,
  ) async {
    final api = _Api();
    await _pump(
      tester,
      StorageLocation(
        path: '/media/kalinka/nfs-a',
        mountAtStart: true,
        library: _library(),
      ),
      api: api,
    );
    await tester.tap(find.byKey(const ValueKey('drive-library')));
    await tester.pumpAndSettle();
    expect(find.text('Mount after restart'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nfs-remount')));
    await tester.pumpAndSettle();
    expect(find.textContaining('manually'), findsOneWidget);
    await tester.tap(find.text('Add to library').last);
    await tester.pumpAndSettle();
    expect(api.adoptions, [false]);
    await tester.pump(const Duration(seconds: 3));
  });
  testWidgets(
    'an SMB subfolder explains the saved sign-in and cannot unmount the share',
    (tester) async {
      await _pump(
        tester,
        StorageLocation(
          path: '/media/kalinka/share/Jazz',
          volumeId: 'share',
          subpath: 'Jazz',
          smb: true,
          library: _library(),
        ),
      );
      expect(find.byKey(const ValueKey('drive-eject')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('drive-library')));
      await tester.pumpAndSettle();
      expect(find.textContaining('encrypted on the streamer'), findsOneWidget);
      expect(find.textContaining('unplugged'), findsNothing);
    },
  );

  testWidgets('a folder the library lacks offers to be added', (tester) async {
    await _pump(
      tester,
      StorageLocation(
        volumeId: '3A1F',
        subpath: 'Jazz',
        path: '/media/kalinka/3A1F/Jazz',
        library: _library(),
      ),
    );

    expect(_libraryButton(tester).label, 'Add to library');
    expect(find.byTooltip('Add to My Library'), findsOneWidget);
    expect(find.byKey(const ValueKey('drive-eject')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('drive-library')));
    await tester.pumpAndSettle();
    expect(find.text('Add “Jazz” to My Library?'), findsOneWidget);
    expect(find.textContaining('The server restarts'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Add “Jazz” to My Library?'), findsNothing);
  });

  testWidgets('a folder that is a library source is in it, to take out', (
    tester,
  ) async {
    await _pump(
      tester,
      StorageLocation(
        volumeId: '3A1F',
        subpath: 'Jazz',
        path: '/x',
        library: _library(holds: true, removable: true),
      ),
    );

    expect(_libraryButton(tester).label, 'In library');
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.byTooltip('Remove from My Library'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('drive-library')));
    await tester.pumpAndSettle();
    expect(find.text('Remove “Jazz” from My Library?'), findsOneWidget);
    expect(find.textContaining('stop reading it'), findsOneWidget);
  });

  testWidgets('a folder held through one above it cannot be taken out here', (
    tester,
  ) async {
    await _pump(
      tester,
      StorageLocation(
        volumeId: '3A1F',
        subpath: 'Jazz/Kind of Blue',
        path: '/x',
        library: _library(holds: true),
      ),
    );

    expect(_libraryButton(tester).label, 'In library');
    expect(_libraryButton(tester).enabled, isFalse);
    expect(
      find.byTooltip('In My Library with a folder above it'),
      findsOneWidget,
    );
  });

  for (final width in [600.0, 60.0]) {
    testWidgets('a mounted share offers Unmount at its root at $width', (
      tester,
    ) async {
      await _pump(
        tester,
        StorageLocation(
          volumeId: 'share',
          path: '/media/kalinka/share',
          smb: true,
          library: _library(),
        ),
        width: width,
        device: const StorageDevice(
          id: 'share',
          medium: StorageMedium.network,
          label: 'Music',
          state: VolumeState.mounted,
          canUnmount: true,
        ),
      );
      if (width == 60) {
        await tester.tap(find.byKey(const ValueKey('drive-more')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Unmount Music'));
      } else {
        await tester.tap(find.byTooltip('Unmount Music'));
      }
      await tester.pumpAndSettle();
      expect(find.text('Unmount “Music”?'), findsOneWidget);
      expect(find.textContaining('unplugged'), findsNothing);
    });
  }

  testWidgets(
    'device permissions take precedence over the old removable flag',
    (tester) async {
      await _pump(
        tester,
        const StorageLocation(volumeId: '3A1F', path: '/mnt/usb'),
        device: const StorageDevice(
          id: '3A1F',
          medium: StorageMedium.usb,
          label: 'MyMusic',
          state: VolumeState.mounted,
          bySystem: true,
        ),
      );
      expect(find.byKey(const ValueKey('drive-eject')), findsNothing);
    },
  );

  testWidgets('the top of a removable drive can be ejected', (tester) async {
    await _pump(
      tester,
      StorageLocation(
        volumeId: '3A1F',
        path: '/media/kalinka/3A1F',
        library: _library(),
      ),
    );

    expect(find.byKey(const ValueKey('drive-eject')), findsOneWidget);
  });

  testWidgets('where the row is short, the actions fold into one sheet', (
    tester,
  ) async {
    await _pump(
      tester,
      StorageLocation(
        volumeId: '3A1F',
        path: '/media/kalinka/3A1F',
        library: _library(),
      ),
      width: 60,
    );

    expect(find.byKey(const ValueKey('drive-library')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('drive-more')));
    await tester.pumpAndSettle();
    expect(find.text('Eject SANDISK'), findsOneWidget);

    await tester.tap(find.text('Add to My Library'));
    await tester.pumpAndSettle();
    expect(find.text('Add “Jazz” to My Library?'), findsOneWidget);
  });

  testWidgets('a page no library answers for has no drive actions', (
    tester,
  ) async {
    await _pump(
      tester,
      const StorageLocation(volumeId: '3A1F', subpath: 'Jazz', path: '/x'),
    );
    expect(find.byKey(const ValueKey('drive-library')), findsNothing);

    await _pump(tester, null);
    expect(find.byKey(const ValueKey('drive-eject')), findsNothing);
  });
}
