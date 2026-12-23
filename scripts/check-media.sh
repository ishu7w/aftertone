#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
checks=$(mktemp -d "$PWD/.build/media-checks.XXXXXX")
trap 'rm "$checks/check" 2>/dev/null || true; rmdir "$checks"' EXIT
# Report the errors of every file at once instead of stopping at the first file.
xcrun swiftc -continue-building-after-errors -warnings-as-errors -target "$(uname -m)-apple-macosx14.0" -swift-version 5 \
    -D AFTERTONE_TEST Sources/*.swift Tests/*.swift -o "$checks/check"
"$checks/check"
