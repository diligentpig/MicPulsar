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
# Only plain bullets from this version belong in Sparkle's HTML description.
release_notes() {
    awk -v version="$version" '
        /^## / { active = ($0 == "## " version); if (active) sections++; next }
        active && /^- / {
            sub(/^- /, "")
            gsub(/&/, "\\&amp;")
            gsub(/</, "\\&lt;")
            gsub(/>/, "\\&gt;")
            print "<li>" $0 "</li>"
            bullets++
        }
        END { if (sections != 1 || !bullets) exit 1 }
    ' "$1" || { echo "Missing or duplicate release notes for $version in $1" >&2; return 1; }
}
english=$(release_notes CHANGELOG.md)
chinese=$(release_notes CHANGELOG.zh-CN.md)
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
      <description><![CDATA[
        <h3>What’s New</h3><ul>$english</ul>
        <h3>本次更新</h3><ul>$chinese</ul>
      ]]></description>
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
