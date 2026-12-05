#!/usr/bin/env bash
# Signs a release's update feeds, which is what lets installed copies of Rift
# update to it.
#
#   scripts/sign_release.sh v1.5.0         # the GitHub release of that tag
#   scripts/sign_release.sh v1.5.0 --play-notes FILE   # ...and its bundle to Google Play
#   scripts/sign_release.sh --dir DIR      # the feeds in a folder (testing)
#   scripts/sign_release.sh --android DIR  # the APKs and bundles in a folder
#   scripts/sign_release.sh --mac DIR [BASE]   # a Mac build in a folder (testing)
#   scripts/sign_release.sh --announce v1.5.0   # only post the announcement
#   scripts/sign_release.sh --announce v1.5.0 discord   # ...to one place only
#                                       (rift, lobby or discord)
#
# The release workflow publishes each feed (releases.win.json and
# releases.linux.json) without a signature, and Rift skips a feed it cannot
# verify — so until this runs, nobody is offered the release. It shows what
# each feed offers, signs it with the release key from the keyring
# (scripts/release_key.sh), checks the signature, and uploads
# releases.<channel>.json.sig beside it.
#
# The message signed is "rift-update-feed-v1\n<channel>\n" followed by the
# feed's bytes, as rust/src/updater/signature.rs checks it.
#
# Once both are signed it posts the release's notes to a Rift channel through
# a webhook, betas included: signing, not publishing, is when people can have
# it. The webhook's URL holds its secret, so it lives in the keyring
# (`secret-tool store --label='Rift release webhook' service
# rift-release-webhook`), and without one nothing is posted. The same notes go
# to the Rift Lobby's #announcements (`service rift-lobby-webhook`) and to a
# Discord channel through its webhook (`service rift-discord-webhook`), kept
# the same way.
#
# The workflow keeps the Android APK and app bundle with its run instead of
# publishing them, signed only with the debug key. This downloads them, signs
# them with the keystore android/key.properties names, attaches the APKs to
# the release and leaves the bundle in build/release/ for Google Play, where
# the keystore is only the upload key (RELEASING.md). Given --play-notes
# (Play's "What's new", see scripts/play_upload.sh), it also puts the bundle
# on Play: a beta on open testing, a release on production as a draft.
#
# The workflow keeps the Mac build with its run too: vpk's full package of an
# app CI could not sign, and its feed. This downloads them, signs the app with
# the Mac release certificate (scripts/mac_release_cert.sh), checked first
# against the one the release pins (macos/release_certificate.sha256), packs
# it again around the signed app, makes the download zip and a delta from the
# release before, and publishes all of it with the osx feed, signed like the
# others (scripts/mac_package.py). It needs rcodesign and vpk for that.
set -euo pipefail
cd "$(dirname "$0")/.."

repo=awais-amjed/rift
# The feeds the workflow publishes; the Mac's (osx) is made here.
channels=(win linux)

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

sign_feed() {
  local channel=$1 feed=$2
  { printf 'rift-update-feed-v1\n%s\n' "$channel"; cat "$feed"; } >"$work/message"
  scripts/release_key.sh public >/dev/null
  if [[ -n ${RIFT_RELEASE_KEY_FILE:-} ]]; then
    cp "$RIFT_RELEASE_KEY_FILE" "$work/key.pem"
  else
    secret-tool lookup service rift-release-key >"$work/key.pem"
  fi
  openssl pkeyutl -sign -rawin -inkey "$work/key.pem" -in "$work/message" -out "$work/signature"
  openssl pkey -in "$work/key.pem" -pubout -out "$work/public.pem"
  rm "$work/key.pem"
  openssl pkeyutl -verify -rawin -pubin -inkey "$work/public.pem" \
    -in "$work/message" -sigfile "$work/signature" >/dev/null
  openssl base64 -A -in "$work/signature" >"$feed.sig"
}

