import 'package:rift_crypto/rift_crypto.dart';

import '../../data/repositories/session_repository.dart';
import '../cubits/vault/vault_cubit.dart';
import '../helper_methods.dart';
import 'signed_game.dart';

/// Signs what we say about ourselves on one server, and checks what others
/// say about themselves there (`ClaimSignature`, `WIRE.md` §9).
///
/// Signs with our sign-in key for the server, the one our messages are
/// signed with, and dates a claim by the server's clock
/// ([SessionRepository.clocks]) so a device whose own clock is wrong is still
/// believed. One per server's context, shared by presence and the voice
/// broadcast.
class ClaimSigner {
  ClaimSigner({
    required this.serverId,
    required SessionRepository session,
    required VaultCubit vaultCubit,
    required CryptoRepository crypto,
  }) : _session = session,
       _vault = vaultCubit,
       _crypto = crypto;

  final String serverId;
  final SessionRepository _session;
  final VaultCubit _vault;
  final CryptoRepository _crypto;

  /// Now, in milliseconds, by the server's clock.
  int nowMs() => _session.clocks.nowMs(serverId);

  /// How long the first claim waits for the server to say what time it is.
  /// The roster read made as a server opens answers well inside it.
  static const clockWait = Duration(seconds: 5);

  /// Done once [nowMs] is the server's clock, or [clockWait] has passed. A
  /// claim is dated after this, never before: one signed by a device clock
  /// hours out would be refused for as long as it was kept.
  Future<void> ready() => _session.clocks.known(serverId, within: clockWait);

  /// [payload] signed, as base64, or null when there is no key to sign with
  /// (no vault yet, or the server is gone): the claim then goes unsigned.
  Future<String?> sign(String payload) async {
    final server = _session.serverById(serverId);
    if (server == null) return null;
    try {
      final identity = await _vault.getIdentityForHost(
        Uri.parse(server.supabaseUrl).host,
        serverId: serverId,
        version: server.keyVersion,
      );
      return await _crypto.signClaim(payload, identity.keyPair);
    } catch (e) {
      // Said unsigned, which anybody who has seen us sign will ignore.
      HelperMethods.printDebug('Claims: could not sign (${e.runtimeType})');
      return null;
    }
  }

  /// Checks somebody's claim against their key.
  ClaimVerify get verify => _crypto.verifyClaim;
}
