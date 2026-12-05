#!/usr/bin/env bash
# Rift's Mac release certificate: the code-signing certificate of Rift's own
# that every Mac release is signed with (docs/macos/DESIGN.md).
#
#   scripts/mac_release_cert.sh generate          # make it, once, into the keyring
#   scripts/mac_release_cert.sh fingerprint       # its SHA-256, for macos/release_certificate.sha256
#   scripts/mac_release_cert.sh export FILE       # a passphrase-protected backup
#   scripts/mac_release_cert.sh import FILE       # put a backup back in the keyring
#   scripts/mac_release_cert.sh sign APP ENTITLEMENTS   # sign a Rift.app in place
#
# macOS ties Rift's keychain items and its microphone, camera and
# screen-recording permissions to the certificate the app is signed with, so
# every release is signed with this one: signed with another, an update would
# start without its permissions and could not read the seed in the keychain.
# Like the release key (scripts/release_key.sh) it lives in the system keyring
# (secret-tool, service "rift-mac-signing"), one PEM holding the private key
# and the certificate, and nowhere else: not in the repository, not in CI.
# Whoever holds it can make an app macOS treats as Rift. It is not Apple's,
# so Gatekeeper still warns on first open.
#
# Signing goes through rcodesign (apple-codesign 0.29, `cargo install --locked
# apple-codesign`), which runs on Linux; RCODESIGN names it when it is not on
# the PATH. Each signature carries a designated requirement naming this
# certificate, which rcodesign does not write for a certificate Apple did not
# issue: `identifier "com.codingfries.rift" and certificate leaf = H"<SHA-1>"`.
#
# RIFT_MAC_SIGNING_FILE names a PEM file (key and certificate) to use instead
# of the keyring, for a test rig.
set -euo pipefail
cd "$(dirname "$0")/.."

service=rift-mac-signing
bundle_id=com.codingfries.rift
rcodesign=${RCODESIGN:-rcodesign}

# The key and certificate, on stdout for a pipe into openssl, never a terminal.
private_pem() {
  [[ ! -t 1 ]] || { echo "Refusing to print the signing key to a terminal." >&2; exit 1; }
  if [[ -n ${RIFT_MAC_SIGNING_FILE:-} ]]; then
    cat "$RIFT_MAC_SIGNING_FILE"
  else
    secret-tool lookup service "$service" ||
      { echo "No Mac release certificate in the keyring. Run: scripts/mac_release_cert.sh generate" >&2; exit 1; }
  fi
}

# The certificate's digest as lowercase hex: sha256 to pin it, sha1 for the
# designated requirement, which names certificates by SHA-1.
digest() {
  private_pem | openssl x509 -noout -fingerprint "-$1" | sed 's/.*=//; s/://g' | tr 'A-F' 'a-f'
}

