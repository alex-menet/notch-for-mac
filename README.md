<p align="center"><img src="docs/images/icon.png" width="128" alt="Notch for Mac icon"></p>

# Notch for Mac

**Turn the MacBook notch into a small live dashboard, and fix a few macOS annoyances along the way.**

Notch for Mac is a free, open source menu bar app written in Swift. It draws an interactive black "island" around the notch (or at the top of the screen on Macs without one) that shows what is going on: music, volume, AI work, timers… Hover it to open a panel with controls and tools. It also brings Windows-style window previews to Cmd+Tab and to the Dock, a real app uninstaller, and the reverse-scrolling feature of the former *Scroll for Mac*.

> The pictures below are illustrations of the interface.

![Live activities around the notch](docs/images/notch-activities.png)

---

## Features

### Around the notch
- 🎵 **Music & video**: artwork and an animated equalizer while something plays (Spotify, Music, YouTube, Netflix, VLC…).
- 🔊 **Volume**: the level appears in the notch when you change it. Optionally replaces the grey macOS volume box.
- ✨ **AI tracking**: while **Claude Code** is working, a timer shows how long it has been running.
- ⏱️ **Focus timer**: the Pomodoro countdown stays visible.
- 🔋 **Charging**: a short animation when you plug in the charger.

### The open panel (hover the notch)

![Open panel](docs/images/notch-panel.png)

- **Home**: now playing with previous / play-pause / next, volume slider, Claude Code tokens used today, current session length, and how long other AI tools (Claude, ChatGPT, Cursor, codex, gemini…) have been open.
- **Tools**: date, **next calendar event**, **weather**, **Pomodoro timer**, **CPU / memory usage**, **processor temperature** and **fan speed**.
- **Shelf**: drop files on the notch to keep them at hand, then drag them anywhere.

![Tools page](docs/images/notch-tools.png)

### Your own layout

In **Settings → Layout**, build the tabs of the open notch: add up to six tabs, name them, pick an icon and reorder them. Then drag items (now playing, volume, AI usage, notifications, date and time, next event, agenda, weather, Pomodoro timer, CPU / memory / temperature, quick settings, an activity chart of the last hour, battery) into the left, middle or right column of each tab, reorder them, or drag them out. A live preview shows the result.

- **Sizes**: click **S / M / L** on an item to make it smaller or bigger. A large *Next event* shows the full title, the place (room) and the time range.
- **Column widths**: drag the bars between the columns.
- **Notch height**: a slider under the columns makes the open notch taller.
- **Agenda**: shows several events with their place, grouped by day: today only (S), the next 3 days (M) or the whole week (L). Put it alone in a tab to see your whole timetable.

The Pomodoro durations can be changed right in the notch (the sliders button on the timer), with 25/5, 50/10 and 90/15 presets.

### Windows
- **Cmd+Tab with previews**: see a thumbnail of every window instead of a row of icons. Release Cmd to switch, Esc to cancel, or click a preview.
- **Dock previews**: hover an app in the Dock to see its windows (minimized ones too) and click one to bring it to the front, like on Windows.

![Cmd+Tab with window previews](docs/images/cmd-tab-switcher.png)
![Dock previews](docs/images/dock-previews.png)

### Apps & cleanup
- **Uninstall an app completely**: the app *and* its settings, caches, containers, logs, saved state… are moved to the Trash together.
- **Find leftovers**: scans your Library for files of apps you already removed. Nothing is selected for you: you choose, and everything goes to the Trash (you can still put it back).

### Statistics
A **Statistics** page in the settings shows live sensor values (processor, graphics and battery temperatures, fan speed, CPU, memory, battery) and **history charts** over 1 hour, 6 hours, 24 hours or 7 days, with average and peak values. Temperatures are the real values measured by the Mac's own sensors, not estimates.

### Scrolling
Reverse the mouse wheel (Windows style) while keeping Apple's natural scrolling on the trackpad, or reverse both. This replaces the former *Scroll for Mac* app.

