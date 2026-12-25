#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
clang -fobjc-arc -framework Foundation -framework IOUSBHost -framework IOKit -framework CoreAudio \
    Tests/Test.m -o build/parser-tests
build/parser-tests
if [[ "${1:-}" == "--parser-only" ]]; then exit 0; fi
bin="${1:-build}/MicPulsar.app/Contents/MacOS/MicPulsar"
if [[ ! -x "$bin" ]]; then
    echo "Run bash build.sh before the UI tests." >&2
    exit 1
fi
"$bin" --test-ui
"$bin" --test-anchor
