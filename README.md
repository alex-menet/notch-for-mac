# Scroll for Mac ⇅

**Scroll for Mac** is a tiny menu bar app that **makes your mouse wheel scroll the Windows way**, while letting you keep (or not) Apple's "natural" scrolling on the trackpad.

- About 200 lines of readable, commented Swift in `Sources/`
- Built **on your own Mac** from source: no binary to download
- No network access, no data stored. The app only sees scroll events, not your keyboard or clicks
- Starts automatically when you log in

---

## Installation (2 minutes)

### 1. Install Apple's build tools (one time only)

Open **Terminal** and run:

```bash
xcode-select --install
```

A window appears: click **Install**. These are Apple's official command line tools. You do **not** need the full Xcode.

> If you see "command line tools are already installed", you already have them. Go to the next step.

### 2. Get the project and run the installer

```bash
git clone https://github.com/alex-menet/scroll-for-mac.git
cd scroll-for-mac
./install.sh
```

The script:
1. compiles the code with `swiftc`;
2. creates `Scroll for Mac.app` and gives it a local ("ad hoc") signature;
3. copies the app to `~/Applications` and launches it.

### 3. Grant Accessibility permission

On first launch, macOS shows a prompt. Go to **System Settings → Privacy & Security → Accessibility** and **turn on "Scroll for Mac"**.

A few seconds later, the ⇅ menu shows **✅ Active**. You're all set.

> This permission is required. It is what allows an app to modify mouse events. Every app of this kind (Scroll Reverser, Mos…) asks for it too.

---

## FAQ

### Does it start automatically when I turn on my Mac?

**Yes.** On first launch, the app adds itself to **System Settings → General → Login Items**. macOS may show a notification about it. To turn this off, uncheck **"Launch at login"** in the ⇅ menu.

> On macOS 12 (Monterey), this option is not in the menu. Add the app manually in System Preferences → Users & Groups → Login Items.

### Does it need to stay open?

**Yes, it has to run in the background.** It flips every scroll event live. If you quit it, scrolling goes back to the normal macOS setting.

It stays out of the way: no window, no Dock icon, just the ⇅ in the menu bar. It only does work while you scroll, and its resource usage is negligible.

---

## Usage

Click the **⇅** icon in the menu bar:

| Option | Default | Effect |
|---|---|---|
| Reverse mouse (wheel) | ✅ | The mouse wheel scrolls the Windows way |
| Reverse trackpad | ❌ | Check it to make the trackpad scroll the Windows way too |
| Also reverse horizontal scrolling | ❌ | Also applies the reversal to left/right scrolling |
| Launch at login | ✅ | Starts the app automatically when you log in |

Your settings are kept between launches.

### ⚠️ Works together with the macOS setting

Scroll for Mac reverses the direction **relative to the macOS setting**. So keep **"Natural scrolling" turned on** (the default, in System Settings → Trackpad → Scroll & Zoom). Then:

- **Mouse like Windows, trackpad like Mac** → check only "Reverse mouse" (the default);
- **Everything like Windows** → check both "Reverse mouse" and "Reverse trackpad".

---

## How it works

Everything happens in [`Sources/ScrollInverter.swift`](Sources/ScrollInverter.swift):

1. The app creates an **event tap** (`CGEvent.tapCreate`). It is the official macOS mechanism for intercepting events before they reach other apps. It listens **only** to `scrollWheel` events.
2. For each scroll event, it checks the `scrollWheelEventIsContinuous` field:
   - `1` → continuous, pixel-precise scrolling = **trackpad** (or Magic Mouse);
   - `0` → scrolling in notches = **mouse wheel**.
3. If the matching option is checked, it flips the sign of the scroll deltas (`DeltaAxis`, `PointDeltaAxis`, `FixedPtDeltaAxis`), then lets the event through.

Launch at login uses `SMAppService`, Apple's official API for login items (macOS 13 and later).

Other files:
- [`Sources/AppDelegate.swift`](Sources/AppDelegate.swift): the menu bar icon, the menu and launch at login;
- [`Sources/main.swift`](Sources/main.swift): the entry point (an app with no window and no Dock icon);
- [`Info.plist`](Info.plist): the app's metadata;
- [`install.sh`](install.sh) / [`uninstall.sh`](uninstall.sh): install and uninstall scripts.

---

## Customizing

Edit the code in `Sources/`, then run again:

```bash
./install.sh
```

> **Important:** every rebuild changes the app's signature. macOS treats it as a new app, so **you need to grant Accessibility permission again** after each `./install.sh`. The script resets the old permission to avoid duplicate entries.

A few ideas:
- change the default settings: the `default:` values in `enum Prefs`;
- reverse scrolling only in some apps: get the frontmost app with `NSWorkspace.shared.frontmostApplication` in `tapCallback`.

---

## Uninstall

```bash
./uninstall.sh
```

The script quits the app, removes it from Login Items, deletes it, erases its settings and removes its Accessibility permission.

---

## Known limitations

- Apple's **Magic Mouse** sends continuous scroll events, like a trackpad. It therefore follows the "Reverse trackpad" option.
- Works on macOS 12 (Monterey) and later, on both Intel and Apple silicon Macs. The launch-at-login menu option requires macOS 13 (Ventura) or later.
