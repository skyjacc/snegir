#!/bin/zsh
# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# zsh Tools/prepare-release.sh 2.0.1 /path/to/new-folder [older/Snegir.app]
set -euo pipefail
(( $# == 2 || $# == 3 )) || { echo "Expected a version, a new output folder and optionally an older Snegir.app" >&2; exit 2 }
version="$1"
[[ "$version" =~ '^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$' ]] || { echo "Expected a stable version (x.y.z)" >&2; exit 2 }
owner="${0:A:h:h}"
out="${2:a}"
[[ ! -e "$out" && ! -L "$out" && -d "${out:h}" ]] || { echo "Choose a new folder in an existing directory." >&2; exit 2 }
older=()
if (( $# == 3 )); then
    [[ -d "$3/Contents" ]] || { echo "Expected an older Snegir.app" >&2; exit 2 }
    older+=("${3:A}")
fi

# Never overwrite the app in the checkout, the running app or a prior release.
work=$(mktemp -d)
trap 'echo "Release preparation stopped. Working files remain at $work" >&2' EXIT
build="$work/source"
result="$work/release"
mkdir "$build" "$result"
cd "$owner"
cp -R Package.swift Sources Languages Tools Packaging helper LICENSE AppIcon.icns icon.swift build.sh dmg.sh "$build/"
(
    cd "$build"
    python3 Tools/check_languages.py
    SNEGIR_VERSION="$version" ./build.sh
    SNEGIR_HOME="$work/test-home" Snegir.app/Contents/MacOS/Snegir --selftest
    SNEGIR_PREVIEW="$result/Installer-preview.png" ./dmg.sh
    mv Snegir.dmg "$result/"
)
# Sign only the final compressed and, when configured, stapled disk image.
zsh Tools/sign-update.sh sign "$result/Snegir.dmg"
zsh "$build/Tools/check-update.sh" "$result" "$version"
if (( ${#older} )); then zsh "$build/Tools/check-update.sh" "$result" "$version" "$older[1]"; fi
(
    cd "$result"
    shasum -a 256 Snegir.dmg Snegir.update.json > SHA256SUMS
)
mkdir "$out"
cp "$result"/{Snegir.dmg,Snegir.update.json,Installer-preview.png,SHA256SUMS} "$out/"
(cd "$out" && shasum -a 256 -c SHA256SUMS)
trap - EXIT
rm -rf "$work"
echo "Verified Snegir $version in $out. Nothing was published."
