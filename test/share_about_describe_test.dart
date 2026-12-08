import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/screen_share_settings.dart';
import 'package:rift/data/classes/share_about.dart';
import 'package:rift/data/classes/shared_window.dart';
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

  group('the window picked', () {
    const saved = ScreenShareSettings(
      captureFullScreen: false,
      selectedVideoSourceAppId: 'firefox',
      selectedVideoSourcePid: 42,
      selectedVideoSourceTitle: 'Inbox',
    );

    test('is the one Rift listed, where Rift lists them', () {
      final picked = ShareAboutDescribe.pickedWindow(
        settings: saved,
        picksInApp: true,
      );
      expect(picked, (appId: 'firefox', pid: 42, title: 'Inbox'));
    });

    test('is what the desktop said, where it said', () {
      final picked = ShareAboutDescribe.pickedWindow(
        settings: saved,
        window: const SharedWindow(appId: 'org.gnome.Calculator', title: 'C'),
        picksInApp: false,
      );
      expect(picked, (appId: 'org.gnome.Calculator', pid: null, title: 'C'));
    });

    test('is unknown where the system picked and said nothing, whatever an '
        'earlier pick left in settings', () {
      // A profile last used under X11 kept Firefox; under Wayland a window
      // share without sound goes through the system's picker, and the
      // channel was told "Firefox" whatever was picked (review, Dec 8 2026).
      final picked = ShareAboutDescribe.pickedWindow(
        settings: saved,
        picksInApp: false,
      );
      expect(picked, (appId: '', pid: null, title: null));
    });
  });

  group('a browser\'s share', () {
    // The browser's own picker chooses, and the track says what was picked;
    // every browser share was told as "Entire Screen" (review, Dec 8 2026).
    test('is what the browser says it picked', () {
      expect(ShareAboutDescribe.ofBrowser('monitor').kind, ShareAboutKind.screen);
      expect(ShareAboutDescribe.ofBrowser('window').kind, ShareAboutKind.window);
      expect(ShareAboutDescribe.ofBrowser('browser').kind, ShareAboutKind.tab);
    });

    test('names nothing, and says a tab is one', () {
      final tab = ShareAboutDescribe.ofBrowser('browser');
      expect(tab.name, isNull);
      expect(tab.words, 'A browser tab');
    });

    test('a tab reads back as one, and as a window in an older app', () {
      expect(ShareAboutKind.fromString('tab'), ShareAboutKind.tab);
      expect(ShareAboutKind.tab.toJson(), 'tab');
    });

    test('is a window when the browser does not say', () {
      expect(ShareAboutDescribe.ofBrowser(null).kind, ShareAboutKind.window);
      expect(ShareAboutDescribe.ofBrowser('').kind, ShareAboutKind.window);
    });

    test('carries its sound', () {
      expect(ShareAboutDescribe.ofBrowser('monitor', sound: true).sound, isTrue);
      expect(ShareAboutDescribe.ofBrowser('monitor').sound, isFalse);
    });
  });
}
