import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:rift/logic/services/hydrated_store.dart';

/// A saved-state box whose first record no longer checked out stopped Rift
/// starting on a friend's Windows PC: Hive refuses such a box outright, the
/// start ended before the first frame, and the window stayed white at every
/// launch (Dec 2026).
void main() {
  late Directory dir;
  late File box;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hydrated_');
    box = File('${dir.path}/hydrated_box.hive');
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  File setAside() => File('${box.path}.unreadable');

  Future<void> save(Map<String, Object?> records) async {
    Hive.init(dir.path);
    final open = await Hive.openBox<dynamic>('hydrated_box');
    for (final MapEntry(:key, :value) in records.entries) {
      await open.put(key, value);
    }
    await open.close();
  }

  const app = {'showPlaying': true};
  const server = {
    'servers': ['a', 'b'],
    'orderClock': 3,
  };
  const theme = {'palette': 'indigo'};

  test(
    'a damaged first record: set aside, the records after it kept',
    () async {
      await save({'AppCubit': app, 'ServerCubit': server, 'ThemeCubit': theme});
      final bytes = box.readAsBytesSync();
      bytes[12] ^= 0xFF; // inside the first record, its length untouched
      box.writeAsBytesSync(bytes);
      await expectLater(
        Hive.openBox<dynamic>('hydrated_box'),
        throwsA(isA<HiveError>()),
      );

      final storage = await openHydratedStore(dir.path);

      expect(storage.read('AppCubit'), isNull);
      expect(storage.read('ServerCubit'), server);
      expect(storage.read('ThemeCubit'), theme);
      expect(setAside().readAsBytesSync(), bytes);
    },
  );

  test('a zeroed box: set aside, Rift starts with nothing saved', () async {
    box.writeAsBytesSync(List.filled(4096, 0));

    final storage = await openHydratedStore(dir.path);

    expect(storage.read('ServerCubit'), isNull);
    await storage.write('ThemeCubit', theme);
    expect(storage.read('ThemeCubit'), theme);
    expect(setAside().lengthSync(), 4096);
  });

  test('an earlier unreadable copy is replaced', () async {
    setAside().writeAsStringSync('older');
    box.writeAsBytesSync(List.filled(16, 0));

    await openHydratedStore(dir.path);

    expect(setAside().lengthSync(), 16);
  });

  test('a good box is left alone', () async {
    await save({'AppCubit': app, 'ServerCubit': server, 'ThemeCubit': theme});

    final storage = await openHydratedStore(dir.path);

    expect(storage.read('AppCubit'), app);
    expect(storage.read('ServerCubit'), server);
    expect(setAside().existsSync(), isFalse);
  });
}
