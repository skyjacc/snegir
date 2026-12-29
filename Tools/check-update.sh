#!/bin/zsh
# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# zsh Tools/check-update.sh <release folder> <version> [older Snegir.app]
set -euo pipefail
(( $# == 2 || $# == 3 )) || { echo "Expected a folder, x.y.z and optionally an older Snegir.app" >&2; exit 2 }
repo="${0:A:h:h}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -target arm64-apple-macosx14.0 "$repo"/Sources/Snegir/{UpdateFeed,UpdateTransfer,UpdateDisk,Installation}.swift "$repo/Tools/VerifyUpdate.swift" -o "$tmp/check"
"$tmp/check" "$1" "$2" "$repo/Packaging/UpdateKey.pub" "${@:3}"
