import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import '../helper_methods.dart';
import 'host_platform.dart';

/// The Mac's mic closed by the call's audio engine while muted.
///
/// Rift mutes by stopping its mic track, which lets go of the device on Linux
/// and Windows. On the Mac flutter_webrtc's stop only switches the track off,
/// and the track stays on its sender, so the engine went on recording:
/// macOS's mic indicator stayed on and the noise model kept running on what
/// the mic heard (measured Dec 5 2026). The engine's own mute does let go: in
/// the restart mode flutter_webrtc sets on the Mac (patch 7 in
/// `third_party/flutter_webrtc/RIFT_PATCHES.md`) it runs on without the mic.
///
/// Push-to-talk between presses keeps the mic open, as everywhere, so the
/// caller asks for this only when the call stops capturing.
class EngineMicMute {
  const EngineMicMute._();

  /// What the engine was last told. It starts unmuted, and the setting is
  /// the whole process's, so it outlives a call: a join puts it back first.
  static bool _muted = false;

  /// Mutes or unmutes the engine's mic, if it is not already. Muting
  /// restarts the engine, which takes a moment, so a repeat is skipped.
  static Future<void> set(bool muted) async {
    if (!HostPlatform.mutesMicInAudioEngine || muted == _muted) return;
    _muted = muted;
    try {
      await rtc.Helper.setMicrophoneMuted(muted);
    } catch (error) {
      _muted = !muted;
      HelperMethods.printDebug(
        '[LiveKit] the audio engine would not ${muted ? 'mute' : 'unmute'} '
        'the mic: $error',
      );
    }
  }
}
