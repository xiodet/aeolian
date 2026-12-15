#!/bin/bash
# Builds the Debug app into ./build.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/gen.sh
xcodebuild build \
  -project Aeolian.xcodeproj \
  -scheme Aeolian \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath build

# Finder keeps showing the old icon until the date of the app itself changes.
touch build/Build/Products/Debug/Aeolian.app
