#!/usr/bin/env bash
# Builds dist/OpenSwissknife.app and dist/OpenSwissknife.zip.
# Needs only the Xcode Command Line Tools (xcode-select --install).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-$(git -C "$ROOT" describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-0.1.0}"
IDENTITY="${SIGN_IDENTITY:-OpenSwissknife Self-Signed}"
# Build products live outside the repo so cloud-synced folders stay small.
SCRATCH="${SCRATCH:-$HOME/Library/Caches/OpenSwissknife/build}"
APP="$ROOT/dist/OpenSwissknife.app"

# UNIVERSAL=1 builds arm64 + x86_64 (needs full Xcode, used in CI).
ARCH_ARGS=()
[[ "${UNIVERSAL:-0}" == 1 ]] && ARCH_ARGS=(--arch arm64 --arch x86_64)
BUILD=(swift build -c release --scratch-path "$SCRATCH" --package-path "$ROOT" ${ARCH_ARGS[@]+"${ARCH_ARGS[@]}"})

echo "→ swift build (release, $VERSION)"
"${BUILD[@]}"
BIN="$("${BUILD[@]}" --show-bin-path)/OpenSwissknife"

echo "→ assemble app bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/OpenSwissknife"
sed "s/__VERSION__/$VERSION/g" "$ROOT/Resources/Info.plist" > "$APP/Contents/Info.plist"
[[ -f "$ROOT/Resources/AppIcon.icns" ]] && cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/"

# A stable identity keeps calendar/reminder permissions across updates.
# Without it we sign ad hoc: works, but macOS asks again after every update.
LOCAL_KEYCHAIN="$HOME/Library/Keychains/openswissknife-signing.keychain-db"
LOCAL_PASSWORD="$HOME/Library/Application Support/OpenSwissknife/signing/keychain-password"
if [[ -f "$LOCAL_KEYCHAIN" && -f "$LOCAL_PASSWORD" ]]; then
  security unlock-keychain -p "$(cat "$LOCAL_PASSWORD")" "$LOCAL_KEYCHAIN" # locked again after reboot
fi
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
  echo "→ sign with \"$IDENTITY\""
  codesign --force --timestamp=none --sign "$IDENTITY" "$APP" # no hardened runtime: only needed for notarization
else
  echo "→ sign ad hoc (run scripts/create-signing-cert.sh for a stable identity)"
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

echo "→ zip"
rm -f "$ROOT/dist/OpenSwissknife.zip"
ditto -c -k --keepParent "$APP" "$ROOT/dist/OpenSwissknife.zip"
echo "✓ $APP"
