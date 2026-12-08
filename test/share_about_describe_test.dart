import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/share_about.dart';
import 'package:rift/logic/services/share_about_describe.dart';

/// What a sharer's Rift says its share shows (#24): a screen, an app or a
/// game, and never the window's title.
void main() {
  final cs2Icon = Uint8List.fromList([1, 2, 3]);
  final chromeIcon = Uint8List.fromList([4, 5, 6]);
  const cs2 = (key: 'steam:730', name: 'Counter-Strike 2', pids: [4242, 4243]);
  Uint8List? iconOf(String key) => key == 'steam:730' ? cs2Icon : null;

  test('whole screen is screen with no name', () {
    final about = ShareAboutDescribe.of(
      wholeScreen: true,
      app: (name: 'Google Chrome', icon: chromeIcon),
      games: const [cs2],
      gameIcon: iconOf,
      sound: false,
    );
    expect(about, const ShareAbout(kind: ShareAboutKind.screen, sound: false));
  });

  test('window whose pid belongs to a running game is that game', () {
    final about = ShareAboutDescribe.of(
      wholeScreen: false,
      windowPid: 4243,
      localTitle: 'Counter-Strike 2',
      app: (name: 'cs2', icon: null),
      games: const [cs2],
      gameIcon: iconOf,
      sound: true,
    );
    expect(
      about,
      ShareAbout(
        kind: ShareAboutKind.game,
        name: 'Counter-Strike 2',
        icon: cs2Icon,
        sound: true,
      ),
    );
  });

  test('window with no pid whose title equals a game name is that game', () {
    final about = ShareAboutDescribe.of(
      wholeScreen: false,
      localTitle: '  counter-strike   2 ',
      games: const [cs2],
      gameIcon: iconOf,
      sound: false,
    );
    expect(about.kind, ShareAboutKind.game);
    expect(about.name, 'Counter-Strike 2');
  });

  test('a title that only contains a game name is not that game', () {
    final about = ShareAboutDescribe.of(
      wholeScreen: false,
      localTitle: 'Counter-Strike 2 guide – YouTube',
      games: const [cs2],
      gameIcon: iconOf,
      sound: false,
    );
    expect(about.kind, ShareAboutKind.window);
  });

  test('window that matches no game is window with the app name', () {
    final about = ShareAboutDescribe.of(
      wholeScreen: false,
      windowPid: 99,
      localTitle: 'Inbox – Google Chrome',
      app: (name: 'Google Chrome', icon: chromeIcon),
      games: const [cs2],
      gameIcon: iconOf,
      sound: false,
    );
    expect(
      about,
      ShareAbout(
        kind: ShareAboutKind.window,
        name: 'Google Chrome',
        icon: chromeIcon,
        sound: false,
      ),
    );
  });

  test('window with no app identity is window with no name', () {
    final about = ShareAboutDescribe.of(
      wholeScreen: false,
      windowPid: 7,
      localTitle: 'passwords.txt – Notepad',
      games: const [cs2],
      gameIcon: iconOf,
      sound: false,
    );
    expect(about.kind, ShareAboutKind.window);
    expect(about.name, isNull);
    expect(about.icon, isNull);
    expect(about.toJson('x').toString().contains('passwords'), isFalse);
  });

  test('an app name that is blank counts as none', () {
    final about = ShareAboutDescribe.of(
      wholeScreen: false,
      app: (name: '  ', icon: null),
      games: const [],
      sound: false,
    );
    expect(about.name, isNull);
  });

  test('sound is carried as given', () {
    for (final sound in [true, false]) {
      final about = ShareAboutDescribe.of(
        wholeScreen: true,
        games: const [],
        sound: sound,
      );
      expect(about.sound, sound);
    }
  });
}
