import 'dart:async';
import 'dart:typed_data';

import '../../../data/repositories/blob/blob_reader.dart';
import '../../../src/rust/api/clips.dart';
import '../chat_clip/chat_clip.dart';
import 'chat_sound_player.dart';
import 'playable_chat_sound.dart';

/// How a [ClipChatSound] opens its clip: [ChatClip.open] but in tests.
typedef ChatSoundOpener =
    Future<({ChatClip? clip, String? error})> Function(
      BlobReader file,
      String type,
    );

/// A chat sound played by the chat video player ([ChatClip], AVFoundation on
/// the Mac), which reads it from memory: the audio player would write it to
/// the temporary folder there. The clip has no picture, and no clock of its
/// own to send, so where it is is read while it plays, as the video card does.
class ClipChatSound implements ChatSoundPlayer {
  ClipChatSound({
    ChatSoundOpener? open,
    this.every = const Duration(milliseconds: 250),
  }) : _open = open ?? _openClip;

  final ChatSoundOpener _open;

  /// How often where it is is read while it plays.
  final Duration every;

  final _playing = StreamController<bool>.broadcast();
  final _durations = StreamController<Duration>.broadcast();
  final _positions = StreamController<Duration>.broadcast();
  final _completions = StreamController<void>.broadcast();
  final _problems = StreamController<String>.broadcast();

  ChatClip? _clip;
  StreamSubscription<ClipEvent>? _events;
  Timer? _ticker;
  bool _ended = false;
  bool _disposed = false;

  /// Whether a [start] is under way. A second one while the first decodes
  /// opened a second clip that nothing held, which played to its end and
  /// kept its texture and thread for the life of the app.
  bool _starting = false;

  static Future<({ChatClip? clip, String? error})> _openClip(
    BlobReader file,
    String type,
  ) => ChatClip.open(file, type: type);

  @override
  Stream<bool> get playingChanges => _playing.stream;

  @override
  Stream<Duration> get durationChanges => _durations.stream;

  @override
  Stream<Duration> get positionChanges => _positions.stream;

  @override
  Stream<void> get completions => _completions.stream;

  @override
  Stream<String> get problems => _problems.stream;

  @override
  bool get loaded => _clip != null;

  @override
  Future<bool> start(Uint8List bytes, String mime) async {
    if (_starting) return false;
    _starting = true;
    try {
      // One clip at a time: one already open is let go first.
      await _drop();
      final playable = await PlayableChatSound.of(bytes, mime);
      if (playable == null) return false;
      final opened = await _open(
        MemoryBlobReader(playable.bytes),
        playable.mime,
      );
      final clip = opened.clip;
      if (clip == null) return false;
      if (_disposed) {
        // Heard out, or closing it waits for a listener to its events that
        // never comes, and its texture is never let go.
        unawaited(clip.events.drain<void>());
        await clip.close();
        return false;
      }
      _clip = clip;
      _events = clip.events.listen(_heard);
      return await _play(clip);
    } finally {
      _starting = false;
    }
  }

  /// Closes the open clip, so the next press opens it again. After a
  /// failure a press otherwise resumed a dead player: the card showed it
  /// playing, with no sound and nothing said.
  Future<void> _drop() async {
    final clip = _clip;
    _clip = null;
    _ended = false;
    final cancelled = _events?.cancel();
    _events = null;
    await cancelled;
    await clip?.close();
  }

  @override
  Future<void> pause() async {
    final clip = _clip;
    if (clip == null) return;
    await clip.pause();
    _setPlaying(false);
  }

  @override
  Future<void> resume() async {
    final clip = _clip;
    if (clip == null) return;
    if (_ended) {
      await clip.seek(Duration.zero);
      _ended = false;
    }
    await _play(clip);
  }

  Future<bool> _play(ChatClip clip) async {
    final played = await clip.play();
    _setPlaying(played);
    return played;
  }

  void _heard(ClipEvent event) {
    if (_disposed) return;
    switch (event.kind) {
      case ClipEventKind.pictureSize:
        break;
      case ClipEventKind.ended:
        // Paused at the end, so a play from there starts from the top.
        unawaited(_clip?.pause());
        _ended = true;
        _setPlaying(false);
        _completions.add(null);
      case ClipEventKind.cannotDecode:
        _setPlaying(false);
        unawaited(_drop());
        _problems.add(
          "This sound's format doesn't play on this computer. "
          'Save it to listen to it.',
        );
      case ClipEventKind.failed:
        _setPlaying(false);
        unawaited(_drop());
        _problems.add('This sound could not be played.');
    }
  }

  void _setPlaying(bool now) {
    if (_disposed) return;
    _playing.add(now);
    _ticker?.cancel();
    _ticker = now ? Timer.periodic(every, (_) => _read()) : null;
  }

  void _read() {
    final time = _clip?.time();
    if (time == null || _disposed) return;
    if (time.position case final position?) _positions.add(position);
    if (time.length case final length? when length > Duration.zero) {
      _durations.add(length);
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _ticker?.cancel();
    await _drop();
    await _playing.close();
    await _durations.close();
    await _positions.close();
    await _completions.close();
    await _problems.close();
  }
}
