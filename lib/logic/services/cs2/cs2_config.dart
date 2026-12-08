import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../data/repositories/secure_storage_repository.dart';
import '../running_games.dart';

/// The Game State Integration file that has CS2 tell this Rift about your
/// own player (#27). CS2 reads every `gamestate_integration_*.cfg` in its
/// `cfg` folder when it starts, and then posts to the address in it.
///
/// Each Rift profile has a file and a port of its own, so Rift and Rift Dev
/// on one computer each hear CS2 rather than one taking the other's posts.
class Cs2Config {
  const Cs2Config._();

  /// Whether CS2 can run here at all: Windows and Linux.
  static bool get supported =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux);

  /// The default profile's port. Others are just above it.
  static const int basePort = 47290;

  /// The profile this Rift runs as: `''` for the default, else its name.
  static String get profileSuffix {
    final prefix = SecureStorageRepository.namespacePrefix;
    return prefix.endsWith('.')
        ? prefix.substring(0, prefix.length - 1)
        : prefix;
  }

  /// The port [suffix]'s Rift listens on.
  static int portFor(String suffix) {
    if (suffix.isEmpty) return basePort;
    // FNV-1a, so the same profile gets the same port on every run.
    var hash = 0x811c9dc5;
    for (final unit in suffix.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return basePort + 1 + hash % 200;
  }

  /// The file name [suffix]'s Rift writes, with nothing in it that could
  /// leave the folder.
  static String fileNameFor(String suffix) {
    if (suffix.isEmpty) return 'gamestate_integration_rift.cfg';
    final safe = suffix.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return 'gamestate_integration_rift_$safe.cfg';
  }

  /// The file's text. It asks for the least the dead-or-alive rule needs:
  /// whose computer it is, the map's and round's phase, and the player on
  /// screen with their health.
  static String text({required int port, required String token}) =>
      '''
"Rift"
{
  "uri" "http://127.0.0.1:$port"
  "timeout" "1.0"
  "buffer" "0.1"
  "throttle" "0.1"
  "heartbeat" "10.0"
  "auth"
  {
    "token" "$token"
  }
  "data"
  {
    "provider" "1"
    "map" "1"
    "round" "1"
    "player_id" "1"
    "player_state" "1"
  }
}
''';

  /// A fresh token, so a post with it came from the CS2 this file was
  /// written for.
  static String newToken() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  /// Writes the file into CS2's `cfg` folder.
  static Future<({bool ok, String? error})> install(String token) async {
    final folder = await RunningGames.cs2ConfigFolder();
    if (folder == null) {
      return (ok: false, error: "CS2 wasn't found in your Steam libraries.");
    }
    final suffix = profileSuffix;
    try {
      await File(
        '$folder${Platform.pathSeparator}${fileNameFor(suffix)}',
      ).writeAsString(text(port: portFor(suffix), token: token));
      return (ok: true, error: null);
    } catch (e) {
      return (ok: false, error: "Couldn't write CS2's config file: $e");
    }
  }

  /// Writes the file again if it is gone or says something else: deleted by
  /// hand, or CS2 reinstalled or moved to another library while the report
  /// stayed on. Answers whether it wrote it. A CS2 already running reads it
  /// the next time it starts.
  static Future<bool> ensure(String token) async {
    final folder = await RunningGames.cs2ConfigFolder();
    if (folder == null) return false;
    try {
      return await ensureIn(folder, token, profileSuffix);
    } catch (_) {
      return false;
    }
  }

  /// [ensure] in [folder], as profile [suffix].
  @visibleForTesting
  static Future<bool> ensureIn(
    String folder,
    String token,
    String suffix,
  ) async {
    final file = File('$folder${Platform.pathSeparator}${fileNameFor(suffix)}');
    final wanted = text(port: portFor(suffix), token: token);
    if (await file.exists() && await file.readAsString() == wanted) {
      return false;
    }
    await file.writeAsString(wanted);
    return true;
  }

  /// Deletes the file, if CS2 and the file are still there.
  static Future<void> remove() async {
    final folder = await RunningGames.cs2ConfigFolder();
    if (folder == null) return;
    final file = File(
      '$folder${Platform.pathSeparator}${fileNameFor(profileSuffix)}',
    );
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Left behind, it only has CS2 post to a port nobody answers.
    }
  }
}
