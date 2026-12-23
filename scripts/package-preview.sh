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
cat > "$out/appcast.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>MicPulsar Preview</title>
    <sparkle:bundleIdentifier>local.micbar.djiusb</sparkle:bundleIdentifier>
    <item>
      <title>MicPulsar $version</title>
      <sparkle:version>$version</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/diligentpig/MicPulsar/releases/download/v$version/$file" sparkle:edSignature="$signature" length="$length" type="application/octet-stream"/>
    </item>
  </channel>
</rss>
EOF
"$tools/sign_update" --account "$account" "$out/appcast.xml"
"$tools/sign_update" --account "$account" --verify "$out/appcast.xml"
(cd "$out" && shasum -a 256 "$file" >> SHA256.txt && shasum -a 256 -c SHA256.txt)
