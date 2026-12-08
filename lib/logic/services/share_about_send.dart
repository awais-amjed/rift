import 'dart:typed_data';

import 'package:rift_crypto/rift_crypto.dart';

import '../../data/classes/share_about.dart';
import 'share_about_seal.dart';

/// What a sharer's Rift puts on its share's connection as `about` (#24).
class ShareAboutSend {
  const ShareAboutSend._();

  /// [about] sealed for [shareIdentity] under the call's channel key, or
  /// null when nothing is to be said: the sharer turned it off ([show]),
  /// nothing is described yet, the share has no connection yet, or the call
  /// has no channel key ([key] null: a DM call, which has no voice list and
  /// keeps its own key).
  static Future<String?> sealFor(
    CryptoRepository crypto, {
    required bool show,
    required ShareAbout? about,
    required String? shareIdentity,
    required ({Uint8List key, int version})? key,
  }) async {
    if (!show || about == null || shareIdentity == null || key == null) {
      return null;
    }
    return ShareAboutSeal.seal(
      crypto,
      about: about,
      who: shareIdentity,
      channelKey: key.key,
      keyVersion: key.version,
    );
  }
}
