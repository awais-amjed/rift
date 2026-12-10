import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';

import '../helper_methods.dart';
import 'last_good_copy.dart';

/// Seals bytes so only the person who sealed them can open them again — DPAPI
/// on Windows ([DpapiCodec]). Throws [FormatException] when bytes do not open.
abstract interface class SecretCodec {
  Uint8List seal(Uint8List plain);
  Uint8List open(Uint8List sealed);
}

/// Leaves bytes as they are: Rift Dev on the Mac, whose file sits in its
/// own folder under `~/Library`, which only its user can open
/// (`StorageNamespace.secretsPlaceFor`). Never for a build people use.
class UnsealedCodec implements SecretCodec {
  const UnsealedCodec();

  @override
  Uint8List seal(Uint8List plain) => plain;

  @override
  Uint8List open(Uint8List sealed) => sealed;
}

/// Rift's secure storage on Windows: one profile's keys, sealed for the
/// signed-in Windows user, in a file in that profile's own folder under Local
/// AppData. Rift Dev on the Mac keeps its keys this way too, unsealed
/// ([UnsealedCodec]).
///
/// flutter_secure_storage keeps every app's values in one DPAPI file in the
/// *Roaming* AppData folder, and the place is fixed. Roaming AppData is copied
/// to every PC the person signs in to on a domain — the master seed with it —
/// which is the kind of syncing Rift's files were moved to Local AppData to
/// avoid. It was also one file for every profile, each rewriting the whole
/// thing. This keeps the same encryption and moves the file.
///
/// The first time a profile runs with this, it takes its own keys
/// ([legacyKeys]) out of the roaming file and deletes that file once nobody's
/// keys are left in it. A copy of its own that already exists is newer, so
/// whatever is still in the roaming file under its keys is dropped.
class ProfileSecureStorage extends FlutterSecureStoragePlatform {
  final File _file;
  final SecretCodec _codec;
  final File? _legacyFile;
  final Set<String> _legacyKeys;

  ProfileSecureStorage(
    this._file, {
    required SecretCodec codec,
    File? legacyFile,
    Set<String> legacyKeys = const {},
  }) : _codec = codec,
       _legacyFile = legacyFile,
       _legacyKeys = legacyKeys;

  Future<void> _tail = Future.value();
  Future<void>? _moving;

