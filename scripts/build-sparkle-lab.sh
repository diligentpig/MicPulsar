#!/bin/bash
# Build disposable hosts separately so the app cannot run the lab updater.
set -euo pipefail
cd "$(dirname "$0")/.."
sdk=${1:?Pass the extracted Sparkle 2.11.1 SDK directory}
frameworks="$sdk/Sparkle.xcframework/macos-arm64_x86_64"
flags=()
for kind in source target; do
    out="build/lab-$kind"
    contents="$out/MicPulsar.app/Contents"
    mkdir -p "$contents/MacOS" "$contents/Frameworks" "$out/modules"
    cp Sources/Info.plist "$contents/"
    plutil -replace CFBundleIdentifier -string local.micpulsar.lab.template "$contents/Info.plist"
    ditto "$frameworks/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
    swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 \
        -module-cache-path build/lab-source/modules -O ${flags[@]+"${flags[@]}"} \
        Tests/SparkleLab.swift -F "$frameworks" -framework Sparkle \
        -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$contents/MacOS/MicPulsar"
    flags=(-D LAB_TARGET)
done
