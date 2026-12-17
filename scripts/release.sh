#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw VirtualCamera/Info.plist)"
name="Snowcap-Camera-$version-arm64.zip"
mkdir -p dist build
work="$(mktemp -d "$PWD/build/release.XXXXXX")"
pkg="$work/package"
OUTPUT_DIR="$pkg" ./build-camera.sh
cp LICENSE "$pkg/LICENSE.txt"
cp docs/quick-start.txt "$pkg/Как запустить.txt"
ditto -c -k --norsrc --noextattr --noacl "$pkg" "$work/$name"
ditto -x -k "$work/$name" "$work/check"
codesign --verify --deep --strict --verbose=2 "$work/check/Шапка Камера.app"
diff -rq "$pkg" "$work/check"
test -x "$work/check/Шапка Камера.app/Contents/MacOS/SnowcapCamera"
mv "$work/$name" dist/
(cd dist && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")
echo "dist/$name"
