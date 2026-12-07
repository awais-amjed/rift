# Rift on macOS — design

Nov 30 2026. Proposed; the owner approves this before anything is built. Branch
`macos`, off `dev` at the v2.2.0-beta.14 release commit.

## Why

Rift runs on Linux, Windows, Android and the web. A Mac user today has only the
web app. The owner wants Rift as a real Mac app, at the same level as the Linux
and Windows apps, before the HN/reddit launch draws people in who expect one.
No rush: everything is built first, then released once.

## Goals

- A native Apple Silicon Mac app with the same features as the Linux and Windows
  apps: chat, voice, video, screen and window sharing with sound, watching
  shares, the noise models and mic volume, push-to-talk and call shortcuts that
  work anywhere, the soundboard and call clips, chat video and sound, the menu bar
  icon, start at login, self-update, the app log and crash reports.
- Released from the same tag as every other platform, with a download on
  joinrift.app.
- Every rule in `AGENTS.md` holds on macOS too, above all the privacy ones:
  nothing decrypted written to disk, no secret in a log.

## Non-goals

- Apple's Developer ID signing and notarization. The owner buys the Apple account
  once there are enough users. Until then Gatekeeper's first-open warning is the
  user's to click through; the download page says how.
- Intel Macs. Apple Silicon only for now (the Ceva DPDFNet runtime is x86 anyway).
- The Mac App Store, and with it the app sandbox.
- iOS. It shares the `darwin` plugin code but is its own project.
- Windows-only features with no Mac meaning: ducking, the D3D device-loss
  restart, trusted roots, WinRT toasts.

## Anti-goals

What would make this a failure even if the app opens:

- **Losing who you are on update.** Rift keeps its seed in secure storage. If an
  update can no longer read it, the user is signed out of every server. Every
  update must keep the keychain items and the mic, camera and screen-recording
  permissions.
- Decrypted chat audio or video landing on disk (audioplayers does this on macOS
  today; see Workstream D).
- Call keys printed by Apple's WebRTC build to stderr or the unified log.
- A Mac-only fork of shared code. A feature gets a macOS branch in the existing
  shape (`HostPlatform` getter, per-OS Rust module, runner channel), not a
  parallel implementation of the whole feature.

## Constraints

- **One Mac.** The owner's Mac mini: M2, 8 GB, macOS 27.2, Xcode 27.2, a display
  and a logged-in session. It also runs the owner's Rift server, a music bot and
  Frigate in Colima (5 GB). Anything run on it needs the owner's OK each session;
  builds happen when nobody is in a call. Code and build output live on its
  external disk (APFS); only the Flutter SDK and Xcode are on the internal disk.
- **Rust is built on the Linux laptop**, cross-compiled for `aarch64-apple-darwin`
  as a static library against a copy of the Mac SDK (proven Nov 30: the whole
  crate, LiveKit's WebRTC included, compiles; 810 MB `.a`). The Mac only links it.
  Rust tools never go on the Mac.
- **Swift Package Manager, no CocoaPods.** CocoaPods' trunk goes read-only on
  Dec 2 2026 and Flutter is moving to SPM. Every outside plugin with Mac code has
  a `Package.swift`; our own `rust_lib_rift` becomes one.
- **Unsigned by Apple**, so no Apple Team ID: no data-protection keychain, no
  keychain access groups, no notarization.
- Releases are built by CI from the version tag, like every other platform
  (owner). CI's Mac builds the Rust crate natively; the laptop cross-build is for
  day-to-day work only.

## Approaches considered

**Where things are built**
1. *Everything on the Mac mini.* Rejected: 8 GB with 5 GB held by Colima puts a
   Rust + WebRTC build in swap, which the owner limits for SSD wear.
2. *Everything in CI.* Rejected for day-to-day work: 15–40 minutes per change
   and a push for every test build. Kept for releases.
3. **Rust on the laptop, Flutter and Xcode on the Mac** (chosen by the owner).
   Hot reload works on the Mac; Rust rebuilds in seconds on the laptop.

**How the work is split**
1. *All at once, one branch.* Rejected: one huge change nobody can test.
2. *Foundation first, then features in parallel, then merge and test one at a
   time* (chosen by the owner). A foundation stops every parallel coder hitting
   the same "does not build" wall and fixing it differently.

**Plugin integration:** SPM over CocoaPods (owner), reasons above.

## Decisions

Marked *(owner)* where the owner decided, *(proposed)* where this document
decides and the owner can overrule.

- *(owner)* Full parity before the first release, screen sharing included: Rift's
  own encoding on the Mac (Workstream I), not only LiveKit's built-in encoders.
  Unsigned. SPM. Rust built on the laptop. Work in parallel branches off `macos`,
  merged and tested one at a time. Releases built in CI.
- *(owner)* **Minimum macOS 15 (Sequoia)**, raised from 13 to 14 on Dec 1 2026
  for Apple's share picker, and to 15 on Dec 7 2026 because GitHub no longer
  runs macOS 14, so nothing could start Rift there before a release.
  ScreenCaptureKit lists only the picker's placeholder, never the screens, and
  capturing without the picker brings macOS's recurring prompt to allow it, so a
  share is picked in Apple's picker (`HostPlatform.picksShareSourceInApp` is
  false, as under Wayland), which needs 14. The minimum rises if a package needs it (Firebase may). Only macOS 27 can
  be tested by hand; CI starts the app on GitHub's macOS 15 and 26 images as a
  smoke check, so the oldest macOS Rift supports is started before every
  release.
