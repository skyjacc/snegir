#!/bin/zsh
# Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Builds Snegir on this Mac, puts it into Applications and opens it. Run it again to update.
#   /bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/skyjacc/snegir/main/install.sh)"
#   SNEGIR_SOURCE=~/Snegir   where the code goes
#   SNEGIR_APPS=/Applications  where the app goes
set -e
say() { print -P "%B$1%b" }
stop() { print -u2 "$1"; exit 1 }

[[ "$(uname -m)" == arm64 ]] || stop "Snegir needs a Mac with Apple silicon."
(( $(sw_vers -productVersion | cut -d. -f1) >= 14 )) || stop "Snegir needs macOS 14 or newer."
if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install 2>/dev/null || true
  stop "macOS is offering to install Apple's Command Line Tools. Agree, wait until it is done, then run this again."
fi
sdk=$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || echo 0)
(( ${sdk%%.*} >= 26 )) || stop "The Command Line Tools here are too old (SDK $sdk, needed 26).
Update them in System Settings, General, Software Update, or take the ready .dmg:
https://github.com/skyjacc/snegir/releases/latest"

# Started from a folder with the code: build that code. Otherwise fetch it.
if [[ -f "$0" && -f "${0:A:h}/Package.swift" ]]; then
  src="${0:A:h}"
else
  src="${SNEGIR_SOURCE:-$HOME/Snegir}"
  if [[ -d "$src/.git" ]]; then
    say "Updating the code in $src"
    git -C "$src" pull --quiet --ff-only || print "Could not update, you may have changes of your own. Building the code as it is."
  else
    [[ ! -e "$src" ]] || stop "$src already exists and is something else. Choose another place with SNEGIR_SOURCE=…"
    say "Downloading the code to $src"
    git clone --quiet --depth 1 https://github.com/skyjacc/snegir.git "$src"
  fi
fi

say "Building. The first time takes a few minutes."
log=$(mktemp)
trap 'rm -f "$log"' EXIT
"$src/build.sh" >"$log" 2>&1 || { tail -30 "$log"; stop "The build failed. Please send the lines above: https://github.com/skyjacc/snegir/issues" }

apps="${SNEGIR_APPS:-/Applications}"
[[ -w "$apps" ]] || { apps="$HOME/Applications"; mkdir -p "$apps" }
app="$apps/Snegir.app"
[[ ! -e "$app" || "$(defaults read "$app/Contents/Info" CFBundleIdentifier 2>/dev/null)" == app.snegir.mac ]] || stop "$app is a different app, not touching it."
[[ ! -L "$app" ]] || stop "A symbolic link already occupies $app. Choose another folder."
if pgrep -xq Snegir; then
  stop "Quit Snegir from its bird menu and run this again. Your running copy has not been changed."
fi
# Verify the new copy before moving the previous one. Permissions belong to
# the user, including per-app access on macOS 27.3.
stage=$(mktemp -d "$apps/.Snegir-setup.XXXXXXXX")
ditto "$src/Snegir.app" "$stage/Snegir.app"
codesign --verify --deep --strict "$stage/Snegir.app"
if [[ -e "$app" ]]; then mv "$app" "$stage/previous.app"; fi
if ! mv "$stage/Snegir.app" "$app"; then
  if [[ ! -e "$app" && -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$app"; fi
  stop "Installation failed. Check $stage and $apps in Finder."
fi
if ! open "$app"; then
  mv "$app" "$stage/Snegir.app"
  [[ ! -e "$stage/previous.app" ]] || mv "$stage/previous.app" "$app"
  stop "macOS could not open Snegir. Check $stage and $apps in Finder."
fi
rm -rf "$stage"
say "Done: $app"
print "Review app control in Snegir's Permissions page. For updates use Settings → Updates."
