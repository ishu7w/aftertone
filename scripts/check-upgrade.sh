#!/bin/bash
# Exercise first launch, in-place upgrade and recovery without the user's defaults.
set -euo pipefail
[[ $# == 2 ]] || { echo "Usage: $0 previous.zip candidate.zip" >&2; exit 2; }
old=$(realpath "$1")
new=$(realpath "$2")
cd "$(dirname "$0")/.."
mkdir -p .build
stage=$(mktemp -d "$PWD/.build/upgrade.XXXXXX")
domain="local.aftertone.test.$(uuidgen)"
trap 'defaults delete "$domain" >/dev/null 2>&1 || true; rm -r "$stage"' EXIT
app="$stage/Aftertone.app"
swiftc scripts/CheckLaunch.swift -o "$stage/check"
run_version() {
    ditto -x -k "$1" "$stage/$2"
    local source="$stage/$2/Aftertone.app"
    codesign --verify --strict --all-architectures "$source"
    local info="$source/Contents/Info.plist"
    case "$(plutil -extract CFBundleIdentifier raw "$info")" in
        io.github.ishu7w.Aftertone|local.allmac.needle-replica) ;;
        *) echo "Unexpected application identifier" >&2; exit 1 ;;
    esac
    local version
    version=$(plutil -extract CFBundleShortVersionString raw "$info")
    plutil -replace CFBundleIdentifier -string "$domain" "$info"
    codesign --force --sign - --options runtime --entitlements Resources/Entitlements.plist "$source"
    if [[ -d "$app" ]]; then mv "$app" "$stage/$2/previous.app"; fi
    mv "$source" "$app"
    "$stage/check" "$app" "$domain"
    echo "$2 $version launched and quit"
}
run_version "$old" baseline
defaults write "$domain" islandMemo -string 'Temporary upgrade check'
defaults write "$domain" lyricsOffset -float 1.5
for mode in upgrade rollback; do
    if [[ "$mode" == upgrade ]]; then run_version "$new" "$mode"; else run_version "$old" "$mode"; fi
    [[ $(defaults read "$domain" islandMemo) == 'Temporary upgrade check' ]]
    [[ $(defaults read "$domain" lyricsOffset) == 1.5 ]]
    echo "Memo and lyric offset retained"
done
