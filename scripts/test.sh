#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 ]]; then
    echo "Usage: $0 [path/to/astronaut.png]" >&2
    exit 64
fi
mkdir -p build/tests
flags=(-swift-version 5 -target arm64-apple-macosx14.0 -O -module-cache-path "$PWD/build/modules")
for name in classic frost elf nordic stars ushanka; do
    for prefix in Hat Tile; do
        file="Art/$prefix-$name.png"
        test -s "$file"
        dims="$(sips -g pixelWidth -g pixelHeight -g hasAlpha "$file")"
        if [[ "$prefix" == "Hat" ]]; then width=1500; height=1440; else width=600; height=460; fi
        grep -q "pixelWidth: $width$" <<<"$dims"
        grep -q "pixelHeight: $height$" <<<"$dims"
        grep -q "hasAlpha: yes" <<<"$dims"
    done
done
echo "PASS six hats and thumbnails"
xcrun swiftc "${flags[@]}" VirtualCamera/Host/{JingleBells,MusicMix}.swift VirtualCamera/Tests/AudioMix.swift -o build/tests/audio-mix
build/tests/audio-mix
xcrun swiftc "${flags[@]}" VirtualCamera/Tests/Discovery.swift -o build/tests/discovery
xcrun swiftc "${flags[@]}" VirtualCamera/Host/Sink.swift VirtualCamera/Tests/Probe.swift -o build/tests/probe
xcrun swiftc "${flags[@]}" Sources/{Tracker,HatStyle}.swift VirtualCamera/Host/{Composer,Snowfall,FaceTracking}.swift VirtualCamera/Tests/Render.swift -o build/tests/render
echo "PASS test tools built (no camera accessed)"
if [[ $# -eq 1 ]]; then
    build/tests/render "$1"
else
    echo "Skipped Vision render test. Pass astronaut.png to enable it."
fi
