#!/bin/bash
# Package the standard build for repeated local acceptance tests.
set -euo pipefail
cd "$(dirname "$0")/.."
src=build/trial/MicPulsar.app
app="build/trial/MicPulsar Trial.app"
[[ -x "$src/Contents/MacOS/MicPulsar" && ! -d "$src/Contents/Frameworks" ]] || {
    echo "Run bash build.sh build/trial first (without Sparkle)." >&2
    exit 1
}
ditto "$src" "$app"
plist="$app/Contents/Info.plist"
# Retain the existing trial preferences and menu bar placement across updates.
plutil -replace CFBundleIdentifier -string local.micbar.phasetwo "$plist"
plutil -replace CFBundleDisplayName -string "MicPulsar Trial" "$plist"
plutil -replace CFBundleName -string "MicPulsar Trial" "$plist"
codesign --force --options runtime --sign - "$app"
codesign --verify --strict --deep "$app"
cmp "$src/Contents/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
