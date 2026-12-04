import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../helper_methods.dart';

/// LiveKit's own lines, in the app's log.
///
/// The SDK logs through `package:logging` and nobody listened, so a report
/// showed what Rift did about a call and nothing of what the SDK did under
/// it. A friend's call sat half-connected for an hour, every unmute failing
/// with "publisher is closed", and the log could not say whether LiveKit was
/// still trying to reconnect, had given up, or was stuck (report 7b46f54f,
/// Dec 3 2026).
///
/// A release build keeps warnings and worse; a debug build keeps the detail,
/// which is what a reproduction needs. Each line is the message's first line
/// alone, since what follows is a message from the server printed whole,
/// with the call's TURN password in it, and anything after `sdp:` is cut: a
/// session description lists the machine's addresses.
class LiveKitLog {
  const LiveKitLog._();

  static bool _forwarding = false;

  static void forward() {
    if (_forwarding) return;
    _forwarding = true;
    // A level of its own needs the hierarchy, or setting it throws; the
    // other loggers keep the root's.
    hierarchicalLoggingEnabled = true;
    final logger = Logger('livekit')
      ..level = kDebugMode ? Level.FINE : Level.WARNING;
    // For the life of the app: nothing ever stops it.
    logger.onRecord.listen((record) {
      HelperMethods.printDebug('[LiveKit SDK] ${lineOf(record.message)}');
    });
  }

  /// [message]'s first line, without a session description.
  @visibleForTesting
  static String lineOf(String message) {
    final end = message.indexOf('\n');
    final line = end < 0 ? message : message.substring(0, end);
    final sdp = line.indexOf('sdp:');
    return sdp < 0 ? line : '${line.substring(0, sdp)}sdp: (left out)';
  }
}
