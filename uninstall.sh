#!/bin/bash
# Completely uninstalls Notch for Mac.
set -uo pipefail

APP="$HOME/Applications/Notch for Mac.app"
BUNDLE_ID="local.notchformac"

pkill -x NotchForMac 2>/dev/null
osascript -e 'tell application "System Events" to delete login item "Notch for Mac"' >/dev/null 2>&1
rm -rf "$APP"
for service in Accessibility ScreenCapture SystemPolicyAllFiles AddressBook Calendar AppleEvents; do
    tccutil reset "$service" "$BUNDLE_ID" >/dev/null 2>&1
done
defaults delete "$BUNDLE_ID" >/dev/null 2>&1
rm -rf "$HOME/Library/Application Support/Notch for Mac"
# The personal signing certificate created by install.sh (only used for this app).
while security delete-identity -c "Notch for Mac Local Signing" >/dev/null 2>&1; do :; done

echo "🗑  Notch for Mac has been uninstalled."
echo "   If it still shows up in System Settings → General → Login Items,"
echo "   you can remove it there."
