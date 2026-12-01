import 'dart:typed_data';

import '../host_platform.dart';
import 'audioplayers_chat_sound.dart';
import 'clip_chat_sound.dart';

/// A chat sound playing: a voice note or an attached sound file, for its
/// card ([AudioMessagePlayer]), which holds one and draws what it says.
///
/// Attachments never go to disk: they are decrypted message content. The
/// audio player plays the bytes from memory on Android, Windows and the web,
/// and from a memory-backed copy of the user's own on Linux
/// ([ChatAudioSource]). On the Mac it would write them to the temporary
/// folder, so there the chat video player plays them instead, from memory
/// ([ClipChatSound]; [HostPlatform.playsChatSoundAsClip]).
abstract class ChatSoundPlayer {
  factory ChatSoundPlayer() => HostPlatform.playsChatSoundAsClip
      ? ClipChatSound()
      : AudioplayersChatSound();

  /// Whether it plays now.
  Stream<bool> get playingChanges;

  /// How long the sound is, once known.
  Stream<Duration> get durationChanges;

  /// Where it is, as it plays.
  Stream<Duration> get positionChanges;

  /// It played to the end.
  Stream<void> get completions;

  /// Why it stopped, where it could not go on, in words for the card.
  Stream<String> get problems;

  /// Whether [start] has given it a sound: playing again is then [resume].
  bool get loaded;

  /// Plays [bytes], a sound of type [mime], from the start. False when it
  /// would not play.
  Future<bool> start(Uint8List bytes, String mime);

  Future<void> pause();

  /// Plays on from where it paused, or from the top once it ended.
  Future<void> resume();

  /// Stops it and lets the sound go.
  Future<void> dispose();
}
