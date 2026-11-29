#!/usr/bin/env bash
# Build the web app, with the worker that encrypts its calls.
#
# Calls are end-to-end encrypted, and in a browser LiveKit does that in a web
# worker it loads from /e2ee.worker.dart.js. `flutter build web` does not make
# that file, and without it a call sits on "Connecting…" forever. The worker
# is compiled from the livekit_client this project resolves, so it cannot
# drift from the package it has to talk to; it is not committed for the same
# reason. The same goes for the picture classifier's model, copied in beside
# it.
#
# CanvasKit is served from the app's own origin, never Flutter's default of
# www.gstatic.com: it is script, run without an integrity check in the page
# that holds the seed and every key, and whoever serves it could read them.
#
#   scripts/build_web.sh           # worker, then `flutter build web --release`
#   scripts/build_web.sh --worker  # worker only, before `flutter run -d chrome`
#
# Extra arguments go to `flutter build web`.
set -euo pipefail
cd "$(dirname "$0")/.."

flutter pub get >/dev/null
# A package from pub is an absolute file:// URI; one kept in third_party (as
# livekit_client is) is a path relative to .dart_tool/.
livekit=$(python3 -c '
import json, os
for p in json.load(open(".dart_tool/package_config.json"))["packages"]:
    if p["name"] == "livekit_client":
        uri = p["rootUri"]
        if uri.startswith("file://"):
            print(uri.removeprefix("file://"))
        else:
            print(os.path.normpath(os.path.join(".dart_tool", uri)))
')
dart compile js "$livekit/web/e2ee.worker.dart" \
  --packages=.dart_tool/package_config.json \
  -o web/e2ee.worker.dart.js -m
rm -f web/e2ee.worker.dart.js.deps web/e2ee.worker.dart.js.map

# The picture classifier, which the other builds download (ModelCatalog) and
# the web fetches from beside the app (ModelRepository.servedBeside). Named
# as it is published, so the version the code pins is the one it finds.
published=$(sed -n "s/^ *published: '\(image_safety[^']*\)',/\1/p" lib/data/model_catalog.dart)
if [[ -z $published ]]; then
  echo "No published image_safety name in lib/data/model_catalog.dart" >&2
  exit 1
fi
mkdir -p web/models
rm -f web/models/*
cp assets/models/image_safety.tflite "web/models/$published"

[[ ${1:-} == --worker ]] && exit 0
flutter build web --release --no-web-resources-cdn "$@"

# Held to it, so a Flutter that changes the flag's meaning fails here rather
# than quietly loading Google's copy again.
out=build/web
for ((i = 1; i <= $#; i++)); do
  case ${!i} in
    -o | --output) j=$((i + 1)); out=${!j} ;;
    --output=*) out=${!i#--output=} ;;
  esac
done
if ! grep -q '"useLocalCanvasKit":true' "$out/flutter_bootstrap.js"; then
  echo "$out/flutter_bootstrap.js does not use the local CanvasKit" >&2
  exit 1
fi
