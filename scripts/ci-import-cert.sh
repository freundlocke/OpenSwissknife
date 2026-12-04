#!/usr/bin/env bash
# CI only: imports the signing identity from the SIGNING_P12 / SIGNING_P12_PASSWORD
# secrets into a temporary keychain. Without secrets the build is signed ad hoc.
set -euo pipefail

if [[ -z "${SIGNING_P12:-}" ]]; then
  echo "No SIGNING_P12 secret, building with an ad hoc signature"
  exit 0
fi

KEYCHAIN="$RUNNER_TEMP/signing.keychain-db"
KEYCHAIN_PASSWORD="$(openssl rand -hex 16)"
P12="$RUNNER_TEMP/identity.p12"

echo "$SIGNING_P12" | base64 --decode > "$P12"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import "$P12" -k "$KEYCHAIN" -P "$SIGNING_P12_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
security list-keychains -d user -s "$KEYCHAIN" $(security list-keychains -d user | tr -d '"')
rm -f "$P12"
