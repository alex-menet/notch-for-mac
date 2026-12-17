#!/bin/bash
# Builds Scroll for Mac from source and installs it in ~/Applications.
# Nothing is downloaded: everything is compiled locally with Apple's Swift compiler.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Scroll for Mac"
EXECUTABLE="ScrollForMac"
BUNDLE_ID="local.scrollformac"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
DEST_DIR="$HOME/Applications"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "❌ Swift compiler not found."
    echo "   Install Apple's command line tools with:  xcode-select --install"
    echo "   then run again:  ./install.sh"
    exit 1
fi

echo "🔨 Building…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 Sources/*.swift -o "$APP/Contents/MacOS/$EXECUTABLE"
cp Info.plist "$APP/Contents/Info.plist"

echo "✍️  Signing locally (ad hoc, no developer account needed)…"
codesign --force --sign - "$APP"

echo "📦 Installing to ${DEST_DIR}…"
pkill -x "$EXECUTABLE" 2>/dev/null || true
mkdir -p "$DEST_DIR"
rm -rf "$DEST_DIR/$APP_NAME.app"
cp -R "$APP" "$DEST_DIR/"

# Every rebuild changes the signature: macOS treats the app as "new" and the
# old permission no longer applies. Reset it to start clean.
tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true

echo "🚀 Launching…"
open "$DEST_DIR/$APP_NAME.app"

echo ""
echo "✅ Scroll for Mac is installed (⇅ icon in the menu bar)."
echo "   macOS will ask for Accessibility permission: turn on \"Scroll for Mac\""
echo "   in System Settings → Privacy & Security → Accessibility."
