#!/bin/bash
# Regenerates docs/screenshot-{light,dark}.png: renders the real panel with demo
# data (no account needed, nothing read from the Keychain), then composites it
# into a macOS menu bar scene.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
renders=$(mktemp -d)
trap 'rm -rf "$renders"' EXIT

CLAUDEBAR_RENDER="$renders" .build/release/ClaudeBar
mkdir -p docs
swift scripts/make-screenshots.swift "$renders" docs
