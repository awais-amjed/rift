import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/share_about.dart';
import 'package:rift/logic/services/share_about_seal.dart';
import 'package:rift/logic/services/share_about_send.dart';
import 'package:rift_crypto/rift_crypto.dart';

/// What a sharer's Rift puts on its share's connection (#24).
void main() {
  final crypto = CryptoRepository();
  final key = Uint8List.fromList(List.filled(32, 5));
  const about = ShareAbout(kind: ShareAboutKind.screen, sound: true);
  const who = 'u1~d1_screenshare';

  test('nothing is sent when Show what I share is off', () async {
    final text = await ShareAboutSend.sealFor(
      crypto,
      show: false,
      about: about,
      shareIdentity: who,
      key: (key: key, version: 2),
    );
    expect(text, isNull);
  });

  test('nothing is sent without a channel key (a DM call)', () async {
    final text = await ShareAboutSend.sealFor(
      crypto,
      show: true,
      about: about,
      shareIdentity: who,
      key: null,
    );
    expect(text, isNull);
  });

  test('nothing is sent with nothing described or no identity yet', () async {
    expect(
      await ShareAboutSend.sealFor(
        crypto,
        show: true,
        about: null,
        shareIdentity: who,
        key: (key: key, version: 2),
      ),
      isNull,
    );
    expect(
      await ShareAboutSend.sealFor(
        crypto,
        show: true,
        about: about,
        shareIdentity: null,
        key: (key: key, version: 2),
      ),
      isNull,
    );
  });

  test('on, it is sealed for the share under the current version', () async {
    final text = await ShareAboutSend.sealFor(
      crypto,
      show: true,
      about: about,
      shareIdentity: who,
      key: (key: key, version: 2),
    );
    expect(ShareAboutSeal.versionOf(text!), 2);
    final opened = await ShareAboutSeal.open(
      crypto,
      sealed: text,
      who: who,
      keyFor: (v) => v == 2 ? key : null,
    );
    expect(opened, about);
  });
}
