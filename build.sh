#!/bin/bash
# Build Dusk.app — self-contained, ad-hoc signed. Needs only the Xcode Command Line Tools.
# Runtime dependency: m1ddc (brew install m1ddc).
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

APP="Dusk.app"
BUNDLE_ID="com.jasloop.dusk"
VERSION="1.0"
MIN_MACOS="13.0"

echo "Compiling Dusk..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -target "$(uname -m)-apple-macos${MIN_MACOS}" -o "$APP/Contents/MacOS/Dusk" Dusk.swift \
  -framework AppKit -framework CoreLocation -framework ServiceManagement

echo "Writing Info.plist..."
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Dusk</string>
    <key>CFBundleDisplayName</key>
    <string>Dusk</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleExecutable</key>
    <string>Dusk</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocationUsageDescription</key>
    <string>Dusk uses your approximate location to work out today's sunrise and sunset.</string>
    <key>NSLocationWhenInUseUsageDescription</key>
    <string>Dusk uses your approximate location to work out today's sunrise and sunset.</string>
</dict>
</plist>
PLIST

echo "Signing (ad-hoc)..."
xattr -cr "$APP"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP" && echo "  signature valid"

echo ""
echo "Built $APP"
echo "To install:  cp -R $APP /Applications/"
