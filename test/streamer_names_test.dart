import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/utils/streamer_names.dart';

void main() {
  test('a host name is one DNS label', () {
    for (final name in ['kalinka', 'living-room', 'Kalinka2', 'a', 'a' * 63]) {
      expect(isValidHostName(name), isTrue, reason: name);
    }
    for (final name in [
      '',
      '-kalinka',
      'kalinka-',
      'living room',
      'kalinka.local',
      'гостиная',
      'a' * 64,
    ]) {
      expect(isValidHostName(name), isFalse, reason: name);
    }
  });

  group('the host name a server name suggests', () {
    for (final (name, suggestion) in [
      ('Living Room', 'kalinka-living-room'),
      ('  My Kalinka Service ', 'kalinka-my-kalinka-service'),
      ('Dmitry’s Pi', 'kalinka-dmitrys-pi'),
      ("Kitchen's", 'kalinka-kitchens'),
      ('Kitchen – main 🎵', 'kalinka-kitchen-main'),
      ('Room 101', 'kalinka-room-101'),
      ('Kalinka Kitchen', 'kalinka-kitchen'),
      ('Kalinkas', 'kalinka-kalinkas'),
      ('kalinka', 'kalinka'),
    ]) {
      test('"$name" is $suggestion', () {
        expect(suggestedHostName(name), suggestion);
      });
    }

    for (final name in [
      'Гостиная',
      'Küche',
      'Living Room Гостиная',
      '',
      '  ',
      '!!!',
      '🎵',
    ]) {
      test('"$name" suggests none', () {
        expect(suggestedHostName(name), isNull);
      });
    }

    test('a long name is cut to a label that does not end in a hyphen', () {
      final suggestion = suggestedHostName('${'a' * 54} bcd')!;
      expect(suggestion, 'kalinka-${'a' * 54}');
      expect(isValidHostName(suggestion), isTrue);
    });
  });

  group('where the player answers', () {
    final status = {
      'host_name': 'livingroom',
      'setup': {'port': 8080},
      'network': {'connected': true, 'address': '192.168.1.20'},
    };

    test('by name, from the reported host name and Core port', () {
      expect(
        playerAddressByName(status).toString(),
        'http://livingroom.local:8080',
      );
    });

    test('by name, as kalinka on port 8000 for an older supervisor', () {
      expect(playerAddressByName({}).toString(), 'http://kalinka.local:8000');
      expect(
        playerAddressByName({'host_name': ''}).toString(),
        'http://kalinka.local:8000',
      );
    });

    test('at the streamer’s address while it has one, else by name', () {
      expect(playerAddress(status).toString(), 'http://192.168.1.20:8080');
      expect(
        playerAddress({
          ...status,
          'network': {'connected': false, 'address': ''},
        }).toString(),
        'http://livingroom.local:8080',
      );
    });
  });
}
