#!/bin/sh
# Syntax-checks the Mac runner's Objective-C, Objective-C++, C and C++ on
# Linux, against the Mac SDK and the headers of the two frameworks the runner
# builds on: FlutterMacOS and flutter_webrtc's WebRTC. Nothing is linked or
# run, so it catches what a compiler catches and no more.
#
#   RIFT_MACOS_SDK=/path/to/MacOSX.sdk RIFT_MACOS_FRAMEWORKS=/path/to/frameworks \
#     scripts/macos/check_native.sh [file...] [-- extra clang flags]
#
# With no files it checks every one under macos/Runner. RIFT_MACOS_FRAMEWORKS
# is a folder holding FlutterMacOS.framework and WebRTC.framework, each with
# its Headers and Modules copied from a Mac (README.md says where they are).
set -eu
: "${RIFT_MACOS_SDK:?RIFT_MACOS_SDK must name a MacOSX*.sdk}"
: "${RIFT_MACOS_FRAMEWORKS:?RIFT_MACOS_FRAMEWORKS must name the folder with FlutterMacOS.framework and WebRTC.framework}"
for fw in FlutterMacOS WebRTC; do
  if [ ! -d "$RIFT_MACOS_FRAMEWORKS/$fw.framework/Headers" ]; then
    echo "no $fw.framework/Headers in $RIFT_MACOS_FRAMEWORKS" >&2
    exit 1
  fi
done
command -v clang >/dev/null || { echo "clang is not on PATH" >&2; exit 1; }

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)

FILES=
while [ $# -gt 0 ] && [ "$1" != -- ]; do
  FILES="$FILES
$1"
  shift
done
[ "${1:-}" = -- ] && shift
if [ -z "$FILES" ]; then
  FILES=$(find "$REPO/macos/Runner" -type f \
    \( -name '*.m' -o -name '*.mm' -o -name '*.c' -o -name '*.cc' -o -name '*.cpp' \))
fi
if [ -z "$FILES" ]; then
  echo "nothing to check"
  exit 0
fi

failed=0
OLDIFS=$IFS
IFS='
'
for file in $FILES; do
  IFS=$OLDIFS
  case "$file" in
    *.m) lang="-x objective-c -fobjc-arc" ;;
    *.mm) lang="-x objective-c++ -fobjc-arc -std=c++20" ;;
    *.c) lang="-x c" ;;
    *) lang="-x c++ -std=c++20" ;;
  esac
  # shellcheck disable=SC2086 # $lang and "$@" are word lists on purpose
  if clang -fsyntax-only $lang --target=arm64-apple-macos14.0 \
      -isysroot "$RIFT_MACOS_SDK" -F "$RIFT_MACOS_FRAMEWORKS" \
      -I "$REPO/macos/Runner" -Wall -Wno-unused-command-line-argument \
      "$@" "$file"; then
    echo "ok: ${file#"$REPO/"}"
  else
    failed=1
  fi
  IFS='
'
done
IFS=$OLDIFS
exit $failed
