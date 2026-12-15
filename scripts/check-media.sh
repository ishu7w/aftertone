#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
checks=$(mktemp -d "$PWD/.build/media-checks.XXXXXX")
trap 'rm "$checks/check" 2>/dev/null || true; rmdir "$checks"' EXIT
xcrun swiftc -warnings-as-errors -target "$(uname -m)-apple-macosx14.0" -swift-version 5 \
    Sources/Media.swift Sources/MediaBrowser.swift Sources/MediaLyrics.swift \
    Sources/SystemSpotifyEqualizer.swift Tests/*.swift -o "$checks/check"
"$checks/check"
