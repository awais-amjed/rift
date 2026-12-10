import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../helper_methods.dart';
import 'last_good_copy.dart';

/// shared_preferences' file on Windows and Linux, set aside when it cannot be
/// read.
///
/// The plugin keeps every preference in one JSON file and rewrites it in
/// place, so a PC that loses power mid-write can leave it full of zeros. The
/// plugin's read then throws, and so did `Supabase.initialize`, whose central
/// session lived there: the start ended before the first frame and the window
/// stayed white, every launch, through any number of reinstalls (the file is
/// in Roaming AppData, which an uninstall leaves). The session has its own
/// file now (`ProfileAuthStorage`), but its first start still reads the old
/// one to move the session over, and the emoji picker keeps its recent
/// emojis there. Set aside, the file costs those and nothing else.
class PreferencesFile {
  const PreferencesFile._();

  /// Call before anything opens shared_preferences.
  static Future<void> setAsideIfUnreadable() async {
    if (kIsWeb || !(Platform.isWindows || Platform.isLinux)) return;
    try {
      // The folder and name both plugins read (`getApplicationSupportPath`,
      // `shared_preferences.json`).
      final directory = await getApplicationSupportDirectory();
      await check(File('${directory.path}/shared_preferences.json'));
    } catch (e) {
      HelperMethods.printDebug('[Preferences] not checked: $e');
    }
  }

  /// Moves [file] to `<name>.unreadable` when it holds something the plugin
  /// would fail on, puts the last good copy in its place if there is a good
  /// one, and says whether it did. Not deleted, as with
  /// `ProfileSecureStorage`: the bytes stay for whoever can make sense of
  /// them. A file read whole becomes the last good copy (`LastGoodCopy`).
  @visibleForTesting
  static Future<bool> check(File file) async {
    if (!await file.exists()) return false;
    switch (await _read(file)) {
      case _Read.empty:
        return false;
      case _Read.whole:
        await LastGoodCopy.keep(file);
        return false;
      case _Read.unreadable:
    }
    try {
      await file.rename('${file.path}.unreadable');
    } on FileSystemException {
      await file.delete();
    }
    final good = LastGoodCopy.of(file);
    final restored = await good.exists() && await _read(good) == _Read.whole;
    if (restored) await good.copy(file.path);
    HelperMethods.printDebug(
      '[Preferences] ${file.uri.pathSegments.last} unreadable; set aside, '
      '${restored ? 'the last good copy put back' : 'central signs in again'}',
    );
    return true;
  }

  static Future<_Read> _read(File file) async {
    try {
      // The plugin's own test: an empty file is no preferences, not a fault.
      final text = await file.readAsString();
      if (text.isEmpty) return _Read.empty;
      jsonDecode(text);
      return _Read.whole;
    } on FormatException {
      // Not JSON.
    } on FileSystemException {
      // Not UTF-8, which is how a read of torn bytes fails.
    }
    return _Read.unreadable;
  }
}

enum _Read { empty, whole, unreadable }
