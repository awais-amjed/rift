import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../helper_methods.dart';

/// The Mac's question about the microphone, settled before a call connects.
///
/// Left to the call, macOS asked from inside the connect, while libwebrtc's
/// audio device opened the mic. coreaudiod holds that open until the prompt
/// is answered, and WebRTC's worker thread waits on it, so the whole
/// connection stood still. Answered after about 10 s, the call came up
/// without anybody already in it; after 16 s it failed as if a firewall had
/// blocked it (Dec 7 2026, a first call on a release build).
class MicAccess {
  MicAccess._();

  static const MethodChannel _channel = MethodChannel('rift/mic_access');

  /// Whether a join must wait for [askOnMac]: on a Mac only. Read before
  /// awaiting, so that everywhere else a join starts in the same turn as
  /// before. Asked at every join rather than once a run: permission reset
  /// while Rift runs (`tccutil reset Microphone`) brings the question back.
  static bool get mustAsk =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  /// Waits for the person's answer, which macOS gives at once when the
  /// question was answered before. A refusal is not this code's to handle:
  /// the call goes ahead and nobody hears the mic, as it did before.
  static Future<void> askOnMac() async {
    try {
      await _channel.invokeMethod<bool>('request');
    } on MissingPluginException {
      // A runner without it asks from inside the call, as before.
    } catch (e) {
      // Whatever goes wrong here, the join goes on: a failure that escaped
      // left the call on "Connecting…" for good (Dec 7 2026, an answer the
      // runner sent as an int).
      HelperMethods.printDebug('MicAccess: $e');
    }
  }
}