# Stops before anything is signed for [tag] unless the key that would sign it
# is one the release's own code accepts (RELEASE_KEYS in
# rust/src/updater/signature.rs): signed with another, the feeds would check
# out here and every installed copy would pass them over without a word. A
# key file named in RIFT_RELEASE_KEY_FILE is a test rig's, never a release's.
check_release_key() {
  local tag=$1 public accepted
  [[ -z ${RIFT_RELEASE_KEY_FILE:-} ]] ||
    { echo "RIFT_RELEASE_KEY_FILE is set: that is for testing. Unset it to sign a release." >&2; exit 1; }
  public=$(scripts/release_key.sh public)
  accepted=$(git show "$tag:rust/src/updater/signature.rs" 2>/dev/null ||
    cat rust/src/updater/signature.rs)
  grep -qF "\"$public\"" <<<"$accepted" ||
    { echo "The release key in the keyring is not in $tag's RELEASE_KEYS: nothing signed." >&2; exit 1; }
}

# The release workflow's run for [tag], into $release_run (empty when there is
# none). Its builds wait there for signing (fetch_kept). It must have
# finished: publishing does not wait for the Mac's jobs, so the release can
# be up while they still run, and a Mac skipped then would have been
# announced without. A call to GitHub that fails stops everything rather
# than reading as "no build" (review 47).
find_release_run() {
  local tag=$1 found status
  found=$(gh run list -R "$repo" -w release.yml -b "$tag" -e push -L 1 \
    --json databaseId,status --jq '.[0] // empty | "\(.databaseId) \(.status)"') ||
    { echo "Could not ask GitHub for $tag's run: nothing signed, try again." >&2; exit 1; }
  release_run=
  [[ -n $found ]] || return 0
  read -r release_run status <<<"$found"
  [[ $status == completed ]] ||
    { echo "$tag's run $release_run is still going ($status): sign once it has finished." >&2; exit 1; }
}

# The build the release's run kept as artifact [name], downloaded into
# $work/[name]. A job that failed kept none, so a run that failed elsewhere
# still offers the builds that passed.
fetch_kept() {
  local name=$1 kept
  [[ -n $release_run ]] || return 1
  # A run that kept no build, or whose build has expired, has nothing to sign.
  # One that kept it but would not download stops everything: skipped, the
  # feeds were signed and announced without the APKs (1.5.1-beta.4).
  kept=$(gh api "repos/$repo/actions/runs/$release_run/artifacts" \
    --jq ".artifacts[] | select(.name == \"$name\" and (.expired | not)) | .id") ||
    { echo "$name: could not list run $release_run's builds: nothing signed, try again." >&2; exit 1; }
  [[ -n $kept ]] || return 1
  local start=$SECONDS
  if gh run download "$release_run" -R "$repo" -n "$name" -D "$work/$name"; then
    echo "$name: downloaded $(du -sh "$work/$name" | cut -f1) in $((SECONDS - start)) s"
    return 0
  fi
  echo "$name: run $release_run kept a build but it did not download; nothing signed, try again" >&2
  exit 1
}

# Whether every macos-smoke job of the release's run passed: a Mac build that
# would not start on a macOS Rift supports is never signed.
mac_smoke_passed() {
  local verdict
  verdict=$(gh run view "$release_run" -R "$repo" --json jobs --jq '
    [.jobs[] | select(.name | startswith("macos-smoke")) | .conclusion]
    | if length > 0 and all(. == "success") then "passed" else "failed" end') ||
    { echo "Could not ask GitHub for run $release_run's jobs: nothing signed, try again." >&2; exit 1; }
  [[ $verdict == passed ]]
}

# Whether [tag]'s Mac release is already signed and published (its feed's
# signature goes up last). Signing it again would put different bytes under
# the same names: rcodesign stamps a new time, so a Mac checking in meanwhile
# would fetch a package the old feed's hash refuses, and one that updated to
# the first signing would get a delta made from the second.
mac_published() {
  local names
  names=$(gh release view "$1" -R "$repo" --json assets --jq '.assets[].name') ||
    { echo "Could not list $1's files: nothing signed, try again." >&2; exit 1; }
  grep -qxF releases.osx.json.sig <<<"$names"
}

# The keystore android/key.properties names, its passwords handed to the tools
# in the environment rather than on a command line, where ps shows them.
read_keystore() {
  local key value
  while IFS='=' read -r key value; do
    value=${value%$'\r'}
    case ${key// /} in
      storeFile) keystore=$value ;;
      keyAlias) key_alias=$value ;;
      storePassword) export RIFT_STORE_PASS=$value ;;
      keyPassword) export RIFT_KEY_PASS=$value ;;
    esac
  done <android/key.properties
  # Gradle reads a relative one from the app module.
  [[ $keystore == /* ]] || keystore=android/app/$keystore
  [[ -f $keystore ]] || { echo "android: no keystore where android/key.properties says" >&2; exit 1; }
}

# apksigner from the newest build tools, and the JDK Flutter builds with when
# none is on the PATH (Android Studio's).
android_tools() {
  local sdk
  sdk=$(sed -n 's/^sdk\.dir=//p' android/local.properties 2>/dev/null)
  sdk=${sdk:-${ANDROID_HOME:-$HOME/Android/Sdk}}
  apksigner=$(ls -d "$sdk"/build-tools/*/ | sort -V | tail -1)apksigner
  [[ -x $apksigner ]] || { echo "android: no apksigner under $sdk/build-tools" >&2; exit 1; }
  if ! command -v jarsigner >/dev/null; then
    local java
    java=$(flutter doctor -v 2>/dev/null | sed -n 's/.*Java binary at: //p' | head -1)
    [[ -n $java ]] || { echo "android: no JDK found" >&2; exit 1; }
    export JAVA_HOME=${java%/bin/java}
    export PATH="$JAVA_HOME/bin:$PATH"
  fi
}

