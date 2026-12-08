import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/share_about.dart';
import 'package:rift/logic/cubits/share_about/share_about_cubit.dart';
import 'package:rift/logic/services/share_about_seal.dart';
import 'package:rift_crypto/rift_crypto.dart';

Uint8List keyOf(int fill) => Uint8List.fromList(List.filled(32, fill));

/// Other members' shares, opened with the channel's key and kept by user
/// (CALLS.md, *What a share says it shows*).
void main() {
  final crypto = CryptoRepository();
  const chrome = ShareAbout(
    kind: ShareAboutKind.window,
    name: 'Google Chrome',
    sound: false,
  );

  Future<String> sealed(
    ShareAbout about, {
    String who = 'user-1~dev_screenshare',
    int version = 3,
  }) async => (await ShareAboutSeal.seal(
    crypto,
    about: about,
    who: who,
    channelKey: keyOf(7),
    keyVersion: version,
  ))!;

  /// Keys by `channelId:version`, and every ask, in order.
  final keys = <String, Uint8List>{};
  final asked = <String>[];
  late ShareAboutCubit cubit;

  setUp(() {
    keys
      ..clear()
      ..['chan-1:3'] = keyOf(7);
    asked.clear();
    cubit = ShareAboutCubit(
      crypto: crypto,
      keyFor: (channelId, version) async {
        asked.add('$channelId:$version');
        return keys['$channelId:$version'];
      },
    );
  });

  tearDown(() => cubit.close());

  test('opens and emits by user', () async {
    await cubit.offer(
      channelId: 'chan-1',
      userId: 'user-1',
      sealed: await sealed(chrome),
    );
    expect(cubit.state.byUser, {'user-1': chrome});
  });

  test('a missing version leaves the user out and opens once the version '
      'arrives', () async {
    final text = await sealed(chrome, version: 4);
    await cubit.offer(channelId: 'chan-1', userId: 'user-1', sealed: text);
    expect(cubit.state.byUser, isEmpty);

    keys['chan-1:4'] = keyOf(7);
    await cubit.retryMissed();
    expect(cubit.state.byUser, {'user-1': chrome});
  });

  test('a key read that fails is tried again like a missing one', () async {
    final failing = ShareAboutCubit(
      crypto: crypto,
      keyFor: (channelId, version) async {
        asked.add('$channelId:$version');
        if (asked.length == 1) throw StateError('offline');
        return keys['$channelId:$version'];
      },
    );
    addTearDown(failing.close);
    final text = await sealed(chrome);

    await failing.offer(channelId: 'chan-1', userId: 'user-1', sealed: text);
    expect(failing.state.byUser, isEmpty);

    await failing.retryMissed();
    expect(failing.state.byUser, {'user-1': chrome});
  });

  test('a mismatched who is never emitted', () async {
    // Sealed for user-2's share, then put on user-1's.
    final copied = await sealed(chrome, who: 'user-2~dev_screenshare');
    await cubit.offer(channelId: 'chan-1', userId: 'user-1', sealed: copied);
    expect(cubit.state.byUser, isEmpty);
  });

  test(
    "a phone or browser share, on the person's own connection, opens",
    () async {
      final text = await sealed(chrome, who: 'user-1~phone');
      await cubit.offer(channelId: 'chan-1', userId: 'user-1', sealed: text);
      expect(cubit.state.byUser, {'user-1': chrome});
    },
  );

  test('forget removes', () async {
    await cubit.offer(
      channelId: 'chan-1',
      userId: 'user-1',
      sealed: await sealed(chrome),
    );
    cubit.forget('user-1');
    expect(cubit.state.byUser, isEmpty);
  });

  test('the same sealed string is opened once', () async {
    final text = await sealed(chrome);
    await cubit.offer(channelId: 'chan-1', userId: 'user-1', sealed: text);
    await cubit.offer(channelId: 'chan-1', userId: 'user-1', sealed: text);
    expect(asked, ['chan-1:3']);
  });

  test('a new string replaces the old, and one that will not open clears '
      'it', () async {
    await cubit.offer(
      channelId: 'chan-1',
      userId: 'user-1',
      sealed: await sealed(chrome),
    );
    await cubit.offer(channelId: 'chan-1', userId: 'user-1', sealed: 'junk');
    expect(cubit.state.byUser, isEmpty);
  });

  test("the call's text wins over the voice list's, and a user gone from "
      'both is forgotten', () async {
    const game = ShareAbout(
      kind: ShareAboutKind.game,
      name: 'Counter-Strike 2',
      sound: true,
    );
    final fromList = await sealed(chrome);
    final fromCall = await sealed(game);
    await cubit.fromList({'user-1': (channelId: 'chan-1', sealed: fromList)});
    expect(cubit.state.byUser, {'user-1': chrome});

    await cubit.fromCall({'user-1': (channelId: 'chan-1', sealed: fromCall)});
    expect(cubit.state.byUser, {'user-1': game});

    await cubit.fromCall(const {});
    await cubit.fromList(const {});
    expect(cubit.state.byUser, isEmpty);
  });

  test('the call saying a person shares nothing keeps the list\'s text out, '
      'and opens nothing', () async {
    await cubit.fromCall({'user-1': (channelId: 'chan-1', sealed: '')});
    await cubit.fromList({
      'user-1': (channelId: 'chan-1', sealed: await sealed(chrome)),
    });
    expect(cubit.state.byUser, isEmpty);
    expect(asked, isEmpty);
  });
}
