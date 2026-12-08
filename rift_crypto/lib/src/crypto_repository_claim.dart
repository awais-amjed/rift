part of 'crypto_repository.dart';

/// Signed claims (`ClaimSignature`, `WIRE.md` §9): a game or a voice place
/// a member says about themselves, signed with their server sign-in key.
mixin _ClaimCryptoMixin {
  // ──────────────────────────────────────────────────────────
  // Claims — what a member says about themselves
  // ──────────────────────────────────────────────────────────

  /// [payload] signed with [keyPair], as base64.
  Future<String> signClaim(String payload, SimpleKeyPair keyPair) async {
    final signature = await Ed25519().sign(
      utf8.encode(payload),
      keyPair: keyPair,
    );
    return CryptoRepository.toBase64(Uint8List.fromList(signature.bytes));
  }

  /// Whether [signature] over [payload] is [publicKey]'s, both base64.
  ///
  /// False rather than a throw for anything malformed: a member writes their
  /// own key and their own entries, so a bad one is somebody's input, and the
  /// answer to it is the same as to a forgery — it is not shown.
  Future<bool> verifyClaim({
    required String payload,
    required String signature,
    required String publicKey,
  }) async {
    try {
      return await _verifyEd25519(
        message: utf8.encode(payload),
        signature: CryptoRepository.fromBase64(signature),
        publicKey: CryptoRepository.fromBase64(publicKey),
      );
    } catch (_) {
      return false;
    }
  }
}