- *(proposed)* **No app sandbox, no hardened runtime.** The sandbox blocks the
  global event tap for push-to-talk, Velopack replacing the app, and loading the
  downloaded ONNX Runtime library. Discord and Slack outside the App Store run
  unsandboxed. Entitlements keep only what is meaningful without the sandbox
  (audio input and camera usage strings live in `Info.plist`).
- **A stable signature of our own**, never ad hoc. macOS ties keychain access and
  privacy permissions to the signature's designated requirement, so with a stable
  certificate an update keeps both; with ad hoc signing every update would look
  like a new app. Gatekeeper still warns on first open, as for any un-notarized
  app. Two self-made certificates:
  - *(owner)* **Release certificate, on the laptop only**, like the release key.
    Whoever holds it can make an app macOS treats as Rift: it gets Rift's
    privacy permissions, and its keychain prompt for Rift's seed looks like the
    one after any update. CI builds the unsigned app; `sign_release.sh` signs it on the
    laptop with `rcodesign` (Rust, runs on Linux) before the Mac package and its
    feed are made and signed. Workstream H worked out the order (Dec 1 2026):
    `vpk` cannot pack for the Mac on Linux, so CI's Mac packs the app unsigned
    and without a delta, and the laptop signs the app inside that package, packs
    it again around the signed app and makes the delta, the download zip and
    the feed's digests (`RELEASING.md`, *The Mac app*).
  - *(proposed)* **Dev certificate with its own bundle id**
    (`com.codingfries.rift.dev`, display name "Rift Dev"), on the Mac mini for
    everyday builds. A work-in-progress build can then never read a real Rift's
    keychain items, and the two keep separate data and permissions.
- *(proposed)* **Legacy login keychain.** `flutter_secure_storage` on macOS is
  given `MacOsOptions(usesDataProtectionKeychain: false)`; the data-protection
  keychain needs a Team ID.
- *(owner, Dec 1 2026)* **A password prompt once per update is accepted.** With
  no Team ID the keychain ties an item to the exact build, so after an update
  macOS asks for the login password before Rift reads its seed (seen in Phase 0,
  stop-check 5); "Always Allow" quiets it until the next update (seen again
  Dec 2 2026, on two updates in a row). It is once per item, not per update:
  a new build asked at the start for the seed and again at the first backup
  export, for the items the start had not read (Dec 7 2026). Rift Dev
  instead keeps its secrets in a file in its own folder
  (`RIFT_MAC_SECRETS_IN_FILE`, set by `scripts/macos/run.sh`), since it is
  rebuilt all day. The Apple account would end the prompt; that stays a later
  choice.
- *(proposed)* **Runner code in Objective-C / Objective-C++**, not Swift, except
  the two Flutter template files. Objective-C can be syntax-checked on the laptop
  with clang against the Mac SDK and the FlutterMacOS / WebRTC headers, so the
  parallel coders can check their native code without the Mac. Swift cannot.
