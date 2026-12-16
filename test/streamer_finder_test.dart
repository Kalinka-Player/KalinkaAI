import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/utils/streamer_finder.dart';

void main() {
  final player = Uri.parse('http://living-room.local:8000/?networked=box-1');

  ({StreamerFinder finder, List<String> asked, List<Uri> opened}) finderWith(
    Map<String, String> idsByHost,
  ) {
    final asked = <String>[], opened = <Uri>[];
    final finder = StreamerFinder(
      open: (uri) async => opened.add(uri),
      read: (uri) async {
        expect(uri.path, '/server/name');
        expect(uri.hasQuery, isFalse);
        asked.add(uri.host);
        final id = idsByHost[uri.host];
        return id == null ? null : {'server_id': id, 'name': 'X'};
      },
      interval: const Duration(seconds: 2),
      patience: const Duration(seconds: 45),
    );
    return (finder: finder, asked: asked, opened: opened);
  }

  test('opens the player where this streamer answers by its name', () {
    fakeAsync((async) {
      final f = finderWith({'living-room.local': 'box-1'});
      f.finder.find(player, serverId: 'box-1');
      async.flushMicrotasks();
      expect(f.asked, [
        'living-room.local',
        'living-room-2.local',
        'living-room-3.local',
        'living-room-4.local',
        'living-room-5.local',
      ]);
      expect(f.opened, [player]);
      expect(f.finder.found, player);
      async.elapse(const Duration(minutes: 1));
      expect(f.asked, hasLength(5));
      expect(f.opened, hasLength(1));
    });
  });

  test('a name another device took sends it to the next one', () {
    fakeAsync((async) {
      final f = finderWith({
        'living-room.local': 'someone-else',
        'living-room-2.local': 'box-1',
      });
      f.finder.find(player, serverId: 'box-1');
      async.flushMicrotasks();
      final there = Uri.parse(
        'http://living-room-2.local:8000/?networked=box-1',
      );
      expect(f.opened, [there]);
      expect(f.finder.found, there);
      expect(f.finder.wanted, player);
    });
  });

  test('another streamer is never opened; it keeps looking', () {
    fakeAsync((async) {
      final f = finderWith({'living-room.local': 'someone-else'});
      f.finder.find(player, serverId: 'box-1');
      async.elapse(const Duration(seconds: 3));
      expect(f.asked, hasLength(10));
      expect(f.opened, isEmpty);
      expect(f.finder.found, isNull);
      f.finder.stop();
    });
  });

  test('without an identity, the first streamer that answers is taken', () {
    fakeAsync((async) {
      final f = finderWith({
        'living-room-3.local': 'box-3',
        'living-room-2.local': 'box-2',
      });
      f.finder.find(player);
      async.flushMicrotasks();
      expect(f.opened.single.host, 'living-room-2.local');
    });
  });

  test('looking long enough is slow, and finding it is no longer', () {
    fakeAsync((async) {
      final ids = <String, String>{};
      final f = finderWith(ids);
      f.finder.find(player, serverId: 'box-1');
      async.elapse(const Duration(seconds: 44));
      expect(f.finder.slow, isFalse);
      async.elapse(const Duration(seconds: 2));
      expect(f.finder.slow, isTrue);
      ids['living-room.local'] = 'box-1';
      async.elapse(const Duration(seconds: 3));
      expect(f.finder.found, player);
      expect(f.finder.slow, isTrue);
    });
  });

  test('finding the same player again changes nothing', () {
    fakeAsync((async) {
      final f = finderWith({});
      f.finder.find(player, serverId: 'box-1');
      f.finder.find(player, serverId: 'box-1');
      async.flushMicrotasks();
      expect(f.asked, hasLength(5));
      f.finder.stop();
    });
  });

  test('stopping ends the looking, even with an answer on its way', () {
    fakeAsync((async) {
      final f = finderWith({'living-room.local': 'box-1'});
      f.finder.find(player, serverId: 'box-1');
      f.finder.stop();
      async.elapse(const Duration(minutes: 1));
      expect(f.opened, isEmpty);
      expect(f.finder.wanted, isNull);
      expect(f.finder.found, isNull);
    });
  });

  test('an address that is not a .local name is the only one asked', () {
    fakeAsync((async) {
      final f = finderWith({'192.168.1.20': 'box-1'});
      final byAddress = Uri.parse('http://192.168.1.20:8000/');
      f.finder.find(byAddress, serverId: 'box-1');
      async.flushMicrotasks();
      expect(f.asked, ['192.168.1.20']);
      expect(f.opened, [byAddress]);
    });
  });
}
