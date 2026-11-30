#!/bin/sh
# Laptop side of a Mac build: cross-compiles the Rust library
# (build_rust.sh), then copies this repository and the library to the Mac,
# where run.sh builds the app.
#
#   scripts/macos/push.sh [release|debug]
#
# Reads RIFT_MAC_HOST (an ssh host), RIFT_MAC_DIR (the work folder on the
# Mac; the repository goes to $RIFT_MAC_DIR/rift-app) and RIFT_MACOS_SDK
# (for build_rust.sh). The copy mirrors the working tree, uncommitted changes
# included, and deletes on the Mac what is gone here, except build output and
# what the Mac makes itself.
set -eu
PROFILE=${1:-release}
: "${RIFT_MAC_HOST:?RIFT_MAC_HOST must name the Mac (an ssh host)}"
: "${RIFT_MAC_DIR:?RIFT_MAC_DIR must name the work folder on the Mac}"

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
DEST=$RIFT_MAC_DIR/rift-app
PKG=rust_builder/macos/rust_lib_rift

LIB=$("$HERE/build_rust.sh" "$PROFILE" | tail -n 1)
[ -f "$LIB" ] || { echo "no library at $LIB" >&2; exit 1; }

echo "copying the repository to $RIFT_MAC_HOST:$DEST"
ssh "$RIFT_MAC_HOST" "mkdir -p '$DEST/$PKG/Frameworks'"
# Excluded paths are neither copied nor deleted there: build output, the
# Mac's own generated files and signing settings, and the library, which
# goes on its own below.
rsync -a --delete \
  --exclude=/.git/ \
  --exclude=/.superpowers/ \
  --exclude=build/ \
  --exclude=.dart_tool/ \
  --exclude=/rust/target/ \
  --exclude=/macos/Flutter/ephemeral/ \
  --exclude=/macos/Runner/Configs/Local.xcconfig \
  --exclude=/$PKG/Frameworks/ \
  "$REPO/" "$RIFT_MAC_HOST:$DEST/"

echo "copying the Rust library ($(du -h "$LIB" | cut -f1))"
rsync -a "$LIB" "$RIFT_MAC_HOST:$DEST/$PKG/Frameworks/librust_lib_rift.a"
echo "done: run scripts/macos/run.sh on the Mac"
