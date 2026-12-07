import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/chat_sound/playable_chat_sound.dart';

void main() {
  final ogg = Uint8List.fromList([...'OggS'.codeUnits, 0, 2, 0, 0]);
  final mp3 = Uint8List.fromList([...'ID3'.codeUnits, 4, 0, 0]);
  final wav = Uint8List.fromList('RIFF'.codeUnits);
  // A web voice message's first bytes: the EBML header's id.
  final webm = Uint8List.fromList([0x1a, 0x45, 0xdf, 0xa3, 0x9f, 0x42]);

  test('an Ogg sound is played as WAV where the system reads no Ogg', () async {
    int? asked;
    final made = await PlayableChatSound.of(
      ogg,
      'audio/ogg',
      decodes: true,
      toWav: (bytes, maxMs) async {
        asked = maxMs;
        return wav;
      },
    );
    expect(made?.bytes, wav);
    expect(made?.mime, 'audio/wav');
    expect(asked, PlayableChatSound.decodedMost.inMilliseconds);
  });

  test('a WebM sound, as the web records a voice message, too', () async {
    final made = await PlayableChatSound.of(
      webm,
      'audio/webm',
      decodes: true,
      toWav: (_, _) async => wav,
    );
    expect((made?.bytes, made?.mime), (wav, 'audio/wav'));
  });

  test('known by its bytes, whatever its type says', () async {
    final made = await PlayableChatSound.of(
      ogg,
      'application/octet-stream',
      decodes: true,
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
        decodes: true,
        toWav: never,
      );
      expect((other?.bytes, other?.mime), (mp3, 'audio/mpeg'));
      final read = await PlayableChatSound.of(
        ogg,
        'audio/ogg',
        decodes: false,
        toWav: never,
      );
      expect((read?.bytes, read?.mime), (ogg, 'audio/ogg'));
    },
  );

  test('nothing to play when it cannot be decoded', () async {
    final made = await PlayableChatSound.of(
      ogg,
      'audio/ogg',
      decodes: true,
      toWav: (_, _) async => throw Exception('Longer than 15 minutes'),
    );
    expect(made, isNull);
  });

  test('knows Ogg and WebM by their first bytes', () {
    expect(PlayableChatSound.isOgg(ogg), isTrue);
    expect(PlayableChatSound.isOgg(mp3), isFalse);
    expect(PlayableChatSound.isOgg(Uint8List.fromList([0x4f, 0x67])), isFalse);
    expect(PlayableChatSound.isWebm(webm), isTrue);
    expect(PlayableChatSound.isWebm(ogg), isFalse);
    expect(PlayableChatSound.isWebm(Uint8List.fromList([0x1a, 0x45])), isFalse);
  });

  test('a WebM sound Rift cannot decode goes to a system that reads WebM',
      () async {
    Future<Uint8List> refuses(Uint8List _, int _) async =>
        throw Exception('not Opus');
    final windows = await PlayableChatSound.of(
      webm,
      'audio/webm',
      decodes: true,
      systemWebm: true,
      toWav: refuses,
    );
    expect((windows?.bytes, windows?.mime), (webm, 'audio/webm'));
    final mac = await PlayableChatSound.of(
      webm,
      'audio/webm',
      decodes: true,
      systemWebm: false,
      toWav: refuses,
    );
    expect(mac, isNull);
    final oggRefused = await PlayableChatSound.of(
      ogg,
      'audio/ogg',
      decodes: true,
      systemWebm: true,
      toWav: refuses,
    );
    expect(oggRefused, isNull);
  });
}
