#!/usr/bin/env bash
# Creates a self-signed code signing identity "OpenSwissknife Self-Signed".
#
# Why: macOS ties calendar/reminder permissions to the app's signature. With an
# ad hoc signature every update looks like a new app and asks again. A stable
# self-signed identity keeps permissions across updates, without a paid Apple
# Developer account.
#
# The identity lives in its own keychain, so your login keychain stays untouched.
# Run once per machine. For CI, store the printed base64 .p12 and its password as
# GitHub secrets SIGNING_P12 and SIGNING_P12_PASSWORD.
set -euo pipefail

NAME="OpenSwissknife Self-Signed"
DIR="$HOME/Library/Application Support/OpenSwissknife/signing"
KEYCHAIN="$HOME/Library/Keychains/openswissknife-signing.keychain-db"

if security find-identity -p codesigning 2>/dev/null | grep -q "\"$NAME\""; then
  echo "✓ \"$NAME\" exists already"
  exit 0
fi

mkdir -p "$DIR"
chmod 700 "$DIR"
cd "$DIR"

P12_PASSWORD="$(openssl rand -hex 16)"
KEYCHAIN_PASSWORD="$(openssl rand -hex 16)"

echo "→ create certificate (valid 10 years)"
openssl req -x509 -newkey rsa:3072 -sha256 -days 3650 -nodes \
  -keyout key.pem -out cert.pem -subj "/CN=$NAME" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null

# Legacy algorithms: macOS `security import` does not read OpenSSL 3's default p12.
openssl pkcs12 -export -legacy -inkey key.pem -in cert.pem -name "$NAME" \
  -out identity.p12 -passout "pass:$P12_PASSWORD" 2>/dev/null \
  || openssl pkcs12 -export -inkey key.pem -in cert.pem -name "$NAME" \
       -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
       -out identity.p12 -passout "pass:$P12_PASSWORD"
rm -f key.pem
printf '%s' "$P12_PASSWORD" > p12-password
printf '%s' "$KEYCHAIN_PASSWORD" > keychain-password
chmod 600 identity.p12 p12-password keychain-password

echo "→ import into dedicated keychain"
[[ -f "$KEYCHAIN" ]] && security delete-keychain "$KEYCHAIN"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN" # no auto-lock timeout
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import identity.p12 -k "$KEYCHAIN" -P "$P12_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null

# Add to the search list so codesign finds the identity.
EXISTING=()
while IFS= read -r line; do
  line="${line#"${line%%[![:space:]]*}"}"; line="${line//\"/}"
  [[ -n "$line" && "$line" != "$KEYCHAIN" ]] && EXISTING+=("$line")
done < <(security list-keychains -d user)
security list-keychains -d user -s "$KEYCHAIN" "${EXISTING[@]}"

echo "✓ \"$NAME\" ready"
echo
echo "For GitHub Actions, add these repository secrets:"
echo "  SIGNING_P12          → base64 < \"$DIR/identity.p12\" | pbcopy"
echo "  SIGNING_P12_PASSWORD → pbcopy < \"$DIR/p12-password\""