# Signs, in place, each APK and bundle in [dir].
sign_android_dir() {
  local dir=$1 apk aab
  read_keystore
  android_tools
  for apk in "$dir"/*.apk; do
    [[ -f $apk ]] || continue
    # Alignment kept as Gradle left it: native libraries sit on 16 KB pages,
    # which Android 15 devices need to map them.
    "$apksigner" sign --ks "$keystore" --ks-key-alias "$key_alias" \
      --ks-pass env:RIFT_STORE_PASS --key-pass env:RIFT_KEY_PASS \
      --alignment-preserved --out "$work/signed.apk" "$apk"
    mv -f "$work/signed.apk" "$apk"
    rm -f "$apk.idsig"
    "$apksigner" verify --print-certs "$apk" |
      sed -n "s|.*certificate SHA-256 digest: |  ${apk##*/} signed by |p"
  done
  for aab in "$dir"/*.aab; do
    [[ -f $aab ]] || continue
    # A bundle is signed as a JAR. The debug key's signature goes first, or
    # jarsigner adds a second signer, which Play refuses.
    unzip -Z1 "$aab" | { grep -E '^META-INF/[^/]+\.(SF|RSA|EC|DSA)$|^META-INF/MANIFEST\.MF$' || true; } |
      xargs -r zip -qd "$aab"
    jarsigner -keystore "$keystore" -storepass:env RIFT_STORE_PASS \
      -keypass:env RIFT_KEY_PASS "$aab" "$key_alias" >/dev/null
    jarsigner -verify "$aab" | grep -q 'jar verified' ||
      { echo "android: ${aab##*/}'s signature does not verify" >&2; exit 1; }
    echo "  ${aab##*/} signed"
  done
  unset RIFT_STORE_PASS RIFT_KEY_PASS
}