- *(proposed)* The bundle is `Rift.app`, executable `RiftChat` (Windows' name,
  for RivaTuner-style per-exe rules), bundle id `com.codingfries.rift`, Velopack
  id `CodingFries.Rift`, channel `osx`.
- *(proposed)* Mac conventions over Windows ones: closing the window keeps Rift
  running (Dock and menu bar icon), Cmd+Q quits; the live-mic badge is the Dock
  badge; the menu bar icon is the tray. A quit waits for Rift to leave the call
  without refusing it, which would stop a logout (`Native/RiftQuit.h`, Dec 5
  2026).

## Phase 0 — foundation (one person, before any parallel work)

Ends with: the app builds on the Mac, opens, signs in, chats, joins a voice call,
shares a screen through LiveKit's own capture, and every not-yet-ported feature is
hidden the way the web build hides it. Contents:

1. **Rust crate builds for macOS from the repo**, not a scratch copy: `serde` /
   `serde_json` moved to the desktop dependency table (`watching/receive_report.rs`
   needs them there).
2. **`rust_lib_rift` as a Swift package** that links a static library built
   elsewhere, replacing the podspec's cargokit script phase on macOS. It must
   carry what the podspec did (`-force_load` of the library) plus what the podspec
   never declared and a WebRTC static library needs: the system frameworks and
   libc++. The Linux/Windows/Android build is untouched.
3. **A Mac build kit**: one script on the laptop that cross-compiles the Rust
   library and copies the repo and the library to the Mac's work folder; one on
   the Mac that builds or runs (`flutter run -d macos`) with the Dart package
   cache and every build output on the external disk, and signs with the Rift
   certificate.
4. **The runner's ground rules**: macOS 15; sandbox and hardened runtime off;
   `Info.plist` usage strings for mic, camera, local network; `PRODUCT_NAME` and
   executable name; the command line passed to Dart (`--minimized`,
   `--rift-profile=`); `applicationShouldTerminateAfterLastWindowClosed` false.
5. **Secure storage options** for macOS (legacy keychain), and a check that an
   update keeps the seed without a prompt: build, sign in, then change code,
   rebuild, re-sign with the same certificate and open it again. A re-sign of the
   same binary proves nothing. If macOS asks for the login password after an
   update, stop and bring it to the owner: keeping the seed outside the keychain
   or buying the Apple account are the choices, and both reshape the plan.
6. **First live checks**, each written up in `TESTING.md`: sign in, chat, voice
   with another client, a screen share watched by another client, and whether
   Apple's WebRTC build prints call keys to stderr or the unified log (read the
   log while a call with encryption runs). If it does, everything stops and it
   goes to the owner: the fix would be Rift's own WebRTC framework built in CI.
7. **Link check**: the Rust library carries LiveKit's libwebrtc and the app also
   links Apple's `WebRTC.framework` (flutter_webrtc). Confirm the two link and
   run side by side without clashing Objective-C classes or C++ symbols.
   They clashed (Dec 1 2026): the first start reported every `RTC…` class as
   implemented in both. The owner chose LiveKit's libwebrtc rebuilt with
   `rtc_objc_prefix="LK"`, by the `WebRTC builds` workflow on the LiveKit fork's
   branch `rift-webrtc-mac-lk`; `build_rust.sh` takes it from `RIFT_MACOS_WEBRTC`
   and refuses a library that still holds a plain `RTC…` class.
8. **The contracts below**, so parallel work agrees without talking.

### Contracts for the parallel work

- **A feature switches on through its `HostPlatform` getter** (or the gate it
  already has), never a new `Platform.isMacOS` scattered through widgets. The
  workstream that builds the native piece flips the getter.
- **Runner channels keep their names and messages.** A Mac runner piece answers
  the same `rift/...` channel the Linux and Windows runners do, with the same
  methods and arguments, so Dart does not change. In particular
  `rift/stream_texture` `create` takes `{lock, unlock}` function addresses and
  returns `{textureId, mark, takesGpuPictures}`; Rust's `watching/frames.rs` and
  the chat clip player feed it unchanged.
