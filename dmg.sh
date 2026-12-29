#!/bin/zsh
# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Run build.sh first. Optionally pass SNEGIR_SIGN and SNEGIR_NOTARY.
set -euo pipefail
cd "${0:A:h}"
source Packaging/disk.sh
[[ -d Snegir.app ]] || { echo "Run ./build.sh first" >&2; exit 1 }
sign="${SNEGIR_SIGN:--}"
profile="${SNEGIR_NOTARY:-}"
if [[ -n "$profile" && "$sign" == "-" ]]; then
    echo "SNEGIR_NOTARY needs a Developer ID Application identity in SNEGIR_SIGN." >&2
    exit 1
fi
codesign --verify --deep --strict --all-architectures Snegir.app
if [[ "$sign" != "-" ]]; then
    codesign --verify --strict -R='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' Snegir.app
fi
version=$(plutil -extract CFBundleShortVersionString raw -o - Snegir.app/Contents/Info.plist)
stage=$(mktemp -d "$PWD/.snegir-pack.XXXXXXXX")
volume="$stage/volume"
mounted=0
cleanup() {
    if (( mounted )); then
        snegir_eject "$volume" || { echo "Disk still mounted at $volume" >&2; return 1 }
    fi
    rm -rf "$stage"
}
trap cleanup EXIT

clang -Wno-deprecated-declarations -framework CoreServices Packaging/Alias.c -o "$stage/alias"
preview=()
[[ -z "${SNEGIR_PREVIEW:-}" ]] || preview+=("$SNEGIR_PREVIEW")
swift Packaging/Artwork.swift "$stage/Install.tiff" "${preview[@]}"

mkdir "$volume"
# Keep the HFS+ file ID used by Finder to resolve the background on other
# mount paths. diskutil image create blank cannot create this filesystem.
hdiutil create -quiet -size 64m -layout SPUD -fs HFS+ -volname "Snegir $version" "$stage/source.dmg"
snegir_mount "$stage/source.dmg" "$volume" write
mounted=1
ditto Snegir.app "$volume/Snegir.app"
ln -s /Applications "$volume/Applications"
mkdir "$volume/.background"
cp "$stage/Install.tiff" "$volume/.background/"
cp AppIcon.icns "$volume/.VolumeIcon.icns"
SetFile -a C "$volume"
"$stage/alias" "$volume/.background/Install.tiff" | python3 Packaging/layout.py "$volume" "Snegir $version"
codesign --verify --deep --strict "$volume/Snegir.app"
snegir_eject "$volume"
mounted=0
snegir_compress "$stage/source.dmg" "$stage/Snegir.dmg"
if [[ "$sign" != "-" ]]; then
    codesign --timestamp --sign "$sign" "$stage/Snegir.dmg"
    codesign --verify --strict "$stage/Snegir.dmg"
fi
if [[ -n "$profile" ]]; then
    xcrun notarytool submit "$stage/Snegir.dmg" --keychain-profile "$profile" --wait
    xcrun stapler staple "$stage/Snegir.dmg"
    xcrun stapler validate "$stage/Snegir.dmg"
fi
hdiutil verify -quiet "$stage/Snegir.dmg"
mv -f "$stage/Snegir.dmg" Snegir.dmg
echo "Done: $PWD/Snegir.dmg ($version)"
