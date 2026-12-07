import 'dart:typed_data';

import '../../../src/rust/api/clips.dart';
import '../../helper_methods.dart';
import '../host_platform.dart';

/// How the Rust library is asked to make an Ogg or WebM sound a WAV file
/// ([chatSoundAsWav]), or a test's stand-in.
typedef SoundToWav = Future<Uint8List> Function(Uint8List bytes, int maxMs);

/// What a chat sound is played as. Windows and the Mac read no Ogg: Media
/// Foundation has no reader for it, and AVFoundation none either, so an Ogg
/// attachment played as silence on Windows and as an error on the Mac
/// (Dec 4 2026). AVFoundation reads no WebM either, which is what a voice
/// message recorded on the web is (`VoiceNoteRecorder`), so one played as an
/// error on the Mac (Dec 5 2026). There the Rust library decodes them
/// (`clips::sound_ogg`, which plays the soundboard's Ogg clips, and
/// `clips::sound_webm`) into a WAV file, in memory like the attachment, and
/// the player plays that.
abstract final class PlayableChatSound {
  /// The longest Ogg or WebM sound decoded for the player. Decoded whole, a
  /// minute of 48 kHz stereo takes 11 MB; a longer one is offered to save.
  static const Duration decodedMost = Duration(minutes: 15);

  /// [bytes] (of type [mime]) as the player can read them: unchanged but for
  /// Ogg and WebM where [decodes], made WAV by [toWav]. Null when that fails,
  /// but for a WebM sound where the system reads WebM itself ([systemWebm]),
  /// which then goes as it came: one in Vorbis or AAC, laced, or over the
  /// length decoded, which Rift's reader refuses.
  static Future<({Uint8List bytes, String mime})?> of(
    Uint8List bytes,
    String mime, {
    bool? decodes,
    bool? systemWebm,
    SoundToWav? toWav,
  }) async {
    if (!(decodes ?? HostPlatform.decodesChatSoundsInRust) ||
        !(isOgg(bytes) || isWebm(bytes))) {
      return (bytes: bytes, mime: mime);
    }
    try {
      final wav = await (toWav ?? _rust)(bytes, decodedMost.inMilliseconds);
      return (bytes: wav, mime: 'audio/wav');
    } catch (e) {
      HelperMethods.printDebug('Chat sound: not decoded – $e');
      if (isWebm(bytes) && (systemWebm ?? HostPlatform.playsUndecodedWebm)) {
        return (bytes: bytes, mime: mime);
      }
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

  /// Every WebM (and Matroska) file starts with its EBML header's id.
  static bool isWebm(Uint8List bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 0x1a &&
      bytes[1] == 0x45 &&
      bytes[2] == 0xdf &&
      bytes[3] == 0xa3;

  static Future<Uint8List> _rust(Uint8List bytes, int maxMs) =>
      chatSoundAsWav(bytes: bytes, maxMs: maxMs);
}
