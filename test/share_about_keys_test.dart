import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/server.dart';
import 'package:rift/data/repositories/session_repository.dart';
import 'package:rift/logic/cubits/livekit/livekit_cubit.dart';
import 'package:rift/logic/cubits/vault/vault_cubit.dart';
import 'package:rift/logic/services/share_about_keys.dart';
import 'package:rift_crypto/rift_crypto.dart';

/// A share's description in a channel this device is not in never opened
/// (#24, found driving it Dec 8 2026): the read shared between callers was
/// `absorbNewVersions(...).whenComplete(() => _reading.remove(channelId))`,
/// and the callback handed back the removed future — the read itself — which
/// `whenComplete` then waited on, for ever.

/// No server is known, so a ring's read answers at once with nothing.
class _NoServers extends Fake implements SessionRepository {
  @override
  Server? serverById(String serverId) => null;
}

class _NotInACall extends Fake implements LiveKitCubit {
  @override
  LiveKitState get state => const LiveKitState();
}

class _NoVault extends Fake implements VaultCubit {}

void main() {
  test('a key read for a channel outside the call finishes', () async {
    final keys = ShareAboutKeys(
      serverId: 's1',
      session: _NoServers(),
      vaultCubit: _NoVault(),
      livekitCubit: _NotInACall(),
      crypto: CryptoRepository(),
    );

    final key = await keys.keyFor('c1', 1).timeout(const Duration(seconds: 2));

    expect(key, isNull);
  });

  test('two reads at once share one and both finish', () async {
    final keys = ShareAboutKeys(
      serverId: 's1',
      session: _NoServers(),
      vaultCubit: _NoVault(),
      livekitCubit: _NotInACall(),
      crypto: CryptoRepository(),
    );

    final both = await Future.wait([
      keys.keyFor('c1', 1),
      keys.keyFor('c1', 2),
    ]).timeout(const Duration(seconds: 2));

    expect(both, [null, null]);
  });
}
