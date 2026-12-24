#!/bin/zsh
# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Packs Snegir.app into Snegir.dmg with a shortcut to Applications. Run build.sh first.
#   SNEGIR_NOTARY=profile  also sends it to Apple; the profile comes from `xcrun notarytool store-credentials`
set -e
cd "${0:A:h}"
[[ -d Snegir.app ]] || { echo "Run ./build.sh first"; exit 1 }
codesign --verify --deep --strict Snegir.app
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp -R Snegir.app "$stage/"
ln -s /Applications "$stage/Applications"
rm -f Snegir.dmg
hdiutil create -quiet -volname Snegir -srcfolder "$stage" -format UDZO Snegir.dmg
if [[ -n "$SNEGIR_NOTARY" ]]; then
  xcrun notarytool submit Snegir.dmg --keychain-profile "$SNEGIR_NOTARY" --wait
  xcrun stapler staple Snegir.dmg
fi
echo "Done: $PWD/Snegir.dmg"
