# Building Rift for the Mac

Day-to-day Mac builds are split in two (docs/macos/DESIGN.md): the Rust library is
cross-compiled on Linux, and the Mac only runs Flutter and Xcode. Releases are
built by CI's Mac instead.

| Script | Runs on | What it does |
|---|---|---|
| `build_rust.sh [release\|debug]` | Linux | Builds `librust_lib_rift.a` for `aarch64-apple-darwin`, writes the libraries it must be linked with to `rust/target/macos-link-libs.txt`, and prints the library's path last. |
| `xcrun` | Linux | Stands in for Apple's `xcrun` during that build: answers the SDK's path and version. |
| `push.sh [release\|debug]` | Linux | `build_rust.sh`, then mirrors this working tree to the Mac and puts the library in `rust_builder/macos/rust_lib_rift/Frameworks/`. |
| `run.sh build\|run` | Mac | Writes `macos/Runner/Configs/Local.xcconfig` for a dev build, opens the signing keychain, then `flutter build macos --debug` or `flutter run -d macos`. |
| `dev_cert.sh` | Mac, once | Makes the "Rift Dev" code-signing certificate in a keychain of its own. |

## What they read

- `RIFT_MACOS_SDK`: a `MacOSX*.sdk` folder copied from Xcode (`xcrun --show-sdk-path`
  on a Mac). Linux needs rustup's `aarch64-apple-darwin` target, `clang`, `llvm-ar` and `llvm-nm`.
- `RIFT_MACOS_WEBRTC`: LiveKit's libwebrtc for the Mac with its Objective-C classes
  prefixed `LK`: the unzipped `mac-arm64-release` folder from the `WebRTC builds`
  workflow on the LiveKit fork's branch `rift-webrtc-mac-lk` (its `RIFT.md` says
  why). LiveKit's own build defines the same `RTC…` classes as flutter_webrtc's
  `WebRTC.framework`, and macOS keeps one class of each name for the whole app,
  so `build_rust.sh` refuses a library that still has them.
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
