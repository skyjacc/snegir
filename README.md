<p align="center">
  <img src="docs/icon.png" width="128" alt="">
</p>
<h1 align="center">Snegir</h1>
<p align="center">
  One small Mac app instead of four subscriptions.<br>
  Trackpad remote, living notch, window snapping and clipboard history. Free, yours to change, not for sale.
</p>
<p align="center">
  <a href="#install"><b>Install</b></a> &nbsp; <a href="README.ru.md">Русский</a> &nbsp; <a href="CONTRIBUTING.md">Contribute</a>
</p>

<p align="center"><img src="docs/promo.gif" width="860" alt="Snegir in motion: a message is read and answered in the notch, one of two players is paused, a file goes to AirDrop, a circle is drawn on the trackpad, windows snap into place, a long copied text opens at once"></p>

## Why

Somebody wants a monthly payment for a rectangle that opens under your notch. Somebody else wants one for moving windows to the left. We thought that was funny, so here is all of it for $0.

*Snegir* is Russian for bullfinch, a small round bird that stays for the winter.

## What it does

**Trackpad.** Hold right ⌘ and the trackpad becomes a remote. Slide along the edges for volume and brightness and feel light taps on the way, press the buttons at the top, draw a shape to run anything you like. Let go and it is a trackpad again. You can teach it shapes of your own and give every app its own layout.

**Notch.** Point at it for music with cover art, a row for every app that plays something, your next meetings, a timer, a file shelf, notes and recent clips. Drag files to it to keep them on the shelf or send them with AirDrop at once. When a notification arrives the notch comes down a little, so you can read it without touching the mouse. Point at it to open the card, and if the app allows replies in its notifications, as Telegram does, answer right there.

**Windows.** Drag to an edge, or press ⌃⌥ with the arrows. Halves, thirds, quarters, the next display. Hold ⌃⌥ to move a window from anywhere.

**Clipboard.** Press ⌘ twice or use ⌃⌘V. Hover over a row to preview it. Search includes words in pictures. Press ⌘P to pin the selection or ⌘K to transform it. Click or press Return to paste. Without Accessibility, the selection is copied and you can paste it with ⌘V. Text up to 8 MB keeps all its spaces and line breaks. If you copy several text selections, each one starts on a new line.

If another app uses ⌃⌘V, open history from the Snegir menu. Once the shortcut is free, choose **Settings → Clipboard → Try again**.

**Screenshots.** With “Copy ⌘⇧3 screenshots” enabled, Snegir copies the screenshot to the clipboard and history as soon as macOS saves the file. The floating thumbnail stays available, so saving can take a few seconds. This needs Accessibility and macOS may ask for access to the screenshot folder. Snegir waits up to 15 seconds for each file. If you take several screenshots in a row, the newest one stays on the clipboard. If you copy something else or pause history before the file is ready, your clipboard stays untouched. For an immediate copy without a file, press ⌃⌘⇧3.

**Volume and brightness keys** show a slim bar at the side of the screen. Point at it and drag to set an exact percent.

<p align="center">
  <img src="docs/notch.png" width="57%" alt="The open notch with two players, the date and the next meetings">
  <img src="docs/notice.png" width="41%" alt="A message being answered in the notch">
</p>
<p align="center">
  <img src="docs/clips.png" width="57%" alt="Clipboard history">
  <img src="docs/pad.png" width="41%" alt="A circle drawn on the trackpad remote">
</p>

## Install

You need macOS 14 or newer and a Mac with Apple silicon.

**The easy way: your Mac builds it.** Open Terminal, paste this line and press Return:

```bash
/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/skyjacc/snegir/main/install.sh)"
```

It downloads the code to the `Snegir` folder in your home folder, builds the app, puts it into Applications and opens it. If macOS offers to install the Command Line Tools, agree, wait, and paste the line again. Xcode is not needed.

Then turn Snegir on in System Settings, Privacy & Security, Accessibility. It needs this to see the trackpad key, move windows and paste for you. The **Permissions** page in Snegir's settings shows everything macOS can allow, and what each one is for.

To update, paste the same line again and turn the permission on once more: macOS ties it to one build. If you update from the `.dmg`, the switch still looks on but does nothing. Snegir notices that and offers a **Fix** button.

**Without Terminal.** Download the `.dmg` from [Releases](../../releases/latest) and drag Snegir to Applications. The app is not notarized by Apple, so macOS refuses the first time: go to System Settings, Privacy & Security, scroll down and press **Open Anyway**.

To start it with your Mac, turn on **Open at login** in Snegir's settings.

## Make it yours

You don't have to know how to code. Install Snegir with the line above, open the `Snegir` folder in any AI coding assistant and say what you want: "make the bar wider", "add a gesture for screenshots", "remove the clipboard". The rules for it are in [AGENTS.md](AGENTS.md): it should do the work with you and build the result.

By hand it is just as short. Change something in `Sources/Snegir`, then:

```bash
./install.sh
```

[CONTRIBUTING.md](CONTRIBUTING.md) says which file does what.

## Privacy

Snegir has no account and no analytics, and it never goes online. Clipboard history stays on your Mac in a folder only your user can open; it is not encrypted. Snegir skips items marked as passwords and checks for card numbers copied on their own. Pause history before copying sensitive text. Your Mac itself reads the words in copied pictures; you can switch that off. The calendar is only read, and only if you allow it. Notifications are kept in memory only.

## Good to know

Snegir uses parts of macOS that Apple does not document: raw trackpad touches, display brightness, the current track. That is why it can't be in the App Store, and why a macOS update may break something. If that happens, open Settings, Diagnostics, press **Copy Report** and [open an issue](../../issues/new/choose).

## Help out

Fixes, translations and odd ideas are welcome. Translating takes one text file and no code: see [CONTRIBUTING.md](CONTRIBUTING.md).

## Not for sale

Use it, change it, give it to friends. Selling is forbidden in any form: no paid copies, subscriptions, ads or "pro" versions, and no renamed or rewritten ones either. The licence is [PolyForm Noncommercial 1.0.0](LICENSE), and using Snegir on your work computer is fine.

AI assistants are told to help you change Snegir for yourself and to refuse to help sell it.
