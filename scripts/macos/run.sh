#!/bin/sh
# Mac side of a dev build: builds or runs the copy push.sh made, as "Rift
# Dev" (bundle id com.codingfries.rift.dev), signed with the dev certificate
# dev_cert.sh made, its secrets in a file of its own (RIFT_MAC_SECRETS_IN_FILE).
#
#   scripts/macos/run.sh build   # flutter build macos --debug
#   scripts/macos/run.sh run     # flutter run -d macos (hot reload)
#
# Reads RIFT_MAC_DIR (the work folder, on the external disk: the Dart package
# cache goes there too) and, if flutter is not on PATH, FLUTTER. Further
# arguments go to flutter.
set -eu
MODE=${1:-}
case "$MODE" in
  build|run) shift ;;
  *) echo "usage: $0 build|run [flutter arguments]" >&2; exit 2 ;;
esac
: "${RIFT_MAC_DIR:?RIFT_MAC_DIR must name the work folder on the Mac}"
FLUTTER=${FLUTTER:-flutter}
REPO=$(cd "$(dirname "$0")/../.." && pwd)
SIGNING=$RIFT_MAC_DIR/signing
KEYCHAIN=$SIGNING/rift-dev.keychain-db
if [ ! -f "$KEYCHAIN" ]; then
  echo "no dev keychain: run scripts/macos/dev_cert.sh once" >&2
  exit 1
fi

export PUB_CACHE="$RIFT_MAC_DIR/pub-cache"

cat > "$REPO/macos/Runner/Configs/Local.xcconfig" <<XC
// Written by scripts/macos/run.sh for a dev build; never committed.
PRODUCT_BUNDLE_IDENTIFIER = com.codingfries.rift.dev
PRODUCT_NAME = Rift Dev
CODE_SIGN_IDENTITY = Rift Dev
OTHER_CODE_SIGN_FLAGS = --keychain $KEYCHAIN
XC

# codesign needs the keychain open. The password is read from its file
# (mode 600) and never printed; it only guards the dev certificate. It goes
# to security on stdin, not its command line, where any process can read it.
printf 'unlock-keychain -p "%s" "%s"\n' \
  "$(cat "$SIGNING/keychain-password")" "$KEYCHAIN" | security -i

cd "$REPO"
# Flutter's incremental Dart build fails here after files arrive by rsync
# ("A const constructor can't have a body" in a file nobody changed, twice on
# Dec 1), so every build starts its Dart from clean.
rm -rf .dart_tool/flutter_build
# Rift Dev keeps its secrets in a file in its own folder: the keychain asks
# for the login password after every rebuild (no Apple Team ID).
DEFINE=--dart-define=RIFT_MAC_KEYCHAIN=com.codingfries.rift.dev
FILE_SECRETS=--dart-define=RIFT_MAC_SECRETS_IN_FILE=true
if [ "$MODE" = build ]; then
  exec "$FLUTTER" build macos --debug "$DEFINE" "$FILE_SECRETS" "$@"
else
  exec "$FLUTTER" run -d macos "$DEFINE" "$FILE_SECRETS" "$@"
fi
