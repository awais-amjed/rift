import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/share_about.dart';
import 'package:rift/logic/services/share_about_seal.dart';
import 'package:rift/logic/services/voice_keys.dart';
import 'package:rift_crypto/rift_crypto.dart';

Uint8List keyOf(int fill) => Uint8List.fromList(List.filled(32, fill));

/// What a share says it shows, sealed under the channel's key and bound to
/// the share's identity (CALLS.md, *What a share says it shows*).
void main() {
  final crypto = CryptoRepository();
  const who = 'user-1~dev_screenshare';
  final game = ShareAbout(
    kind: ShareAboutKind.game,
    name: 'Counter-Strike 2',
    icon: Uint8List.fromList(List.generate(300, (i) => i % 256)),
    sound: true,
  );

  Future<String> sealed(ShareAbout about, {int version = 3, int fill = 7}) async =>
      (await ShareAboutSeal.seal(
        crypto,
        about: about,
        who: who,
        channelKey: keyOf(fill),
        keyVersion: version,
      ))!;

  test('seal then open returns the same ShareAbout', () async {
    final text = await sealed(game);
    final opened = await ShareAboutSeal.open(
      crypto,
      sealed: text,
      who: who,
      keyFor: (v) => v == 3 ? keyOf(7) : null,
    );
    expect(opened, game);
  });

  test('a screen with no name and no sound survives the trip', () async {
    const screen = ShareAbout(kind: ShareAboutKind.screen, sound: false);
    final opened = await ShareAboutSeal.open(
      crypto,
      sealed: await sealed(screen),
      who: who,
      keyFor: (_) => keyOf(7),
    );
    expect(opened, screen);
  });

  test('open with a who that differs returns null', () async {
    final opened = await ShareAboutSeal.open(
      crypto,
      sealed: await sealed(game),
      who: 'user-2~dev_screenshare',
      keyFor: (_) => keyOf(7),
    );
    expect(opened, isNull);
  });

  test('open of a flipped ciphertext byte returns null', () async {
    final text = await sealed(game);
    final parts = text.split('.');
    final bytes = base64Url.decode(base64Url.normalize(parts[3]));
    bytes[5] ^= 1;
    parts[3] = base64Url.encode(bytes).replaceAll('=', '');
    final opened = await ShareAboutSeal.open(
      crypto,
      sealed: parts.join('.'),
      who: who,
      keyFor: (_) => keyOf(7),
    );
    expect(opened, isNull);
  });

  test('open with keyFor returning null returns null', () async {
    final opened = await ShareAboutSeal.open(
      crypto,
      sealed: await sealed(game),
      who: who,
      keyFor: (_) => null,
    );
    expect(opened, isNull);
  });

  test('open of a string over maxLength returns null', () async {
    final opened = await ShareAboutSeal.open(
      crypto,
      sealed: 'a1.3.${'A' * ShareAboutSeal.maxLength}',
      who: who,
      keyFor: (_) => keyOf(7),
    );
    expect(opened, isNull);
  });

  test('open of prefix a2 returns null', () async {
    final text = await sealed(game);
    final opened = await ShareAboutSeal.open(
      crypto,
      sealed: 'a2${text.substring(2)}',
      who: who,
      keyFor: (_) => keyOf(7),
    );
    expect(opened, isNull);
  });

  test('open of garbage returns null and does not throw', () async {
    for (final junk in ['', 'a1', 'a1.x.y.z', 'a1.3.!!.??', 'a1.3..']) {
      final opened = await ShareAboutSeal.open(
        crypto,
        sealed: junk,
        who: who,
        keyFor: (_) => keyOf(7),
      );
      expect(opened, isNull, reason: junk);
    }
  });

  test('versionOf reads the key version', () async {
    expect(ShareAboutSeal.versionOf(await sealed(game, version: 12)), 12);
    expect(ShareAboutSeal.versionOf('nonsense'), isNull);
  });

  test('opens with an older version while a newer exists', () async {
    final text = await sealed(game, version: 3, fill: 3);
    final opened = await ShareAboutSeal.open(
      crypto,
      sealed: text,
      who: who,
      keyFor: (v) => switch (v) {
        3 => keyOf(3),
        4 => keyOf(4),
        _ => null,
      },
    );
    expect(opened, game);
  });

  test('seal returns null when the icon pushes it over maxLength', () async {
    final huge = ShareAbout(
      kind: ShareAboutKind.window,
      name: 'Big',
      icon: Uint8List(ShareAboutSeal.maxLength),
      sound: false,
    );
    final text = await ShareAboutSeal.seal(
      crypto,
      about: huge,
      who: who,
      channelKey: keyOf(7),
      keyVersion: 1,
    );
    expect(text, isNull);
  });

  test('forShareAbout differs from the channel key and from forBot', () async {
    final channelKey = keyOf(9);
    final about = await VoiceKeys.forShareAbout(
      crypto: crypto,
      channelKey: channelKey,
    );
    final bot = await VoiceKeys.forBot(
      crypto: crypto,
      channelKey: channelKey,
      botId: 'share-about',
    );
    expect(about, isNot(channelKey));
    expect(about, isNot(bot));
    expect(about.length, 32);
  });

  test('the sealed text never holds the name in the clear', () async {
    final text = await sealed(game);
    expect(text.contains('Counter'), isFalse);
    expect(text.startsWith('a1.3.'), isTrue);
  });
}
