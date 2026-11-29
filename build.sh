#!/bin/bash
# Builds jogucap.app.   ./build.sh          → build/jogucap.app
#                       ./build.sh install  → also copies to /Applications and launches it
set -euo pipefail
cd "$(dirname "$0")"

APP="build/jogucap.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "→ compiling"
# UNIVERSAL=1 builds for Apple Silicon + Intel (used for release DMGs).
ARCHS="$(uname -m)"
[ "${UNIVERSAL:-}" = "1" ] && ARCHS="arm64 x86_64"
BINS=()
for ARCH in $ARCHS; do
  swiftc -O -target "$ARCH-apple-macos13.0" \
    -framework AppKit -framework Carbon -framework ServiceManagement \
    Sources/*.swift -o "build/jogucap-$ARCH"
  BINS+=("build/jogucap-$ARCH")
done
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/jogucap"
rm -f "${BINS[@]}"

echo "→ icon"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>jogucap</string>
  <key>CFBundleDisplayName</key><string>jogucap</string>
  <key>CFBundleIdentifier</key><string>app.jogucap</string>
  <key>CFBundleExecutable</key><string>jogucap</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSScreenCaptureUsageDescription</key><string>jogucap needs to record the screen to take screenshots.</string>
</dict>
</plist>
PLIST

echo "→ signing"
if [ -z "${SIGN_IDENTITY:-}" ]; then
  # Stable self-signed identity → Screen Recording permission survives rebuilds.
  ./scripts/setup_signing.sh
  SIGN_IDENTITY="$(security find-identity -p codesigning | awk '/"jogucap Local Signing"/ {print $2; exit}')"
fi
IDENTITY="$SIGN_IDENTITY"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "✓ built $APP (signed with: ${IDENTITY:-ad-hoc})"

if [ "${1:-}" = "install" ]; then
  pkill -x jogucap 2>/dev/null || true
  rm -rf /Applications/jogucap.app
  cp -R "$APP" /Applications/
  open /Applications/jogucap.app
  echo "✓ installed to /Applications and launched"
fi
