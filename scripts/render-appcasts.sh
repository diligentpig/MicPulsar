#!/bin/bash
# Render unsigned feeds from the same version, archive and signature.
# package-preview.sh signs each finished file before publication.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$1
version=$2
signature=$3
length=$4
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$length" =~ ^[0-9]+$ ]]
file="MicPulsar-$version-arm64.zip"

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

# The original feed remains usable by clients that lack an in-app selector.
en="<description xml:lang=\"en\"><![CDATA[<h3>What’s New</h3><ul>$english</ul>]]></description>"
zh="<description xml:lang=\"zh\"><![CDATA[<h3>本次更新</h3><ul>$chinese</ul>]]></description>"
write_feed() {
    cat > "$out/$1" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>MicPulsar Preview</title>
    <sparkle:bundleIdentifier>local.micbar.djiusb</sparkle:bundleIdentifier>
    <item>
      <title>MicPulsar $version</title>
      $2
      <sparkle:version>$version</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/diligentpig/MicPulsar/releases/download/v$version/$file" sparkle:edSignature="$signature" length="$length" type="application/octet-stream"/>
    </item>
  </channel>
</rss>
EOF
}
write_feed appcast.xml "$en
      $zh"
write_feed appcast.en.xml "$en"
write_feed appcast.zh.xml "$zh"
