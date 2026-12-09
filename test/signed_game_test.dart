import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/activity_status.dart';
import 'package:rift/logic/services/signed_game.dart';
import 'package:rift_crypto/rift_crypto.dart';

/// Whose game a presence entry may show: only one its player signed, and
/// only for a day (signed presence, `WIRE.md` §9).
void main() {
  const serverId = 'srv';
  final crypto = CryptoRepository();
  final now = DateTime.utc(2026, 12, 9, 12).millisecondsSinceEpoch;
  late ServerIdentity alice;
  late ServerIdentity mallory;

  setUpAll(() async {
    alice = await crypto.deriveServerIdentity(
      masterSeed: Uint8List.fromList(List.generate(32, (i) => i + 1)),
      host: 'h',
      serverId: serverId,
    );
    mallory = await crypto.deriveServerIdentity(
      masterSeed: Uint8List.fromList(List.generate(32, (i) => 99 - i)),
      host: 'h',
      serverId: serverId,
    );
  });

  Future<Map<String, dynamic>> entry(
    String game, {
    int? at,
    ServerIdentity? by,
    String userId = 'a',
  }) async {
    final signedAt = at ?? now;
    final sig = await crypto.signClaim(
      ClaimSignature.playing(
        serverId: serverId,
        userId: userId,
        at: signedAt,
        game: game,
      ),
      (by ?? alice).keyPair,
    );
    return ActivityStatus.entry(
      userId: userId,
      displayName: 'A',
      playing: game,
      playingAt: signedAt,
      playingSig: sig,
    );
  }

  Future<Map<String, String>> read(
    List<Map<String, dynamic>> payloads, {
    Map<String, String>? keys,
  }) => SignedGame.read(
    payloads,
    serverId: serverId,
    keys: keys ?? {'a': alice.publicKeyBase64},
    nowMs: now,
    verify: crypto.verifyClaim,
  );

  test('a signed game shows', () async {
    expect(await read([await entry('CS2')]), {'a': 'CS2'});
  });

  test('an unsigned game does not', () async {
    expect(
      await read([
        {'userId': 'a', 'displayName': 'A', 'playing': 'CS2'},
      ]),
      isEmpty,
    );
  });

  test('a game signed by another key does not', () async {
    expect(await read([await entry('CS2', by: mallory)]), isEmpty);
  });

  test('a signed game moved to another person does not', () async {
    final copied = {...await entry('CS2'), 'userId': 'b'};
    expect(
      await read(
        [copied],
        keys: {'a': alice.publicKeyBase64, 'b': alice.publicKeyBase64},
      ),
      isEmpty,
    );
  });

  test('a game 24 hours and one minute old does not', () async {
    final old = now - const Duration(hours: 24, minutes: 1).inMilliseconds;
    expect(await read([await entry('CS2', at: old)]), isEmpty);
  });

  test('a game 23 hours old still does', () async {
    final old = now - const Duration(hours: 23).inMilliseconds;
    expect(await read([await entry('CS2', at: old)]), {'a': 'CS2'});
  });

  test('a game 6 minutes ahead does not', () async {
    final ahead = now + const Duration(minutes: 6).inMilliseconds;
    expect(await read([await entry('CS2', at: ahead)]), isEmpty);
  });

  test('with two entries the newest signed game shows', () async {
    final older = await entry(
      'Dota 2',
      at: now - const Duration(hours: 2).inMilliseconds,
    );
    final newer = await entry('CS2', at: now - 1000);
    expect(await read([newer, older]), {'a': 'CS2'});
    expect(await read([older, newer]), {'a': 'CS2'});
  });

  test('with no key yet the game waits', () async {
    expect(await read([await entry('CS2')], keys: const {}), isEmpty);
  });

  test('a game with a colon and an emoji verifies', () async {
    final long = 'Counter-Strike: 2 🎮 ${'x' * 80}';
    final read0 = await read([await entry(long)]);
    expect(read0['a'], ActivityStatus.read(long));
    expect(read0['a']!.runes.length, ActivityStatus.maxLength);
  });

  test('a game dated at or before 1970 does not', () async {
    expect(await read([await entry('CS2', at: 0)]), isEmpty);
    // Large enough that now minus it wraps round to less than a day.
    const wraps = -0x7fffffffffffffff;
    expect(SignedGame.fresh(wraps, now), isFalse);
  });

  test('our signature is kept only while it would still show', () {
    int ago(Duration d) => now - d.inMilliseconds;
    expect(SignedGame.reusable(ago(const Duration(hours: 1)), now), isTrue);
    // Re-signed before it ages out.
    expect(SignedGame.reusable(ago(const Duration(hours: 21)), now), isFalse);
    // Signed by a clock since put right: nobody would show it.
    final ahead = now + const Duration(hours: 5).inMilliseconds;
    expect(SignedGame.reusable(ahead, now), isFalse);
  });

  test('stale after 20 hours', () {
    expect(
      SignedGame.stale(now - const Duration(hours: 19).inMilliseconds, now),
      isFalse,
    );
    expect(
      SignedGame.stale(now - const Duration(hours: 20).inMilliseconds, now),
      isTrue,
    );
  });
}
