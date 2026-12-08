import '../../data/classes/played_game.dart';
import '../../src/rust/api/screenshare/types.dart';

/// Which of the windows Rift lists is a game's, for the "Share game"
/// button (#26). Only where Rift lists windows itself: Windows and X11.
class GameWindow {
  const GameWindow._();

  /// One of [windows] that [game]'s processes own, or null if none is open
  /// yet. A game can own more than one, a launcher beside the game: the one
  /// titled like the game comes first, even minimised (alt-tabbing out of a
  /// full-screen game minimises it, and a minimised window is shared paused
  /// until it is opened); then one on screen.
  static CaptureSource? pick(List<CaptureSource> windows, PlayedGame game) {
    final owned = [
      for (final window in windows)
        if (window.audioSourcePid case final pid?
            when game.pids.contains(pid))
          window,
    ];
    final name = game.name.toLowerCase();
    final titled = owned.where((w) => w.title.toLowerCase().contains(name));
    bool onScreen(CaptureSource w) => !w.minimised;
    return titled.where(onScreen).firstOrNull ??
        titled.firstOrNull ??
        owned.where(onScreen).firstOrNull ??
        owned.firstOrNull;
  }
}
