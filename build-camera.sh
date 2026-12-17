#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="${OUTPUT_DIR:-$PWD}/Шапка Камера.app"
bundle="$app/Contents"
mkdir -p "$bundle/Resources" "$bundle/MacOS"
cp VirtualCamera/Info.plist "$bundle/"
cp AppIcon.icns Art/Hat-*.png Art/Tile-*.png "$bundle/Resources/"
plutil -lint "$bundle/Info.plist" VirtualCamera/Camera.entitlements
xcrun swiftc -module-cache-path "${TMPDIR:-/tmp}/snowcap-swift-cache" -target arm64-apple-macosx14.0 -swift-version 5 -O Sources/Tracker.swift Sources/Header.swift Sources/HatStyle.swift VirtualCamera/Host/*.swift -o "$bundle/MacOS/SnowcapCamera"
codesign --force --sign - --entitlements VirtualCamera/Camera.entitlements --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
echo "$app"
