import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';

import '../chat_audio_source.dart';
import 'chat_sound_player.dart';
import 'playable_chat_sound.dart';

/// A chat sound played by the audio player, from memory or the copy
/// [ChatAudioSource] makes: every platform but the Mac.
class AudioplayersChatSound implements ChatSoundPlayer {
  final AudioPlayer _player = AudioPlayer();
  ChatAudioSource? _source;
  bool _disposed = false;

  @override
  Stream<bool> get playingChanges =>
      _player.onPlayerStateChanged.map((state) => state == PlayerState.playing);

  @override
  Stream<Duration> get durationChanges => _player.onDurationChanged;

  @override
  Stream<Duration> get positionChanges => _player.onPositionChanged;

  @override
  Stream<void> get completions => _player.onPlayerComplete;

  /// Its failures surface where they always have, from [start].
  @override
  Stream<String> get problems => const Stream.empty();

  @override
  bool get loaded => _source != null;

  @override
  Future<bool> start(Uint8List bytes, String mime) async {
    final playable = await PlayableChatSound.of(bytes, mime);
    if (playable == null || _disposed) return false;
    final source = await ChatAudioSource.of(playable.bytes, playable.mime);
    if (_disposed) {
      await source.release();
      return false;
    }
    _source = source;
    await _player.play(source.source);
    return true;
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> dispose() async {
    _disposed = true;
    final source = _source;
    await _player.dispose().whenComplete(() => source?.release());
  }
}
