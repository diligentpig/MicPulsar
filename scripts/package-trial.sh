#!/bin/bash
# Build the developer-only executable separately. Changing a release plist
# cannot enable file diagnostics.
set -euo pipefail
cd "$(dirname "$0")/.."
bash build.sh build/trial --developer-trial
