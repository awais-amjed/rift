import 'dart:typed_data';

import '../../../src/rust/api/clips.dart';
import '../../helper_methods.dart';
import '../host_platform.dart';

/// How the Rust library is asked to make an Ogg sound a WAV file
/// ([oggSoundAsWav]), or a test's stand-in.
typedef OggToWav = Future<Uint8List> Function(Uint8List bytes, int maxMs);

/// What a chat sound is played as. Windows and the Mac read no Ogg: Media
/// Foundation has no reader for it, and AVFoundation none either, so an Ogg
/// attachment played as silence on Windows and as an error on the Mac
/// (Dec 4 2026). There the Rust library decodes it (`clips::sound_ogg`,
/// which plays the soundboard's Ogg clips) into a WAV file, in memory like
/// the attachment, and the player plays that.
abstract final class PlayableChatSound {
  /// The longest Ogg sound decoded for the player. Decoded whole, a minute
  /// of 48 kHz stereo takes 11 MB; a longer one is offered to save.
  static const Duration oggMost = Duration(minutes: 15);

  /// [bytes] (of type [mime]) as the player can read them: unchanged but for
  /// Ogg where [decodesOgg], made WAV by [toWav]. Null when that fails.
  static Future<({Uint8List bytes, String mime})?> of(
    Uint8List bytes,
    String mime, {
    bool? decodesOgg,
    OggToWav? toWav,
  }) async {
    if (!(decodesOgg ?? HostPlatform.playsOggOnlyThroughRust) ||
        !isOgg(bytes)) {
      return (bytes: bytes, mime: mime);
    }
    try {
      final wav = await (toWav ?? _rust)(bytes, oggMost.inMilliseconds);
      return (bytes: wav, mime: 'audio/wav');
    } catch (e) {
      HelperMethods.printDebug('Chat sound: Ogg not decoded – $e');
      return null;
    }
  }

  /// Every Ogg page starts with this.
  static bool isOgg(Uint8List bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 0x4f && // O
      bytes[1] == 0x67 && // g
      bytes[2] == 0x67 && // g
      bytes[3] == 0x53; // S

  static Future<Uint8List> _rust(Uint8List bytes, int maxMs) =>
      oggSoundAsWav(bytes: bytes, maxMs: maxMs);
}
