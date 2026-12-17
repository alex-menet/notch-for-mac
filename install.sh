#!/bin/bash
# Builds Notch for Mac from source and installs it in ~/Applications.
# Nothing is downloaded: everything is compiled on your Mac with Apple's Swift compiler.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Notch for Mac"
EXECUTABLE="NotchForMac"
BUNDLE_ID="local.notchformac"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
DEST_DIR="$HOME/Applications"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "❌ Swift compiler not found."
    echo "   Install Apple's command line tools with:  xcode-select --install"
    echo "   then run again:  ./install.sh"
    exit 1
fi

MACOS_MAJOR=$(sw_vers -productVersion | cut -d. -f1)
if [ "$MACOS_MAJOR" -lt 14 ]; then
    echo "❌ Notch for Mac needs macOS 14 (Sonoma) or later."
    exit 1
fi

echo "🔨 Building… (about a minute)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
    Sources/*.swift -o "$APP/Contents/MacOS/$EXECUTABLE"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Remember where this build comes from, so the app can check GitHub for updates.
COMMIT="${NFM_COMMIT:-$(git rev-parse HEAD 2>/dev/null || true)}"
REPOSITORY="${NFM_REPOSITORY:-}"
if [ -z "$REPOSITORY" ]; then
    REMOTE="$(git config --get remote.origin.url 2>/dev/null || true)"
    REPOSITORY="$(printf '%s' "$REMOTE" | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##; s#/$##')"
fi
if ! printf '%s' "$REPOSITORY" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'; then
    REPOSITORY="alex-menet/notch-for-mac"
fi
/usr/libexec/PlistBuddy -c "Add :NFMCommit string ${COMMIT}" \
    -c "Add :NFMRepository string ${REPOSITORY}" "$APP/Contents/Info.plist"

echo "✍️  Signing locally (ad hoc, no developer account needed)…"
codesign --force --sign - "$APP"

echo "📦 Installing to ${DEST_DIR}…"
pkill -x "$EXECUTABLE" 2>/dev/null || true
mkdir -p "$DEST_DIR"
rm -rf "$DEST_DIR/$APP_NAME.app"
cp -R "$APP" "$DEST_DIR/"

# Every build changes the signature: macOS sees a "new" app and the old
# permissions no longer apply. Reset them to start clean.
for service in Accessibility ScreenCapture SystemPolicyAllFiles; do
    tccutil reset "$service" "$BUNDLE_ID" >/dev/null 2>&1 || true
done

# Notch for Mac replaces Scroll for Mac: running both would cancel the reversal.
if pgrep -x ScrollForMac >/dev/null 2>&1 || [ -d "$HOME/Applications/Scroll for Mac.app" ]; then
    pkill -x ScrollForMac 2>/dev/null || true
    echo ""
    echo "ℹ️  Scroll for Mac was closed: its scrolling settings now live in"
    echo "   Notch for Mac (Settings → Scrolling)."
    echo "   👉 Reminder: once Notch for Mac works, remove Scroll for Mac for good"
    echo "      by running ./uninstall.sh in your old scroll-for-mac folder."
fi

echo "🚀 Launching…"
open "$DEST_DIR/$APP_NAME.app"

echo ""
echo "✅ Notch for Mac is installed."
echo "   macOS will ask for the Accessibility permission: turn on \"Notch for Mac\""
echo "   in System Settings → Privacy & Security → Accessibility."
echo "   For window previews, also allow it in → Screen & System Audio Recording."