sign_android() {
  local tag=$1 version=${1#v}
  sign_android_dir "$work/android"
  gh release upload "$tag" -R "$repo" --clobber "$work"/android/*.apk
  echo "android: APKs uploaded"
  mkdir -p build/release
  cp -f "$work/android/rift-$version-android.aab" build/release/
  echo "android: bundle for Google Play in build/release/rift-$version-android.aab"
  [[ -n $play_notes ]] || return 0
  scripts/play_upload.sh "build/release/rift-$version-android.aab" "$play_notes" ||
    echo "play: not uploaded; the bundle waits in build/release for a manual upload"
}

# The Mac release certificate's SHA-256s [tag] accepts, one a line.
pinned_mac_certs() {
  local tag=$1
  { git show "$tag:macos/release_certificate.sha256" 2>/dev/null ||
    cat macos/release_certificate.sha256; } | sed 's/#.*//; s/[[:space:]]//g' | grep . || true
}

# Stops before anything is signed for [tag] unless the certificate in the
# keyring is the one the release pins: a Mac release signed with another is,
# to macOS, a different app, which can read none of Rift's keychain items and
# has none of its permissions. A certificate file named in
# RIFT_MAC_SIGNING_FILE is a test rig's, never a release's.
check_mac_cert() {
  local tag=$1 pinned
  [[ -z ${RIFT_MAC_SIGNING_FILE:-} ]] ||
    { echo "RIFT_MAC_SIGNING_FILE is set: that is for testing. Unset it to sign a release." >&2; exit 1; }
  pinned=$(pinned_mac_certs "$tag")
  [[ -n $pinned ]] ||
    { echo "mac: $tag pins no release certificate (macos/release_certificate.sha256): nothing signed." >&2; exit 1; }
  grep -qxF "$(scripts/mac_release_cert.sh fingerprint)" <<<"$pinned" ||
    { echo "mac: the certificate in the keyring is not one $tag pins: nothing signed." >&2; exit 1; }
}

# vpk, found where scripts/vpk_pack.sh finds it, for the Mac's delta.
vpk_env() {
  export PATH="$PATH:$HOME/.dotnet/tools" DOTNET_CLI_TELEMETRY_OPTOUT=1
  [[ -n ${DOTNET_ROOT:-} || ! -d $HOME/.dotnet ]] || export DOTNET_ROOT=$HOME/.dotnet
  command -v vpk >/dev/null ||
    { echo "mac: vpk not found: dotnet tool install -g vpk --version <VPK_VERSION in release.yml>" >&2; exit 1; }
}

# The full package of the Mac release a delta for [tag] is made from, fetched
# into $work/mac-base and checked against that release's feed; its path, or
# nothing for a first Mac release.
mac_base() {
  local tag=$1 previous name sha
  gh api "repos/$repo/releases?per_page=100" >"$work/releases.json"
  previous=$(python3 -I scripts/mac_package.py base "$work/releases.json" "$tag")
  [[ -n $previous ]] || return 0
  mkdir -p "$work/mac-base"
  gh release download "$previous" -R "$repo" -p releases.osx.json -D "$work/mac-base"
  read -r name sha < <(python3 -I -c '
import json, sys
full = [a for a in json.load(open(sys.argv[1]))["Assets"] if a["Type"] == "Full"]
print(full[0]["FileName"], full[0]["SHA256"])
' "$work/mac-base/releases.osx.json")
  gh release download "$previous" -R "$repo" -p "$name" -D "$work/mac-base"
  [[ $(sha256sum "$work/mac-base/$name" | cut -d' ' -f1) == "${sha,,}" ]] ||
    { echo "mac: $previous's $name does not match its feed" >&2; exit 1; }
  echo "$work/mac-base/$name"
}

# Signs the Mac build in [dir] (CI's full package and feed for [version]) and
# makes what vpk would have made around the signed app, beside them: the
# package again, the download zip, a delta from the full package [base] when
# there is one, and the feed's entries for them. [entitlements] are the app's.
sign_mac_dir() {
  local dir=$1 version=$2 base=$3 entitlements=$4 full delta=
  # The dash after the version: beta.1's glob would take beta.10's too.
  full=$(find "$dir" -maxdepth 1 -name "CodingFries.Rift-$version-*full.nupkg")
  [[ -n $full && $(wc -l <<<"$full") == 1 ]] ||
    { echo "mac: no single full package of $version in $dir" >&2; exit 1; }
  [[ -f $dir/releases.osx.json ]] || { echo "mac: no releases.osx.json in $dir" >&2; exit 1; }
  rm -rf "$work/mac-app" && mkdir -p "$work/mac-app"
  python3 -I scripts/mac_package.py unpack "$full" "$work/mac-app/Rift.app" "$version"
  scripts/mac_release_cert.sh sign "$work/mac-app/Rift.app" "$entitlements"
  rm -f "$work/mac-signed.nupkg"
  python3 -I scripts/mac_package.py pack "$full" "$work/mac-app/Rift.app" "$work/mac-signed.nupkg"
  mv -f "$work/mac-signed.nupkg" "$full"
  rm -f "$dir/rift-$version-macos-arm64.zip"
  python3 -I scripts/mac_package.py zip "$work/mac-app/Rift.app" "$dir/rift-$version-macos-arm64.zip"
  if [[ -n $base ]]; then
    vpk_env
    delta=${full%-full.nupkg}-delta.nupkg
    rm -f "$delta"
    # vpk's own words on failing are kept: a package too big for a delta is
    # sent whole, as the workflow does for a first release.
    if ! vpk delta generate --base "$base" --new "$full" --output "$delta" >"$work/delta.log" 2>&1; then
      tail -5 "$work/delta.log"
      echo "mac: no delta from ${base##*/}; the full package only"
      rm -f "$delta"
      delta=
    fi
  fi
  python3 -I scripts/mac_package.py feed "$dir/releases.osx.json" "$version" "$full" ${delta:+"$delta"}
}

# Signs [tag]'s Mac build waiting in $work/macos, publishes its files, then
# its feed and the feed's signature, last: a copy reads a feed only once it
# is signed, by which time all it lists is there.
sign_mac() {
  local tag=$1 version=${1#v} dir=$work/macos base
  base=$(mac_base "$tag")
  if [[ -z $base ]]; then echo "mac: no earlier Mac release; the full package only"; fi
  git show "$tag:macos/Runner/Release.entitlements" >"$work/Release.entitlements"
  sign_mac_dir "$dir" "$version" "$base" "$work/Release.entitlements"
  gh release upload "$tag" -R "$repo" --clobber "$dir"/*.nupkg "$dir/rift-$version-macos-arm64.zip" \
    "$dir/releases.osx.json"
  sign_feed osx "$dir/releases.osx.json"
  gh release upload "$tag" -R "$repo" --clobber "$dir/releases.osx.json.sig"
  echo "osx: signed and uploaded"
}

show_feed() {
  python3 -c '
import json, sys
for a in json.load(open(sys.argv[1]))["Assets"]:
    print("  %s\t%s\t%s\t%s bytes" % tuple(a.get(k) for k in ("Type", "Version", "FileName", "Size")))
' "$1"
}

# Posts a release's notes to each webhook in the keyring: `rift`, `lobby`,
# `discord`, or all three when `where` is left out.
announce() {
  local tag=$1 where=${2:-all}
  case $where in all | rift | lobby | discord) ;; *)
    echo "announce: where is rift, lobby or discord, not $where" >&2; exit 1 ;;
  esac
  gh release view "$tag" -R "$repo" --json name,isPrerelease,body,url,assets >"$work/release.json"
  [[ $where != all && $where != rift ]] || announce_rift rift-release-webhook announce
  [[ $where != all && $where != lobby ]] || announce_rift rift-lobby-webhook lobby
  [[ $where != all && $where != discord ]] || announce_discord
}

# Hands curl the webhook URL on stdin, not its command line, where ps shows it.
post_to() {
  local url=$1 body=$2 reply=$3
  printf 'url = "%s"\n' "$url" | curl -sS -K - -o "$reply" -w '%{http_code}' \
    -H 'Content-Type: application/json' --data-binary "@$body"
}

# The notes as plain text, since a chat message draws no markdown, then the
# Windows installer, which most people want, the Mac app, the APK and the
# release's page. To a Rift channel's webhook, kept in the keyring under
# `service`; `label` starts the lines it prints.
announce_rift() {
  local service=$1 label=$2 url
  url=$(secret-tool lookup service "$service" || true)
  if [[ -z $url ]]; then
    echo "$label: no $service in the keyring, nothing posted"
    return
  fi
  python3 -c '
import json, re, sys
r = json.load(open(sys.argv[1]))
kind = "beta" if r["isPrerelease"] else "release"
notes = re.sub(r"\*\*|`", "", r["body"]).strip()
links = "".join("Windows installer: %s\n" % a["url"] for a in r["assets"]
                if a["name"].endswith("-setup.exe"))
links += "".join("Mac app: %s\n" % a["url"] for a in r["assets"]
                 if a["name"].endswith("-macos-arm64.zip"))
links += "".join("Android APK: %s\n" % a["url"] for a in r["assets"]
                 if a["name"].endswith("-android.apk"))
links += "Release page: %s" % r["url"]
text = "%s is out (%s)\n\n%s\n\n%s" % (r["name"], kind, notes, links)
if len(text) > 16000:
    text = "%s is out (%s)\n\n%s" % (r["name"], kind, links)
json.dump({"text": text}, open(sys.argv[2], "w"))
' "$work/release.json" "$work/announce.json"
  post_to "$url" "$work/announce.json" "$work/reply.json" >/dev/null ||
    { echo "$label: could not reach the webhook"; return; }
  if python3 -c 'import json, sys; sys.exit(0 if json.load(open(sys.argv[1])).get("success") else 1)' \
    "$work/reply.json" 2>/dev/null; then
    echo "$label: posted"
  else
    echo "$label: the webhook refused it: $(python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("error"))' "$work/reply.json" 2>/dev/null)"
  fi
}

# Discord draws markdown, so the notes keep their bold and code. A message holds
# 2000 characters; longer notes give way to the links alone. Nobody is pinged,
# and the links draw no previews.
announce_discord() {
  local url status
  url=$(secret-tool lookup service rift-discord-webhook || true)
  if [[ -z $url ]]; then
    echo "discord: no rift-discord-webhook in the keyring, nothing posted"
    return
  fi
  python3 -c '
import json, sys
r = json.load(open(sys.argv[1]))
kind = "beta" if r["isPrerelease"] else "release"
links = "".join("Windows installer: %s\n" % a["url"] for a in r["assets"]
                if a["name"].endswith("-setup.exe"))
links += "".join("Mac app: %s\n" % a["url"] for a in r["assets"]
                 if a["name"].endswith("-macos-arm64.zip"))
links += "".join("Android APK: %s\n" % a["url"] for a in r["assets"]
                 if a["name"].endswith("-android.apk"))
links += "Release page: %s" % r["url"]
head = "## %s is out (%s)" % (r["name"], kind)
text = "%s\n\n%s\n\n%s" % (head, r["body"].strip(), links)
if len(text) > 2000:
    text = "%s\n\n%s" % (head, links)
json.dump({"content": text, "allowed_mentions": {"parse": []}, "flags": 4},
          open(sys.argv[2], "w"))
' "$work/release.json" "$work/discord.json"
  # ?wait=true makes Discord answer with the message, or with why not.
  status=$(post_to "$url?wait=true" "$work/discord.json" "$work/discord-reply.json") ||
    { echo "discord: could not reach the webhook"; return; }
  if [[ $status == 200 ]]; then
    echo "discord: posted"
  else
    echo "discord: the webhook refused it ($status): $(python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("message"))' "$work/discord-reply.json" 2>/dev/null)"
  fi
}

# Refuses a checkout older than the release. This script is part of what it
# signs from, and an old copy does an old job: signed from 2.2.0-beta.5's
# checkout, 2.2.1-beta.1's notes never reached the Lobby, a target added after.
# A newer checkout is fine, so a missed post can be sent again from dev.
check_checkout() {
  local tag=$1 at
  at=$(git rev-parse -q --verify "refs/tags/$tag^{commit}") || {
    echo "No tag $tag in this checkout. Run: git fetch --tags && git checkout $tag" >&2
    exit 1
  }
  git merge-base --is-ancestor "$at" HEAD || {
    echo "This checkout is older than $tag, so this script may be out of date." >&2
    echo "Run: git checkout $tag" >&2
    exit 1
  }
}

if [[ ${1:-} == --announce ]]; then
  check_checkout "${2:?usage: scripts/sign_release.sh --announce <tag> [rift|lobby|discord]}"
  announce "$2" "${3:-}"
  exit 0
fi

if [[ ${1:-} == --android ]]; then
  sign_android_dir "${2:?usage: scripts/sign_release.sh --android DIR}"
  exit 0
fi

# A Mac build in a folder, as the workflow keeps it, signed the way a release
# is but published nowhere: with the release certificate, or a test rig's in
# RIFT_MAC_SIGNING_FILE. BASE is a full package to make the delta from. Its
# feed is then signed with --dir.
if [[ ${1:-} == --mac ]]; then
  dir=${2:?usage: scripts/sign_release.sh --mac DIR [BASE]}
  version=$(python3 -I -c '
import json, sys
print(next(a["Version"] for a in json.load(open(sys.argv[1]))["Assets"] if a["Type"] == "Full"))
' "$dir/releases.osx.json")
  # An empty fingerprint (no certificate in the keyring) would match the
  # empty line of an empty pin file.
  fingerprint=$(scripts/mac_release_cert.sh fingerprint 2>/dev/null || true)
  if [[ -n $fingerprint ]] && grep -qxF "$fingerprint" <<<"$(pinned_mac_certs HEAD)"; then
    echo "mac: the certificate is the one pinned"
  elif [[ -n ${RIFT_MAC_SIGNING_FILE:-} ]]; then
    echo "mac: a test certificate, not the one pinned"
  else
    echo "mac: the certificate in the keyring is not the one pinned: nothing signed." >&2
    exit 1
  fi
  sign_mac_dir "$dir" "$version" "${3:-}" macos/Runner/Release.entitlements
  exit 0
fi

if [[ ${1:-} == --dir ]]; then
  dir=${2:?usage: scripts/sign_release.sh --dir DIR}
  for channel in "${channels[@]}" osx; do
    feed="$dir/releases.$channel.json"
    [[ -f $feed ]] || continue
    echo "$channel:"
    show_feed "$feed"
    sign_feed "$channel" "$feed"
    echo "  signed: $feed.sig"
  done
  exit 0
fi

tag=${1:?usage: scripts/sign_release.sh <tag> [--play-notes FILE], e.g. v1.5.0}
play_notes=
if [[ ${2:-} == --play-notes ]]; then
  play_notes=${3:?usage: scripts/sign_release.sh <tag> --play-notes FILE}
  # Checked before anything is signed, so a typo does not leave Play behind.
  [[ -f $play_notes ]] || { echo "No such notes file: $play_notes" >&2; exit 1; }
  (( $(python3 -c 'import sys; print(len(open(sys.argv[1]).read().strip()))' "$play_notes") <= 500 )) ||
    { echo "$play_notes is over Play's 500 characters" >&2; exit 1; }
fi
check_checkout "$tag"
check_release_key "$tag"
gh release view "$tag" -R "$repo" --json name,isPrerelease \
  --jq '"\(.name)\(if .isPrerelease then " (pre-release)" else "" end)"'
for channel in "${channels[@]}"; do
  gh release download "$tag" -R "$repo" -p "releases.$channel.json" -D "$work"
  echo "$channel:"
  show_feed "$work/releases.$channel.json"
done
find_release_run "$tag"
android=false
if fetch_kept android; then
  android=true
  echo "android:"
  for f in "$work"/android/*; do printf '  %s\t%s bytes\n' "${f##*/}" "$(stat -c %s "$f")"; done
else
  echo "android: no build kept with the release's run, skipped"
fi
mac=false
if mac_published "$tag"; then
  echo "osx: already signed and published, left as it is (delete releases.osx.json.sig from the release to sign it again)"
elif ! fetch_kept macos; then
  echo "osx: no Mac build kept with the release's run, skipped"
elif ! mac_smoke_passed; then
  echo "osx: the Mac build did not pass macos-smoke, skipped"
else
  mac=true
  check_mac_cert "$tag"
  command -v "${RCODESIGN:-rcodesign}" >/dev/null ||
    { echo "mac: rcodesign not found: cargo install --locked apple-codesign" >&2; exit 1; }
  # Here, not when the delta is made: a missing vpk found after signing
  # stopped the run halfway, the Mac half done.
  vpk_env
  echo "osx: to be signed with the certificate the release pins, then packed"
  show_feed "$work/macos/releases.osx.json"
fi
if [[ -n $play_notes ]]; then echo "play: the bundle goes to Google Play"; else echo "play: no --play-notes, the bundle is left for a manual upload"; fi
# Keys typed during the downloads, an Enter while waiting, are still in the
# terminal's input and answered the question before it was seen (1.5.2-beta.5):
# what is waiting is thrown away, and only a y or an n answers. Piped in, the
# answer is the input itself and is kept.
if [[ -t 0 ]]; then while read -rs -t 0.2 -n 1000 _; do :; done; fi
answer=
until [[ $answer == [yYnN] ]]; do read -rp "Sign these? [y/n] " answer || exit 1; done
[[ $answer == [yY] ]] || exit 1
for channel in "${channels[@]}"; do
  sign_feed "$channel" "$work/releases.$channel.json"
  gh release upload "$tag" -R "$repo" --clobber "$work/releases.$channel.json.sig"
  echo "$channel: signed and uploaded"
done
if $mac; then sign_mac "$tag"; fi
if $android; then sign_android "$tag"; fi
announce "$tag"
