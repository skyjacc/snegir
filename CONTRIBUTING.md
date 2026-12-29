# Contributing

Bug fixes, translations and new ideas are all welcome. Issues and pull requests can be in English or Russian.

## Translate

1. Copy `Languages/en.strings` to your language code, for example `Languages/de.strings`.
2. Translate the right side of every line. Keep each `%@`: a value goes there.
3. Run `python3 Tools/check_languages.py`. It finds missing lines.
4. Run `./build.sh` and pick the language in Settings, Overview.

There is no code to change, the app finds the file by itself.

## Fix or add something

```bash
swift build -c release
.build/release/Snegir --selftest   # runs in a temporary profile
./build.sh && open Snegir.app      # the real app
```

A rebuilt app may need a permissions review. On macOS 27.3 or later use **System & App Protection Override** and the info button by Snegir. On older versions check **Accessibility**. Never reset a user's permissions while installing.

Please keep in mind:

- Texts in the code are Russian and wrapped in `tr("…")`. Add the English line to `Languages/en.strings` in the same pull request.
- Idle must stay idle. Nothing should run on a timer when it isn't visible, and Settings, Diagnostics shows what a change costs.
- The event taps run on their own thread and answer in microseconds. Nothing slow goes in there.
- Only the optional update client contacts GitHub. Keep all user data offline. No analytics or third-party runtime dependencies.
- For a new feature, open an issue first so nobody works for nothing.

## Where things are

| File | What |
|---|---|
| `Pad.swift`, `PadView.swift`, `InputTap.swift`, `Gesture.swift` | Trackpad remote, overlay, input thread and shape recognition |
| `Haptic.swift` | Taps of the trackpad under the finger |
| `Notch.swift`, `NotchView.swift`, `NotchTabs.swift` | Notch interactions, layout, timer controls, shelf, AirDrop, notes and recent copies |
| `NowPlaying.swift`, `NotchPlayer.swift`, `Live.swift` | Player updates and controls, agenda view, countdown and battery |
| `Notices.swift`, `NoticeWatcher.swift` | Notification cards, history and interaction with Notification Centre |
| `Agenda.swift` | Meetings from the calendar |
| `Side.swift`, `LevelKeys.swift` | Volume and brightness bar |
| `Windows.swift` | Snapping and dragging |
| `Clipboard.swift`, `HistoryWriter.swift`, `ClipPanel.swift`, `ClipView.swift` | Clipboard storage, transforms, shortcuts and previews |
| `ScreenshotCopy.swift` | Copy a newly saved full-screen screenshot after ⌘⇧3 |
| `Reading.swift` | Cancellable local recognition, preview states and timeout retries |
| `Journal.swift`, `Health.swift` | Session timings, input availability, background recognition and UI freezes |
| `Model.swift`, `Actions.swift` | Settings and what actions do |
| `SettingsView.swift`, `Dashboard.swift`, `Sidebar.swift`, `Look.swift`, `TrackpadSettings.swift`, `ModuleSettings.swift` | Settings window, controls and module pages |
| `Palette.swift`, `AppearancePage.swift` | Monochrome, system accent, per-element colors, contrast and live previews |
| `Access.swift`, `Permissions.swift`, `AccessPage.swift` | What macOS has to allow, asking for it and repairing it |
| `Language.swift`, `Languages/` | Translations |
| `Updates.swift`, `UpdatesPage.swift`, `UpdateFeed.swift`, `UpdateTransfer.swift` | Scheduling, UI, signed metadata and bounded GitHub transfers |
| `Setup.swift`, `Installation.swift`, `UpdateDisk.swift`, `Relaunch.swift` | Setup window, bundle checks, atomic replacement and launch handoff |
| [Packaging](Packaging/RELEASE.md) | Disk image layout, project signature and release checks |
| `SelfTest.swift`, `WorkflowSelfTest.swift` | Isolated workflow tests, screenshots and measurements |

By contributing you agree that your work is released under the same terms as Snegir, [PolyForm Noncommercial 1.0.0](LICENSE): free for everyone, not for sale.