### Optional: notifications in the notch
Off by default: the regular macOS banners keep working. If you turn it on, the notch shows an alert when a Dock app gets a new badge (Messages, Mail, WhatsApp, Discord…), and can show the sender and text of new iMessages/SMS.

### Everything is configurable
Every feature can be turned on or off from the **menu bar icon**, and fine-tuned in the **settings window** (General, Notch, Music, AI, Tools, Statistics, Windows, Notifications, Scrolling, Apps & Cleanup): accent color, panel width, hover delay, Pomodoro lengths, weather city, and more.

---

## Installation

Requirements: **macOS 14 (Sonoma) or later**, Apple silicon or Intel.

### 1. Install Apple's command line tools (once)

```bash
xcode-select --install
```

If you are told they are already installed, go to the next step. The full Xcode is not needed.

### 2. Build and install

```bash
git clone https://github.com/alex-menet/notch-for-mac.git
cd notch-for-mac
./install.sh
```

The script compiles the app on your Mac, signs it locally, installs it in `~/Applications` and launches it. No binary is downloaded.

### 3. Grant the permissions

| Permission | Used for | Required? |
|---|---|---|
| **Accessibility** | scrolling, volume keys, Cmd+Tab, Dock previews, Dock badges | Yes |
| **Screen & System Audio Recording** | window thumbnails (Cmd+Tab, Dock) | For thumbnails |
| **Calendars** | next event | If you use it |
| **Location** | local weather (or type a city instead) | If you use it |
| **Automation** (Spotify / Music) | now playing in basic mode | If asked |
| **Full Disk Access** | iMessage content, complete leftover scan | Optional |
| **Contacts** | contact names instead of numbers | Optional |

Open **System Settings → Privacy & Security** and turn on **Notch for Mac** where needed. The settings window shows what is missing, with a button to the right page.

### 4. (Recommended) Detect every player

