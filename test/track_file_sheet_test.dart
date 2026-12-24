import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/providers/kalinka_player_api_provider.dart';
import 'package:kalinka/providers/toast_provider.dart';
import 'package:kalinka/widgets/track_file_sheet.dart';

const _path = '/music/Pink Floyd/The Wall/01 In the Flesh.flac';
const _folderId = 'kalinka:localfiles:catalog:folder.L211c2lj';

Track _track({String? path = _path, String? folderId = _folderId}) => Track(
  id: 'kalinka:localfiles:track:1',
  title: 'In the Flesh?',
  duration: 200,
  filePath: path,
  folderId: folderId,
);

BrowseItem _folder() => BrowseItem.fromJson({
  'id': _folderId,
  'name': 'The Wall',
  'can_browse': true,
  'can_add': true,
});

/// Answers [getMetadata] for the one folder, or fails when [refuse] is set.
class _FolderApi implements KalinkaPlayerProxy {
  _FolderApi({this.refuse = false});

  final bool refuse;
  final List<String> asked = [];

  @override
  Future<BrowseItem> getMetadata(String id) async {
    asked.add(id);
    if (refuse) throw Exception('404');
    return _folder();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late ProviderContainer container;

  List<String> toasts() => [
    for (final toast in container.read(toastProvider)) toast.message,
  ];

  /// A button opening the sheet for [track]; what it completes with lands in
  /// the returned list.
  Future<List<BrowseItem?>> open(
    WidgetTester tester,
    Track track, {
    KalinkaPlayerProxy? api,
  }) async {
    final results = <BrowseItem?>[];
    container = ProviderContainer(
      overrides: [kalinkaProxyProvider.overrideWithValue(api ?? _FolderApi())],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async =>
                    results.add(await showTrackFile(context, track)),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return results;
  }

  /// A toast retires itself on a timer; left pending it fails the test.
  Future<void> letToastsGo(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 30));

  test('a track reads its file and folder from the server', () {
    final track = Track.fromJson({
      'id': 'kalinka:localfiles:track:1',
      'title': 'In the Flesh?',
      'duration': 200,
      'file_path': _path,
      'folder_id': _folderId,
    });

    expect((track.filePath, track.folderId), (_path, _folderId));
    final again = Track.fromJson(track.toJson()).copyWith(unavailable: true);
    expect((again.filePath, again.folderId), (_path, _folderId));
    expect(
      Track.fromJson({'id': 'x', 'title': 't', 'duration': 1}).filePath,
      isNull,
    );
  });

  testWidgets('shows the whole path and copies it', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final results = await open(tester, _track());

    expect(find.text('FILE'), findsOneWidget);
    expect(find.text('In the Flesh?'), findsOneWidget);
    expect(find.text(_path, findRichText: true), findsOneWidget);

    await tester.tap(find.text('Copy path'));
    await tester.pumpAndSettle();

    expect(copied, [_path]);
    expect(results, [null]);
    expect(find.text('Copy path'), findsNothing);
    expect(toasts(), ['Path copied']);
    await letToastsGo(tester);
  });

  testWidgets('Open folder completes with the folder the server names', (
    tester,
  ) async {
    final api = _FolderApi();
    final results = await open(tester, _track(), api: api);

    await tester.tap(find.text('Open folder'));
    await tester.pumpAndSettle();

    expect(api.asked, [_folderId]);
    expect(results.single?.id, _folderId);
    expect(find.text('Open folder'), findsNothing);
  });

  testWidgets('a folder that will not open leaves the sheet up and says so', (
    tester,
  ) async {
    final results = await open(tester, _track(), api: _FolderApi(refuse: true));

    await tester.tap(find.text('Open folder'));
    await tester.pumpAndSettle();

    expect(results, isEmpty);
    expect(find.text('Open folder'), findsOneWidget);
    expect(toasts(), ["Couldn't open the folder"]);
    await letToastsGo(tester);
  });

  testWidgets('a file with no folder page can only be copied', (tester) async {
    await open(tester, _track(folderId: null));

    expect(find.text('Copy path'), findsOneWidget);
    expect(find.text('Open folder'), findsNothing);
  });
}
