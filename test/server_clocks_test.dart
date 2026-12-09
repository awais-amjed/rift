import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/api_response.dart';
import 'package:rift/data/repositories/secure_storage_repository.dart';
import 'package:rift/data/repositories/server_repository.dart';
import 'package:rift/data/repositories/session_repository.dart';
import 'package:rift/data/server_clocks.dart';
import 'package:rift_crypto/rift_crypto.dart';

void main() {
  final device = DateTime.utc(2026, 12, 9, 12);
  ServerClocks clocks() => ServerClocks(device: () => device);

  test('with no answer it is the device clock', () {
    expect(clocks().now('s'), device);
    expect(clocks().nowMs('s'), device.millisecondsSinceEpoch);
  });

  test('an answer 12 hours ahead moves now 12 hours ahead', () {
    final c = clocks()..heard('s', device.add(const Duration(hours: 12)));
    expect(c.now('s'), device.add(const Duration(hours: 12)));
  });

  test('a null answer keeps the last offset', () {
    final c = clocks()
      ..heard('s', device.subtract(const Duration(minutes: 3)))
      ..heard('s', null);
    expect(c.now('s'), device.subtract(const Duration(minutes: 3)));
  });

  test('servers keep their own offsets', () {
    final c = clocks()
      ..heard('a', device.add(const Duration(hours: 1)))
      ..heard('b', device.subtract(const Duration(hours: 1)));
    expect(c.now('a'), device.add(const Duration(hours: 1)));
    expect(c.now('b'), device.subtract(const Duration(hours: 1)));
    expect(c.now('c'), device);
  });

  test('a sign-in answer sets the offset', () async {
    final ahead = DateTime.now().toUtc().add(const Duration(hours: 12));
    final session = SessionRepository(
      servers: _Servers(ahead),
      storage: _Storage(),
    );
    final result = await session.signIn('https://rift.example', serverId: 's');
    expect(result.accessToken, 'token');
    final offset = session.clocks.now('s').difference(DateTime.now().toUtc());
    expect(offset.inMinutes, closeTo(12 * 60, 1));
  });

  test('known waits for the server\'s first answer', () async {
    final c = clocks();
    var known = false;
    unawaited(
      c
          .known('s', within: const Duration(seconds: 5))
          .then((_) => known = true),
    );
    c.heard('s', null);
    await pumpEventQueue();
    expect(known, isFalse);
    c.heard('s', device.add(const Duration(hours: 5)));
    await pumpEventQueue();
    expect(known, isTrue);
  });

  test('known answers at once once the server has answered', () async {
    final c = clocks()..heard('s', device);
    await c.known('s', within: const Duration(days: 1));
  });

  test('known gives up after its wait, on the device clock', () async {
    final c = clocks();
    await c.known('s', within: const Duration(milliseconds: 10));
    expect(c.now('s'), device);
  });
}

class _Servers extends ServerRepository {
  final DateTime serverTime;
  _Servers(this.serverTime);

  @override
  Future<APIResponse> login(
    String supabaseUrl, {
    required String message,
    required String signature,
    String? anonKey,
  }) async => APIResponse(
    success: true,
    data: const {'access_token': 'token'},
    serverTime: serverTime,
  );
}

class _Storage extends SecureStorageRepository {
  @override
  Future<String?> getMasterSeed() async =>
      CryptoRepository.toBase64(Uint8List(32));
}