case ${1:-} in
  generate)
    if secret-tool lookup service "$service" >/dev/null 2>&1; then
      echo "A Mac release certificate is already in the keyring." >&2
      exit 1
    fi
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    # Twenty years: a release signed with an expired one may stop opening,
    # and a new certificate is a new app to macOS.
    openssl req -x509 -newkey rsa:3072 -nodes -days 7300 \
      -subj "/CN=Rift/O=Coding Fries" \
      -addext "basicConstraints=critical,CA:FALSE" \
      -addext "keyUsage=critical,digitalSignature" \
      -addext "extendedKeyUsage=critical,codeSigning" \
      -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
    cat "$tmp/key.pem" "$tmp/cert.pem" |
      secret-tool store --label="Rift Mac release certificate" service "$service"
    echo "Stored. Pin its SHA-256 in macos/release_certificate.sha256 and commit it:"
    "$0" fingerprint
    echo "Now back it up: scripts/mac_release_cert.sh export <file>"
    ;;
  fingerprint)
    digest sha256
    ;;
  export)
    out=${2:?usage: scripts/mac_release_cert.sh export FILE}
    [[ ! -e $out ]] || { echo "$out already exists." >&2; exit 1; }
    (umask 077 && private_pem | openssl pkey -aes256 -out "$out")
    private_pem | openssl x509 >>"$out"
    echo "Wrote $out, its key sealed with the passphrase you typed."
    ;;
  import)
    in=${2:?usage: scripts/mac_release_cert.sh import FILE}
    if secret-tool lookup service "$service" >/dev/null 2>&1; then
      echo "A Mac release certificate is already in the keyring." >&2
      exit 1
    fi
    # Both read first: a mistyped passphrase left secret-tool storing
    # nothing, which then read as a certificate already in the keyring.
    key=$(openssl pkey -in "$in") || { echo "Could not open the key in $in." >&2; exit 1; }
    cert=$(openssl x509 -in "$in") || { echo "No certificate in $in." >&2; exit 1; }
    [[ $key == *"PRIVATE KEY"* && $cert == *CERTIFICATE* ]] ||
      { echo "$in does not hold a key and a certificate." >&2; exit 1; }
    printf '%s\n%s\n' "$key" "$cert" |
      secret-tool store --label="Rift Mac release certificate" service "$service"
    unset key
    echo "Stored. Its SHA-256:"
    "$0" fingerprint
    ;;
  sign)
    app=${2:?usage: scripts/mac_release_cert.sh sign APP ENTITLEMENTS}
    entitlements=${3:?usage: scripts/mac_release_cert.sh sign APP ENTITLEMENTS}
    command -v "$rcodesign" >/dev/null ||
      { echo "rcodesign not found: cargo install --locked apple-codesign, or set RCODESIGN" >&2; exit 1; }
    # Only Rift itself: a dev build (com.codingfries.rift.dev) signed with
    # this would be an app macOS treats as Rift.
    read -r id executable < <(python3 -I -c '
import plistlib, sys
info = plistlib.load(open(sys.argv[1], "rb"))
print(info["CFBundleIdentifier"], info["CFBundleExecutable"])
' "$app/Contents/Info.plist")
    [[ $id == "$bundle_id" ]] || { echo "$app is $id, not $bundle_id: not signed." >&2; exit 1; }
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    (umask 077 && private_pem >"$tmp/signing.pem")
    sha1=$(digest sha1)
    python3 -I scripts/mac_package.py requirement "$bundle_id" "$sha1" "$tmp/requirement.bin"
    # Rewritten without the comments, which rcodesign's plist reader refuses.
    python3 -I -c 'import plistlib, sys; plistlib.dump(plistlib.load(open(sys.argv[1], "rb")), open(sys.argv[2], "wb"))' \
      "$entitlements" "$tmp/entitlements.plist"
    "$rcodesign" sign --pem-file "$tmp/signing.pem" \
      --code-requirements-path "$tmp/requirement.bin" \
      --entitlements-xml-file "$tmp/entitlements.plist" "$app" >"$tmp/sign.log" 2>&1 ||
      { cat "$tmp/sign.log" >&2; echo "rcodesign could not sign $app" >&2; exit 1; }
    rm -f "$tmp/signing.pem"
    # What the signature says, checked rather than trusted: the requirement
    # names this certificate, and the code verifies.
    "$rcodesign" print-signature-info "$app" >"$tmp/info.txt" 2>&1 ||
      { cat "$tmp/info.txt" >&2; exit 1; }
    # rcodesign prints it as (identifier "…") and (certificate leaf = H"…").
    grep -qF "(identifier \"$bundle_id\") and (certificate leaf = H\"$sha1\")" "$tmp/info.txt" ||
      { echo "the signature of $app does not require this certificate" >&2; exit 1; }
    "$rcodesign" verify "$app/Contents/MacOS/$executable" >"$tmp/verify.log" 2>&1 ||
      { cat "$tmp/verify.log" >&2; echo "the signature does not verify" >&2; exit 1; }
    echo "signed $app ($bundle_id, certificate SHA-1 $sha1)"
    ;;
  *)
    sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac
