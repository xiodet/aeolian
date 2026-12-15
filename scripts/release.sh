#!/bin/bash
# Builds the Release app and packs it for GitHub Releases into ./build/release. Sends nothing anywhere.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/gen.sh
xcodebuild build \
  -project Aeolian.xcodeproj \
  -scheme Aeolian \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath build/release-data

app=build/release-data/Build/Products/Release/Aeolian.app
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
codesign --verify --deep --strict "$app"

mkdir -p build/release
zip="build/release/Aeolian-$version.zip"
rm -f "$zip"
# ditto keeps the signature and the app's attributes intact, unlike plain zip.
ditto -c -k --keepParent "$app" "$zip"
shasum -a 256 "$zip"
