# macOS Phase 0 — foundation — implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rift builds on the Mac from the `macos` branch, opens, signs in, chats,
joins a voice call and shares a screen through LiveKit's own capture, with every
not-yet-ported feature hidden; the three stop-checks are answered.

**Architecture:** The Rust crate is cross-compiled on the Linux laptop into a static
library for `aarch64-apple-darwin`. `rust_lib_rift` becomes a Swift package that
force-loads it into the app, and Dart opens the Rust symbols from the process.
A small build kit copies the repo and the library to the Mac's work folder and
builds there with Flutter's Swift Package Manager integration, signed with a dev
certificate of our own under a dev bundle id.

**Tech Stack:** Rust (cargo, clang, the copied macOS SDK), Flutter 3.50.1 with SPM,
Xcode 27.2, Objective-C, POSIX shell, `codesign` / `security`.

**Spec:** `docs/macos/DESIGN.md` (Phase 0 section and Decisions).

**Changed while building (Dec 1 2026)** — the steps below are the plan as
written; the branch differs where the owner decided otherwise, and DESIGN.md
holds each decision:
- Minimum macOS is 14, not 13: shares go through Apple's own picker, which
  needs 14, instead of an in-app list.
- Rift Dev keeps its secrets in a file in its own folder, not the keychain,
  which asked for the login password after every rebuild. Release builds
  keep the login keychain.
- The Rust library is built on LiveKit's WebRTC with its Objective-C classes
  renamed `LKRTC…` (`RIFT_MACOS_WEBRTC`), since flutter_webrtc's
  `WebRTC.framework` brings the plain `RTC…` ones into the same process.

## Global Constraints

- Minimum macOS 13.0 everywhere it is stated (Xcode project, Package.swift).
- No app sandbox, no hardened runtime.
- Bundle `Rift.app`, executable `RiftChat`, bundle id `com.codingfries.rift`;
  dev builds `com.codingfries.rift.dev`, display name "Rift Dev".
- Never ad-hoc signed once Task 5 lands; dev builds use the dev certificate.
- SPM only; no Podfile, no CocoaPods.
- Runner code in Objective-C / Objective-C++; only `AppDelegate.swift` and
  `MainFlutterWindow.swift` stay Swift.
- No Rust tools on the Mac. Code and build output on the Mac's external disk;
  only the Flutter SDK and Xcode on its internal disk.
- Every Mac session needs the owner's OK; builds run when nobody is in a call.
- No machine paths, hosts or user names in committed files; scripts read them
  from the environment (`RIFT_MAC_HOST`, `RIFT_MAC_DIR`, `RIFT_MACOS_SDK`).
- Linux, Windows, Android and web builds unchanged: `flutter analyze` clean and
  `flutter test` green on the laptop after every task.
- Owner's standing rules: no secrets printed, commit locally only, no
  attribution lines, kill by PID only.

## Review Focus

1. **An update that changes code must keep the seed.** Rebuilt and re-signed with
   the same dev certificate, the app opens signed in with no keychain prompt
   (Task 7, step "keychain across a changed build").
2. **Call keys never reach a log.** Apple's WebRTC build is unproven: stderr and
   the unified log during an encrypted call must hold no key bytes (Task 7).
3. **Two WebRTCs in one process.** LiveKit's libwebrtc (in the Rust library) and
   Apple's `WebRTC.framework` (flutter_webrtc) must link and both work in one
   call: the call's audio through flutter_webrtc, the share through Rust (Task 6
   link check and Task 7 share check).
4. **A missing native piece must hide, not crash.** Opening every settings page,
   the share dialog and a call on macOS must raise no `MissingPluginException`
   or Rust "not available" error to the user (Task 6 walk-through).
5. **Dev and release builds never share secrets or data.** The dev build's
   keychain account and support folder differ from the release ones (Task 4
   test, Task 7 check).

---

### Task 1: Cross-build the Rust crate for the Mac from the repo

