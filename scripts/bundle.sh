#!/usr/bin/env bash
# Build MacOSVimium and wrap it in a .app bundle.
#
# A stable signature matters: macOS keys the Accessibility grant to the code
# signature, so an ad-hoc signature loses the permission on every rebuild.
# Set SIGN_ID to your own identity (`security find-identity -v -p codesigning`),
# or put it in an untracked `.sign-id` file so every `make app`/`make install`
# picks it up without the variable.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-debug}"
if [[ -z "${SIGN_ID:-}" && -f .sign-id ]]; then
  SIGN_ID="$(tr -d '\n' < .sign-id)"
fi
APP="build/MacOSVimium.app"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/macosvimium" "$APP/Contents/MacOS/MacOSVimium"
cp scripts/Info.plist "$APP/Contents/Info.plist"
cp scripts/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

if [[ -n "${SIGN_ID:-}" ]]; then
  codesign --force --deep --sign "$SIGN_ID" --options runtime "$APP" 2>&1 | sed 's/^/  codesign: /'
else
  echo "  warning: SIGN_ID unset, signing ad-hoc; the Accessibility grant will not survive this build" >&2
  codesign --force --deep --sign - "$APP" 2>&1 | sed 's/^/  codesign: /'
fi

echo "built $APP"
