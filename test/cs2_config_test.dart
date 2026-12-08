import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/cs2/cs2_config.dart';
import 'package:rift/logic/services/cs2/cs2_receiver.dart';

void main() {
  group('Cs2Config', () {
    test('the default profile has the base port and plain file name', () {
      expect(Cs2Config.portFor(''), 47290);
      expect(Cs2Config.fileNameFor(''), 'gamestate_integration_rift.cfg');
    });

    test('another profile gets a port and file of its own', () {
      final dev = Cs2Config.portFor('dev');
      final other = Cs2Config.portFor('mac1');
      expect(dev, isNot(47290));
      expect(dev, isNot(other));
      expect(dev, inInclusiveRange(47291, 47490));
      expect(dev, Cs2Config.portFor('dev'));
      expect(
        Cs2Config.fileNameFor('dev'),
        'gamestate_integration_rift_dev.cfg',
      );
      expect(
        Cs2Config.fileNameFor('a b/../c'),
        'gamestate_integration_rift_a_b____c.cfg',
      );
    });

    test('the file names the port, the token and what to send', () {
      final text = Cs2Config.text(port: 47290, token: 'abc123');
      for (final line in [
        '"uri" "http://127.0.0.1:47290"',
        '"timeout" "1.0"',
        '"buffer" "0.1"',
        '"throttle" "0.1"',
        '"heartbeat" "10.0"',
        '"token" "abc123"',
        '"provider" "1"',
        '"map" "1"',
        '"round" "1"',
        '"player_id" "1"',
        '"player_state" "1"',
      ]) {
        expect(text, contains(line));
      }
    });

    test('a new token is 32 hex characters and differs each time', () {
      final a = Cs2Config.newToken();
      expect(a, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(Cs2Config.newToken(), isNot(a));
    });
  });

  group('Cs2Receiver.accept', () {
    String body(String token) => jsonEncode({
      'provider': {'steamid': '1'},
      'auth': {'token': token},
    });

    test('a wrong token is refused', () {
      expect(Cs2Receiver.accept(body('nope'), 'right'), isNull);
    });

    test('something that is not a JSON object is refused', () {
      expect(Cs2Receiver.accept('not json', 'right'), isNull);
      expect(Cs2Receiver.accept('[1,2]', 'right'), isNull);
      expect(Cs2Receiver.accept('{}', 'right'), isNull);
    });

    test('the right token passes the post on', () {
      final post = Cs2Receiver.accept(body('right'), 'right');
      expect(post?['provider'], {'steamid': '1'});
    });
  });

  group('Cs2Config.ensureIn', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('cs2cfg'));
    tearDown(() => folder.deleteSync(recursive: true));

    File file() => File(
      '${folder.path}${Platform.pathSeparator}${Cs2Config.fileNameFor('t')}',
    );

    test('writes the file when it is missing', () async {
      expect(await Cs2Config.ensureIn(folder.path, 'tok', 't'), isTrue);
      expect(
        file().readAsStringSync(),
        Cs2Config.text(port: Cs2Config.portFor('t'), token: 'tok'),
      );
    });

    test('rewrites one with another token', () async {
      file().writeAsStringSync(
        Cs2Config.text(port: Cs2Config.portFor('t'), token: 'old'),
      );
      expect(await Cs2Config.ensureIn(folder.path, 'tok', 't'), isTrue);
      expect(file().readAsStringSync(), contains('"token" "tok"'));
    });

    test('leaves one that is right alone', () async {
      file().writeAsStringSync(
        Cs2Config.text(port: Cs2Config.portFor('t'), token: 'tok'),
      );
      expect(await Cs2Config.ensureIn(folder.path, 'tok', 't'), isFalse);
    });
  });
}
