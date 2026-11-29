#!/bin/bash
# Builds a universal jogucap.app and packages it as dist/jogucap-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")/.."
UNIVERSAL=1 ./build.sh
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' build/jogucap.app/Contents/Info.plist)"
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
cp -R build/jogucap.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
DMG="dist/jogucap-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "jogucap" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
echo "✓ $DMG ($(du -h "$DMG" | cut -f1))"
