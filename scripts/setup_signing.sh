#!/bin/bash
# Creates a self-signed code-signing identity in a private keychain (.signing/), so every build
# has the same signature and macOS keeps the Screen Recording permission across rebuilds.
set -euo pipefail
cd "$(dirname "$0")/.."
DIR="$PWD/.signing"
KC="$DIR/jogucap.keychain-db"
PASS="jogucap"
NAME="jogucap Local Signing"
add_to_search_list() {
  security list-keychains -d user | grep -q "$KC" || \
    security list-keychains -d user -s $(security list-keychains -d user | tr -d '"') "$KC"
}
if [ -f "$KC" ]; then
  security unlock-keychain -p "$PASS" "$KC"
  add_to_search_list
  exit 0
fi
mkdir -p "$DIR"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$NAME" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
  -out "$TMP/id.p12" -passout pass:$PASS 2>/dev/null \
|| openssl pkcs12 -export -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
  -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" -out "$TMP/id.p12" -passout pass:$PASS
security create-keychain -p "$PASS" "$KC"
security set-keychain-settings "$KC"            # never auto-lock
security unlock-keychain -p "$PASS" "$KC"
security import "$TMP/id.p12" -k "$KC" -P "$PASS" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASS" "$KC"
add_to_search_list
echo "✓ created signing identity '$NAME' in $KC"
