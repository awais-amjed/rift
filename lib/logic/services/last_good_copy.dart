import 'dart:io';
import 'dart:typed_data';

import '../helper_methods.dart';

/// A copy of a file Rift cannot start without, taken at a start that read it
/// whole, for the start that finds it damaged.
///
/// A file damaged where Rift cannot make sense of it is set aside so Rift
/// still starts (`PreferencesFile`, `UnreadableBox`), and without a copy what
/// it held is gone: the server list, every setting. Twice a friend's Windows
/// PC lost one that way (Oct and Dec 2026). Windows' secure storage keeps its
/// own copy, written with every change (`ProfileSecureStorage`), since losing
/// it loses the identity.
class LastGoodCopy {
  const LastGoodCopy._();

  /// Where [file]'s copy is kept: beside it, `<name>.good`.
  static File of(File file) => File('${file.path}.good');

  /// Copies [file] over its last good copy, or [bytes] when they are its
  /// contents already read. Written beside it first, so a copy cut short
  /// never replaces the one before; a failure only logs, since the file
  /// itself is fine.
  static Future<void> keep(File file, [Uint8List? bytes]) async {
    final good = of(file);
    final temp = File('${good.path}.tmp');
    try {
      await temp.writeAsBytes(bytes ?? await file.readAsBytes(), flush: true);
      await temp.rename(good.path);
    } catch (e) {
      HelperMethods.printDebug(
        '[Storage] no last good copy of ${file.uri.pathSegments.last}: $e',
      );
    }
  }
}