**Files:**
- Create: `scripts/macos/build_rust.sh`
- Create: `scripts/macos/xcrun` (stand-in for Apple's xcrun)
- Modify: `rust/Cargo.toml` (move `serde`, `serde_json` to the desktop table)
- Modify: `rust/src/screenshare/...` only if the build reports a new error

**Interfaces:**
- Produces: `scripts/macos/build_rust.sh [release|debug]` → writes
  `rust/target/aarch64-apple-darwin/<profile>/librust_lib_rift.a` and prints its
  path last; needs `RIFT_MACOS_SDK` (path of a `MacOSX*.sdk` copied from Xcode).
  Also prints the native-static-libs line to `rust/target/macos-link-libs.txt`.

- [ ] **Step 1:** Write `scripts/macos/xcrun`: answers `--show-sdk-path` with
  `$RIFT_MACOS_SDK`, `--show-sdk-version` with the version parsed from the SDK's
  `SDKSettings.json` (`Version`), anything else exits 1 with a message.
- [ ] **Step 2:** Write `scripts/macos/build_rust.sh`: `set -eu`; fail clearly
  when `RIFT_MACOS_SDK` is unset or missing; put `scripts/macos` first on `PATH`;
  `SDKROOT`, `MACOSX_DEPLOYMENT_TARGET=13.0`, `CC/CXX/AR_aarch64_apple_darwin`
  (`clang`, `clang++`, `llvm-ar`) with `--target=arm64-apple-macos13 -isysroot`;
  `cargo rustc --lib --target aarch64-apple-darwin --crate-type staticlib
  [--release] -- --print native-static-libs` with the print captured to
  `rust/target/macos-link-libs.txt`.
- [ ] **Step 3:** Run it before the Cargo change.
  Run: `RIFT_MACOS_SDK=<sdk> scripts/macos/build_rust.sh release`
  Expected: FAIL, `unresolved import serde` in `watching/receive_report.rs`.
- [ ] **Step 4:** Move `serde` and `serde_json` from the Linux+Windows table to
  the desktop table (`cfg(any(windows, linux, macos))`), keeping their comment.
- [ ] **Step 5:** Run Step 3's command. Expected: `Finished`, the `.a` path, and
  `macos-link-libs.txt` listing frameworks and `c++`. Then
  `cargo build --release` (Linux) still finishes.
- [ ] **Step 6:** `flutter analyze` clean; commit
  "Cross-compile the Rust library for Apple Silicon Macs".

### Task 2: `rust_lib_rift` as a Swift package, Rust opened from the process

**Files:**
- Create: `rust_builder/macos/rust_lib_rift/Package.swift`
- Create: `rust_builder/macos/rust_lib_rift/Sources/rust_lib_rift/rust_lib_rift.c`
  (empty translation unit with a comment saying why it exists)
- Create: `rust_builder/macos/rust_lib_rift/Sources/rust_lib_rift/include/rust_lib_rift.h`
  (empty public header; SPM's C targets need the folder)
- Create: `rust_builder/macos/rust_lib_rift/.gitignore` (`Frameworks/`)
- Modify: `lib/app_bootstrap.dart:74` (`RustLib.init` call)
- Create: `lib/logic/services/rust_library.dart`
- Test: `test/rust_library_test.dart`

**Interfaces:**
- Consumes: Task 1's `.a`, copied by Task 5 to
  `rust_builder/macos/rust_lib_rift/Frameworks/librust_lib_rift.a`.
- Produces: `ExternalLibrary? rustLibraryFor(TargetPlatform platform)` —
  `ExternalLibrary.process(iKnowHowToUseIt: true)` on macOS, `null` (FRB's default
  loader) everywhere else.

- [ ] **Step 1: Write the failing test** `test/rust_library_test.dart`:
  `rustLibraryFor(TargetPlatform.macOS)` is non-null; `rustLibraryFor` for
  `linux`, `windows`, `android`, `iOS` is null.
- [ ] **Step 2:** `flutter test test/rust_library_test.dart` — FAIL, not defined.
- [ ] **Step 3:** Implement `rustLibraryFor` in
  `lib/logic/services/rust_library.dart` (doc comment: the Mac links the library
  statically into the app through the Swift package, so its symbols are in the
  process, not in a `rust_lib_rift.framework` FRB would look for); call
  `RustLib.init(externalLibrary: rustLibraryFor(defaultTargetPlatform))` in
  `app_bootstrap.dart`, still behind `!kIsWeb`.
- [ ] **Step 4:** Test passes; `flutter analyze` clean.
- [ ] **Step 5:** Write `Package.swift`: tools 5.9; name `rust_lib_rift`;
  `.macOS("13.0")`; product `.library(name: "rust-lib-rift", targets:
  ["rust_lib_rift"])`; one C target `rust_lib_rift` whose `linkerSettings` are
  `.unsafeFlags(["-Xlinker", "-force_load", "-Xlinker", <absolute path of
  Frameworks/librust_lib_rift.a computed from #filePath>])`, `.linkedLibrary("c++")`
  and one `.linkedFramework` per framework in `rust/target/macos-link-libs.txt`
  (as of Nov 30: Foundation, AVFoundation, Security, CoreAudio, AudioToolbox,
  AppKit, CoreMedia, CoreGraphics, VideoToolbox, CoreVideo, OpenGL, Metal,
  MetalKit, QuartzCore, IOKit, IOSurface, ScreenCaptureKit, plus any the print
  adds). A comment says the podspec beside it is the CocoaPods path, left for
  anyone building with SPM off.
- [ ] **Step 6:** Commit "Link the Rust library into the Mac app through a Swift package".
  (Proven on the Mac in Task 6.)

### Task 3: The Mac runner's ground rules

**Files:**
- Modify: `macos/Runner.xcodeproj/project.pbxproj` (`MACOSX_DEPLOYMENT_TARGET`
  13.0 in every configuration)
- Modify: `macos/Runner/Configs/AppInfo.xcconfig` (`PRODUCT_NAME = Rift`,
  `EXECUTABLE_NAME = RiftChat`, `PRODUCT_COPYRIGHT = Copyright © 2026 Coding
  Fries`, last line `#include? "Local.xcconfig"`)
- Create: `macos/Runner/Configs/.gitignore` (`Local.xcconfig`)
- Modify: `macos/Runner/Release.entitlements`, `macos/Runner/DebugProfile.entitlements`
  (no `app-sandbox`; keep `device.audio-input`, `device.camera`; Debug keeps
  `cs.allow-jit`)
- Modify: `macos/Runner/Info.plist` (`CFBundleDisplayName` = `$(PRODUCT_NAME)`;
  existing mic, camera, local network strings checked to read as Rift's)
- Modify: `macos/Runner/AppDelegate.swift`
  (`applicationShouldTerminateAfterLastWindowClosed` → `false`)
- Modify: `macos/Runner/MainFlutterWindow.swift` (a `FlutterDartProject` whose
  `dartEntrypointArguments` are `CommandLine.arguments.dropFirst()`, handed to the
  `FlutterViewController`)

**Interfaces:**
- Produces: `Local.xcconfig` keys the build kit writes for dev builds:
  `PRODUCT_BUNDLE_IDENTIFIER`, `PRODUCT_NAME`, `CODE_SIGN_IDENTITY`,
  `OTHER_CODE_SIGN_FLAGS`.

- [ ] **Step 1:** Make the edits above.
- [ ] **Step 2:** Verify on the laptop: `grep -c "MACOSX_DEPLOYMENT_TARGET = 13.0"
  macos/Runner.xcodeproj/project.pbxproj` equals the count of
  `MACOSX_DEPLOYMENT_TARGET` lines; `grep app-sandbox macos/Runner/*.entitlements`
  prints nothing; `plutil`-free check: `python3 -c` parses both plists with
  `plistlib`.
- [ ] **Step 3:** Commit "Set the Mac app's name, minimum macOS and window behaviour".
  (Proven on the Mac in Task 6: `Rift Dev.app/Contents/MacOS/RiftChat` exists,
  `--rift-profile=x` reaches Dart, closing the window leaves it running.)

### Task 4: Secure storage on the Mac

**Files:**
- Modify: `lib/data/repositories/secure_storage_repository.dart:74-79`
- Test: `test/secure_storage_options_test.dart`

**Interfaces:**
- Produces: `MacOsOptions secureStorageMacOptions({String account =
  const String.fromEnvironment('RIFT_MAC_KEYCHAIN', defaultValue:
  'com.codingfries.rift')})` — `usesDataProtectionKeychain: false`,
  `accountName: account`. The build kit passes
  `--dart-define=RIFT_MAC_KEYCHAIN=com.codingfries.rift.dev` for dev builds.

- [ ] **Step 1: Write the failing test:** default options have
  `usesDataProtectionKeychain == false` and `accountName ==
  'com.codingfries.rift'`; `secureStorageMacOptions(account: 'x').accountName == 'x'`.
- [ ] **Step 2:** Run it — FAIL.
- [ ] **Step 3:** Implement; pass `mOptions: secureStorageMacOptions()` beside
  `aOptions` in the default `FlutterSecureStorage`. Doc comment: the
  data-protection keychain needs an Apple Team ID Rift does not have, and the
  account keeps a dev build's items apart from a real Rift's.
- [ ] **Step 4:** Test passes; full `flutter test`; `flutter analyze`.
- [ ] **Step 5:** Commit "Keep the Mac's secrets in the login keychain, apart per build".

### Task 5: The Mac build kit and the dev certificate

**Files:**
- Create: `scripts/macos/push.sh` (laptop)
- Create: `scripts/macos/run.sh` (Mac)
- Create: `scripts/macos/dev_cert.sh` (Mac, once)
- Create: `scripts/macos/README.md` (what each does, the environment it reads)

**Interfaces:**
- Consumes: Task 1's `build_rust.sh`; Task 3's `Local.xcconfig` keys; Task 4's
  `RIFT_MAC_KEYCHAIN`.
- Produces:
  - `push.sh [release|debug]` — builds Rust (Task 1), then `rsync -a --delete`
    the repo to `$RIFT_MAC_HOST:$RIFT_MAC_DIR/rift-app` excluding `build/`,
    `.dart_tool/`, `rust/target/`, `macos/Runner/Configs/Local.xcconfig`, and
    copies the `.a` to `rust_builder/macos/rust_lib_rift/Frameworks/` there.
  - `run.sh run|build` — on the Mac: `PUB_CACHE=$RIFT_MAC_DIR/pub-cache`; writes
    `Local.xcconfig` (dev bundle id, `PRODUCT_NAME = Rift Dev`,
    `CODE_SIGN_IDENTITY = Rift Dev`, `OTHER_CODE_SIGN_FLAGS = --keychain
    $RIFT_MAC_DIR/signing/rift-dev.keychain-db`); unlocks that keychain with the
    password in `$RIFT_MAC_DIR/signing/keychain-password` (mode 600, never
    printed); `flutter run -d macos` or `flutter build macos --debug`, both with
    `--dart-define=RIFT_MAC_KEYCHAIN=com.codingfries.rift.dev`.
  - `dev_cert.sh` — makes `$RIFT_MAC_DIR/signing/` (700), a random keychain
    password file, the `rift-dev` keychain, a self-signed code-signing
    certificate "Rift Dev" (openssl: RSA 2048, 10 years, `extendedKeyUsage =
    codeSigning`, `keyUsage = digitalSignature`), imported with `-T
    /usr/bin/codesign` and `set-key-partition-list -S apple-tool:,apple:`; adds
    the keychain to the user's search list (keeping every existing entry).

- [ ] **Step 1:** Write the three scripts and the README; `sh -n` each.
- [ ] **Step 2:** Ask the owner for the Mac session; run `dev_cert.sh` there.
  Expected: `security find-identity -p codesigning <keychain>` lists "Rift Dev".
  If codesign later refuses it as untrusted, hand the owner the one trust step
  (Keychain Access → the certificate → Trust → Code Signing: Always Trust).
- [ ] **Step 3:** Commit "Add the Mac build kit".

### Task 6: First build on the Mac, link check, nothing crashes

**Files:** whatever the build demands — expected: the generated
`macos/Flutter/` files and the `project.pbxproj` changes Flutter's SPM
integration writes (`FlutterGeneratedPluginSwiftPackage`), committed as
generated output with the source change that caused them.

- [ ] **Step 1:** Owner OK for the session, nobody in a call. `push.sh debug`;
  on the Mac `run.sh build`. Expected: `✓ Built build/macos/Build/Products/Debug/Rift Dev.app`.
  Note peak memory (`/usr/bin/time -l` max RSS) and build time.
- [ ] **Step 2:** If the link fails on duplicate Objective-C classes or C++
  symbols between `librust_lib_rift.a` and `WebRTC.framework`, stop and report
  (DESIGN.md Phase 0 item 7). Missing compiler-rt symbols
  (`___isPlatformVersionAtLeast`) are fixed by adding `clang_rt.osx` to the
  package's linker settings.
- [ ] **Step 3:** `codesign -dv --verbose=2 "Rift Dev.app"` shows
  `Authority=Rift Dev`, `Identifier=com.codingfries.rift.dev`;
  `Contents/MacOS/RiftChat` exists; `nm -gU …/RiftChat | grep -c frbgen_rust_lib_rift`
  is non-zero.
- [ ] **Step 4:** Launch it from ssh with `open -n "…/Rift Dev.app" --args
  --rift-profile=mac1`; the app log (its session log file) shows Rust's init line and
  the profile `mac1`. Walk through: every settings page, the share dialog, a
  call's controls. No error toast, no `MissingPluginException` in the log.
  Fix any crash by gating it the way Linux/Windows-only features already are
  (`HostPlatform`), one commit per fix.
- [ ] **Step 5:** Close the window: the process stays (`pgrep -x RiftChat`);
  Cmd+Q (owner) quits.
- [ ] **Step 6:** Commit the generated SPM integration files
  "Build the Mac app with Swift Package Manager".

### Task 7: First live checks and the stop-checks

Against the laptop's local stack (Mac reaches it on the LAN), with a Linux test
client (release AppImage, `rift_*` sinks only) as the other side.

- [ ] **Step 1 — sign in and chat:** create an account on a local server from the
  Mac (dev build, profile `mac1`), exchange messages both ways with the Linux client.
- [ ] **Step 2 — voice:** both in one channel; levels move both ways
  (Linux side measured on its `rift_*` sink; Mac side owner listens or reads
  the speaking ring).
- [ ] **Step 3 — share:** Mac shares its screen through the in-app picker (owner
  allows Screen Recording when asked); the Linux client watches; picture moves.
  Record codec and fps from the watcher's stats.
- [ ] **Step 4 — call keys:** during the encrypted call capture the Mac app's
  stderr (`run.sh` launch) and `log stream --process RiftChat --level debug`
  to a file on the external disk; search both for `raw_key`, `derived_key`,
  `key=` and the hex of the call key length. Expected: nothing. If found, stop
  and report to the owner (DESIGN.md Phase 0 item 6).
- [ ] **Step 5 — keychain across a changed build:** quit; change one visible
  string in Dart; `push.sh` + `run.sh build`; open. Expected: signed in, no
  keychain password prompt (owner watches the screen). Then the same after a
  Rust-only change (rebuilds the `.a`). If a prompt appears, stop and report
  (DESIGN.md Phase 0 item 5).
- [ ] **Step 6 — apart from release:** `security find-generic-password -a
  com.codingfries.rift.dev` finds the dev items; none under
  `com.codingfries.rift`; the support folder is
  `~/Library/Application Support/com.codingfries.rift.dev`.
- [ ] **Step 7:** Rows in `TESTING.md` (macOS: what passed, what was not driven),
  the full log in `MANUAL_TESTING.md`; README's platform list says macOS is in
  progress on `macos`. Commit "Record the first Mac checks".

## Done when

Tasks 1–7 are committed on `macos`, the three stop-checks passed (or are with the
owner), and the Phase 1 briefs can point at a branch that builds and runs on the
Mac.