- **Runner pieces live in `macos/Runner/Native/`**, a folder Xcode builds whole
  (a synchronized group), so adding a file never edits the Xcode project, which
  merges badly. Each piece registers with one line in `RiftNative.m`, and
  `scripts/macos/check_native.sh` syntax-checks them all on the laptop. Proven on
  the Mac Dec 1 2026 (a file there built and ran).
- **Rust: one module per OS**, gated at the `mod` line (`audio/macos.rs` beside
  `linux.rs` and `windows.rs`), and a macOS dependency table in `Cargo.toml`.
  Shared CoreAudio code (device ids, output streams) lives in one Rust module
  that the audio workstreams use; Workstream A owns it and lands it first.
- **The noise filter's processing core is shared C++.** The Linux/Windows
  libwebrtc glue and the new Mac glue (flutter_webrtc's `AudioManager`
  `ExternalAudioProcessingDelegate`, which hands over 10 ms float buffers) are
  thin adapters around it, and both export the same `rift_noise_filter_*` C
  symbols Dart already looks up.
- **Each workstream owns its rows in `TESTING.md`, its doc lines (`CALLS.md`,
  `ARCHITECTURE.md`, `README.md`) and its unit tests**, per `AGENTS.md`.

## Phase 1 — workstreams (in parallel, each its own branch off `macos`)

Each lists its scope, then what "done" means before merge. None touches the Mac;
each passes `flutter analyze`, `flutter test`, the Rust cross-compile and the
clang syntax check of its native files on the laptop.

