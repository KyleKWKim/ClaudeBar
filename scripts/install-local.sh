#!/bin/bash
# Build ClaudeBar from this checkout and install it as /Applications/ClaudeBar.app.
#
# Needs only the Command Line Tools (no Xcode). Signs with the identity from
# lib/identity.sh -- run scripts/create-signing-cert.sh once first so macOS
# stops asking for the keychain password after every rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/identity.sh

APP_NAME="ClaudeBar"
BUILD_DIR=".build/release"
OUT="$(mktemp -d)/$APP_NAME.app"

swift build -c release

mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BUILD_DIR/$APP_NAME" "$OUT/Contents/MacOS/"
cp Sources/ClaudeBar/Info.plist "$OUT/Contents/"
cp Sources/Resources/AppIcon.icns "$OUT/Contents/Resources/"
# ClaudeBarUI's localized strings. Without them every `Text(..., bundle: .module)`
# traps the moment the panel lays out.
ditto "$BUILD_DIR/${APP_NAME}_ClaudeBarUI.bundle" \
      "$OUT/Contents/Resources/${APP_NAME}_ClaudeBarUI.bundle"

ID=$(resolve_identity)
echo "Signing with: $ID"
codesign --force --sign "$ID" --entitlements Sources/ClaudeBar/ClaudeBar.entitlements "$OUT"
codesign --verify --deep --strict "$OUT"

pkill -x "$APP_NAME" || true
sleep 1
rm -rf "/Applications/$APP_NAME.app"
ditto "$OUT" "/Applications/$APP_NAME.app"
open -a "/Applications/$APP_NAME.app"
echo "Installed /Applications/$APP_NAME.app"