  /// One operation at a time, so a write never reads a map another write is
  /// about to replace.
  Future<T> _locked<T>(Future<T> Function() action) {
    final run = _tail.then((_) => action());
    _tail = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Once per run; a failure is tried again on the next operation rather than
  /// remembered.
  Future<void> _ensureMoved() async {
    try {
      await (_moving ??= _moveLegacy());
    } on FileSystemException {
      _moving = null;
      rethrow;
    }
  }

  Future<Map<String, String>> _load() async {
    await _ensureMoved();
    final sealed = await _readIfThere(_file);
    // A file gone with its copy still there is never a wipe: deleteAll takes
    // the copy first, and a key-by-key wipe leaves both.
    if (sealed == null) return _putCopyBack(await _readIfThere(_copy));
    try {
      final values = _decode(sealed);
      // A file from before the copy, or a copy left behind by a write whose
      // copy failed: brought up to date once a run.
      if (!_copyChecked) {
        _copyChecked = true;
        final copy = await _readIfThere(_copy);
        if (copy == null || !listEquals(copy, sealed)) await _keepCopy(sealed);
      }
      return values;
    } on FormatException catch (e) {
      final copy = await _readIfThere(_copy);
      // The copy is the file's bytes written twice, so the two alike and
      // neither opening is Windows refusing them (an admin's password reset,
      // a domain key out of reach), not damage. Left in place, unreadable,
      // never a device with no vault to make a new identity over.
      if (copy != null && listEquals(copy, sealed)) {
        _log('unreadable, the copy alike (${e.message}); left in place');
        throw FormatException('Secure storage cannot be opened: ${e.message}');
      }
      // Not deleted, as the plugin did: set aside, so the bytes are still
      // there for whoever can make sense of them. The copy goes back in its
      // place if it opens; if not, the app carries on as a device with no
      // vault, which a backup or recovery key restores.
      _log('unreadable (${e.message}); set aside');
      await _file.rename('${_file.path}.unreadable');
      return _putCopyBack(copy);
    }
  }

  /// The copy of [_file] every write leaves beside it (`LastGoodCopy`):
  /// sealed the same, so it hides nothing the file does not.
  File get _copy => LastGoodCopy.of(_file);
  bool _copyChecked = false;

  static Future<Uint8List?> _readIfThere(File file) async {
    try {
      return await file.readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  /// The values in [copy], written back in the file's place. A copy that
  /// opens is kept even when writing it back fails: the values are what the
  /// vault needs, and an empty answer would offer a new identity whose first
  /// write replaced the last copy of the old one.
  Future<Map<String, String>> _putCopyBack(Uint8List? copy) async {
    if (copy == null) return {};
    final Map<String, String> values;
    try {
      values = _decode(copy);
    } on FormatException catch (e) {
      _log('the copy unreadable too (${e.message})');
      return {};
    }
    try {
      await _replace(_file, copy);
      _log('the copy put back');
    } on FileSystemException catch (e) {
      _log('the copy read, not put back: ${e.message}');
    }
    return values;
  }

  /// A copy that cannot be brought up to date is removed rather than left
  /// stale: a stale one could hold a seed a wipe took out of the file.
  Future<void> _keepCopy(Uint8List sealed) async {
    try {
      await _replace(_copy, sealed);
    } on FileSystemException catch (e) {
      _log('copy not kept: ${e.message}');
      try {
        await _copy.delete();
      } on FileSystemException catch (e) {
        _log('stale copy not removed: ${e.message}');
      }
    }
  }

  Future<void> _moveLegacy() async {
    final legacy = _legacyFile;
    if (legacy == null || _legacyKeys.isEmpty || !await legacy.exists()) {
      return;
    }
    final Map<String, String> old;
    try {
      old = _decode(await legacy.readAsBytes());
    } on FormatException catch (e) {
      _log('old file unreadable (${e.message}); left in place');
      return;
    }
    final mine = {for (final key in _legacyKeys) key: ?old[key]};
    if (mine.isEmpty) return;
    if (!await _file.exists()) await _write(_file, mine);
    // Only now that this profile's copy is on disk does the roaming file lose
    // them. Another profile rewriting it at the same moment can put them
    // back; the next launch takes them out again.
    old.removeWhere((key, _) => mine.containsKey(key));
    try {
      if (old.isEmpty) {
        await legacy.delete();
      } else {
        await _write(legacy, old);
      }
    } on FileSystemException catch (e) {
      // This profile already has its copy; the next launch tries again.
      _log('old file not cleaned up: ${e.message}');
    }
  }

  /// Into the app's log, which goes in bug reports: only an error's
  /// message, since a [FormatException]'s whole text quotes what it failed
  /// on, which here is the opened secrets.
  static void _log(String line) =>
      HelperMethods.printDebug('[Secure storage] $line');

  Map<String, String> _decode(Uint8List sealed) {
    final decoded = jsonDecode(utf8.decode(_codec.open(sealed)));
    if (decoded is! Map) throw const FormatException('Not a JSON object');
    return {
      for (final MapEntry(:key, :value) in decoded.entries)
        if (key is String && value is String) key: value,
    };
  }

  /// Through a temporary file and a rename: a crash mid-write leaves the old
  /// values rather than half of them. The plugin wrote in place. This
  /// profile's own file is copied as it is written.
  Future<void> _write(File file, Map<String, String> values) async {
    await file.parent.create(recursive: true);
    final sealed = _codec.seal(utf8.encode(jsonEncode(values)));
    await _replace(file, sealed);
    if (file.path == _file.path) await _keepCopy(sealed);
  }

  static Future<void> _replace(File file, Uint8List bytes) async {
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
  }

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) => _locked(() async => (await _load())[key]);

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) => _locked(() async => (await _load()).containsKey(key));

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) =>
      _locked(_load);

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) => _locked(() async {
    final values = await _load();
    values[key] = value;
    await _write(_file, values);
  });

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) => _locked(() async {
    final values = await _load();
    if (values.remove(key) == null) return;
    await _write(_file, values);
  });

  @override
  Future<void> deleteAll({required Map<String, String> options}) =>
      _locked(() async {
        await _ensureMoved();
        // The copy first: stopped between the two, the file is left without
        // one, never a copy of a vault that was wiped.
        if (await _copy.exists()) await _copy.delete();
        if (await _file.exists()) await _file.delete();
      });
}
