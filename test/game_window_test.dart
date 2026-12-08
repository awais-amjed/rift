import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/played_game.dart';
import 'package:rift/logic/services/game_window.dart';
import 'package:rift/src/rust/api/screenshare/types.dart';

/// Which window the "Share game" button shares (#26): one the game's own
/// processes own, the game's rather than its launcher's.
void main() {
  const game = PlayedGame(
    key: 'steam:730',
    name: 'Counter-Strike 2',
    pids: [40, 41],
  );

  CaptureSource window(
    int index,
    String title, {
    int? pid,
    bool minimised = false,
  }) => CaptureSource(
    index: index,
    title: title,
    audioSourcePid: pid,
    appId: '',
    minimised: minimised,
    shared: false,
  );

  test('picks the window a game process owns', () {
    final picked = GameWindow.pick([
      window(0, 'Notes', pid: 7),
      window(1, 'Some game', pid: 41),
    ], game);
    expect(picked?.index, 1);
  });

  test('null when no window is the game\'s', () {
    expect(GameWindow.pick([window(0, 'Notes', pid: 7)], game), isNull);
    expect(GameWindow.pick(const [], game), isNull);
  });

  test('a window with no process is never the game\'s', () {
    expect(GameWindow.pick([window(0, 'Counter-Strike 2')], game), isNull);
  });

  test('prefers the one titled like the game over a launcher', () {
    final picked = GameWindow.pick([
      window(0, 'Launcher', pid: 40),
      window(1, 'counter-strike 2 - Vulkan', pid: 41),
    ], game);
    expect(picked?.index, 1);
  });

  test('among windows not titled like it, prefers one on screen', () {
    final picked = GameWindow.pick([
      window(0, 'Updater', pid: 40, minimised: true),
      window(1, 'Launcher', pid: 41),
    ], game);
    expect(picked?.index, 1);
  });

  test('a minimised one when that is all there is', () {
    final picked = GameWindow.pick([
      window(3, 'Launcher', pid: 40, minimised: true),
    ], game);
    expect(picked?.index, 3);
  });

  test('a minimised game beats a launcher on screen', () {
    // Alt-tabbing out of a full-screen game minimises it on Windows; a
    // minimised window is shared paused and starts when opened.
    final picked = GameWindow.pick([
      window(0, 'Launcher', pid: 40),
      window(1, 'Counter-Strike 2', pid: 41, minimised: true),
    ], game);
    expect(picked?.index, 1);
  });
}
