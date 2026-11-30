#!/bin/sh
# Run once on the Mac: makes the "Rift Dev" code-signing certificate that
# run.sh signs dev builds with, in a keychain of its own.
#
#   scripts/macos/dev_cert.sh
#
# Reads RIFT_MAC_DIR. Writes $RIFT_MAC_DIR/signing/ (mode 700): the keychain
# rift-dev.keychain-db, its random password (keychain-password, mode 600,
# never printed) and the certificate (rift-dev.pem). The private key exists
# only inside the keychain. The keychain joins the user's search list, every
# existing entry kept, so codesign finds the identity.
#
# A stable certificate is what lets a rebuilt app keep its keychain items and
# privacy permissions: macOS ties both to the signature (docs/macos/DESIGN.md).
# macOS asks once, on the Mac's screen, to trust the certificate for code
# signing.
set -eu
: "${RIFT_MAC_DIR:?RIFT_MAC_DIR must name the work folder on the Mac}"
SIGNING=$RIFT_MAC_DIR/signing
KEYCHAIN=$SIGNING/rift-dev.keychain-db
NAME="Rift Dev"
if [ -e "$KEYCHAIN" ]; then
  echo "$KEYCHAIN exists already; nothing done" >&2
  exit 1
fi

umask 077
mkdir -p "$SIGNING"
chmod 700 "$SIGNING"
# Apple's own LibreSSL, never a Homebrew OpenSSL earlier on PATH: OpenSSL 3
# and later seal the .p12 in a way `security import` cannot read, and it says
# "MAC verification failed (wrong password?)" (found Dec 1 2026).
OPENSSL=/usr/bin/openssl
TMP=$(mktemp -d)
FINISHED=no
# A run that stops halfway takes away what it made, so the next run starts clean.
cleanup() {
  rm -rf "$TMP"
  if [ "$FINISHED" != yes ]; then
    echo "stopped before the end: removing the half-made keychain" >&2
    security delete-keychain "$KEYCHAIN" 2>/dev/null || rm -f "$KEYCHAIN"
    rm -f "$SIGNING/keychain-password" "$SIGNING/rift-dev.pem"
  fi
}
trap cleanup EXIT

"$OPENSSL" rand -hex 24 > "$SIGNING/keychain-password"
chmod 600 "$SIGNING/keychain-password"
PW=$(cat "$SIGNING/keychain-password")

cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
prompt = no
x509_extensions = codesign
[dn]
CN = $NAME
[codesign]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CNF
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
  -keyout "$TMP/key.pem" -out "$SIGNING/rift-dev.pem" 2>/dev/null
"$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$SIGNING/rift-dev.pem" \
  -name "$NAME" -passout file:"$SIGNING/keychain-password" -out "$TMP/rift-dev.p12"

security create-keychain -p "$PW" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN" # no lock on a timer: run.sh unlocks it
security unlock-keychain -p "$PW" "$KEYCHAIN"
security import "$TMP/rift-dev.p12" -k "$KEYCHAIN" -P "$PW" -T /usr/bin/codesign >/dev/null
# Lets codesign use the key without a prompt each time.
security set-key-partition-list -S apple-tool:,apple: -s -k "$PW" "$KEYCHAIN" >/dev/null

# Into the user's search list, keeping every keychain already there.
set --
while IFS= read -r line; do
  kc=$(printf '%s\n' "$line" | sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//')
  if [ -n "$kc" ] && [ "$kc" != "$KEYCHAIN" ]; then set -- "$@" "$kc"; fi
done <<LIST
$(security list-keychains -d user)
LIST
security list-keychains -d user -s "$@" "$KEYCHAIN"

echo "trusting the certificate for code signing (macOS asks on the Mac's screen)"
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$SIGNING/rift-dev.pem" ||
  echo "not trusted yet: Keychain Access → $NAME → Trust → Code Signing: Always Trust"

FINISHED=yes
security find-identity -p codesigning "$KEYCHAIN"
