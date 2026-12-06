# Building Rift for the Mac

Day-to-day Mac builds are split in two (docs/macos/DESIGN.md): the Rust library is
cross-compiled on Linux, and the Mac only runs Flutter and Xcode. Releases are
built by CI's Mac instead, which runs `build_rust.sh` natively
(`scripts/build_macos.sh`): there it leaves out the `xcrun` stand-in and
`dylib_linker.sh`, and uses the Mac's own tools.

| Script | Runs on | What it does |
|---|---|---|
| `build_rust.sh [release\|debug\|check]` | Linux (and CI's Mac) | Builds `librust_lib_rift.a` for `aarch64-apple-darwin`, writes the libraries it must be linked with to `macos-link-libs.txt` in the build folder (`rust/target`, or `CARGO_TARGET_DIR`), and prints the library's path last. `check` only runs `cargo check` for the Mac. |
| `check_native.sh [file...]` | Linux | Syntax-checks the runner's Objective-C and C++ against the Mac SDK and the FlutterMacOS and WebRTC headers (`RIFT_MACOS_FRAMEWORKS`). Every file under `macos/Runner` when none is named. |
| `xcrun` | Linux | Stands in for Apple's `xcrun` during that build: answers the SDK's path and version. |
| `dylib_linker.sh` | Linux | The Mac linker during that build, for the throwaway dylib a dependency links on the way (deep_filter's): rustup's `rust-lld`, with system libraries left to run time. Rift's own library is static and needs none. |
| `push.sh [release\|debug]` | Linux | `build_rust.sh`, then mirrors this working tree to the Mac and puts the library in `rust_builder/macos/rust_lib_rift/Frameworks/`. |
| `run.sh build\|run` | Mac | Writes `macos/Runner/Configs/Local.xcconfig` for a dev build, opens the signing keychain, then `flutter build macos --debug` or `flutter run -d macos`. |
| `dev_cert.sh` | Mac, once | Makes the "Rift Dev" code-signing certificate in a keychain of its own. |

## What they read

- `RIFT_MACOS_SDK`: a `MacOSX*.sdk` folder copied from Xcode (`xcrun --show-sdk-path`
  on a Mac). Linux needs rustup's `aarch64-apple-darwin` target (with the `rust-lld` it ships), `clang`, `llvm-ar` and `llvm-nm`.
- `RIFT_MACOS_WEBRTC`: LiveKit's libwebrtc for the Mac with its Objective-C classes
  prefixed `LK`: the unzipped `mac-arm64-release` folder from the zip on the fork's
  release that `release.yml` names (`MACOS_WEBRTC_URL`), made by the `WebRTC builds`
  workflow on the LiveKit fork's branch `rift-webrtc-mac-lk` (its `RIFT.md` says
  why). LiveKit's own build defines the same `RTC…` classes as flutter_webrtc's
  `WebRTC.framework`, and macOS keeps one class of each name for the whole app,
  so `build_rust.sh` refuses a library that still has them.
- `RIFT_MACOS_FRAMEWORKS` (`check_native.sh`): a folder holding `FlutterMacOS.framework`
  and `WebRTC.framework` with only their `Headers` and `Modules`, copied from a Mac:
  the first from Flutter's `bin/cache/artifacts/engine/darwin-x64/FlutterMacOS.xcframework/macos-arm64_x86_64`,
  the second from a Mac build's `build/macos/Build/Products/Debug/WebRTC.framework/Versions/A`.
  Copy them again after a Flutter or flutter_webrtc upgrade.
- `RIFT_MAC_HOST`: the Mac, as an ssh host.
- `RIFT_MAC_DIR`: the work folder on the Mac. The repository goes to `rift-app/`
  inside it, the Dart package cache to `pub-cache/`, the dev keychain to
  `signing/`. Put it on a disk with room: the library alone is about 800 MB.
- `FLUTTER` (Mac, optional): the `flutter` command, when it is not on `PATH`.

## A dev build is not Rift

It is "Rift Dev", bundle id `com.codingfries.rift.dev`, signed with the dev
certificate, its secrets kept in a file in its own folder
(`~/Library/Application Support/com.codingfries.rift.dev/rift_<profile>/secure_storage.dat`,
`RIFT_MAC_SECRETS_IN_FILE`), not in the keychain. Without an Apple Team ID the
keychain asks for the login password after every rebuild (seen Dec 1 2026); a
real Rift accepts that once per update, a dev build cannot. So it never reads a
real Rift's keychain items, and keeps its own data and privacy permissions.
Signing with the same certificate every time is what keeps those permissions
across rebuilds: an ad hoc signature would look like a new app after every change.

`push.sh` overwrites the Mac's copy, so a file Flutter or Xcode changes there
(the generated plugin registrant, the Xcode project when packages change) must be
copied back and committed on Linux, or the next push undoes it.
