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
  /// one, and says whether it changed the file. Not deleted, as with
  /// `ProfileSecureStorage`: the bytes stay for whoever can make sense of
  /// them. A file read whole becomes the last good copy (`LastGoodCopy`).
  @visibleForTesting
  static Future<bool> check(File file) async {
    if (!await file.exists()) return false;
    final good = LastGoodCopy.of(file);
    switch (await _read(file)) {
      case _Read.whole:
        await LastGoodCopy.keep(file);
        return false;
      case _Read.inaccessible:
        // Held by another program, say: nothing says it is damaged.
        return false;
      case _Read.empty:
        // The plugin truncates before it writes, so a power cut can leave
        // nothing at all. Without a copy, it reads as no preferences.
        if (!await _restore(good, file)) return false;
        HelperMethods.printDebug(
          '[Preferences] ${file.uri.pathSegments.last} empty; '
          'the last good copy put back',
        );
        return true;
      case _Read.unreadable:
    }
    try {
      await file.rename('${file.path}.unreadable');
    } on FileSystemException {
      await file.delete();
    }
    final restored = await _restore(good, file);
    HelperMethods.printDebug(
      '[Preferences] ${file.uri.pathSegments.last} unreadable; set aside, '
      '${restored ? 'the last good copy put back' : 'started without it'}',
    );
    return true;
  }

  static Future<bool> _restore(File good, File file) async {
    if (!await good.exists() || await _read(good) != _Read.whole) return false;
    await good.copy(file.path);
    return true;
  }

  static Future<_Read> _read(File file) async {
    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException {
      return _Read.inaccessible;
    }
    // The plugin's own test: an empty file is no preferences, not a fault.
    if (bytes.isEmpty) return _Read.empty;
    try {
      jsonDecode(utf8.decode(bytes));
      return _Read.whole;
    } on FormatException {
      // Not UTF-8, which is how torn bytes fail, or not JSON.
      return _Read.unreadable;
    }
  }
}

enum _Read { empty, whole, unreadable, inaccessible }
