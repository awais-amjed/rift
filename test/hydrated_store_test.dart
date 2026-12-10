import 'dart:io';
import 'dart:typed_data';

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
  File goodCopy() => File('${box.path}.good');

  void damageFirstRecord() {
    final bytes = box.readAsBytesSync();
    bytes[12] ^= 0xFF; // inside the first record, its length untouched
    box.writeAsBytesSync(bytes);
  }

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
      damageFirstRecord();
      final bytes = box.readAsBytesSync();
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

  test('a good box is left alone, and copied as the last good one', () async {
    await save({'AppCubit': app, 'ServerCubit': server, 'ThemeCubit': theme});

    final storage = await openHydratedStore(dir.path);

    expect(storage.read('AppCubit'), app);
    expect(storage.read('ServerCubit'), server);
    expect(setAside().existsSync(), isFalse);
    expect(goodCopy().readAsBytesSync(), box.readAsBytesSync());
  });

  test('what the damage took comes back from the last good copy', () async {
    await save({'AppCubit': app, 'ServerCubit': server, 'ThemeCubit': theme});
    await openHydratedStore(dir.path);
    await Hive.close();
    damageFirstRecord();

    final storage = await openHydratedStore(dir.path);

    expect(storage.read('AppCubit'), app);
    expect(storage.read('ServerCubit'), server);
    expect(storage.read('ThemeCubit'), theme);
  });

  test('a record written since the good copy wins over the copy', () async {
    await save({'AppCubit': app, 'ServerCubit': server, 'ThemeCubit': theme});
    final first = await openHydratedStore(dir.path);
    const moved = {
      'servers': ['b', 'a'],
      'orderClock': 4,
    };
    await first.write('ServerCubit', moved);
    await Hive.close();
    damageFirstRecord();

    final storage = await openHydratedStore(dir.path);

    expect(storage.read('AppCubit'), app);
    expect(storage.read('ServerCubit'), moved);
  });

  group('damage Hive would cut silently', () {
    Future<void> withCopy() async {
      await save({'AppCubit': app, 'ServerCubit': server, 'ThemeCubit': theme});
      await openHydratedStore(dir.path);
      await Hive.close();
    }

    test('a damaged later record: nothing after it is lost', () async {
      await withCopy();
      final bytes = box.readAsBytesSync();
      final first = bytes.buffer.asByteData().getUint32(0, Endian.little);
      bytes[first + 12] ^= 0xFF; // inside the second record
      box.writeAsBytesSync(bytes);

      final storage = await openHydratedStore(dir.path);

      expect(storage.read('AppCubit'), app);
      expect(storage.read('ServerCubit'), server);
      expect(storage.read('ThemeCubit'), theme);
      expect(setAside().readAsBytesSync(), bytes);
    });

    test('a first length damaged upward: the box is not emptied', () async {
      await withCopy();
      final bytes = box.readAsBytesSync();
      bytes[3] ^= 0x40;
      box.writeAsBytesSync(bytes);

      final storage = await openHydratedStore(dir.path);

      expect(storage.read('ServerCubit'), server);
      expect(goodCopy().lengthSync(), greaterThan(0));
    });

    test('an emptied box is filled from the copy', () async {
      await withCopy();
      box.writeAsBytesSync([]);

      final storage = await openHydratedStore(dir.path);

      expect(storage.read('ServerCubit'), server);
    });

    test('a missing box is filled from the copy', () async {
      await withCopy();
      box.deleteSync();

      final storage = await openHydratedStore(dir.path);

      expect(storage.read('ThemeCubit'), theme);
    });

    test('the copy is not replaced by a damaged box', () async {
      await withCopy();
      final good = goodCopy().readAsBytesSync();
      final bytes = box.readAsBytesSync();
      bytes[bytes.length - 6] ^= 0xFF; // inside the last record
      box.writeAsBytesSync(bytes);

      await openHydratedStore(dir.path);

      expect(goodCopy().readAsBytesSync(), good);
    });
  });
}
