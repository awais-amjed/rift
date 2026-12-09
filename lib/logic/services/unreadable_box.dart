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
/// and each carries its own checksum, so they are kept.
class UnreadableBox {
  const UnreadableBox._();

  /// Moves [file] to `<name>.unreadable`, the bytes kept for whoever can make
  /// sense of them, and writes in its place the records that still check
  /// out. Returns how many there were.
  static Future<int> setAside(File file) async {
    final bytes = await file.readAsBytes();
    final aside = File('${file.path}.unreadable');
    // Windows will not rename over a file that is there.
    if (await aside.exists()) await aside.delete();
    await file.rename(aside.path);
    final (:records, :count) = intactRecords(bytes);
    await file.writeAsBytes(records, flush: true);
    return count;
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
