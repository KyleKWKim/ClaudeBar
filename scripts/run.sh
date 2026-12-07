#!/bin/bash
# Build a debug binary, sign it, and run it in the foreground.
# Debug builds compile the SwiftUI #Previews, which need Xcode (not just the
# Command Line Tools). They use their own keychain service (com.claudebar.dev),
# so sign in again here; the installed app's accounts are never touched.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/identity.sh

APP_NAME="ClaudeBar"
swift build
codesign --force --sign "$(resolve_identity)" \
    --entitlements Sources/ClaudeBar/ClaudeBar.entitlements ".build/debug/$APP_NAME"
".build/debug/$APP_NAME"
