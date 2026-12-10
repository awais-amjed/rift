import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';

import '../helper_methods.dart';
import 'hydrated_keys.dart';
import 'last_good_copy.dart';
import 'unreadable_box.dart';

/// Opens the persisted cubits' store, in [directory] (null on the web), and
/// carries over state saved under a name from before [HydratedKeys].
///
/// The same box `HydratedStorage.build` opens — its name and file are
/// unchanged — but opened here, since hydrated_bloc offers no way to list
/// what is in it, and its storage class can only be built by its own build.
/// That build also moves a pre-Hive JSON file in, which no Rift install ever
/// had.
Future<Storage> openHydratedStore(String? directory) async {
  if (directory != null) Hive.init(directory);
  final box = await _openBox(directory);
  final storage = _BoxStorage(box);
  try {
    await _recover(box, storage, directory);
  } catch (e) {
    // Losing the old settings is what happened before; failing to start
    // over it would be worse.
    HelperMethods.printDebug('[Storage] carrying over saved state: $e');
  }
  return storage;
}

const _boxName = 'hydrated_box';

/// Opens the box, after rebuilding its file if it is not whole
/// (`UnreadableBox`): Hive refuses some damage and silently cuts the file at
/// the rest. A box missing or emptied beside a last good copy that holds
/// records is filled from the copy too, since nothing in Rift empties the
/// box on purpose. A box read whole is copied as the last good one.
Future<Box<dynamic>> _openBox(String? directory) async {
  if (directory == null) return Hive.openBox<dynamic>(_boxName);
  final file = File('$directory/$_boxName.hive');
  final good = LastGoodCopy.of(file);
  Uint8List? bytes;
  var whole = false;
  try {
    // Not while another Rift holds the box: what it is writing would look
    // cut short. Hive's own open then fails on the lock, as it always did.
    if (!await _heldElsewhere(directory)) {
      bytes = await _readIfThere(file);
      final scan = UnreadableBox.intactRecords(bytes ?? Uint8List(0));
      whole = bytes != null && scan.whole && scan.count > 0;
      final lost =
          bytes != null && !scan.whole ||
          scan.count == 0 && await _hasRecords(good);
      if (lost) {
        final (:kept, :fromCopy) = await UnreadableBox.rebuild(
          file,
          bytes,
          lastGood: good,
        );
        HelperMethods.printDebug(
          '[Storage] saved state ${bytes == null ? 'missing' : 'not whole'}; '
          'rebuilt, $kept records kept, $fromCopy from the last good copy',
        );
      }
    }
  } on FileSystemException catch (e) {
    // Hive's own open below is the start's best chance.
    HelperMethods.printDebug('[Storage] saved state not checked: ${e.message}');
  }
  try {
    final box = await Hive.openBox<dynamic>(_boxName);
    if (whole) await LastGoodCopy.keep(file, bytes);
    return box;
  } on HiveError catch (e) {
    // Checked above and still refused: start with nothing saved rather than
    // not at all. The bytes are in `.unreadable` if the check set them aside.
    HelperMethods.printDebug('[Storage] saved state unreadable ($e); emptied');
    await file.delete();
    return Hive.openBox<dynamic>(_boxName);
  }
}

Future<Uint8List?> _readIfThere(File file) async {
  try {
    return await file.readAsBytes();
  } on PathNotFoundException {
    return null;
  }
}

Future<bool> _hasRecords(File file) async {
  final bytes = await _readIfThere(file);
  return bytes != null && UnreadableBox.intactRecords(bytes).count > 0;
}

/// Whether another process holds the box's lock, which Hive takes as it
/// opens. Released at once, for Hive to take.
Future<bool> _heldElsewhere(String directory) async {
  final lock = File('$directory/$_boxName.lock');
  if (!await lock.exists()) return false;
  RandomAccessFile? file;
  try {
    file = await lock.open(mode: FileMode.append);
    await file.lock();
    await file.unlock();
    return false;
  } on FileSystemException {
    return true;
  } finally {
    await file?.close();
  }
}

Future<void> _recover(
  Box<dynamic> box,
  Storage storage,
  String? directory,
) async {
  final records = <String, Object?>{
    for (final key in box.keys)
      if (key is String) key: box.get(key),
  };
  for (final MapEntry(:key, :value) in records.entries.toList()) {
    if (!HydratedKeyRecovery.isRetired(key, value)) continue;
    await storage.delete(key);
    records.remove(key);
  }
  if (HydratedKeys.all.every(records.containsKey)) return;

  var writeOrder = const <String>[];
  if (!kIsWeb && directory != null) {
    final file = File('$directory/$_boxName.hive');
    if (await file.exists()) {
      writeOrder = HydratedKeyRecovery.keysInWriteOrder(
        await file.readAsBytes(),
      );
    }
  }

  final plan = HydratedKeyRecovery.plan(records, writeOrder);
  for (final MapEntry(key: name, value: from) in plan.entries) {
    await storage.write(name, records[from]);
    HelperMethods.printDebug('[Storage] $name carried over from "$from"');
  }
}

/// hydrated_bloc's storage over an already open box, as its own
/// `HydratedStorage` is. Hive queues a box's writes itself.
class _BoxStorage implements Storage {
  final Box<dynamic> _box;

  _BoxStorage(this._box);

  @override
  dynamic read(String key) => _box.isOpen ? _box.get(key) : null;

  @override
  Future<void> write(String key, dynamic value) async {
    if (_box.isOpen) await _box.put(key, value);
  }

  @override
  Future<void> delete(String key) async {
    if (_box.isOpen) await _box.delete(key);
  }

  @override
  Future<void> clear() async {
    if (_box.isOpen) await _box.clear();
  }

  @override
  Future<void> close() async {
    if (_box.isOpen) await _box.close();
  }
}
