import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/chat_sound/playable_chat_sound.dart';

void main() {
  final ogg = Uint8List.fromList([...'OggS'.codeUnits, 0, 2, 0, 0]);
  final mp3 = Uint8List.fromList([...'ID3'.codeUnits, 4, 0, 0]);
  final wav = Uint8List.fromList('RIFF'.codeUnits);

  test('an Ogg sound is played as WAV where the system reads no Ogg', () async {
    int? asked;
    final made = await PlayableChatSound.of(
      ogg,
      'audio/ogg',
      decodesOgg: true,
      toWav: (bytes, maxMs) async {
        asked = maxMs;
        return wav;
      },
    );
    expect(made?.bytes, wav);
    expect(made?.mime, 'audio/wav');
    expect(asked, PlayableChatSound.oggMost.inMilliseconds);
  });

  test('known by its bytes, whatever its type says', () async {
    final made = await PlayableChatSound.of(
      ogg,
      'application/octet-stream',
      decodesOgg: true,
      toWav: (_, _) async => wav,
    );
    expect(made?.mime, 'audio/wav');
  });

  test(
    'anything else, or any sound where Ogg is read, goes as it is',
    () async {
      Future<Uint8List> never(Uint8List _, int _) =>
          throw StateError('not asked');
      final other = await PlayableChatSound.of(
        mp3,
        'audio/mpeg',
        decodesOgg: true,
        toWav: never,
      );
      expect((other?.bytes, other?.mime), (mp3, 'audio/mpeg'));
      final read = await PlayableChatSound.of(
        ogg,
        'audio/ogg',
        decodesOgg: false,
        toWav: never,
      );
      expect((read?.bytes, read?.mime), (ogg, 'audio/ogg'));
    },
  );

  test('nothing to play when it cannot be decoded', () async {
    final made = await PlayableChatSound.of(
      ogg,
      'audio/ogg',
      decodesOgg: true,
      toWav: (_, _) async => throw Exception('Longer than 15 minutes'),
    );
    expect(made, isNull);
  });

  test('knows Ogg by its first bytes', () {
    expect(PlayableChatSound.isOgg(ogg), isTrue);
    expect(PlayableChatSound.isOgg(mp3), isFalse);
    expect(PlayableChatSound.isOgg(Uint8List.fromList([0x4f, 0x67])), isFalse);
  });
}
