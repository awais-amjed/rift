import 'package:flutter_test/flutter_test.dart';

import 'package:rift/logic/services/cs2/cs2_death_watch.dart';

const me = '76561198000000001';
const teammate = '76561198000000002';

/// A post shaped like CS2's own, with what the config file asks for.
Map<String, Object?> post({
  String mapPhase = 'live',
  String? roundPhase = 'live',
  String? player = me,
  int health = 100,
}) => {
  'provider': {'name': 'Counter-Strike 2', 'appid': 730, 'steamid': me},
  'map': {'mode': 'competitive', 'name': 'de_dust2', 'phase': mapPhase},
  'round': ?roundPhase == null ? null : {'phase': roundPhase},
  'player': ?player == null
      ? null
      : {
          'steamid': player,
          'name': 'someone',
          'activity': 'playing',
          'state': {'health': health},
        },
};

void main() {
  test('alive in freezetime, even at zero health', () {
    final watch = Cs2DeathWatch();
    expect(watch.read(post(roundPhase: 'freezetime', health: 0)), isFalse);
  });

  test('dead at zero health in a live round', () {
    final watch = Cs2DeathWatch();
    watch.read(post());
    expect(watch.read(post(health: 0)), isTrue);
    expect(watch.dead, isTrue);
  });

  test('spectating somebody after being alive is dead', () {
    final watch = Cs2DeathWatch();
    watch.read(post());
    expect(watch.read(post(player: teammate)), isTrue);
  });

  test('spectating, never seen alive this round, is alive', () {
    final watch = Cs2DeathWatch();
    expect(watch.read(post(player: teammate)), isFalse);
  });

  test('round over is alive', () {
    final watch = Cs2DeathWatch();
    watch.read(post());
    watch.read(post(health: 0));
    expect(watch.read(post(roundPhase: 'over', player: teammate)), isFalse);
  });

  test('warmup is alive', () {
    final watch = Cs2DeathWatch();
    watch.read(post(mapPhase: 'warmup'));
    expect(watch.read(post(mapPhase: 'warmup', health: 0)), isFalse);
  });

  test('the next round is alive again, and spectating in it needs a life', () {
    final watch = Cs2DeathWatch();
    watch.read(post());
    watch.read(post(player: teammate));
    watch.read(post(roundPhase: 'over', player: teammate));
    watch.read(post(roundPhase: 'freezetime'));
    expect(watch.read(post()), isFalse);
    expect(watch.read(post(player: teammate)), isTrue);
  });

  test('a death before the round memory was cleared does not carry over', () {
    final watch = Cs2DeathWatch();
    watch.read(post());
    watch.read(post(roundPhase: 'over'));
    // Rift heard nothing of the new round until you were spectating.
    expect(watch.read(post(player: teammate)), isFalse);
  });

  test('no player, as in the menu, is alive', () {
    final watch = Cs2DeathWatch();
    watch.read(post());
    expect(watch.read(post(player: null, roundPhase: null)), isFalse);
  });

  test('silence counts as alive', () {
    var now = DateTime(2026, 12, 8, 12);
    final watch = Cs2DeathWatch(now: () => now);
    watch.read(post());
    watch.read(post(health: 0));
    expect(watch.deadAt(now.add(const Duration(seconds: 29))), isTrue);
    expect(watch.deadAt(now.add(Cs2DeathWatch.silence)), isFalse);
  });

  test('forget is alive with no memory of the round', () {
    final watch = Cs2DeathWatch();
    watch.read(post());
    watch.read(post(health: 0));
    watch.forget();
    expect(watch.dead, isFalse);
    expect(watch.read(post(player: teammate)), isFalse);
  });
}
