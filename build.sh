#!/bin/zsh
# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Builds Snegir.app next to this script.
#   SNEGIR_VERSION=1.2.3  the version to write into it
#   SNEGIR_SIGN="Developer ID Application: …"  signs for other people's Macs; without it the signature is local
set -e
cd "${0:A:h}"
[[ -f AppIcon.icns ]] || { swift icon.swift .build/AppIcon.iconset && iconutil -c icns .build/AppIcon.iconset -o AppIcon.icns }
swift build -c release
app=Snegir.app
version="${SNEGIR_VERSION:-1.2.3}"
sign="${SNEGIR_SIGN:--}"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp .build/release/Snegir "$app/Contents/MacOS/"
cp AppIcon.icns "$app/Contents/Resources/"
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
  echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.personal-information.calendars</key><true/><key>com.apple.security.automation.apple-events</key><true/></dict></plist>' > "$rights"
  how+=(--entitlements "$rights")
fi
codesign $how "$app"
echo "Done: $PWD/$app ($version)"
# Each build gets a new local signature, and macOS keeps the permission tied to the old one.
[[ "$sign" == "-" ]] && echo "If it already had the Accessibility permission, clear the old entry and turn it on again:
  tccutil reset Accessibility app.snegir.mac"
exit 0
