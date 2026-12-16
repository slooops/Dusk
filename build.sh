#!/bin/bash
# Build Dusk.app — self-contained, ad-hoc signed. Needs the Xcode Command Line Tools (full Xcode for the icon).
# Bundles m1ddc (vendored in Vendor/m1ddc) as a helper, so there are no runtime dependencies.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

APP="build.noindex/Dusk.app"   # .noindex keeps this copy out of Spotlight, so only the installed one shows up
BUNDLE_ID="com.jasloop.dusk"
VERSION="1.1"
MIN_MACOS="13.0"

echo "Compiling Dusk..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -target "$(uname -m)-apple-macos${MIN_MACOS}" -o "$APP/Contents/MacOS/Dusk" Dusk.swift \
  -framework AppKit -framework CoreLocation -framework ServiceManagement

# --- m1ddc helper: built from the vendored source, so users don't need Homebrew ---
echo "Compiling m1ddc helper..."
mkdir -p "$APP/Contents/Helpers"
clang -O2 -fmodules -target "arm64-apple-macos${MIN_MACOS}" -I Vendor/m1ddc/headers \
  Vendor/m1ddc/sources/*.m -framework CoreDisplay -o "$APP/Contents/Helpers/m1ddc"
cp Vendor/m1ddc/LICENSE "$APP/Contents/Resources/m1ddc-LICENSE.txt"

# --- App icon: compile Dusk.icon (Icon Composer) — needs full Xcode, skipped otherwise ---
ICON_KEY=""
if xcrun --find actool >/dev/null 2>&1; then
  echo "Building app icon..."
  xcrun actool "$DIR/Dusk.icon" --compile "$DIR/$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target "$MIN_MACOS" --app-icon Dusk \
    --output-partial-info-plist "$(mktemp)" >/dev/null
  ICON_KEY="    <key>CFBundleIconFile</key>
    <string>Dusk</string>
    <key>CFBundleIconName</key>
    <string>Dusk</string>
"
else
  echo "Skipping app icon (full Xcode not installed)"
fi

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
${ICON_KEY}</dict>
</plist>
PLIST

echo "Signing (ad-hoc)..."
xattr -cr "$APP"
codesign --force --sign - "$APP/Contents/Helpers/m1ddc"   # nested code is signed before the app
codesign --force --sign - "$APP"
codesign --verify --strict "$APP" && echo "  signature valid"

echo ""
echo "Built $APP"
echo "To install:  rm -rf /Applications/Dusk.app && cp -R $APP /Applications/"
