import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/played_game.dart';
import 'package:rift/logic/services/activity_status.dart';

const _cs2 = PlayedGame(key: 'steam:730', name: 'Counter-Strike 2', pids: [1]);

void main() {
  group('published', () {
    test('nothing while the setting is off, game or not', () {
      expect(ActivityStatus.published(on: false, game: _cs2), isNull);
    });

    test('nothing while on with no game', () {
      expect(ActivityStatus.published(on: true, game: null), isNull);
    });

    test('the name while on with a game', () {
      expect(
        ActivityStatus.published(on: true, game: _cs2),
        'Counter-Strike 2',
      );
    });

    test('a long name is cut to the cap', () {
      final game = PlayedGame(key: 'list:x', name: 'y' * 100, pids: const []);
      expect(
        ActivityStatus.published(on: true, game: game)!.runes.length,
        ActivityStatus.maxLength,
      );
    });
  });

  group('read', () {
    test('only a non-empty string is a game', () {
      expect(ActivityStatus.read(42), isNull);
      expect(ActivityStatus.read(null), isNull);
      expect(ActivityStatus.read(''), isNull);
      expect(ActivityStatus.read('   '), isNull);
    });

    test('trimmed', () {
      expect(ActivityStatus.read('  CS2 '), 'CS2');
    });

    test('cut to the cap', () {
      expect(ActivityStatus.read('x' * 10000)!.runes.length, 64);
    });

    test('cut between characters, never inside one', () {
      final read = ActivityStatus.read('🎮' * 70)!;
      expect(read.runes.length, 64);
      expect(read.runes.every((rune) => rune == 0x1F3AE), isTrue);
    });
  });

  group('entry', () {
    test('without a game, only who', () {
      expect(ActivityStatus.entry(userId: 'u', displayName: 'U').keys.toSet(), {
        'userId',
        'displayName',
      });
    });

    test('with a game, the game too', () {
      final entry = ActivityStatus.entry(
        userId: 'u',
        displayName: 'U',
        playing: 'CS2',
      );
      expect(entry[ActivityStatus.key], 'CS2');
      expect(ActivityStatus.key, 'playing');
    });
  });

  group('changes', () {
    test('says each new answer once, and lets go of both inputs', () async {
      final on = StreamController<bool>();
      final game = StreamController<PlayedGame?>();
      addTearDown(on.close);
      addTearDown(game.close);
      final said = <String?>[];
      final sub = ActivityStatus.changes(
        on: on.stream,
        onNow: false,
        game: game.stream,
        gameNow: _cs2,
      ).listen(said.add);

      on.add(true);
      await pumpEventQueue();
      expect(said, ['Counter-Strike 2']);

      game.add(_cs2);
      await pumpEventQueue();
      expect(said, ['Counter-Strike 2']);

      game.add(null);
      await pumpEventQueue();
      expect(said, ['Counter-Strike 2', null]);

      game.add(_cs2);
      on.add(false);
      await pumpEventQueue();
      expect(said, ['Counter-Strike 2', null, 'Counter-Strike 2', null]);

      await sub.cancel();
      expect(on.hasListener, isFalse);
      expect(game.hasListener, isFalse);
    });

    test('says nothing for where it started', () async {
      final on = StreamController<bool>();
      final game = StreamController<PlayedGame?>();
      addTearDown(on.close);
      addTearDown(game.close);
      final said = <String?>[];
      final sub = ActivityStatus.changes(
        on: on.stream,
        onNow: true,
        game: game.stream,
        gameNow: _cs2,
      ).listen(said.add);
      game.add(_cs2);
      on.add(true);
      await pumpEventQueue();
      expect(said, isEmpty);
      await sub.cancel();
    });
  });
}
