import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/chat_clip/chat_clip.dart';
import 'package:rift/logic/services/chat_sound/clip_chat_sound.dart';
import 'package:rift/src/rust/api/clips.dart';

/// A clip that does what it is told and says what the test makes it say.
class _FakeClip implements ChatClip {
  final events_ = StreamController<ClipEvent>();
  final List<String> calls = [];
  Duration? position;
  Duration? length;
  bool plays = true;
  bool closed = false;

  void say(ClipEventKind kind, [String reason = '']) => events_.add(
    ClipEvent(
      texture: BigInt.one,
      kind: kind,
      width: 0,
      height: 0,
      reason: reason,
    ),
  );

  @override
  Stream<ClipEvent> get events => events_.stream;
  @override
  ValueListenable<bool>? get waiting => null;
  @override
  Widget picture() => const SizedBox();
  @override
  Future<ByteData?> frame(int side) async => null;
  @override
  Future<bool> play() async {
    calls.add('play');
    return plays;
  }

  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> seek(Duration to) async =>
      calls.add('seek ${to.inMilliseconds}');
  @override
  Future<void> setVolume(double volume) async {}
  @override
  ({Duration? position, Duration? length}) time() =>
      (position: position, length: length);
  @override
  Future<void> close() async {
    closed = true;
    await events_.close();
  }
}

void main() {
  late _FakeClip clip;
  late List<String> opened;
  late ClipChatSound sound;

  setUp(() {
    clip = _FakeClip();
    opened = [];
    sound = ClipChatSound(
      open: (file, type) async {
        opened.add('${file.length} bytes of $type');
        return (clip: clip, error: null);
      },
      every: const Duration(milliseconds: 5),
    );
  });

  test('starts the sound from memory and plays it', () async {
    final playing = <bool>[];
    sound.playingChanges.listen(playing.add);
    expect(await sound.start(Uint8List(10), 'audio/mp4'), isTrue);
    expect(opened, ['10 bytes of audio/mp4']);
    expect(clip.calls, ['play']);
    expect(sound.loaded, isTrue);
    await pumpEventQueue();
    expect(playing, [true]);
    await sound.dispose();
  });

  test('says where it is and how long it is while playing', () async {
    final positions = <Duration>[];
    final lengths = <Duration>[];
    sound.positionChanges.listen(positions.add);
    sound.durationChanges.listen(lengths.add);
    clip
      ..position = const Duration(seconds: 1)
      ..length = const Duration(seconds: 4);
    await sound.start(Uint8List(10), 'audio/mp4');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(positions, contains(const Duration(seconds: 1)));
    expect(lengths, contains(const Duration(seconds: 4)));
    await sound.dispose();
  });

  test('the end stops it, and playing again starts from the top', () async {
    final playing = <bool>[];
    var completed = 0;
    sound.playingChanges.listen(playing.add);
    sound.completions.listen((_) => completed++);
    await sound.start(Uint8List(10), 'audio/mp4');
    clip.say(ClipEventKind.ended);
    await pumpEventQueue();
    expect(completed, 1);
    expect(playing.last, isFalse);
    await sound.resume();
    await pumpEventQueue();
    expect(clip.calls, ['play', 'pause', 'seek 0', 'play']);
    expect(playing.last, isTrue);
    await sound.dispose();
  });

  test('a format the Mac cannot read is said, and it stops', () async {
    final problems = <String>[];
    final playing = <bool>[];
    sound.problems.listen(problems.add);
    sound.playingChanges.listen(playing.add);
    await sound.start(Uint8List(10), 'audio/ogg');
    clip.say(ClipEventKind.cannotDecode, 'no reader');
    await pumpEventQueue();
    expect(problems, hasLength(1));
    expect(playing.last, isFalse);
    await sound.dispose();
  });

  test('a clip that would not open plays nothing', () async {
    final refused = ClipChatSound(
      open: (file, type) async => (clip: null, error: 'no'),
    );
    expect(await refused.start(Uint8List(10), 'audio/mp4'), isFalse);
    expect(refused.loaded, isFalse);
    await refused.dispose();
  });

  test('a clip that opens after the card went is closed at once', () async {
    final opening = Completer<({ChatClip? clip, String? error})>();
    final late = ClipChatSound(open: (file, type) => opening.future);
    final started = late.start(Uint8List(10), 'audio/mp4');
    await late.dispose();
    opening.complete((clip: clip, error: null));
    expect(await started, isFalse);
    expect(clip.closed, isTrue);
    expect(clip.calls, isEmpty);
  });

  test('letting it go closes the clip', () async {
    await sound.start(Uint8List(10), 'audio/mp4');
    await sound.dispose();
    expect(clip.closed, isTrue);
  });

  test('paused, it says so and the clip pauses', () async {
    final playing = <bool>[];
    sound.playingChanges.listen(playing.add);
    await sound.start(Uint8List(10), 'audio/mp4');
    await sound.pause();
    await pumpEventQueue();
    expect(clip.calls, ['play', 'pause']);
    expect(playing, [true, false]);
    await sound.dispose();
  });

  test('a second start while the first opens opens nothing more', () async {
    final opening = Completer<({ChatClip? clip, String? error})>();
    var opens = 0;
    final slow = ClipChatSound(
      open: (file, type) {
        opens++;
        return opening.future;
      },
    );
    final first = slow.start(Uint8List(10), 'audio/mp4');
    await pumpEventQueue();
    expect(await slow.start(Uint8List(10), 'audio/mp4'), isFalse);
    opening.complete((clip: clip, error: null));
    expect(await first, isTrue);
    expect(opens, 1);
    await slow.dispose();
    expect(clip.closed, isTrue);
  });

  test('after a failure the clip is closed, and a press opens it again',
      () async {
    final problems = <String>[];
    sound.problems.listen(problems.add);
    await sound.start(Uint8List(10), 'audio/mp4');
    clip.say(ClipEventKind.failed, 'gone');
    await pumpEventQueue();
    expect(problems, ['This sound could not be played.']);
    expect(clip.closed, isTrue);
    expect(sound.loaded, isFalse);
    clip = _FakeClip();
    expect(await sound.start(Uint8List(10), 'audio/mp4'), isTrue);
    expect(opened, hasLength(2));
    await sound.dispose();
  });
}
