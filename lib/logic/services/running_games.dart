import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/classes/played_game.dart';
import '../../src/rust/api/games.dart' as rust;
import '../helper_methods.dart';

/// The games running on this computer, read from Rust (`rust/src/games`):
/// only which programs run, nothing sent anywhere. Desktop only.
class RunningGames {
  const RunningGames._();

  static bool get supported =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// The games running now, the most recently started first; empty where
  /// there is no way to tell, or if reading fails.
  static Future<List<PlayedGame>> scan() async {
    if (!supported) return const [];
    try {
      final games = await rust.runningGames();
      return [
        for (final game in games)
          PlayedGame(key: game.key, name: game.name, pids: game.pids.toList()),
      ];
    } catch (e) {
      HelperMethods.printDebug('RunningGames: scan – $e');
      return const [];
    }
  }

  /// The icon of a game [scan] found, PNG or JPEG; null if it has none.
  static Future<Uint8List?> icon(String key) async {
    if (!supported) return null;
    try {
      return await rust.runningGameIcon(key: key);
    } catch (e) {
      HelperMethods.printDebug('RunningGames: icon – $e');
      return null;
    }
  }

  /// Lets go of what the scans kept, once nothing scans: on Windows a handle
  /// to every process that ran at the last one.
  static Future<void> forget() async {
    if (!supported) return;
    try {
      await rust.forgetRunningGames();
    } catch (e) {
      HelperMethods.printDebug('RunningGames: forget – $e');
    }
  }

  /// CS2's `cfg` folder, if CS2 is installed through Steam here (#27).
  /// Windows and Linux; CS2 has no Mac version.
  static Future<String?> cs2ConfigFolder() async {
    if (kIsWeb || !(Platform.isWindows || Platform.isLinux)) return null;
    try {
      return await rust.cs2ConfigFolder();
    } catch (e) {
      HelperMethods.printDebug('RunningGames: CS2 folder – $e');
      return null;
    }
  }
}
