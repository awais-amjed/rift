#!/bin/sh
# Builds Rift's Rust library for Apple Silicon Macs into a static library the
# Mac app links (rust_builder/macos/rust_lib_rift): cross-compiled on Linux for
# day-to-day work, where the Mac itself never builds Rust, and natively on
# CI's Mac for a release (scripts/build_macos.sh).
#
#   RIFT_MACOS_SDK=/path/to/MacOSX.sdk scripts/macos/build_rust.sh [release|debug|check]
#
# check runs `cargo check` for the Mac instead: it proves the crate and its
# tests compile there and builds no library, for work that does not need one
# yet. Cargo's CARGO_TARGET_DIR is honoured, so several working copies can
# share one build folder; they take turns (the lock below).
#
# RIFT_MACOS_SDK is a MacOSX*.sdk copied from Xcode on a Mac
# (xcrun --show-sdk-path there). Needs rustup's aarch64-apple-darwin target
# (and, on Linux, the rust-lld rustup ships), clang, llvm-ar and llvm-nm. Writes
# macos-link-libs.txt in the build folder (rust/target unless
# CARGO_TARGET_DIR says otherwise), the system
# frameworks and libraries the static library needs at link time, and prints
# the library's path last.
set -eu
PROFILE=${1:-release}
case "$PROFILE" in
  release) FLAG=--release ;;
  debug) FLAG= ;;
  check) FLAG= ;;
  *) echo "usage: $0 [release|debug|check]" >&2; exit 2 ;;
esac
if [ -z "${RIFT_MACOS_SDK:-}" ]; then
  echo "RIFT_MACOS_SDK is not set: point it at a MacOSX*.sdk copied from Xcode" >&2
  exit 1
fi
for tool in cargo clang llvm-ar llvm-nm; do
  command -v "$tool" >/dev/null || { echo "$tool is not on PATH" >&2; exit 1; }
done
if [ ! -f "$RIFT_MACOS_SDK/SDKSettings.json" ]; then
  echo "RIFT_MACOS_SDK=$RIFT_MACOS_SDK is not a macOS SDK (no SDKSettings.json)" >&2
  exit 1
fi

# LiveKit's libwebrtc with its Objective-C classes renamed LKRTC…, built by
# the LiveKit fork's branch rift-webrtc-mac-lk (its RIFT.md): the app also
# loads flutter_webrtc's WebRTC.framework, and the Objective-C runtime holds
# one class of each name for the whole process. LiveKit's own download would
# bring back the same RTC… classes, so it is never used here.
if [ ! -f "${RIFT_MACOS_WEBRTC:-}/webrtc.ninja" ]; then
  echo "RIFT_MACOS_WEBRTC must name the unzipped mac-arm64-release folder of" >&2
  echo "the LiveKit fork's rift-webrtc-mac-lk build (README.md)" >&2
  exit 1
fi
export LK_CUSTOM_WEBRTC="$RIFT_MACOS_WEBRTC"

HERE=$(cd "$(dirname "$0")" && pwd)
RUST=$(cd "$HERE/../../rust" && pwd)
MIN=14.0 # the app's minimum macOS (docs/macos/DESIGN.md)

export RIFT_MACOS_SDK
export SDKROOT="$RIFT_MACOS_SDK"
export MACOSX_DEPLOYMENT_TARGET=$MIN
export CC_aarch64_apple_darwin=clang
export CXX_aarch64_apple_darwin=clang++
export AR_aarch64_apple_darwin=llvm-ar
export CFLAGS_aarch64_apple_darwin="--target=arm64-apple-macos$MIN -isysroot $RIFT_MACOS_SDK"
export CXXFLAGS_aarch64_apple_darwin="$CFLAGS_aarch64_apple_darwin"
# Linux only: there the xcrun stand-in answers for Apple's, and a dependency's
# own cdylib (deep_filter's), linked on the way though nothing uses it, goes
# through rustup's rust-lld, Linux having no Mac linker of its own; rustc
# hands it ld64's own arguments only when told it is one. A Mac has the real
# ones, and there the target is also the host, so these would take every
# build script and proc macro too, through a Linux rust-lld it does not have.
if [ "$(uname -s)" != Darwin ]; then
  export PATH="$HERE:$PATH"
  export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER="$HERE/dylib_linker.sh"
  export CARGO_TARGET_AARCH64_APPLE_DARWIN_RUSTFLAGS="-C linker-flavor=ld64.lld"
