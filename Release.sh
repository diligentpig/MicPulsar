#!/bin/bash
# Developer ID build without the preview updater. No upload without the --submit flag.
set -euo pipefail
cd "$(dirname "$0")"
if [[ "${1:-}" != "--submit" || $# != 1 ]]; then
    echo 'Usage: set MICPULSAR_SIGN_ID and MICPULSAR_NOTARY_PROFILE, then bash Release.sh --submit'
    echo 'This will send the signed MicPulsar DMG to Apple for notarization.'
    exit 2
fi
: "${MICPULSAR_SIGN_ID:?Set a valid Developer ID Application certificate identity}"
: "${MICPULSAR_NOTARY_PROFILE:?Set a notarytool keychain profile}"
[[ "$MICPULSAR_SIGN_ID" == "Developer ID Application: "* ]] || { echo 'A Developer ID Application identity is required.' >&2; exit 1; }
security find-identity -v -p codesigning | grep -F "\"$MICPULSAR_SIGN_ID\"" >/dev/null || { echo "Missing valid signing identity"; exit 1; }
out=$(mktemp -d "$PWD/release-XXXXXXXX")
echo "Working directory: $out"
bash build.sh "$out/build"
mkdir "$out/image"
app="$out/image/MicPulsar.app"
ditto "$out/build/MicPulsar.app" "$app"
# Local troubleshooting steps are only for the preview build.
# The notarized image only needs the actual install steps.
for doc in README.md README.zh-CN.md; do
    awk 'NR<=4 {print;next} /^## / {n++} n==1 {print}' "docs/install/$doc" > "$out/image/$doc"
done
ln -s /Applications "$out/image/Applications"
codesign --force --options runtime --timestamp --sign "$MICPULSAR_SIGN_ID" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
dmg="$out/MicPulsar-$version-arm64.dmg"
hdiutil create -volname MicPulsar -srcfolder "$out/image" -format UDZO -fs HFS+ "$dmg"
codesign --force --timestamp --sign "$MICPULSAR_SIGN_ID" "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$MICPULSAR_NOTARY_PROFILE" --wait --output-format json > "$out/notary.json"
cat "$out/notary.json"
[[ "$(plutil -extract status raw -o - "$out/notary.json")" == "Accepted" ]] || { echo 'Not accepted. Check the submission log with notarytool log.' >&2; exit 1; }
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature -vv "$dmg"
shasum -a 256 "$dmg"
echo "Verify on a clean Mac before distributing: $dmg"
