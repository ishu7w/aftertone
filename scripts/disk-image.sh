#!/bin/bash
# Packs the app into a disk image with a shortcut to Applications beside it.
set -euo pipefail
[[ $# == 2 && -d "$1" && "$2" == *.dmg ]] || { echo "Usage: $0 Aftertone.app new.dmg" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/aftertone-image.XXXXXX")
mounted=
close() {
    [[ -n "$mounted" ]] || return 0
    # The system may still be looking at a new disk. Give it a moment.
    for _ in 1 2 3 4 5; do
        if hdiutil detach -quiet "$work/disk"; then mounted=; return 0; fi
        sleep 1
    done
    hdiutil detach -quiet -force "$work/disk" && mounted=
}
trap 'close; [[ -n "$mounted" ]] || rm -rf "$work"' EXIT
mkdir "$work/contents" "$work/disk"
ditto "$1" "$work/contents/Aftertone.app"
ln -s /Applications "$work/contents/Applications"
cp "$1/Contents/Resources/Aftertone.icns" "$work/contents/.VolumeIcon.icns"
python3 "$here/disk-image-layout.py" "$work/contents/.DS_Store"
hdiutil create -quiet -srcfolder "$work/contents" -volname Aftertone -fs HFS+ -format UDRW "$work/draft.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$work/disk" "$work/draft.dmg"
mounted=yes
# Tells Finder that the disk has a picture of its own. It can only be set on the disk itself.
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$work/disk"
rm -rf "$work/disk/.fseventsd" "$work/disk/.Trashes"
close
hdiutil convert -quiet "$work/draft.dmg" -format ULFO -o "$work/finished.dmg"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$work/disk" "$work/finished.dmg"
mounted=yes
codesign --verify --strict --all-architectures "$work/disk/Aftertone.app"
[[ $(readlink "$work/disk/Applications") == /Applications ]]
close
mv "$work/finished.dmg" "$2"