fi

cd "$RUST"
TARGET=${CARGO_TARGET_DIR:-$RUST/target}
mkdir -p "$TARGET"
# Working copies sharing a build folder take turns for the whole build, not
# only cargo's part: the library is changed in place below.
if command -v flock >/dev/null; then
  exec 9>"$TARGET/.macos-build.lock"
  flock 9
fi
if [ "$PROFILE" = check ]; then
  # The tests too: `cargo test` is meant to build on every system, and a Mac
  # field missing from a test's struct went unseen with the library alone.
  exec cargo check --lib --tests --target aarch64-apple-darwin
fi
# rustc prints the link line as a note on stderr; keep the build's output on
# the terminal and pick that line out of a copy. A pipe would hide cargo's
# exit status from sh, so it is written down beside the log. Colour stays off:
# CI sets CARGO_TERM_COLOR=always, and the note's colour codes hid it from sed.
LOG=$TARGET/macos-build.log
STATUS=$TARGET/macos-build.status
rm -f "$STATUS"
{ rc=0
  # shellcheck disable=SC2086 # $FLAG is empty or one word
  CARGO_TERM_COLOR=never cargo rustc $FLAG --lib --target aarch64-apple-darwin --crate-type staticlib \
    -- --print native-static-libs || rc=$?
  echo $rc > "$STATUS"; } 2>&1 | tee "$LOG"
if [ "$(cat "$STATUS" 2>/dev/null)" != 0 ]; then
  echo "the cross-build failed (its output is in $LOG)" >&2
  exit 1
fi
LIB="$TARGET/aarch64-apple-darwin/$PROFILE/librust_lib_rift.a"

# The library's symbols, member by member. llvm-nm warns on members with
# none, so its warnings are set aside, but a failure stops the build (with
# what it said): a check that read nothing would pass.
SYMS=$TARGET/macos-symbols.txt
symbols() {
  llvm-nm -A "$LIB" 2>"$SYMS.err" > "$SYMS" ||
    { echo "llvm-nm could not read $LIB:" >&2; grep -v 'no symbols' "$SYMS.err" | head -n 5 >&2; exit 1; }
}

# The prebuilt libwebrtc inside carries objects of its build tools, each with
# a main() of its own (protoc plugins, Nov 2026: cppgen_plugin.o,
# protozero_plugin.o, main.o). The app's link force-loads every object, so
# they clash with the app's main; nothing calls them, so they go. A name
# found twice could not be taken out alone, so that stops the build.
symbols
for member in $(sed -n 's/^[^:]*:\([^:]*\): [0-9a-f]* T _main$/\1/p' "$SYMS"); do
  if [ "$(llvm-ar t "$LIB" | grep -cxF "$member")" != 1 ]; then
    echo "$member defines main() and appears more than once in $LIB" >&2
    exit 1
  fi
  llvm-ar d "$LIB" "$member"
  echo "took out $member (a build tool's main)"
done
# Proof the prefixed WebRTC is the one inside: no class of the plain name,
# defined or only used (a use would bind to flutter_webrtc's at link time),
# and the prefixed ones present.
symbols
CLASHING=$(grep -c ' _OBJC_CLASS_\$_RTC' "$SYMS" || true)
if [ "$CLASHING" != 0 ]; then
  echo "$CLASHING uses or definitions of Objective-C classes named RTC… are in" >&2
  echo "$LIB: they would clash with flutter_webrtc's WebRTC.framework" >&2
  echo "(is RIFT_MACOS_WEBRTC the LK build?)" >&2
  exit 1
fi
if ! grep -q ' [DS] _OBJC_CLASS_\$_LKRTC' "$SYMS"; then
  echo "no LKRTC… classes in $LIB: is RIFT_MACOS_WEBRTC the LK build?" >&2
  exit 1
fi
# rustc prints the line only when it links the library again; with nothing to
# rebuild, the list from the last build still holds.
LIBS=$(sed -n 's/^note: native-static-libs: //p' "$LOG" | tail -n 1)
[ -n "$LIBS" ] && echo "$LIBS" > "$TARGET/macos-link-libs.txt"
if [ ! -s "$TARGET/macos-link-libs.txt" ]; then
  echo "no native-static-libs line yet: delete $LIB and build again" >&2
  exit 1
fi
echo "link with: $(cat "$TARGET/macos-link-libs.txt")"
echo "$LIB"
