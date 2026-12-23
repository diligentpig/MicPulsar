#!/bin/bash
# Verify the local app during packaging. No disk image is needed at launch.
set -euo pipefail
cd "$(dirname "$0")"
app="${1:-build/MicPulsar.app}"
out="${2:-build}"
[ -d "$app" ]
mkdir -p "$out"
disk=$(mktemp -d "$out/image.XXXXXXXX")
ditto "$app" "$disk/MicPulsar.app"
ln -s /Applications "$disk/Applications"
cp docs/install/README.zh-CN.md docs/install/README.md "$disk/"
app="$disk/MicPulsar.app"
codesign --verify --deep --strict -R='identifier "local.micbar.djiusb"' "$app"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
file="MicPulsar-$version-arm64.dmg"
hdiutil create -volname MicPulsar -srcfolder "$disk" -format UDZO -fs HFS+ "$out/$file"
hdiutil verify "$out/$file"
(cd "$out" && shasum -a 256 "$file" > SHA256.txt && shasum -a 256 -c SHA256.txt)
