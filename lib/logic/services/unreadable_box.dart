import 'dart:io';
import 'dart:typed_data';

/// A Hive box file that is not whole, rebuilt from what can still be read
/// before Hive opens it.
///
/// Hive refuses a box whose *first* record fails its checksum ("The
/// encryption cipher may be wrong or the box may be corrupted"), and the
/// saved-state box failing to open ended the start before the first frame: a
/// white window at every launch, on a friend's Windows PC (Dec 2026). Damage
/// anywhere else it does not refuse: it cuts the file at the first record that
/// fails, silently, and everything after is gone. So the box is checked here
/// first. The records around a damaged one are usually whole, and each
/// carries its own checksum, so they are kept, and what the damage took comes
/// from the last good copy (`LastGoodCopy`).
class UnreadableBox {
  const UnreadableBox._();

  /// Puts in [file]'s place the records that still check out in [damaged]
  /// (its bytes, null when it is missing), after those of [lastGood], a copy
  /// taken when the box last read whole. Hive keeps the last record written
  /// under a key, so the file's own records win and the copy fills in what
  /// the damage took. The damaged bytes go to `<name>.unreadable` for whoever
  /// can make sense of them. Returns how many records each gave.
  ///
  /// Everything is read and built before the file is touched, and the new
  /// file goes in by a rename, so a failure midway leaves the old one.
  static Future<({int kept, int fromCopy})> rebuild(
    File file,
    Uint8List? damaged, {
    required File lastGood,
  }) async {
    final own = intactRecords(damaged ?? Uint8List(0));
    final copy = intactRecords(await _readIfThere(lastGood) ?? Uint8List(0));
    final records = BytesBuilder(copy: false)
      ..add(copy.records)
      ..add(own.records);
    if (damaged != null && damaged.isNotEmpty) {
      try {
        await File('${file.path}.unreadable').writeAsBytes(damaged);
      } on FileSystemException {
        // Kept for a reader only; the rebuild matters more.
      }
    }
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(records.takeBytes(), flush: true);
    await temp.rename(file.path);
    return (kept: own.count, fromCopy: copy.count);
  }

  /// [file]'s bytes, or null when there is none.
  static Future<Uint8List?> _readIfThere(File file) async {
    try {
      return await file.readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  /// The records in [bytes] whose checksum holds, in the order written, and
  /// whether they are the whole of it: every byte in a record that checks
  /// out.
  ///
  /// Hive writes each as its length (four bytes, little-endian), a key whose
  /// first byte says its kind (0, a number; 1, a string), the value, and a
  /// CRC-32 of everything before it. Past one that does not check out the
  /// scan moves a byte at a time until one does.
  static ({Uint8List records, int count, bool whole}) intactRecords(
    Uint8List bytes,
  ) {
    final data = ByteData.sublistView(bytes);
    final kept = BytesBuilder(copy: false);
    var count = 0;
    var offset = 0;
    var whole = true;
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
        whole = false;
        offset++;
      }
    }
    if (offset < bytes.length) whole = false;
    return (records: kept.takeBytes(), count: count, whole: whole);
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
