<p align="center">
  <img src="docs/icon.png" width="128" alt="">
</p>
<h1 align="center">Snegir</h1>
<p align="center">
  One small Mac app instead of four subscriptions.<br>
  Trackpad remote, living notch, window snapping and clipboard history. Free and open source.
</p>
<p align="center">
  <a href="../../releases/latest"><b>Download</b></a> &nbsp; <a href="README.ru.md">Русский</a> &nbsp; <a href="CONTRIBUTING.md">Contribute</a>
</p>

<p align="center"><img src="docs/promo.gif" width="860" alt="Snegir in motion: the notch opens, a notification arrives, a circle is drawn on the trackpad, windows snap into place"></p>

## Why

Somebody wants a monthly payment for a rectangle that opens under your notch. Somebody else wants one for moving windows to the left. We thought that was funny, so here is all of it for $0.

*Snegir* is Russian for bullfinch, a small round bird that stays for the winter.

## What it does

**Trackpad.** Hold right ⌘ and the trackpad becomes a remote. Slide along the edges for volume and brightness, press the buttons at the top, draw a shape to run anything you like. Let go and it is a trackpad again. You can teach it shapes of your own and give every app its own layout.

**Notch.** Point at it for music with cover art, a timer, a file shelf, notes and recent clips. Notifications arrive as a quiet line beside the notch and open into a card when you point at them.

**Windows.** Drag to an edge, or press ⌃⌥ with the arrows. Halves, thirds, quarters, the next display. Hold ⌃⌥ to move a window from anywhere.

**Clipboard.** Press ⌘ twice. Search, pin, paste as plain text, or change on the way: format JSON, strip tracking from links, sort lines.

**Volume and brightness keys** show a slim bar at the side of the screen. Point at it and drag to set an exact percent.

<p align="center">
  <img src="docs/notch.png" width="490" alt="The open notch with music and the date">
  <img src="docs/notice.png" width="350" alt="A notification card in the notch">
</p>
<p align="center">
  <img src="docs/clips.png" width="490" alt="Clipboard history">
  <img src="docs/pad.png" width="350" alt="A circle drawn on the trackpad remote">
</p>

## Install

You need macOS 14 or newer and a Mac with Apple silicon.

1. Download the `.dmg` from [Releases](../../releases/latest) and drag Snegir to Applications.
2. Open it. The app is not notarized by Apple yet, so macOS will refuse the first time. Go to System Settings, Privacy & Security, scroll down and press **Open Anyway**. If you would rather not trust a stranger's build, [build it yourself](#build-it-yourself): it takes a minute.
3. Turn Snegir on in Privacy & Security, Accessibility. It needs this to see the trackpad key, move windows and paste for you.

To start it with your Mac, turn on **Open at login** in Snegir's settings.

After an update macOS may forget the Accessibility permission. If the trackpad stops answering, run this command, open Snegir and turn it on again:

```bash
tccutil reset Accessibility app.snegir.mac
```

## Privacy

Snegir has no account and no analytics, and it never goes online. Clipboard history stays on your Mac in a folder only your user can open; it is not encrypted. Items marked as passwords and card numbers are skipped. Notifications are kept in memory only.

## Build it yourself

Xcode is not needed, the Command Line Tools for macOS 26 are enough.

```bash
./build.sh
open Snegir.app
```

Tests: `swift build -c release && .build/release/Snegir --selftest`

## Good to know

Snegir uses parts of macOS that Apple does not document: raw trackpad touches, display brightness, the current track. That is why it can't be in the App Store, and why a macOS update may break something. If that happens, open Settings, Diagnostics, press **Copy Report** and [open an issue](../../issues/new/choose).

## Help out

Fixes, translations and odd ideas are welcome. Translating takes one text file and no code: see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[GPL-3.0](LICENSE). Use it, change it, share it. If you distribute a changed version, its source stays open too, so nobody can close it and sell it back to you by the month.
