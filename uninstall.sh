#!/bin/bash
# Completely uninstalls Scroll for Mac.
set -uo pipefail

APP="$HOME/Applications/Scroll for Mac.app"

pkill -x ScrollForMac 2>/dev/null
# Remove the app from Login Items (launch at login), if it is there.
osascript -e 'tell application "System Events" to delete login item "Scroll for Mac"' >/dev/null 2>&1
rm -rf "$APP"
tccutil reset Accessibility local.scrollformac >/dev/null 2>&1
defaults delete local.scrollformac >/dev/null 2>&1

echo "🗑  Scroll for Mac has been uninstalled."
echo "   If it still shows up in System Settings → General → Login Items,"
echo "   you can remove it there manually."
