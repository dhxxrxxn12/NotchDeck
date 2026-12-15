#!/bin/bash
# Build a signed (ad-hoc) NotchDeck.app bundle from the SwiftPM release binary.
# Usage: ./script/build-app.sh [--open]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="NotchDeck"
BUILD_DIR="$ROOT/build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_DIR/Contents"
BIN_DIR="$ROOT/.build/release"

echo "==> swift build -c release"
swift build -c release --package-path "$ROOT"

echo "==> assembling $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp "$BIN_DIR/$APP_NAME" "$CONTENTS/MacOS/$APP_NAME"
cp "$ROOT/NotchDeck-Info.plist" "$CONTENTS/Info.plist"
if [ -f "$ROOT/NotchDeck.icns" ]; then
  cp "$ROOT/NotchDeck.icns" "$CONTENTS/Resources/NotchDeck.icns"
fi
# Drop the SwiftPM module folders' stray files if any came along; Info.plist is enough.

echo "==> selecting signing identity"
# Stable identity so TCC permissions (Calendar/Automation) persist across
# rebuilds. Priority: $NOTCHDECK_SIGN_IDENTITY > Developer ID > self-signed
# "NotchDeck Dev Signing" (created once per machine — see README).
SIGN_IDENTITY=""
TIMESTAMP=""
if [ -n "${NOTCHDECK_SIGN_IDENTITY:-}" ]; then
  SIGN_IDENTITY="$NOTCHDECK_SIGN_IDENTITY"
elif DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep 'Developer ID Application' | head -1 | sed -E 's/.*"(.*)"$/\1/')"; [ -n "$DEV_ID" ]; then
  SIGN_IDENTITY="$DEV_ID"
  TIMESTAMP="--timestamp"
elif security find-identity -v -p codesigning 2>/dev/null | grep -q 'NotchDeck Dev Signing'; then
  SIGN_IDENTITY="NotchDeck Dev Signing"
else
  echo "error: no code signing identity found." >&2
  echo "Create the self-signed cert once (see README 'Signing'), or set NOTCHDECK_SIGN_IDENTITY." >&2
  exit 1
fi
echo "    identity: $SIGN_IDENTITY"

echo "==> signing (hardened runtime, entitlements)"
codesign --force --deep --sign "$SIGN_IDENTITY" \
  --options runtime $TIMESTAMP \
  --entitlements "$ROOT/NotchDeck.entitlements" \
  "$APP_DIR"

echo "==> verifying"
codesign --verify --verbose "$APP_DIR"
plutil -lint "$CONTENTS/Info.plist"
echo "    bundle id: $(defaults read "$CONTENTS/Info" CFBundleIdentifier)"
echo "    LSUIElement: $(defaults read "$CONTENTS/Info" LSUIElement)"

echo "==> done: $APP_DIR"
if [ "${1:-}" = "--open" ]; then
  open "$APP_DIR"
fi
