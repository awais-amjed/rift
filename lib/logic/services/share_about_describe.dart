import 'dart:typed_data';

import '../../data/classes/share_about.dart';

/// An app as Rift can name it: its display name and its icon (PNG), either
/// of which may be missing.
typedef AppIdentity = ({String? name, Uint8List? icon});

/// A game running on this computer, as `RunningGameCubit` finds it (#23).
typedef GameNow = ({String key, String name, List<int> pids});

/// What a share on this computer shows, put the way it is told to the call
/// (#24).
class ShareAboutDescribe {
  const ShareAboutDescribe._();

  /// A whole screen is just that. A window is the game it belongs to when it
  /// is one of [games] — by process where the platform says which process
  /// owns it ([windowPid]: Windows and X11), or else by [localTitle] being
  /// the game's name (Wayland, where only the title is known for a game) —
  /// and otherwise the app it belongs to, or nothing at all.
  ///
  /// [localTitle] is only ever compared here: a window's title can name what
  /// is open in it, so it never goes into what is said.
  static ShareAbout of({
    required bool wholeScreen,
    int? windowPid,
    String? localTitle,
    AppIdentity? app,
    required List<GameNow> games,
    Uint8List? Function(String key)? gameIcon,
    required bool sound,
  }) {
    if (wholeScreen) {
      return ShareAbout(kind: ShareAboutKind.screen, sound: sound);
    }
    final game = _gameOf(games, windowPid, localTitle);
    if (game != null) {
      return ShareAbout(
        kind: ShareAboutKind.game,
        name: game.name,
        icon: gameIcon?.call(game.key),
        sound: sound,
      );
    }
    final name = app?.name?.trim();
    final named = name != null && name.isNotEmpty;
    return ShareAbout(
      kind: ShareAboutKind.window,
      name: named ? name : null,
      icon: named ? app?.icon : null,
      sound: sound,
    );
  }

  static GameNow? _gameOf(List<GameNow> games, int? pid, String? title) {
    if (pid != null) {
      for (final game in games) {
        if (game.pids.contains(pid)) return game;
      }
    }
    final said = _plain(title);
    if (said.isEmpty) return null;
    for (final game in games) {
      if (_plain(game.name) == said) return game;
    }
    return null;
  }

  /// [text] lower-cased with its runs of space made one.
  static String _plain(String? text) =>
      (text ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}
