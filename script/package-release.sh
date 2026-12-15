#!/bin/bash
# Build the signed app and package release artifacts into build/:
#   NotchDeck-<version>.dmg   (app + Applications shortcut)
#   NotchDeck-<version>.zip   (ditto zip of the .app, preserves bundle)
#   SHA256SUMS.txt
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$ROOT/NotchDeck-Info.plist")"
APP="$ROOT/build/NotchDeck.app"

echo "==> building signed app (v$VERSION)"
"$ROOT/script/build-app.sh"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

DMG="$ROOT/build/NotchDeck-$VERSION.dmg"
ZIP="$ROOT/build/NotchDeck-$VERSION.zip"
echo "==> creating $DMG"
hdiutil create -volname "NotchDeck" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
echo "==> creating $ZIP"
(cd "$ROOT/build" && ditto -c -k --sequesterRsrc --keepParent "NotchDeck.app" "NotchDeck-$VERSION.zip")

echo "==> checksums"
(cd "$ROOT/build" && shasum -a 256 "NotchDeck-$VERSION.dmg" "NotchDeck-$VERSION.zip" > SHA256SUMS.txt && cat SHA256SUMS.txt)
ls -lh "$DMG" "$ZIP"
