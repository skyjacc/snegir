#!/bin/zsh
# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Builds Snegir.app next to this script.
#   SNEGIR_VERSION=2.0.1  the version to write into it
#   SNEGIR_SIGN="Developer ID Application: …"  signs for other people's Macs; without it the signature is local
set -e
cd "${0:A:h}"
[[ -f AppIcon.icns ]] || { swift icon.swift .build/AppIcon.iconset && iconutil -c icns .build/AppIcon.iconset -o AppIcon.icns }
jobs=()
[[ -z "$SNEGIR_BUILD_JOBS" ]] || jobs=(-j "$SNEGIR_BUILD_JOBS")
# Swift Build in CLT 27 passes -sdk during compilation but its Clang link
# driver otherwise records the deployment target as the SDK in LC_BUILD_VERSION.
sdk=$(xcrun --sdk macosx --show-sdk-version)
link=()
if (( ${sdk%%.*} >= 27 )); then
  link=(-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$(xcrun --sdk macosx --show-sdk-path)")
fi
swift build -c release "${jobs[@]}" "${link[@]}"
app=Snegir.app
version="${SNEGIR_VERSION:-2.0.1}"
[[ "$version" =~ '^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$' ]] || { echo "Expected a stable version (x.y.z)" >&2; exit 2 }
sign="${SNEGIR_SIGN:--}"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp .build/release/Snegir "$app/Contents/MacOS/"
# A newer host with older Command Line Tools may default to a future OS.
# Verify the deployment target in the actual binary, not just Info.plist.
minimum=$(otool -l "$app/Contents/MacOS/Snegir" | awk '$1 == "minos" { print $2; exit }')
[[ "$minimum" == 14.0 || "$minimum" == 14.0.0 ]] || { echo "Unexpected binary minimum macOS $minimum" >&2; exit 1 }
if (( ${sdk%%.*} >= 27 )); then
  linked=$(otool -l "$app/Contents/MacOS/Snegir" | awk '$1 == "sdk" { print $2; exit }')
  [[ "${linked%%.*}" == "${sdk%%.*}" ]] || { echo "Unexpected linked SDK $linked, expected $sdk" >&2; exit 1 }
fi
cp AppIcon.icns "$app/Contents/Resources/"
install -m 644 Packaging/UpdateKey.pub "$app/Contents/Resources/UpdateKey.pub"
cp -R Languages "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
for l in en ru; do mkdir -p "$app/Contents/Resources/$l.lproj"; done
echo '"CFBundleDisplayName" = "Snegir";
"NSDesktopFolderUsageDescription" = "Snegir reads the screenshot saved by ⌘⇧3 to copy it to the clipboard.";
"NSDocumentsFolderUsageDescription" = "Snegir reads the screenshot saved by ⌘⇧3 to copy it to the clipboard.";
"NSDownloadsFolderUsageDescription" = "Snegir reads the screenshot saved by ⌘⇧3 to copy it to the clipboard.";
"NSCalendarsFullAccessUsageDescription" = "Snegir shows your next meetings in the notch. It only reads the calendar and sends it nowhere.";
"NSAppleEventsUsageDescription" = "Snegir tells your player to pause or skip when you press its buttons in the notch.";' > "$app/Contents/Resources/en.lproj/InfoPlist.strings"
echo '"CFBundleDisplayName" = "Снегирь";
"NSDesktopFolderUsageDescription" = "Снегирь читает снимок, сохранённый по ⌘⇧3, чтобы скопировать его в буфер.";
"NSDocumentsFolderUsageDescription" = "Снегирь читает снимок, сохранённый по ⌘⇧3, чтобы скопировать его в буфер.";
"NSDownloadsFolderUsageDescription" = "Снегирь читает снимок, сохранённый по ⌘⇧3, чтобы скопировать его в буфер.";
"NSCalendarsFullAccessUsageDescription" = "Снегирь показывает ближайшие встречи в чёлке. Он только читает календарь и никуда его не отправляет.";
"NSAppleEventsUsageDescription" = "Снегирь передаёт плееру «паузу» и «дальше», когда ты нажимаешь его кнопки в чёлке.";' > "$app/Contents/Resources/ru.lproj/InfoPlist.strings"
clang -fobjc-arc -dynamiclib -O2 -arch arm64 -arch arm64e -mmacosx-version-min=14.0 -framework Foundation -framework ImageIO -framework CoreGraphics helper/Players.m -o "$app/Contents/Frameworks/Players.dylib"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.snegir.mac</string>
<key>CFBundleName</key><string>Snegir</string>
<key>CFBundleDisplayName</key><string>Snegir</string>
<key>CFBundleExecutable</key><string>Snegir</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSHasLocalizedDisplayName</key><true/>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHumanReadableCopyright</key><string>Free for noncommercial use, not for sale</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSDesktopFolderUsageDescription</key><string>Snegir reads the screenshot saved by ⌘⇧3 to copy it to the clipboard.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Snegir reads the screenshot saved by ⌘⇧3 to copy it to the clipboard.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Snegir reads the screenshot saved by ⌘⇧3 to copy it to the clipboard.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>Snegir shows your next meetings in the notch. It only reads the calendar and sends it nowhere.</string>
<key>NSAppleEventsUsageDescription</key><string>Snegir tells your player to pause or skip when you press its buttons in the notch.</string>
</dict></plist>
P
how=(--force --sign "$sign")
[[ "$sign" == "-" ]] || how+=(--options runtime --timestamp)
codesign $how "$app/Contents/Frameworks/Players.dylib"
if [[ "$sign" != "-" ]]; then
  # With Apple's hardened runtime the calendar and the players have to be named here as well.
  rights=$(mktemp)
  trap 'rm -f "$rights"' EXIT
  echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.personal-information.calendars</key><true/><key>com.apple.security.automation.apple-events</key><true/></dict></plist>' > "$rights"
  how+=(--entitlements "$rights")
fi
codesign $how "$app"
echo "Done: $PWD/$app ($version)"
codesign --verify --deep --strict --all-architectures "$app"
[[ "$sign" != "-" ]] || echo "Local signature. Review permissions in Snegir after replacing a build."
exit 0
