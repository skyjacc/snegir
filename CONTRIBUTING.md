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

A rebuilt app loses its Accessibility permission. Press **Fix** in Snegir's settings, or run `tccutil reset Accessibility app.snegir.mac`, then turn it on again.

Please keep in mind:

- Texts in the code are Russian and wrapped in `tr("…")`. Add the English line to `Languages/en.strings` in the same pull request.
- Idle must stay idle. Nothing should run on a timer when it isn't visible, and Settings, Diagnostics shows what a change costs.
- The event taps run on their own thread and answer in microseconds. Nothing slow goes in there.
- No network, no analytics, no dependencies.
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
| `Clipboard.swift`, `ClipPanel.swift`, `ClipView.swift` | Clipboard storage, transforms, shortcuts and previews |
| `ScreenshotCopy.swift` | Copy a newly saved full-screen screenshot after ⌘⇧3 |
| `Reading.swift` | Words in copied pictures |
| `Journal.swift` | The developer's journal: load, times of functions, and the place of every freeze |
| `Model.swift`, `Actions.swift` | Settings and what actions do |
| `SettingsView.swift`, `TrackpadSettings.swift`, `ModuleSettings.swift` | Settings window, controls and module pages |
| `Access.swift`, `Permissions.swift`, `AccessPage.swift` | What macOS has to allow, asking for it and repairing it |
| `Language.swift`, `Languages/` | Translations |
| `SelfTest.swift` | Tests, screenshots, benchmarks |

By contributing you agree that your work is released under the same terms as Snegir, [PolyForm Noncommercial 1.0.0](LICENSE): free for everyone, not for sale.
