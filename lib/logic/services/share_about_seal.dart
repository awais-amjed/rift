import 'dart:convert';
import 'dart:typed_data';

import 'package:rift_crypto/rift_crypto.dart';

import '../../data/classes/share_about.dart';
import '../../data/participant_identity.dart';
import 'voice_keys.dart';

/// Seals a [ShareAbout] for a call's channel, and opens one.
///
/// The text is `a1.<keyVersion>.<iv>.<ciphertext>` (base64url, no padding):
/// AES-256-GCM under [VoiceKeys.forShareAbout] of the channel key at that
/// version. It travels as a participant attribute, in the `here` broadcasts
/// and in `voice_roster`, where the server and LiveKit can store it and
/// read none of it; the members of the channel, who hold the key, can.
class ShareAboutSeal {
  const ShareAboutSeal._();

  static const _prefix = 'a1';

  /// The longest text written or read. An icon of 48 px is a few KB; this
  /// keeps a share's attribute and a broadcast small whatever arrives.
  static const maxLength = 12000;

  /// [about] sealed for the share whose connection is [who]; null if it
  /// would be longer than [maxLength].
  static Future<String?> seal(
    CryptoRepository crypto, {
    required ShareAbout about,
    required String who,
    required Uint8List channelKey,
    required int keyVersion,
  }) async {
    final key = await VoiceKeys.forShareAbout(
      crypto: crypto,
      channelKey: channelKey,
    );
    final plain = utf8.encode(jsonEncode(about.toJson(who)));
    final sealed = await crypto.encryptBytes(
      data: Uint8List.fromList(plain),
      key: key,
    );
    final text =
        '$_prefix.$keyVersion.${_encode(sealed.iv)}.${_encode(sealed.ciphertext)}';
    return text.length > maxLength ? null : text;
  }

  /// The key version [sealed] was sealed under, or null if it is not one.
  static int? versionOf(String sealed) {
    final parts = sealed.split('.');
    if (parts.length != 4 || parts[0] != _prefix) return null;
    final version = int.tryParse(parts[1]);
    return version == null || version < 0 ? null : version;
  }

  /// [sealed] opened with the channel key [keyFor] gives for its version, or
  /// null: no key, tampered, too long, another format, or sealed for a
  /// connection other than [who]. Never throws.
  static Future<ShareAbout?> open(
    CryptoRepository crypto, {
    required String sealed,
    required String who,
    required Uint8List? Function(int version) keyFor,
  }) => _open(
    crypto,
    sealed: sealed,
    keyFor: keyFor,
    sealedFor: (sealedWho) => sealedWho == who,
  );

  /// [sealed] opened as [open] does, but for whichever of [userId]'s
  /// connections it was sealed for: the voice list knows the person, not
  /// the connection, and a phone's or browser's share rides the person's
  /// own connection rather than a `_screenshare` one. Copying it onto
  /// anybody else's share still fails.
  static Future<ShareAbout?> openFor(
    CryptoRepository crypto, {
    required String sealed,
    required String userId,
    required Uint8List? Function(int version) keyFor,
  }) => _open(
    crypto,
    sealed: sealed,
    keyFor: keyFor,
    sealedFor: (sealedWho) => ParticipantIdentity.userIdOf(sealedWho) == userId,
  );

  static Future<ShareAbout?> _open(
    CryptoRepository crypto, {
    required String sealed,
    required Uint8List? Function(int version) keyFor,
    required bool Function(String who) sealedFor,
  }) async {
    if (sealed.length > maxLength) return null;
    final version = versionOf(sealed);
    if (version == null) return null;
    final channelKey = keyFor(version);
    if (channelKey == null) return null;
    try {
      final parts = sealed.split('.');
      final iv = _decode(parts[2]);
      final ciphertext = _decode(parts[3]);
      if (iv.length != 12 || ciphertext.isEmpty) return null;
      final key = await VoiceKeys.forShareAbout(
        crypto: crypto,
        channelKey: channelKey,
      );
      final plain = await crypto.decryptBytes(
        ciphertext: ciphertext,
        key: key,
        iv: iv,
      );
      final json = jsonDecode(utf8.decode(plain));
      if (json is! Map<String, dynamic>) return null;
      final who = json['who'];
      if (who is! String || !sealedFor(who)) return null;
      return ShareAbout.fromJson(json, who: who);
    } catch (_) {
      return null;
    }
  }

  static String _encode(Uint8List bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static Uint8List _decode(String text) =>
      base64Url.decode(base64Url.normalize(text));
}