**A. CoreAudio services (Rust).** The shared CoreAudio module; then
`audio_endpoints` (device list with the ids WebRTC's Mac audio module uses),
`device_watch` (device and default changes), `cue` (chimes on the chosen
output), `mic_test` (read the mic, run `clean.rs`, play back), `watching/sound`
(a watched share's sound on the chosen output with `drift.rs`). Flips
`playsCuesOnChosenOutput`, `micTestReadsDevice`/`PlaysBack`,
`watchesAudioDevicesItself`, `splitsSoundOutputs` where they hold on Mac.
Lands first: B, C and D build on its output code.

**B. Noise models, mic volume, push-to-talk silence, call clip capture (runner +
Rust).** The Mac adapter for the shared noise filter core through
flutter_webrtc's `AudioManager` (capture post-processing for the filter and mic
volume, render pre-processing for call clips' playout tap); RNNoise; DPDFNet on
ONNX Runtime only (Microsoft's `osx-arm64` build, downloaded like on a computer
Ceva's runtime cannot run on; `ModelCatalog` learns the Mac file); `deep_filter`
and `ort` for macOS. Flips `MicVolume.adjustable`, `NoiseFilter.canSilence`,
`clipsCalls`.

**C. Sound with a share (Rust).** `sharing/audio` on macOS: ScreenCaptureKit
audio for a whole screen and for one app (`SCContentFilter`), Core Audio process
taps on 14.2+ where they give a cleaner per-app capture; the app list for the
share dialog (`list_sources`), or the sound of what Apple's picker chose (Workstream E).
Flips `capturesSystemAudio`.
*Built Dec 1 2026:* the sound of what Apple's picker chose, on the picker's
own `SCContentFilter`, and no process taps (they need a second permission,
"System Audio Recording", and a process the picker does not name before macOS
15.2) and no app list; the sound share (an app's sound alone) stays off on the
Mac (`sharesSoundAlone`). `CALLS.md`, *A Mac share's sound*.

**D. Watching and media in a runner texture (runner + Rust).** The Mac
`rift/stream_texture` plugin (CVPixelBuffer / Metal from Rust's I420 or NV12
frames); `RustWatch.available` on macOS, decoding through libwebrtc's own
VideoToolbox decoder first (H265 only if VideoToolbox decodes it in the watch
path); chat video in `clips` through AVFoundation (player from memory via a
resource loader over the pulled `Source`, poster through
`AVAssetImageGenerator`, `decode_sound` through AVAudioFile or ExtAudioFile,
`sound_ogg.rs` enabled); chat sound kept off disk on macOS (a branch in
`chat_audio_source.dart` like Linux's, or played through the Rust decoder).
Depends on A for output.

**E. Share picker and capture polish (Rust + Dart).** Phase 0 settled the
picker: Apple's (Dec 1 2026). A whole screen opens it on displays; a window goes
through libwebrtc's generic capturer, whose picker opens on displays with
windows a tab away, so opening it on windows is a fork patch here if wanted.
Then: what the share dialog says before Apple's picker appears, a picker
cancelled or failing, switching what you share (the picker again), and thread
QoS in `priority.rs`. No thumbnails and no Screen Recording first-run path: the
picker shows its own previews and grants access per share.

**F. Push-to-talk and call shortcuts anywhere (runner + Dart).** A `CGEventTap`
answering `rift/ptt_keys` / `rift/ptt_hooks` like the Windows hook (keys and
mouse buttons, held-key checks); the Input Monitoring / Accessibility permission
flow; in-window push-to-talk on macOS while the permission is off. Flips
`hasPushToTalk`, `hearsShortcutsAnywhere`. Built Dec 1 2026 on branch
`macos-f-ptt`, merged and driven on the Mac mini Dec 2 2026 (`TESTING.md`): listen-only taps (`RiftKeyHook.m`), so
Input Monitoring alone, asked for when a key or shortcut is first set; a Mac
key is named from the layout as Flutter names it and matched in the Windows
hook's codes (`mac_key_codes.dart`); in front the window acts on the call
shortcuts, so a tap macOS has silenced never leaves them dead in Rift. macOS tells a running app nothing when Input Monitoring changes, so a
grant takes effect, and the notice goes, only once Rift restarts: the notice
says so and has a Restart Rift button (`AppRestart`, `RiftRelaunch.m`), which
rejoins the call as an update does.

**G. App shell (runner + Dart + Rust).** `rift/window_seen` from window
occlusion; single instance per profile with link handoff (`rift://` and
`/join/` links); menu bar icon and close-to-hide; start at login (`SMAppService`)
with `--minimized`; the Dock badge for a live mic (`rift/mic_badge`); the log
file tee for Rust (`logging.rs`, `env_logger` for macOS); the crash handler
(Darwin signal context, or reading `~/Library/Logs/DiagnosticReports` the way
Windows reads its Event Log); GPU names for the diagnostics. Flips
`LoginLaunch.supported`.

**H. Packaging, self-update, release (scripts + CI + Rust + website).**
`updater` on macOS (Velopack's `.app`, the dependency table, its locator); a
`macos` job in `release.yml` (CI's Mac builds Rust natively) that uploads the
unsigned app; signing with the release certificate on the laptop
(`rcodesign`), then `vpk` packing for `osx` and signing the `osx` feed in
`sign_release.sh`, which also links the Mac download in announcements; the dev
certificate and bundle id for local builds; CI smoke starts on macOS 15 and 26;
the joinrift.app download card and the first-open Gatekeeper steps;
`RELEASING.md`. Flips `selfUpdates`. Merged and driven on the Mac mini Dec 2
2026 (`TESTING.md`): a release build installed in `~/Applications` updated itself
from a local feed, full then delta. Release builds are arm64 only, and the
Rust library is linked with `-export_dynamic`, since a release link otherwise
strips every symbol Dart looks up and the app opens black. A copy on another
drive than the home folder does not try to update (Velopack's move into place
is a rename) and Settings says to move it into Applications; one in
`/Applications` updated the same way (Dec 5 2026). Not yet run: the CI jobs,
the real certificate, Gatekeeper's first open.

**I. Rift's own share encoding on the Mac (Rust).** What `gpu_encoder` gives
Linux and Windows: H264 High and H265 through VideoToolbox
(`VTCompressionSession`), fed from ScreenCaptureKit's IOSurfaces without a CPU
copy, into the pass-through track; the rate gate, the step-down on a weak upload
and the codec ladder (`rate_gate`, `step_down`, `CODEC_LADDER.md`); 120 fps up
to 2K. Mostly a third backend beside FFmpeg's, so the `gpu_encoder` cfg grows to
macOS behind it. Flips `encodesH264OnGpuOnly` and `capturesShareOnGpu` where
they hold. Overlaps E on capture: E owns the source list, I owns the capture
stream.

## Phase 2 — merge and test (one at a time, on the Mac)

Order: A, G, B, D, C, E, I, F, H. Each merges into `macos`, builds on the Mac when
nobody is in a call, is driven live, and gets its `TESTING.md` row before the
next. The owner does by-hand steps (permission prompts, the system picker).
Last: a full pass like the Nov 30 pre-launch test, then `macos` merges into
`dev` and ships in the next release.

## Known risks to check early

- Apple's WebRTC (`WebRTC-SDK 150.7871.04`) is a different build from the
  desktop libwebrtc Rift patched. Unverified on it: call keys kept out of logs
  (Phase 0 item 6), the frame cryptor with no track (Rift patch 6 crashed
  without it on Windows), `getStats` on a closed connection (patch 4).
- ScreenCaptureKit's system picker is on by default in LiveKit's capturer, and
  `get_source_list` then returns only its placeholder (seen Dec 1 2026), so Rift
  uses the picker (Workstream E).
- The mic goes through Apple's voice processing (VPIO), which flutter_webrtc's
  Mac audio engine turns on by default. Fed speech through a BlackHole virtual
  mic (Dec 1 2026, Mac mini, no real mic), it removed the voice: the mic read
  −28 dB while what VPIO passed to the call fell from −63 to −118 dB within
  about 30 s, and the laptop heard nothing. With VPIO bypassed
  (`setIsVoiceProcessingBypassed`) the laptop heard −28 dBFS, and mute still
  silenced it. The bypass resets whenever the engine restarts, on joining and
  on every unmute, so it has to be set again after each. Not yet tried with a
  real mic. **Resolved by Workstream B (Dec 1 2026): VPIO is off.** The
  bypass reset is the module recomputing it from every track's echo and noise
  requests (webrtc-sdk m150, `audio_engine_device.mm`), so it cannot be made
  to last; `setPlatformVoiceProcessingAllowed:NO`, right after the factory is
  made (flutter_webrtc patch 7), removes VPIO for good and has the module run
  WebRTC's own echo canceller, noise suppressor and gain control in software,
  as on Linux and Windows, with Rift's models and mic volume after them. Since
  Dec 6 2026 the call runs on WebRTC's CoreAudio module instead of the
  AVAudioEngine one (patch 7 again): the engine module ran the mic and the
  speakers through one device unit, so the two on separate devices failed,
  and closing a muted mic meant restarting its engine, a gap in everything
  the Mac played at each mute. The CoreAudio module opens each on its own
  device and lets go of the mic itself when muted; Rift's own build of
  `WebRTC.framework` gives each side its own IOProc on one device too
  (`CALLS.md`). Chosen over
  keeping VPIO because the settings then mean the same on every desktop, a
  share's sound through the call is not voice-processed, nothing turns other
  apps or Rift's own cues and watched sound down (A's risk 3), and the switch
  lasts. Echo cancellation is WebRTC's AEC3 either way the setting is on. Cost
  if wrong: AEC3 may leave more echo than Apple's tuned canceller on a
  MacBook's own speakers and mics; the remedy would be a setting that puts
  the call back on the AVAudioEngine module with Apple's processing allowed
  (the CoreAudio module has none). Not yet driven on a Mac.
- flutter_webrtc's Mac code lacks Rift's patches 4 (`getStats` on a closed
  connection) and 6 (frame cryptor with no track); each workstream that touches
  that code checks whether the crash exists there and ports the patch if so.
  Checked by Workstream B (Dec 1 2026): neither crash exists there
  (`third_party/flutter_webrtc/RIFT_PATCHES.md`).
- Flutter's SPM support is younger than its CocoaPods support; a plugin that
  misbehaves under it would need CocoaPods for that plugin alone.
- `window_manager` / `nativeapi` claim macOS support but Rift's use of them has
  never run there (Workstream G).

## Answered by the owner (Nov 30)

Share parity in this release (Workstream I). Release certificate on the laptop.
Releases built in CI. Minimum macOS 15 (14 until Dec 7 2026), raised if a package needs it.

## Left to the builder

How the Swift package links a prebuilt static library (binary target in an
xcframework, or linker flags on a local package); the Mac build kit's shape; how
each native piece is split into files; which CoreAudio API each output uses; test
cases; the order of work inside a workstream.
