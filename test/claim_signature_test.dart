import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift_crypto/rift_crypto.dart';

void main() {
  final crypto = CryptoRepository();
  final seed = Uint8List.fromList(List.generate(32, (i) => i + 1));
  final other = Uint8List.fromList(List.generate(32, (i) => 64 - i));

  Future<ServerIdentity> identity(Uint8List from) =>
      crypto.deriveServerIdentity(masterSeed: from, host: 'h', serverId: 's');

  group('payloads', () {
    test('the playing payload', () {
      expect(
        ClaimSignature.playing(
          serverId: 's',
          userId: 'u',
          at: 1700000000000,
          game: 'Counter-Strike: 2 🎮',
        ),
        'playing:v1:s:u:1700000000000:Counter-Strike: 2 🎮',
      );
    });

    test('the here payload, in a channel sharing', () {
      expect(
        ClaimSignature.here(
          serverId: 's',
          userId: 'u',
          at: 5,
          channelId: 'c',
          sharing: true,
          about: 'abc',
        ),
        'here:v1:s:u:5:c:1:abc',
      );
    });

    test('the here payload, in none', () {
      expect(
        ClaimSignature.here(
          serverId: 's',
          userId: 'u',
          at: 5,
          channelId: null,
          sharing: true,
          about: null,
        ),
        'here:v1:s:u:5::0:',
      );
    });
  });

  group('signing', () {
    const payload = 'here:v1:s:u:5:c:1:abc';

    test('a signed claim verifies with its key', () async {
      final id = await identity(seed);
      final sig = await crypto.signClaim(payload, id.keyPair);
      expect(
        await crypto.verifyClaim(
          payload: payload,
          signature: sig,
          publicKey: id.publicKeyBase64,
        ),
        isTrue,
      );
    });

    test('a claim fails with another key', () async {
      final id = await identity(seed);
      final stranger = await identity(other);
      final sig = await crypto.signClaim(payload, id.keyPair);
      expect(
        await crypto.verifyClaim(
          payload: payload,
          signature: sig,
          publicKey: stranger.publicKeyBase64,
        ),
        isFalse,
      );
    });

    test('a claim fails when one character changes', () async {
      final id = await identity(seed);
      final sig = await crypto.signClaim(payload, id.keyPair);
      expect(
        await crypto.verifyClaim(
          payload: 'here:v1:s:u:5:d:1:abc',
          signature: sig,
          publicKey: id.publicKeyBase64,
        ),
        isFalse,
      );
    });

    test('a malformed signature or key is false, not a throw', () async {
      final id = await identity(seed);
      final sig = await crypto.signClaim(payload, id.keyPair);
      expect(
        await crypto.verifyClaim(
          payload: payload,
          signature: 'not base64 !!',
          publicKey: id.publicKeyBase64,
        ),
        isFalse,
      );
      expect(
        await crypto.verifyClaim(
          payload: payload,
          signature: sig,
          publicKey: 'AAAA',
        ),
        isFalse,
      );
    });
  });
}
