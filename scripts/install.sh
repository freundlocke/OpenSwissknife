#!/usr/bin/env bash
# Installs or updates OpenSwissknife in /Applications.
#
#   curl -fsSL https://raw.githubusercontent.com/freundlocke/OpenSwissknife/main/scripts/install.sh | bash
#
# Or with a local build:  scripts/install.sh dist/OpenSwissknife.zip
#
# Files downloaded with curl get no quarantine flag, so Gatekeeper does not block
# the unnotarized app. We still clear the flag in case the zip came from a browser.
set -euo pipefail

REPO="${OPENSWISSKNIFE_REPO:-freundlocke/OpenSwissknife}"
DEST="/Applications/OpenSwissknife.app"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ $# -ge 1 ]]; then
  ZIP="$1"
else
  echo "→ download latest release"
  ZIP="$TMP/OpenSwissknife.zip"
  curl -fsSL "https://github.com/$REPO/releases/latest/download/OpenSwissknife.zip" -o "$ZIP"
fi

ditto -x -k "$ZIP" "$TMP/unpacked"
[[ -d "$TMP/unpacked/OpenSwissknife.app" ]] || { echo "OpenSwissknife.app not found in $ZIP" >&2; exit 1; }

if pgrep -xq OpenSwissknife; then
  echo "→ quit running app"
  osascript -e 'quit app id "app.openswissknife.OpenSwissknife"' 2>/dev/null || pkill -x OpenSwissknife || true
  for _ in {1..20}; do pgrep -xq OpenSwissknife || break; sleep 0.2; done
fi

echo "→ install to $DEST"
rm -rf "$DEST"
ditto "$TMP/unpacked/OpenSwissknife.app" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

# Right after quitting the old version, macOS sometimes refuses the first try (error -600).
open "$DEST" 2>/dev/null || { sleep 2; open "$DEST"; }
echo "✓ OpenSwissknife installed. It lives in the menu bar."
