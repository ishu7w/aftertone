#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/.build/Aftertone.app"
flags=(-O -g)
case "${1:-}" in
    --universal) out="$PWD/.build/universal/Aftertone.app" ;;
    --debug) flags=(-Onone -g) ;;
    "") ;;
    *) echo "Usage: $0 [--universal|--debug]" >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || exit 2
plutil -lint Resources/Info.plist Resources/Entitlements.plist
mkdir -p "$(dirname "$out")"
build_dir=$(mktemp -d "$PWD/.build/compile.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT
app="$build_dir/Aftertone.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
binary="$app/Contents/MacOS/Aftertone"
mkdir "$build_dir/Aftertone.iconset"
xcrun swift scripts/AppIcon.swift "$build_dir/Aftertone.iconset"
iconutil -c icns "$build_dir/Aftertone.iconset" -o "$app/Contents/Resources/Aftertone.icns"
compile() {
    xcrun swiftc -warnings-as-errors -target "$1-apple-macosx14.0" -swift-version 5 "${flags[@]}" Sources/*.swift -o "$2"
}
if [[ ${1:-} == --universal ]]; then
    for architecture in arm64 x86_64; do
        compile "$architecture" "$build_dir/$architecture"
    done
    xcrun lipo -create "$build_dir/arm64" "$build_dir/x86_64" -output "$binary"
    mkdir "$build_dir/Symbols"
    mv "$build_dir"/{arm64,x86_64}.dSYM "$build_dir/Symbols/"
else
    compile "$(uname -m)" "$binary"
    mkdir "$build_dir/Symbols"
    mv "$binary.dSYM" "$build_dir/Symbols/"
fi
# The debug symbols live beside the app. What is left of them inside names the folders of the Mac that built it.
xcrun strip -S -no_code_signature_warning "$binary"
cp Resources/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - --options runtime --entitlements Resources/Entitlements.plist "$app"
codesign --verify --strict "$app"
# Keep previous outputs until the replacement has compiled and passed verification.
symbols="$(dirname "$out")/Symbols"
# Rotate a single generated backup for this architecture. Leave earlier, unowned folders alone.
backup="$(dirname "$out")/previous-build"
if [[ -e "$backup" ]]; then
    [[ -f "$backup/.aftertone-backup" ]] || { echo "Unexpected backup directory: $backup" >&2; exit 1; }
    mv "$backup" "$build_dir/expired-backup"
fi
mkdir "$backup"
touch "$backup/.aftertone-backup"
if [[ -e "$out" ]]; then mv "$out" "$backup/Aftertone.app"; fi
if [[ -e "$symbols" ]]; then mv "$symbols" "$backup/Symbols"; fi
mv "$app" "$out"
mv "$build_dir/Symbols" "$symbols"
printf '%s\n' "$out"
