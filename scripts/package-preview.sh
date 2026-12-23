#!/bin/bash
# Package one preview locally. Publish its assets before updating the public feed.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-build/preview/MicPulsar.app}"
tools=build/preview/sparkle-sdk/bin
account=MicPulsar-diligentpig
plist="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "$version" == "$(plutil -extract CFBundleVersion raw -o - "$plist")" ]]
[[ "$("$tools/generate_keys" --account "$account" -p)" == "$(plutil -extract SUPublicEDKey raw -o - "$plist")" ]]
out="build/dist-$version"
mkdir "$out"
bash PackageLocal.sh "$app" "$out"
file="MicPulsar-$version-arm64.zip"
ditto -c -k --keepParent --norsrc "$app" "$out/$file"
signature=$("$tools/sign_update" --account "$account" -p "$out/$file")
"$tools/sign_update" --account "$account" --verify "$out/$file" "$signature"
length=$(stat -f %z "$out/$file")
bash scripts/render-appcasts.sh "$out" "$version" "$signature" "$length"
for feed in appcast.xml appcast.en.xml appcast.zh.xml; do
    "$tools/sign_update" --account "$account" "$out/$feed"
    "$tools/sign_update" --account "$account" --verify "$out/$feed"
done
(cd "$out" && shasum -a 256 "$file" >> SHA256.txt && shasum -a 256 -c SHA256.txt)
