#!/bin/bash
# Build Dusk.zip for download: Developer ID signed, notarized and stapled. Apple Silicon only, like m1ddc.
# Needs a Developer ID Application certificate, plus a notarytool login saved once with:
#   xcrun notarytool store-credentials slooops-notary --apple-id <apple id> --team-id B928V37KFD
set -euo pipefail

cd "$(dirname "$0")"
./build.sh

APP="build.noindex/Dusk.app"
ZIP="build.noindex/Dusk.zip"
IDENTITY="Developer ID Application: Jacob Sloop (B928V37KFD)"

# The hardened runtime (required for notarization) blocks location access without the entitlement.
echo "Signing (Developer ID)..."
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP/Contents/Helpers/m1ddc"
codesign --force --options runtime --timestamp --entitlements Dusk.entitlements --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"

echo "Notarizing..."
TMP="$(mktemp -d)"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$TMP/upload.zip"
xcrun notarytool submit "$TMP/upload.zip" --keychain-profile slooops-notary --wait
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"

ditto -c -k --keepParent "$APP" "$ZIP"
echo "Built $ZIP"
