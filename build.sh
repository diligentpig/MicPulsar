#!/bin/bash
set -eu
cd "$(dirname "$0")"
out="${1:-build}"
app="$out/MicPulsar.app"
if [[ "${2:-}" == "--developer-trial" ]]; then app="$out/MicPulsar Trial.app"; fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$out/modules" "$out/AppIcon.iconset"
cp Sources/Info.plist "$app/Contents/"
flags=()
signing=()
if [[ "${2:-}" == "--developer-trial" ]]; then
    [[ ! -d "$app/Contents/Frameworks" ]] || exit 1
    flags=(-D DEVELOPER_TRIAL)
    plist="$app/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string local.micbar.phasetwo "$plist"
    plutil -replace CFBundleDisplayName -string "MicPulsar Trial" "$plist"
    plutil -replace CFBundleName -string "MicPulsar Trial" "$plist"
elif [[ "${2:-}" == "--sparkle-preview" ]]; then
    # Keep the debug-only library validation exception out of regular builds.
    if [[ "${MIC_PULSAR_LOCAL_TRIAL:-0}" == 1 ]]; then
        echo "For the private Trial build, use scripts/package-trial.sh in its own directory." >&2
        exit 1
    fi
    sdk="$out/sparkle-sdk"
    archive="${SPARKLE_ARCHIVE:-$out/Sparkle-2.11.1.zip}"
    if [[ ! -f "$archive" ]]; then
        curl -fL --retry 2 https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip -o "$archive"
    fi
    echo "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628  $archive" | shasum -a 256 -c -
    unzip -qo "$archive" -d "$sdk"
    frameworks="$sdk/Sparkle.xcframework/macos-arm64_x86_64"
    mkdir -p "$app/Contents/Frameworks"
    ditto "$frameworks/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
    cp "$sdk/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
    flags=(-D SPARKLE_PREVIEW Sources/Updates.swift -F "$frameworks" -framework Sparkle
           -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
    signing=(--entitlements Sources/Preview.entitlements)
    plist="$app/Contents/Info.plist"
    version=$(plutil -extract CFBundleShortVersionString raw -o - "$plist")
    plutil -replace CFBundleVersion -string "$version" "$plist"
    plutil -insert SUFeedURL -string https://raw.githubusercontent.com/diligentpig/MicPulsar/main/appcast.xml "$plist"
    plutil -insert SUPublicEDKey -string 'VforXh5K57w+sbKB5/tAqxEmEEPnFy9W+oJfLQy0mgo=' "$plist"
    plutil -insert SUEnableAutomaticChecks -bool YES "$plist"
    plutil -insert SUAutomaticallyUpdate -bool NO "$plist"
    for key in SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do
        plutil -insert "$key" -bool YES "$plist"
    done
elif [[ -d "$app/Contents/Frameworks/Sparkle.framework" ]]; then
    echo "Use a separate output directory for the build without Sparkle." >&2
    exit 1
fi
clang -arch arm64 -mmacosx-version-min=14.0 -Wall -O2 -fobjc-arc -c Sources/Receiver.m -o "$out/Receiver.o"
swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$out/modules" -O -import-objc-header Sources/Receiver.h \
    Sources/Diagnostics.swift Sources/Notifications.swift Sources/Language.swift Sources/Icon.swift Sources/Art.swift \
    Sources/BatteryHistory.swift Sources/HistoryStore.swift Sources/HistorySettings.swift Tests/HistoryTest.swift \
    Sources/HistoryAnalysis.swift Sources/HistoryBackup.swift Sources/HistoryMerge.swift Sources/HistoryDetail.swift Sources/HistoryTransfer.swift \
    Sources/Panel.swift Sources/Settings.swift Sources/DeviceSettings.swift Sources/Appearance.swift Sources/MenuPanel.swift Sources/Model.swift Tests/UITest.swift Sources/main.swift \
    ${flags[@]+"${flags[@]}"} "$out/Receiver.o" -framework IOKit -framework IOUSBHost -framework CoreAudio -o "$app/Contents/MacOS/MicPulsar"
swift -module-cache-path "$out/modules" scripts/RenderIcon.swift assets/icons/MicPulsar-Color.png "$out/full.png"
for s in 16 32 128 256 512; do
    sips -z "$s" "$s" "$out/full.png" --out "$out/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    n=$((s*2))
    sips -z "$n" "$n" "$out/full.png" --out "$out/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$out/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --options runtime ${signing[@]+"${signing[@]}"} --sign - "$app"
codesign --verify --strict --deep "$app"
