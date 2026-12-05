import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

/// What the surrounding operating system does and does not give us.
///
/// Kept apart from `LayoutMode`, which is only ever about how much room there
/// is. The two answer different questions and are wrong as substitutes for
/// each other: a phone-sized desktop window still has a title bar to draw and
/// no notch to avoid, and a tablet has neither of those and plenty of width.
class HostPlatform {
  const HostPlatform._();

  /// Whether the app draws its own window frame.
  ///
  /// The title bar is a *desktop* affordance — it carries the traffic lights,
  /// the drag region and the maximise toggle. A browser tab and a phone both
  /// already have their own chrome, and painting ours over them takes 38px
  /// off the top for a bar with nothing to do.
  ///
  /// Guarded on [kIsWeb] first because `dart:io`'s [Platform] throws on web.
  static bool get drawsOwnWindowChrome =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether closing the window leaves the app running, as a Mac app's does:
  /// Rift stays in the Dock and the menu bar, and quitting is the app's own
  /// (Cmd+Q, or Quit in the menu bar icon's menu). So Rift's own quit ends
  /// the app rather than closing the window, and the system's quit asks Rift
  /// first, so the call is left and the open chat saved (`TrayService`).
  static bool get keepsRunningWithWindowClosed => !kIsWeb && Platform.isMacOS;

  /// Whether the window keeps the system's own close, minimise and zoom
  /// buttons in Rift's title bar, rather than Rift drawing its own: a Mac's
  /// traffic lights, at the left, which every Mac app has and Mac users
  /// reach for. Rift's bar leaves room for them and hides them with itself.
  static bool get drawsSystemWindowButtons => !kIsWeb && Platform.isMacOS;

  /// Whether the display has cutouts and system bars to keep clear of.
  ///
  /// Only ever a reason to *check* the insets, never to assume them — a
  /// `SafeArea` is harmless on a desktop, where they are all zero. This is for
  /// the cases where something more than padding changes.
  static bool get isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// The Android app, where a share is LiveKit's own capture on the phone's
  /// encoders. iOS has its own, and they differ.
  static bool get isAndroid => !kIsWeb && Platform.isAndroid;

  /// A native desktop build: Windows, Linux or macOS. Where the app is a
  /// window that stays running, so it tells the user things itself rather
  /// than being woken by a push to do it.
  static bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether typing means an on-screen keyboard: a phone or tablet, the app
  /// or a browser on one. There a field that takes focus by itself throws the
  /// keyboard up over half the screen before anyone asked to type.
  ///
  /// [defaultTargetPlatform] rather than [Platform], since in a browser it is
  /// the device's OS.
  static bool get typesOnScreen =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  /// Whether streams and Rift's own sounds can play on a device apart from
  /// the call's: where Rift plays both itself, on a device it opens (the watch
  /// connection's sound player, the cue player). Elsewhere a share's sound
  /// comes through the call, and the sounds play on the system's default.
  /// The Mac plays both through CoreAudio (not yet driven on a Mac).
  static bool get splitsSoundOutputs =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether a muted call closes the mic through the audio engine's own mute
  /// (`EngineMicMute`): on the Mac, where stopping the mic track leaves the
  /// device recording.
  static bool get mutesMicInAudioEngine => !kIsWeb && Platform.isMacOS;

