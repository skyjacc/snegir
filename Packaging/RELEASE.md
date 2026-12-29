# Snegir releases

## Prepare a verified pair

On the release Mac, choose a new output folder. The optional last argument is a trusted copy of an older app to exercise replacement and rollback.

```sh
zsh Tools/prepare-release.sh 2.0.1 "$HOME/Downloads/Snegir-2.0.1" /path/to/older/Snegir.app
```

The script builds in a private directory, runs the self-tests, verifies the project signature, checks the installer and writes the DMG, signed metadata, preview and checksums together. It never installs the build or publishes to GitHub. If Apple signing or notarization is configured, the same environment variables as below apply. Only this Mac needs the update signing key.

## Local build

Run these commands in a clean copy on the release Mac. They produce a DMG and an optional preview without opening Finder, changing permissions or installing Snegir.

```sh
export SNEGIR_VERSION=2.0.1
python3 Tools/check_languages.py
./build.sh
Snegir.app/Contents/MacOS/Snegir --selftest
SNEGIR_PREVIEW="$PWD/Installer-preview.png" ./dmg.sh
```

With Command Line Tools 27 the build script also passes the active SDK to the Clang linker. Check `otool -l Snegir.app/Contents/MacOS/Snegir` after packaging. The `LC_BUILD_VERSION` entry should show a minimum of macOS 14 and the SDK used to build the app.

`Packaging/Installer.json` defines the window and icon geometry for both Finder and the optional preview. The disk contains two visible items. Finder renders the app and Applications icons itself. The preview illustrates their positions. The TIFF includes 1× and 2× artwork. Each volume name includes its release version. Finder’s alias contains the HFS+ file ID and the normal mount location.

## Apple signing

Creating a disk image does not require a paid certificate. For distribution with Gatekeeper verification, the account holder enrolls in the [Apple Developer Program](https://developer.apple.com/programs/enroll/) and creates a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/). Use that identity to sign the app and DMG. Developer ID Installer applies to installer packages (`.pkg`).

Set `SNEGIR_SIGN` to the exact Developer ID Application identity for both scripts. Set `SNEGIR_NOTARY` to the name of an existing `notarytool` Keychain profile for `dmg.sh`. It submits the final DMG, waits for Apple's decision, then staples and validates the ticket. See [Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Keep passwords, certificates and private keys outside the repository.

Without those settings, the scripts produce a locally signed app in an unnotarized image. Keep the same Apple team for subsequent releases. The updater refuses to replace a Developer ID build with an ad hoc build.

## Sign the final bytes

The separate update signing key is a non-exportable P-256 private key held by the release Mac’s login keychain. The label is `Snegir Update Signing v1`. The repository contains only its public key, `Packaging/UpdateKey.pub`. Do not replace it in a routine release. A new key would require a trusted migration signed by the old key or a manual install. Keep access to the release Mac and its keychain.

`zsh Tools/sign-update.sh init` verifies the existing key. It creates one only for a new project with no existing public key. The Keychain helper is retained locally so repeated releases can use the same code identity. Review any Keychain request before allowing it. CI does not have this key.

Once all signing and stapling are finished, run

```sh
zsh Tools/sign-update.sh sign
zsh Tools/check-update.sh . "$SNEGIR_VERSION"
shasum -a 256 Snegir.dmg Snegir.update.json > SHA256SUMS
```

To test replacement and rollback as well, supply an older verified `Snegir.app` as the third argument to `Tools/check-update.sh`. The check works on a disposable copy. The manifest signs the exact DMG byte count, SHA-256, version, bundle identifier and format. Never edit the image afterward. If anything changes, sign and verify again.

## GitHub

1. Use a stable tag matching the bundle version exactly, for example `v2.0.1`. The public repository is `skyjacc/snegir`.
2. Attach both `Snegir.dmg` and `Snegir.update.json` from the **same** verified build. CI builds a test image and leaves the release draft without binaries. The private signing key stays on the release Mac.
3. Verify both uploaded files against `SHA256SUMS` before making the release public and latest. A draft, prerelease, missing signature, duplicate file or nonmatching asset URL is ineligible.
4. Check from an older installed version with update support. Users on 1.2.3 or older install the first update-capable version manually. The updater checks only stable releases. Installation begins only on confirmation.

Project licensing remains [PolyForm Noncommercial 1.0.0](../LICENSE). Neither signature changes those terms.
