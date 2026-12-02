#!/usr/bin/env bash
# Creates a local self-signed code-signing identity in its own keychain.
# A stable signature keeps the Accessibility / Screen Recording grants valid
# across rebuilds (ad-hoc signatures change every build and macOS forgets them).
set -euo pipefail
KC="$HOME/Library/Keychains/wintab-signing.keychain-db"
PASS="wintab"
NAME="WinTab Local Signing"
[ -f "$KC" ] && { echo "Keychain already exists: $KC"; exit 0; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cfg" <<CFG
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$NAME
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CFG
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cfg" \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
# Use the system LibreSSL: its PKCS12 output is what `security import` expects.
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -out "$TMP/id.p12" -passout pass:$PASS -name "$NAME"

trap 'rm -rf "$TMP"; [ -n "${OK:-}" ] || security delete-keychain "$KC" 2>/dev/null || true' EXIT
security create-keychain -p "$PASS" "$KC"
security set-keychain-settings "$KC"          # no auto-lock
security unlock-keychain -p "$PASS" "$KC"
security import "$TMP/id.p12" -k "$KC" -P "$PASS" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASS" "$KC" >/dev/null
OK=1
echo "Created signing identity '$NAME' in $KC"
