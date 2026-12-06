# flutter_webrtc, kept here and patched

The Flutter WebRTC plugin, `flutter_webrtc` 1.6.3, as published on pub.dev
(MIT — see `LICENSE`). The example, tests and upstream's docs are left out. The app uses this copy through `dependency_overrides` in its own
`pubspec.yaml`, so `livekit_client` and `dart_webrtc` stay as they are.

## The patches

1. **WebRTC's `WebRTC-MediaTaskQueuePriorities` is always on**
   (`common/cpp/src/flutter_webrtc_base.cc`, marked `RIFT PATCH`). See
   *Thread priorities* below.

2. **Android's screen capture takes a size** (`GetUserMediaImpl.captureSize`,
   marked `RIFT PATCH`). Upstream always captures the whole screen and ignores
   the constraints, so a phone's share could not go out smaller. A constraint
   of Rift's own, `riftShortSide`, sets the short side, and the screen's shape
   is kept. Without it the capture is what it always was (`CALLS.md`, *A
   phone's share*).

3. **Android's screen capture repeats its last frame on a still screen**
   (`OrientationAwareScreenCapturer`, marked `RIFT PATCH`). Android delivers a
   frame only when the screen changes, so a viewer arriving at a still screen
   left the encoder nothing to start on and saw black until something moved.
   After a second with no frame it calls WebRTC's own
   `SurfaceTextureHelper.forceFrame`, once a second, and gives the repeat a new
   time (`CALLS.md`, *A phone's share*).

4. **`getStats` refuses a disposed connection** (`common/cpp/src/flutter_webrtc.cc`,
   marked `RIFT PATCH`). Disposing closes the connection and leaves it in the
   map for a later close, and a track's stats read its receivers through a
   pointer the close emptied. So a stats poll landing as a call ended took the
   whole app down with a segfault (seen Nov 6, Linux, leaving a call). It now
   answers with the error a missing connection gets, which the pollers ignore.

5. **A new libwebrtc in `libwebrtc_version.ini` is downloaded**
   (`third_party/CMakeLists.txt`, marked `RIFT PATCH`). Upstream caches the zip
   by its asset name and skips the download when that file exists, so a machine
   that had built before kept the old headers and DLL. Moving to `.07`, the
   Windows build failed on a header `.04` lacks (Nov 13 2026). The zip's name
   now carries the version, and `libwebrtc/.rift_binary_version` records what
   was extracted, so a change downloads and extracts again. Verified the same
   day on Linux: a fresh build downloaded `.07`, and a wrong stamp made the next
   build extract again.

6. **A frame cryptor is refused for a sender or receiver with no track**
   (`common/cpp/src/flutter_frame_cryptor.cc`, marked `RIFT PATCH`). libwebrtc
   reads the track's kind while it builds one and never asks whether there is a
   track, and a sender whose track was removed is still listed by its
   connection. So a track unpublished before LiveKit set up its encryption took
   the whole app down with a segfault at address 0 (bug report, Nov 23 2026,
   Linux, mid-call). The call now answers with an error, as for a sender it
   cannot find; the receiver side also refuses a missing key provider, as the
   sender side already did. Reproduced Nov 24 on Linux by removing the mic's
   track just before the published event (the same trace as the report), and
   gone with this patch: the client stayed in the call.

7. **The Mac's call runs on WebRTC's CoreAudio device module, from Rift's
   own build of WebRTC.framework** (`FlutterWebRTCPlugin.m`, in
   `-initialize:`, marked `RIFT PATCH 7`, the same in the iOS and
   `common/darwin` copies, where `TARGET_OS_OSX` leaves it out; and the
   `WebRTC` binary in the macOS `Package.swift`). flutter_webrtc builds the
   Mac's call on WebRTC's AVAudioEngine module, chosen upstream for Apple's
   Voice Processing I/O. Rift turns that off (fed speech through a virtual
   mic, it took the voice away, Dec 1 2026), and without it the engine module
   did badly: it has one device unit for both directions, so a mic on another
   device than the speakers never opened (-3010, Dec 4 2026) or, steered onto
   an aggregate of the two, sent silence (a USB headset's mic and the Mac
   mini's speakers, Dec 6 2026); and closing a muted mic took its restart
   mode, which stopped everything the Mac played for 0.15 to 0.2 s at every
   mute and unmute (Dec 5 2026), a gap the owner heard and found bothersome.
   So the plugin asks for the CoreAudio module
   (`RTCAudioDeviceModuleTypePlatformDefault`):
   it opens the mic and the speakers each on its own device, WebRTC's echo
   canceller, noise suppressor and gain control run in software as on Linux
   and Windows, Rift's noise filter after them, and WebRTC stops recording by
   itself when the call stops sending the mic, so a mute closes it with
   nothing from Rift. One thing the module did wrong: with the mic and the
   speakers on one device (a headset) it ran both through one IOProc, which
   runs every stream of its device, so a mute left the mic running and
   macOS's mic indicator on, and an output with a mic of its own did the same
   beside another mic. That is in WebRTC's C++, so the Mac's `WebRTC.framework`
   is Rift's build of the very one webrtc-sdk publishes (150.7871.04: the same
   webrtc-sdk/webrtc commit and GN arguments, macOS arm64 only) with one
   patch to the module: each side has its own IOProc, even on one device, and
   each IOProc runs only its own side's streams
   (`kAudioDevicePropertyIOProcStreamUsage`). The same patch stops the module
   moving a side itself when the default changes or its device goes, on
   CoreAudio's thread, where it raced the call route's own moves (patch 8),
   and stopping a side on a device that has gone no longer waits 2 s for an
   IOProc that will not run. It is built on the branch
   `rift-webrtc-mac-framework` of Rift's fork of LiveKit's Rust SDKs, whose
   `RIFT.md` says how, and published there as a release, which
   `Package.swift` names with its checksum. The podspec still takes
   webrtc-sdk's: Rift builds with Swift Package Manager.

8. **The call's mic and speakers on the Mac** (`RiftCallRoute.m`, new, in all
   three copies, empty outside macOS; the `selectAudioInput`/
   `selectAudioOutput` and device-list hunks of `FlutterRTCMediaStream.m`, and
   the module's attachment, the hook after a peer connection is made and
   `setMicrophoneMuted` in `FlutterWebRTCPlugin.m`, marked `RIFT PATCH 8`;
   CoreAudio linked in `Package.swift` and the podspec). The CoreAudio module
   names a device by its place in its own list, "default" first and then
   CoreAudio's numeric ids, which change when a device comes back, and takes a
   new one only while that side is stopped. Rift names devices by CoreAudio
   UID on the Mac, as before, so `RiftCallRoute` gives the plugin its device
   lists by UID, translates a pick, and puts a side that runs on it by
   stopping and starting that side alone; the other plays or records on
   (patch 7's IOProcs). It is the only thing that moves a side (patch 7 keeps
   the module from it): on CoreAudio's device list or default changing, a
   side goes to its pick while that is there, else to the default, and a side
   on the default starts again on the new one; a stopped side is only
   pointed, so WebRTC starts it in the right place. A device another app
   holds for itself (hog mode) is refused, or passed over for the default,
   without trying it: starting a side there blocked for about 7 s before it
   failed. A side that will not start on its pick goes to the default and the
   pick is dropped, unless the device went meanwhile; an output that will start nowhere is tried again at the
   next change (a mic is left for WebRTC's next unmute, as the route cannot
   tell whether a mute came between). WebRTC sets the module up afresh, both
   sides on the default, with the first peer connection after none (the
   first call of a run, a rejoin, LiveKit's full reconnect), so the plugin
   tells the route after each one is made and it points both sides again.
   The module's own microphone mute is the device's hardware mute, for
   every app on the Mac, so `setMicrophoneMuted` does nothing there; nothing
   in Rift asks for it.

Patches 4 and 6 are not needed on the Mac, read Dec 1 2026 in this copy and in
webrtc-sdk's m150 source. Disposing a connection there removes it from the
plugin's map, so a stats poll after it finds nothing, and the closed native
connection answers stats by itself; and WebRTC's Objective-C frame cryptor
returns nil for a sender or receiver with no track rather than reading its
kind, so nothing crashes (the plugin then reports an id for a cryptor that
does not exist, which later calls refuse).

Nothing else differs. The desktop builds take their libwebrtc from
`third_party/libwebrtc_version.ini`, upstream's, and build the plugin's C++
from `common/cpp`. Android and iOS take theirs from their own package managers,
and the web uses the browser's, so patches 1, 4, 5 and 6 change Linux and Windows
only, 2 and 3 Android only, and 7 and 8 the Mac only.

## libwebrtc and call keys

From m150, WebRTC prints its INFO lines to stderr in every build type unless
told otherwise, and `LibWebRTCLogging::setMinDebugLogLevel` no longer reaches
that setting. `.03` therefore printed, among much else, the frame cryptor's
`raw_key` and `derived_key` every time a call's key was set — the channel's key.
On Linux an app started from the desktop has its stderr in the journal, so each
call left its channel's key there for anyone who can read that user's journal.
`.04` makes release builds of libwebrtc silent on stderr again. Rift could not
do this from its own code: the libwebrtc shared library does not export
WebRTC's logging configuration.

Found Oct 20 2026. Verified Oct 21 2026 on Linux: a call's stderr held one
`raw_key` and one `derived_key` line per join on `.03`, and none on `.04`.
The Windows build on `.04` joined an encrypted call in the VM the same day;
its stderr shows no libwebrtc lines on either version, so there is nothing to
count there.

Until 1.6.3 a patch here pinned `.04`. 1.6.3 downloads `m150.7871.07`, which
has #153 and three later changes (desktop capturer options, video frame
processors, a missing include), and drops a compromised eMudhra root from the
TURN/TLS roots, so the pin went (Nov 13 2026). It also moves Android to
`io.github.webrtc-sdk:android` `150.7871.04`, whose `.01` had printed the keys
to logcat; a phone's call the same day printed none.

## Thread priorities

libwebrtc starts the queues that decode and render a received video at
`THREAD_PRIORITY_TIME_CRITICAL` on Windows, above every thread of a game played
beside the call. With the field trial on, each media queue gets a priority for
its job: video above normal, the mic's Opus encoder highest. The plugin already
passes field trials when it initialises libwebrtc; this adds one, always, on
Linux and Windows (on Linux it changes nothing, since libwebrtc's real-time
request is refused there). `CALLS.md` has the measurements.

Verified Oct 25 2026 in the Windows 11 VM, watching a stream:
`VideoDecoderQueue` and `IncomingVideoStreamQueue` at 15 without it and 1 with
it, `AudioEncoderQueue` 0 and 2.

## When this can go

Patch 1 goes when libwebrtc gives media
queues these priorities by default (the trial is due to end by April 2027), or
when the plugin lets an app pass its own field trials. Patches 2 to 4 go when
upstream does the same: a sized and a repeated screen capture on Android, and
a `getStats` that checks for a closed connection; patch 5 when upstream caches
libwebrtc by version; patch 6 when upstream or libwebrtc checks for a track
before it builds a frame cryptor; patch 7 when webrtc-sdk's own build gives
each side of the CoreAudio module its own IOProc (then the module choice
stays, on webrtc-sdk's binary), or if Rift ever chooses Apple's voice
processing on the Mac; patch 8 with the CoreAudio module, or when the module
names devices by UID. With all eight gone, drop the
override and this folder. Whatever libwebrtc a new release brings, check a
call's stderr for `raw_key` once more.
