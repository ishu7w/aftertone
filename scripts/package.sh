#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:---local}
[[ $# -le 1 ]] || exit 2
case "$mode" in
    --local) label=local ;;
    --distribute)
        label=developer-id
        : "${DEVELOPER_ID:?Set DEVELOPER_ID to the signing certificate SHA-1 fingerprint}"
        : "${NOTARY_PROFILE:?Set NOTARY_PROFILE to the notarytool keychain profile name}"
        [[ "$DEVELOPER_ID" =~ ^[A-Fa-f0-9]{40}$ ]] || exit 2
        security find-identity -v -p codesigning | grep -i "$DEVELOPER_ID .*Developer ID Application:" >/dev/null || {
            echo "Developer ID Application certificate unavailable" >&2; exit 1;
        }
        ;;
    *) echo "Usage: $0 [--local|--distribute]" >&2; exit 2 ;;
esac
bash scripts/check-media.sh
bash scripts/build.sh --universal
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Aftertone.app"
ditto .build/universal/Aftertone.app "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
build=$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
name="Aftertone-$version-$build-universal-$label"
if [[ "$mode" == --distribute ]]; then
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" \
        --entitlements Resources/Entitlements.plist "$app"
    codesign --verify --strict "$app"
    ditto -c -k --keepParent "$app" "$stage/submission.zip"
    xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$NOTARY_PROFILE" \
        --wait --output-format json > "$stage/result.json"
    plutil -extract id raw "$stage/result.json"
    [[ "$(plutil -extract status raw "$stage/result.json")" == Accepted ]]
    xcrun stapler staple "$app"
fi
mkdir "$stage/output"
artifact="$stage/output/$name.zip"
ditto -c -k --keepParent "$app" "$artifact"
ditto -x -k "$artifact" "$stage/extracted"
verified="$stage/extracted/Aftertone.app"
binary="$verified/Contents/MacOS/Aftertone"
codesign --verify --strict --all-architectures "$verified"
# A public app must not carry the name or the folders of the person who built it.
if LC_ALL=C grep -rqaF -e "$HOME/" -e "$PWD/" "$verified"; then
    echo "The app contains folders of this Mac" >&2; exit 1
fi
for arch in arm64 x86_64; do
    xcrun lipo "$binary" -verify_arch "$arch"
    xcrun vtool -arch "$arch" -show-build "$binary" | grep -E 'minos 14\.0(\.0)?$' >/dev/null
    codesign -d --arch "$arch" -vv "$verified" 2>&1 | grep 'flags=.*runtime' >/dev/null
    uuid=$(xcrun dwarfdump --uuid "$binary" | awk -v arch="($arch)" '$3 == arch {print $2}')
    [[ -n "$uuid" ]]
    xcrun dwarfdump --uuid ".build/universal/Symbols/$arch.dSYM" | grep -F "$uuid" >/dev/null
done
if [[ "$mode" == --distribute ]]; then
    xcrun stapler validate "$verified"
    spctl --assess --type execute --verbose "$verified"
    cp "$stage/result.json" "$stage/output/notarization.json"
fi
bash scripts/disk-image.sh "$verified" "$stage/output/$name.dmg"
for file in "$name.zip" "$name.dmg"; do
    (cd "$stage/output" && shasum -a 256 "$file" > "$file.sha256" && shasum -a 256 -c "$file.sha256")
done
ditto .build/universal/Symbols "$stage/output/Symbols"
mkdir -p .build/release
dest=$(mktemp -d "$PWD/.build/release/$name.XXXXXX")
mv "$stage/output"/* "$dest/"
printf '%s\n' "$dest/$name.zip" "$dest/$name.dmg"
