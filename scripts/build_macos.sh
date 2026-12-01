#!/usr/bin/env bash
# Builds the Mac app for a release, on an Apple Silicon Mac: the Rust library,
# then `flutter build macos --release`, as Rift (com.codingfries.rift), signed
# only ad hoc. The release workflow runs it on CI's Mac, scripts/vpk_pack.sh osx
# packs what it builds, and scripts/sign_release.sh signs the app with the Mac
# release certificate on the release manager's machine (RELEASING.md).
#
#   RIFT_MACOS_WEBRTC=<unzipped mac-arm64-release> scripts/build_macos.sh
#
# RIFT_MACOS_WEBRTC is LiveKit's WebRTC with its Objective-C classes prefixed
# LK, from the LiveKit fork's branch rift-webrtc-mac-lk (scripts/macos/README.md).
# The Rust library is built by scripts/macos/build_rust.sh, here for the Mac it
# runs on, with the checks it makes of the library: no Objective-C class named
# like one of flutter_webrtc's WebRTC.framework, no build tool's main(). It
# wants LLVM's llvm-ar and llvm-nm, taken from Homebrew's LLVM.
set -euo pipefail
cd "$(dirname "$0")/.."

[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] ||
  { echo "Run this on an Apple Silicon Mac." >&2; exit 1; }
# Left by scripts/macos/run.sh, it would build Rift Dev instead.
[[ ! -e macos/Runner/Configs/Local.xcconfig ]] ||
  { echo "macos/Runner/Configs/Local.xcconfig is a dev build's settings: remove it first." >&2; exit 1; }

llvm=
for formula in llvm llvm@21 llvm@20 llvm@19 llvm@18; do
  if prefix=$(brew --prefix --installed "$formula" 2>/dev/null); then
    llvm=$prefix/bin
    break
  fi
done
if [[ -z $llvm ]]; then
  brew install llvm
  llvm=$(brew --prefix llvm)/bin
fi
# After the system's own tools, so only llvm-ar and llvm-nm come from it and
# the compiler stays Xcode's.
export PATH="$PATH:$llvm"
RIFT_MACOS_SDK=${RIFT_MACOS_SDK:-$(xcrun --sdk macosx --show-sdk-path)}
export RIFT_MACOS_SDK
scripts/macos/build_rust.sh release
lib=${CARGO_TARGET_DIR:-rust/target}/aarch64-apple-darwin/release/librust_lib_rift.a
mkdir -p rust_builder/macos/rust_lib_rift/Frameworks
cp "$lib" rust_builder/macos/rust_lib_rift/Frameworks/librust_lib_rift.a

flutter config --enable-swift-package-manager
flutter build macos --release

# What goes into a feed must be Rift, never Rift Dev.
app=build/macos/Build/Products/Release/Rift.app
plist=$app/Contents/Info.plist
id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")
exe=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")
[[ $id == com.codingfries.rift && $exe == RiftChat ]] ||
  { echo "Built $id ($exe), not com.codingfries.rift (RiftChat)" >&2; exit 1; }
echo "$app"
