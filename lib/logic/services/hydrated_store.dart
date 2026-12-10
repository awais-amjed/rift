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

/// Opens the box, or, when Hive refuses its file, sets the file aside with
/// what can still be read put back (`UnreadableBox`) and opens that. Only a
/// [HiveError] means the file: anything else, such as a second Rift holding
/// it, leaves the file where it is. A box that opens is copied as the last
/// good one (`LastGoodCopy`), which fills in what damage takes later.
Future<Box<dynamic>> _openBox(String? directory) async {
  final file = File('$directory/$_boxName.hive');
  try {
    final box = await Hive.openBox<dynamic>(_boxName);
    // Hive reads it all in as it opens and writes only by appending, so the
    // file read here is the one it just found whole.
    if (directory != null) await LastGoodCopy.keep(file);
    return box;
  } on HiveError catch (e) {
    if (directory == null) rethrow;
    final (:kept, :fromCopy) = await UnreadableBox.setAside(
      file,
      lastGood: LastGoodCopy.of(file),
    );
    HelperMethods.printDebug(
      '[Storage] saved state unreadable ($e); set aside, $kept records '
      'kept, $fromCopy from the last good copy',
    );
    try {
      return await Hive.openBox<dynamic>(_boxName);
    } on HiveError catch (e) {
      HelperMethods.printDebug('[Storage] kept records unreadable too ($e)');
      await file.delete();
      return Hive.openBox<dynamic>(_boxName);
    }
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