  /// Whether the call shortcuts work with Rift in the background: the
  /// Windows hook, the Linux desktop's portal, and the Mac runner's event tap
  /// once Input Monitoring is allowed ([hookNeedsPermission]; driven on a Mac
  /// Dec 2 2026).
  static bool get hearsShortcutsAnywhere =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether the runner hooks keys and mouse buttons itself, from any app, and
  /// reports them on `rift/ptt_keys` (`KeyHook`): the Windows hook and the Mac
  /// event tap. On Linux the desktop delivers the keys instead.
  static bool get hooksKeys =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS);

  /// Whether that hook hears nothing until the user allows it in the system's
  /// settings: macOS's Input Monitoring. Until then the keys work only in
  /// Rift's window, and Settings says so, with a way to the pane.
  static bool get hookNeedsPermission => !kIsWeb && Platform.isMacOS;

  /// Whether the last stretch of a call can be kept for clips: where Rift
  /// taps libwebrtc's playout (`native/call_clip`), in the runner on Windows
  /// and Linux, and on the Mac through flutter_webrtc's audio processing
  /// (not yet driven on a Mac). The phones and the browser play the call
  /// where Rift cannot reach it.
  static bool get clipsCalls =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether a screen share can carry the computer's audio.
  ///
  /// Windows has WASAPI loopback and Linux has PulseAudio monitors. A Mac has
  /// ScreenCaptureKit's audio of whatever Apple's picker chose: every app's
  /// for a screen, the window's app's for a window, Rift's own left out
  /// (`rust/src/sharing/audio/macos.rs`; not yet driven on a Mac). Elsewhere
  /// the toggle is hidden and the share is video only rather than a toggle
  /// that does nothing.
  static bool get capturesSystemAudio =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether an application's sound can be shared on its own, picked from a
  /// list of what is playing (the sound share). Windows lists processes and
  /// Linux PulseAudio streams. A Mac's would have no picture for its sound
  /// to follow: it would pick the app in Apple's picker, which is not built,
  /// so there the button is left out.
  static bool get sharesSoundAlone =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux);

  /// Whether WebRTC records the mic through the OS's own echo canceller.
  ///
  /// On Windows it does whenever echo cancellation is on, and that canceller
  /// gives no microphone audio while nothing is played out — which WebRTC
  /// does not allow for. See `_CaptureReviveMixin` in the LiveKit cubit. The
  /// Mac's (Apple's voice processing) is turned off for WebRTC's own
  /// (`third_party/flutter_webrtc`, patch 7).
  static bool get recordsThroughOsEchoCanceller =>
      !kIsWeb && Platform.isWindows;

  /// Whether H264 is only ever encoded on the GPU here, never on the CPU
  /// (`ARCHITECTURE.md`, "Encoding a share on the GPU"), so the codec is
  /// offered only where a GPU encoder works. Rift encodes it itself: through
  /// FFmpeg's NVENC, AMF or Quick Sync on Windows, its NVENC or VAAPI on
  /// Linux, and VideoToolbox's hardware encoder on the Mac (not yet driven on
  /// a Mac).
  static bool get encodesH264OnGpuOnly =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether a release of Rift can replace itself here (`rust/src/updater`):
  /// Velopack's installer on Windows, its AppImage on Linux and its
  /// `Rift.app` on macOS (driven on a Mac Dec 2 2026). Whether this particular
  /// copy was installed that way is `UpdateRepository`'s answer.
  static bool get selfUpdates =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether the settings mic test reads the microphone itself rather than
  /// through WebRTC, which records nothing outside a call. Windows, Linux and
  /// macOS have the reader (see `mic_test_capture.dart`; CoreAudio on the
  /// Mac, driven outside a call Dec 1 2026); elsewhere the test keeps to
  /// WebRTC.
  static bool get micTestReadsDevice =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether the settings mic test plays the microphone back, and so mutes
  /// and deafens you while it runs: where it reads the device itself, and in
  /// the browser, whose own track can simply be played. Android would need a
  /// player of its own.
  static bool get micTestPlaysBack => kIsWeb || micTestReadsDevice;

  /// Whether Rift's own sounds can be played on a chosen output device. The
  /// audio player cannot pick one on the desktop, so Windows, Linux and macOS
  /// play them through the Rust library (`api/cue.rs`; CoreAudio on the Mac,
  /// driven there Dec 1 2026); elsewhere they stay on the player and the
  /// system's choice.
  static bool get playsCuesOnChosenOutput =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether a chat sound plays through the chat video player rather than
  /// the audio player: the Mac, where the audio player writes the bytes it is
  /// handed to the temporary folder, and an attachment is decrypted message
  /// content that never goes to disk (`ChatSoundPlayer`; driven on a Mac
  /// Dec 1 and Dec 4 2026).
  static bool get playsChatSoundAsClip => !kIsWeb && Platform.isMacOS;

  /// Whether a soundboard clip in Ogg plays only through the Rust library,
  /// even on the default device. Windows has no Ogg reader for a desktop app,
  /// and the audio player goes through the same Media Foundation, so it played
  /// such a clip as silence (`rust/src/clips/sound_ogg.rs`). The Mac's
  /// AVFoundation, the audio player's there, reads no Ogg either.
  static bool get playsOggOnlyThroughRust =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS);

  /// Whether a chat sound in Ogg or WebM is decoded by the Rust library
  /// before it plays (`PlayableChatSound`): where Ogg is not read, as for
  /// [playsOggOnlyThroughRust], and the Mac reads no WebM either, which a
  /// voice message recorded on the web is. Windows takes the same path for
  /// both, so neither rests on what Media Foundation has installed.
  static bool get decodesChatSoundsInRust =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS);

  /// Whether a WebM sound the Rust library cannot decode is handed to the
  /// system's player as it came. Rift's reader takes WebM Opus and nothing
  /// else; Media Foundation reads Matroska with other codecs too, and the
  /// Mac's player reads no WebM at all.
  static bool get playsUndecodedWebm => !kIsWeb && !Platform.isMacOS;

  /// Whether every soundboard clip plays through the Rust library, on the
  /// default device too, whatever its format. The Mac's audio player is
  /// AVFoundation's, which tells a file's format by its name, and the
  /// soundboard's cache names its files by a hash: every clip played on the
  /// default device failed to load there (Dec 1 2026). The Rust library
  /// decodes them all on the Mac (Extended Audio File Services, and Ogg
  /// itself).
  static bool get playsSoundboardOnlyThroughRust => !kIsWeb && Platform.isMacOS;

  /// Whether a call heard before the microphone has run plays at 16 kHz.
  ///
  /// The desktop WebRTC library flutter_webrtc ships always installs a
  /// render pre-processor, so every frame played is rebuilt from the audio
  /// processing module's copy, and that copy runs at 16 kHz until something
  /// has been recorded. See `PlayoutWarmup`. flutter_webrtc's Mac
  /// `AudioManager` installs one too, so the Mac may do the same, but it has
  /// not been measured there, and the warm-up restarts the Mac's audio engine
  /// (and Apple's voice processing with it); off there until it is.
  static bool get playoutFollowsMicRate =>
      !kIsWeb && (Platform.isLinux || Platform.isWindows);

  /// Whether WebRTC lists the system default as an audio device of its own.
  ///
  /// Its PulseAudio module puts an extra "default: …" entry, named after the
  /// default device, first in both lists, and that entry opens whatever the
  /// system default is at the time — following it when it changes, mid-call
  /// included. So on Linux it
  /// *is* "System default", rather than a second copy of a device to pick.
  /// The Mac's (the AudioEngine module flutter_webrtc runs there) puts one
  /// first too, with the id "default" and the default device's name, which
  /// leaves the engine on the system's default route as it moves (read from
  /// libwebrtc's `audio_engine_device.mm`; driven on a Mac Dec 5 2026, the
  /// call following the default output as it moved).
  /// See `AudioDevices.systemDefault`.
  static bool get listsDefaultAudioDevice =>
      !kIsWeb && (Platform.isLinux || Platform.isMacOS);

  /// Whether Rift has to watch for audio devices coming and going itself.
  /// WebRTC never reports a change on Linux, where its device observer is
  /// not implemented, and on Windows it did not report the default changing
  /// (Windows 10 VM, Nov 29 2026), which a call on "System default" follows
  /// ([followsDefaultAudioDeviceByHand]). On the Mac its module reports
  /// devices added and removed but never the default moving, which renames
  /// its default entry, and nothing while it is not running; CoreAudio's own
  /// notifications carry them there. Elsewhere `Hardware.onDeviceChange`
  /// carries them.
  static bool get watchesAudioDevicesItself =>
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  /// Whether a call on "System default" has to be moved to a new default by
  /// Rift. WebRTC's device module on Windows opens the endpoint it was given
  /// by id and stays there; on Linux and the Mac its default entry follows
  /// the system, and in a browser the browser does. See
  /// `AudioDevices.movedTo`.
  static bool get followsDefaultAudioDeviceByHand =>
      !kIsWeb && Platform.isWindows;

  /// Whether the OS lowers other applications' volume during a call.
  ///
  /// Windows does, and keeps the choice in its own Sound window; nothing else
  /// Rift runs on has the behaviour. The settings pane explains it and opens
  /// that window there, and shows nothing about it elsewhere.
  static bool get ducksOtherApps => !kIsWeb && Platform.isWindows;

  /// Whether push-to-talk can be offered at all.
  ///
  /// Windows has a keyboard hook that sees the key in any app. Linux has the
  /// desktop's GlobalShortcuts portal for that, and falls back to the key
  /// working only while Rift is focused where the portal is missing. macOS
  /// has the runner's event tap, which hears other apps once Input Monitoring
  /// is allowed, and the key works in Rift's window until then (driven on a
  /// Mac Dec 2 2026).
  static bool get hasPushToTalk =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether push-to-talk asks the desktop for the key, through the
  /// GlobalShortcuts portal, rather than taking it with a hook — so there is a
  /// one-time permission prompt to warn about.
  static bool get pushToTalkAsksDesktop => !kIsWeb && Platform.isLinux;

  // ── Screen share ──────────────────────────────────────────

  /// Whether the share's source is chosen in Rift's own dialog.
  ///
  /// Linux under Wayland asks the desktop's portal instead, so there is no
  /// list to show up front and nothing to require before starting. X11 lets
  /// Rift list every window itself. A Mac asks Apple's picker: ScreenCaptureKit
  /// lists only the picker's placeholder, never the screens, and capturing
  /// without the picker brings macOS's recurring prompt to allow it.
  static bool get picksShareSourceInApp =>
      !kIsWeb && !(Platform.isLinux && _underWayland) && !Platform.isMacOS;

  /// Whether a share can be captured on the GPU, so the choice is offered.
  ///
  /// Every Windows build, whatever its GPU: the share takes Rift's own
  /// capture there by default, and turning it off is always safe. Linux
  /// only under Wayland, where Rift has its own capture. Every Mac: a share
  /// in H264 or H265 takes Rift's own ScreenCaptureKit stream, its pictures
  /// staying on the GPU for VideoToolbox; off, libwebrtc's capturer reads them
  /// from memory (not yet driven on a Mac).
  static bool get capturesShareOnGpu =>
      !kIsWeb &&
      (Platform.isWindows ||
          (Platform.isLinux && _underWayland) ||
          Platform.isMacOS);

  /// Whether Rift runs the desktop's window picker itself, before the share,
  /// to learn which app the window belongs to (`WindowSharePortal`). Only
  /// GNOME and KDE save that where Rift can read it; elsewhere under Wayland
  /// the capture asks with no app known, and the sound is picked in the
  /// share dialog.
  static bool get picksShareWindowItself =>
      !kIsWeb && Platform.isLinux && _underWayland && _savesPickedApp;

  /// Whether a window share's sound is picked after the window, from a guess
  /// at its app (`ShareSoundMatch`), and can be remembered per app: Linux,
  /// where the window's app is known — X11, or [picksShareWindowItself]. A
  /// Mac needs no guess: ScreenCaptureKit records the picked window's app.
  static bool get matchesWindowSound =>
      !kIsWeb && Platform.isLinux && (!_underWayland || _savesPickedApp);

  /// The test libwebrtc makes before choosing the portal over X11.
  static bool get _underWayland {
    final env = Platform.environment;
    return (env['XDG_SESSION_TYPE'] ?? '').startsWith('wayland') &&
        env.containsKey('WAYLAND_DISPLAY');
  }

  /// GNOME or KDE, whose ScreenCast portals save a picked window's app.
  static bool get _savesPickedApp {
    final desktops = (Platform.environment['XDG_CURRENT_DESKTOP'] ?? '')
        .toUpperCase()
        .split(':');
    return desktops.contains('GNOME') || desktops.contains('KDE');
  }

  /// Whether the source list can show a thumbnail of each window: Windows,
  /// and Linux under X11, whose capturers take a picture on the spot.
  static bool get hasShareThumbnails =>
      !kIsWeb && (Platform.isWindows || (Platform.isLinux && !_underWayland));

  /// Whether a share of a whole screen can leave the cursor out while a game
  /// has locked the mouse (`ShareCursor.auto`): Windows, where such a game
  /// hides it only in its own window. Elsewhere Auto draws it.
  static bool get hidesShareCursorInGames => !kIsWeb && Platform.isWindows;

  /// Whether a screen share's sound is picked by hand: every app but Rift,
  /// or one PulseAudio stream. Linux cannot tell which app a window's sound
  /// comes from; Windows finds it by the window's process, and takes every
  /// app's but Rift's for a whole screen. A Mac takes the sound of what
  /// Apple's picker chose, the same way round, so it lists nothing.
  static bool get picksShareAudioSource => !kIsWeb && Platform.isLinux;

  /// Whether an audio source's `index` is a process id rather than a
  /// PulseAudio sink input. Windows lists what is playing by process and
  /// captures one by its id; Linux lists sink inputs; a Mac lists nothing
  /// ([picksShareAudioSource]).
  static bool get listsAudioSourcesByProcess => !kIsWeb && Platform.isWindows;
}
