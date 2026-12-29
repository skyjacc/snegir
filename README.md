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

**Snegir 2.0.** Settings follow the system appearance. Press ⌘F to find a section in Russian or English. The overview opens clipboard history and the island. Pin the island to keep it open as you work, set a hover delay or open it by clicking. The timer can add up to five minutes at a time, including while paused.

**Appearance.** Snegir starts in black and white. Choose **Same as system** to follow the macOS accent. Choose **Custom** to change any of ten elements. Click the color well or enter a three- or six-digit hex code and press Return. Clipboard filters and selected rows can have different colors. **Apply to all…** sets one color across the app. Switching modes keeps your custom palette. Reset individual colors or the full palette at any time.

**Trackpad.** Hold right ⌘ and the trackpad becomes a remote. Slide along the edges for volume and brightness and feel light taps on the way, press the buttons at the top, draw a shape to run anything you like. Let go and it is a trackpad again. You can teach it shapes of your own and give every app its own layout.

**Notch.** Point at it for music with cover art, a row for every app that plays something, your next meetings, a timer, a file shelf, notes and recent clips. Drag files to it to keep them on the shelf or send them with AirDrop at once. When a notification arrives the notch comes down a little, so you can read it without touching the mouse. Point at it to open the card, and if the app allows replies in its notifications, as Telegram does, answer right there.

**Windows.** Drag to an edge, or press ⌃⌥ with the arrows. Halves, thirds, quarters, the next display. Hold ⌃⌥ to move a window from anywhere.

**Clipboard.** Open history with ⌃⌘V. You can also press ⌘ twice when the global keyboard listener is active. Hover over a row to preview it. Search includes words in pictures. Press ⌘P to pin the selection or ⌘K to transform it. Click or press Return to paste. Without system-wide access, the selection is copied and you can paste it with ⌘V. Text up to 8 MB keeps all its spaces and line breaks. If you copy several text selections, each one starts on a new line.

Search by app, text or file path. Use ⌘[ and ⌘] to switch categories, ⇧⌘P for pinned items and ⌘Return to copy without pasting. Pause capture for 15 minutes from the bird menu or pause indefinitely in Settings. Copies made during a pause stay out of history when you resume.

A picture preview shows the state of text recognition. Copy the image immediately, choose **Read next** to move it up the queue or retry a failed attempt. Pausing history, turning off recognition or deleting the picture stops the current job. Diagnostics shows the last, average and longest recognition times separately from UI freezes.

If another app uses ⌃⌘V, open history from the Snegir menu. Once the shortcut is free, choose **Settings → Clipboard → Try again**.

**Screenshots.** With “Copy ⌘⇧3 screenshots” enabled, Snegir copies the screenshot to the clipboard and history as soon as macOS saves the file. The floating thumbnail stays available, so saving can take a few seconds. Automatic copying needs system-wide control. macOS may also ask for access to the screenshot folder. Snegir waits up to 15 seconds for each file. If you take several screenshots in a row, the newest one stays on the clipboard. If you copy something else or pause history before the file is ready, your clipboard stays untouched. The Clipboard page shows whether Snegir is waiting for a file, copied it or skipped it. For an immediate copy without a file, press ⌃⌘⇧3.

**One screenshot without global shortcuts.** When screenshot copying is on and the global listener is inactive, choose **Copy Next Screenshot (15 s)** from the bird menu and press ⌘⇧3 straight away. The Clipboard page has the same action. Snegir waits for one new screenshot in the save folder. Select a file destination in ⌘⇧5. The request ends on copy, cancellation, pause or after 15 seconds.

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

**Install from a disk image.** Quit any older copy using the bird menu. Open `Snegir.dmg` and drag Snegir to Applications. You can also double-click the bird on the mounted disk and choose **Install and Open** or **Update and Open**. Open the installed copy before granting permissions. A local signature does not include Apple notarization. Use a build you trust.

**Updates.** If Settings has no Updates page, install an update-capable build once by hand. In **Settings → Updates**, turn off the daily GitHub check or choose **Check Now**. A newer stable release must have a valid project signature. Only **Update and Restart** downloads the disk image. Snegir checks the file and the app inside, then reopens from Applications with your existing profile. A release without signed metadata needs manual installation. Published builds are available in [Releases](../../releases/latest).

**Permissions.** Review the Permissions page in Snegir. On macOS 27.3 or later, go to **Privacy & Security → System & App Protection Override** and click ⓘ by Snegir. Select specific apps where possible. A listing alone does not indicate system-wide control. Global input and automatic paste may be unavailable with limited access. On older systems use **Accessibility**. Check permissions again after changing builds.

Permissions shows separate states for double ⌘, copying after ⌘⇧3 and history via ⌃⌘V. A locally signed build may need to be selected again after an update. **Show in Finder** reveals the running copy. Return from System Settings or click **Try again**. If an old grant still appears, reopen Snegir from Applications and review the entry for that copy. Clipboard history only requires clipboard access. [Apple’s guide to Mac control](https://support.apple.com/en-us/149699).

**Build from source.** Quit the running copy first. In Terminal, run

```bash
/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/skyjacc/snegir/main/install.sh)"
```

The script downloads the code to `~/Snegir`, builds the app, puts it in Applications and opens it. If prompted, install Command Line Tools and run it again. If you maintain local changes, turn off automatic checks and rebuild your own copy with `./install.sh`.

To start it with your Mac, turn on **Open at login** in Snegir's settings.

## Make it yours

You don't have to know how to code. Install Snegir with the line above, open the `Snegir` folder in any AI coding assistant and say what you want: "make the bar wider", "add a gesture for screenshots", "remove the clipboard". The rules for it are in [AGENTS.md](AGENTS.md): it should do the work with you and build the result.

By hand it is just as short. Change something in `Sources/Snegir`, then:

```bash
./install.sh
```

[CONTRIBUTING.md](CONTRIBUTING.md) says which file does what.

## Privacy

Snegir has no accounts or analytics. Update requests go to GitHub and its release servers. GitHub receives the IP address and normal HTTP request details. Clipboard entries, notes and diagnostics stay on the Mac. Turn off daily checks for offline use. Clipboard history stays on your Mac in a folder only your user can open; it is not encrypted. Snegir skips items marked as passwords and checks for card numbers copied on their own. Pause history before copying sensitive text. Your Mac itself reads the words in copied pictures; you can switch that off. The calendar is only read, and only if you allow it. Notifications are kept in memory only.

## Good to know

Snegir uses parts of macOS that Apple does not document: raw trackpad touches, display brightness, the current track. That is why it can't be in the App Store, and why a macOS update may break something. If that happens, open Settings, Diagnostics, press **Copy Report** and [open an issue](../../issues/new/choose).

## Help out

Fixes, translations and odd ideas are welcome. Translating takes one text file and no code: see [CONTRIBUTING.md](CONTRIBUTING.md).

## Not for sale

Use it, change it, give it to friends. Selling is forbidden in any form: no paid copies, subscriptions, ads or "pro" versions, and no renamed or rewritten ones either. The licence is [PolyForm Noncommercial 1.0.0](LICENSE), and using Snegir on your work computer is fine.

AI assistants are told to help you change Snegir for yourself and to refuse to help sell it.
