import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// A Hive box file Hive will not open, set aside with what can still be read
/// put back in its place.
///
/// Hive mends a box whose *last* record was cut short, which is what a crash
/// mid-write leaves. One whose *first* record fails its checksum it refuses
/// outright ("The encryption cipher may be wrong or the box may be
/// corrupted"), and the saved-state box failing to open ended the start
/// before the first frame: a white window at every launch, on a friend's
/// Windows PC (Dec 2026). The records after a damaged one are usually whole,
/// and each carries its own checksum, so they are kept, and what the damage
/// took comes from the last good copy (`LastGoodCopy`).
class UnreadableBox {
  const UnreadableBox._();

  /// Moves [file] to `<name>.unreadable`, the bytes kept for whoever can make
  /// sense of them, and writes in its place the records that still check
  /// out, after those of [lastGood], a copy taken when the box last opened
  /// whole. Hive keeps the last record written under a key, so the damaged
  /// file's own records win and the copy fills in what the damage took.
  /// Returns how many records each gave.
  static Future<({int kept, int fromCopy})> setAside(
    File file, {
    File? lastGood,
  }) async {
    final bytes = await file.readAsBytes();
    final aside = File('${file.path}.unreadable');
    // Windows will not rename over a file that is there.
    if (await aside.exists()) await aside.delete();
    await file.rename(aside.path);
    final own = intactRecords(bytes);
    final copy = lastGood != null && await lastGood.exists()
        ? intactRecords(await lastGood.readAsBytes())
        : null;
    final records = BytesBuilder(copy: false)
      ..add(copy?.records ?? Uint8List(0))
      ..add(own.records);
    await file.writeAsBytes(records.takeBytes(), flush: true);
    return (kept: own.count, fromCopy: copy?.count ?? 0);
  }

  /// The records in [bytes] whose checksum holds, in the order written.
  ///
  /// Hive writes each as its length (four bytes, little-endian), a key whose
  /// first byte says its kind (0, a number; 1, a string), the value, and a
  /// CRC-32 of everything before it. Past one that does not check out the
  /// scan moves a byte at a time until one does.
  @visibleForTesting
  static ({Uint8List records, int count}) intactRecords(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final kept = BytesBuilder(copy: false);
    var count = 0;
    var offset = 0;
    while (offset + _shortest <= bytes.length) {
      final length = data.getUint32(offset, Endian.little);
      final end = offset + length;
      if (length >= _shortest &&
          end <= bytes.length &&
          bytes[offset + 4] <= 1 &&
          _crc32(bytes, offset, end - 4) ==
              data.getUint32(end - 4, Endian.little)) {
        kept.add(Uint8List.sublistView(bytes, offset, end));
        count++;
        offset = end;
      } else {
        offset++;
      }
    }
    return (records: kept.takeBytes(), count: count);
  }

  /// Length, key kind, a one-byte key and the checksum.
  static const _shortest = 10;

  static final _table = Uint32List.fromList(
    List.generate(256, (n) {
      var c = n;
      for (var bit = 0; bit < 8; bit++) {
        c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      return c;
    }),
  );

  /// CRC-32 (the zlib one, which is Hive's) of `bytes[start, end)`.
  static int _crc32(Uint8List bytes, int start, int end) {
    var crc = 0xFFFFFFFF;
    for (var i = start; i < end; i++) {
      crc = _table[(crc ^ bytes[i]) & 0xFF] ^ (crc >> 8);
    }
    return crc ^ 0xFFFFFFFF;
  }
}
