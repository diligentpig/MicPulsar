#!/bin/bash
# Package one preview locally. Publish its assets before updating the public feed.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-build/preview/MicPulsar.app}"
tools="$(dirname "$app")/sparkle-sdk/bin"
account=MicPulsar-diligentpig
plist="$app/Contents/Info.plist"
# Fail before accessing the signing key if a local build was selected.
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$plist")" == local.micbar.djiusb ]] || exit 1
[[ "$(plutil -extract SUFeedURL raw -o - "$plist")" == https://raw.githubusercontent.com/diligentpig/MicPulsar/main/appcast.xml ]] || exit 1
[[ -d "$app/Contents/Frameworks/Sparkle.framework" ]] || exit 1
if plutil -extract MPLocalTrial raw -o - "$plist" >/dev/null 2>&1; then exit 1; fi
for key in SUEnableAutomaticChecks SURequireSignedFeed SURequireFeedBundleIdentifier SUVerifyUpdateBeforeExtraction; do
    [[ "$(plutil -extract "$key" raw -o - "$plist")" == true ]] || exit 1
done
bin="$app/Contents/MacOS/MicPulsar"
[[ -x "$bin" ]] || exit 1
if LC_ALL=C grep -aE 'localDiagnostics|lastVerifiedAutoRecovery|MicPulsar\.Diagnostics|Local diagnostics|DiagnosticSettings' "$bin" >/dev/null; then
    echo "Developer diagnostics found in the public executable." >&2
    exit 1
else
    [[ $? == 1 ]] || exit 1
fi
version=$(plutil -extract CFBundleShortVersionString raw -o - "$plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
[[ "$version" == "$(plutil -extract CFBundleVersion raw -o - "$plist")" ]] || exit 1
[[ "$("$tools/generate_keys" --account "$account" -p)" == "$(plutil -extract SUPublicEDKey raw -o - "$plist")" ]] || exit 1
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
