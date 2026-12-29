#!/bin/zsh
# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
set -euo pipefail
cd "${0:A:h}/.."
source Packaging/disk.sh
umask 077
home="$HOME/Library/Application Support/Snegir Release"
tool="$home/SignUpdate"
pub=Packaging/UpdateKey.pub
case "${1:-}" in
    init|sign) ;;
    *) echo "Use zsh Tools/sign-update.sh init or zsh Tools/sign-update.sh sign" >&2; exit 2 ;;
esac
mkdir -p "$home"
# Reuse this executable so Keychain recognizes its local signature.
if [[ ! -x "$tool" || Tools/SignUpdate.swift -nt "$tool" ]]; then
    tmp=$(mktemp -d "$home/build.XXXXXXXX")
    swiftc -target arm64-apple-macosx14.0 -O Tools/SignUpdate.swift -o "$tmp/SignUpdate"
    codesign --force --sign - --options runtime "$tmp/SignUpdate"
    mv "$tmp/SignUpdate" "$tool"
    rmdir "$tmp"
fi
if [[ "$1" == init ]]; then
    "$tool" init "$pub"
    exit
fi
image="${2:-$PWD/Snegir.dmg}"
[[ "${image:t}" == Snegir.dmg && -s "$image" && -s "$pub" ]]
mount=$(mktemp -d)
snegir_mount "$image" "$mount" read
trap 'snegir_eject "$mount" && rmdir "$mount"' EXIT
app="$mount/Snegir.app"
codesign --verify --deep --strict "$app"
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" == app.snegir.mac ]]
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
[[ "$(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist")" == "$version" ]]
cmp "$pub" "$app/Contents/Resources/UpdateKey.pub"
"$tool" sign "$pub" "$version" "$image" "${image:h}/Snegir.update.json"
