import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/played_game.dart';
import 'package:rift/logic/cubits/running_game/running_game_cubit.dart';

void main() {
  const cs2 = PlayedGame(key: 'steam:730', name: 'Counter-Strike 2', pids: [7]);
  final icon = Uint8List.fromList([1, 2, 3]);

  late List<PlayedGame> running;
  late int scans;
  late List<String> iconReads;

  RunningGameCubit cubit() => RunningGameCubit(
    scan: () async {
      scans++;
      return running;
    },
    icon: (key) async {
      iconReads.add(key);
      return icon;
    },
  );

  setUp(() {
    running = [];
    scans = 0;
    iconReads = [];
  });

  test('looks at nothing until held', () {
    fakeAsync((async) {
      final games = cubit();
      async.elapse(const Duration(seconds: 30));
      expect(scans, 0);
      games.close();
    });
  });

  test('finds the game while held, with its icon read once', () {
    fakeAsync((async) {
      final games = cubit()..hold();
      running = [cs2];
      async.elapse(RunningGameCubit.every * 3);
      expect(games.state.game, cs2);
      expect(games.state.icon, icon);
      expect(iconReads, ['steam:730']);
      games.close();
    });
  });

  test('a game that closes is gone at the next look', () {
    fakeAsync((async) {
      running = [cs2];
      final games = cubit()..hold();
      async.flushMicrotasks();
      expect(games.state.game, cs2);
      running = [];
      async.elapse(RunningGameCubit.every);
      expect(games.state.game, isNull);
      expect(games.state.icon, isNull);
      games.close();
    });
  });

  test('stops and forgets once the last holder lets go', () {
    fakeAsync((async) {
      running = [cs2];
      final games = cubit()
        ..hold()
        ..hold();
      async.flushMicrotasks();
      games.release();
      async.elapse(RunningGameCubit.every);
      expect(games.state.game, cs2, reason: 'one holder is left');
      games.release();
      final before = scans;
      async.elapse(RunningGameCubit.every * 3);
      expect(scans, before);
      expect(games.state.game, isNull);
      games.close();
    });
  });

  test('the newest of two games is the one played', () {
    fakeAsync((async) {
      const other = PlayedGame(key: 'list:roblox', name: 'Roblox', pids: [9]);
      running = [other, cs2];
      final games = cubit()..hold();
      async.flushMicrotasks();
      expect(games.state.game, other);
      games.close();
    });
  });

  test('every game running is known, not only the newest', () {
    fakeAsync((async) {
      const other = PlayedGame(key: 'list:roblox', name: 'Roblox', pids: [9]);
      running = [other];
      final games = cubit()..hold();
      async.flushMicrotasks();
      expect(games.state.isRunning('steam:730'), isFalse);
      running = [other, cs2];
      async.elapse(RunningGameCubit.every);
      expect(games.state.game, other);
      expect(games.state.isRunning('steam:730'), isTrue);
      games.close();
    });
  });
}