Since macOS 15.4, Apple keeps "now playing" information for its own apps. Out of the box, Notch for Mac sees **Spotify and Music**. To also see **browsers, video players and every other app**, install the free and open source [media-control](https://github.com/ungive/media-control) tool with [Homebrew](https://brew.sh):

```bash
brew install media-control
```

Then click **Settings → Music → Detect again**.

### Updating

Notch for Mac checks GitHub for a new version (shortly after launch, then every 6 hours). When one is out, a banner appears in the notch and the menu bar icon shows **Update available: install now**. Click it, or **Install update** in **Settings → General**: the app first switches off its keyboard and scroll hook and quits; a separate script then downloads the new source code, builds it on your Mac and reopens the app, about a minute later. A macOS notification tells you when it starts, and if anything fails the previous version is reopened. You can also check by hand with **Check for Updates…** in the menu, or turn automatic checks off in the settings.

Updating by hand works too:

```bash
cd notch-for-mac
git pull
./install.sh
```

Permissions are kept across updates: `install.sh` creates a personal signing certificate once (it stays in your login keychain, on this Mac only) and signs every build with it. The first time, macOS may ask for your password to trust it, and whether `codesign` may use the key: click **Always Allow**.

### Coming from Scroll for Mac?

`install.sh` closes Scroll for Mac automatically (running both would cancel the reversal). Once Notch for Mac works, remove the old app for good:

```bash
pkill -x ScrollForMac; rm -rf "$HOME/Applications/Scroll for Mac.app"
osascript -e 'tell application "System Events" to delete login item "Scroll for Mac"'
```

(The `scroll-for-mac` repository was renamed `notch-for-mac`: its `uninstall.sh` now removes Notch for Mac, not the old app.) Your scrolling settings now live in **Settings → Scrolling**.

---

## Privacy

- Everything runs locally. There is no account, no analytics, no tracking.
- The only network requests are the **weather** (the coordinates of your city are sent to [open-meteo.com](https://open-meteo.com)), Spotify artwork in basic mode, and the **update check** (an anonymous request to GitHub's public API for the latest commit; can be turned off).
- Key presses are only inspected to spot Cmd+Tab; nothing is recorded.
- Claude Code usage is read from the logs it already writes on your Mac (`~/.claude`).

## Safety

Notch for Mac sees every scroll and key press before other apps (that is how reverse scrolling and Cmd+Tab work), so it is built to never get in the way:

- That hook runs on its own thread and never waits for the rest of the app. If the app's main thread stalls, every event goes straight through to macOS.
- If macOS reports the hook as too slow three times within a minute, it is switched off and a banner tells you. Resume it from the menu bar icon.
- **Control + Option + Command + Esc** pauses scrolling, Cmd+Tab and volume-key handling at any time. **Pause / Resume** is also in the menu bar icon.
- If the app quits unexpectedly twice in a row, it restarts in safe mode with those features paused.
- The Cmd+Tab panel closes by itself as soon as Cmd is no longer held.
- Updates only install an exact commit reported by GitHub, downloaded over HTTPS.
- The app cleaner only moves app bundles from the Applications folders, and items directly inside the scanned `~/Library` folders, to the Trash. Apple apps and system folders are never touched.

If the app crashes, a short report (with what was open at the time) is kept in `~/Library/Application Support/Notch for Mac/crash.log` and shown in **Settings → General**, with a button to copy it. Nothing is sent anywhere.

**If your Mac ever stops responding to the keyboard or mouse**, press Control + Option + Command + Esc. If that is not enough, quit the app from another Mac or over SSH with `pkill -x NotchForMac`, or hold the power button. Then please open an issue with the crash report (`~/Library/Logs/DiagnosticReports/NotchForMac*.ips`).

## Known limitations

- **Notifications**: macOS does not let any app read other apps' notifications. The notch relies on Dock badges, except for iMessage/SMS whose text can be read with Full Disk Access.
- **AI tracking**: AI used in a web browser (claude.ai, chatgpt.com…) cannot be measured.
- **Sensors**: some sensor names and keys are not documented by Apple; if a future macOS hides one, it is simply left out.
- **Brightness** is not shown (no public API).

---

## Project structure

| File | Role |
|---|---|
| `Sources/NotchWindow.swift` | the transparent window over the notch, mouse hovering |
| `Sources/NotchViews.swift` | the notch drawing (SwiftUI): wings, banners, open panel, tools, shelf |
| `Sources/NotchModel.swift` | notch state: collapsed, wings, banner, open |
| `Sources/NotchLayout.swift` | notch widgets, page layout and the drag-and-drop editor |
| `Sources/MediaMonitor.swift` | now playing (media-control or AppleScript) |
| `Sources/SystemMonitors.swift` | volume (CoreAudio) and battery (IOKit) |
| `Sources/AIMonitor.swift` | Claude Code tokens and running AI tools |
| `Sources/Extras.swift` | calendar, Pomodoro, CPU / memory / history, file shelf |
| `Sources/Sensors.swift` | temperature sensors and fans (HID, SMC, battery) |
| `Sources/Weather.swift` | weather (Open-Meteo) |
| `Sources/WindowCatalog.swift` | listing windows, thumbnails, focusing a window |
| `Sources/WindowSwitcher.swift` | Cmd+Tab with previews |
| `Sources/DockPreview.swift` | Dock hover previews |
| `Sources/AppCleaner.swift` | uninstaller and leftover finder |
| `Sources/NotificationMonitors.swift` | optional notifications (Dock badges, iMessage) |
| `Sources/EventTap.swift` | scrolling, volume keys and Cmd+Tab interception |
| `Sources/SettingsView.swift`, `Sources/StatisticsView.swift` | the settings window |
| `Sources/Updater.swift` | update check on GitHub and one-click update |
| `Sources/CrashReporter.swift` | local crash report and console log |
| `Sources/Settings.swift` | every setting and its default value |
| `docs/images/` | pictures used in this README |

To change something, edit the code in `Sources/` and run `./install.sh` again.

## Uninstall

```bash
./uninstall.sh
```

Removes the app, its login item, its settings, its history and its permissions.

## License

[MIT](LICENSE)
