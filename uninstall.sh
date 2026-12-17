#!/bin/bash
# Désinstalle complètement Scroll for Mac.
set -uo pipefail

APP="$HOME/Applications/Scroll for Mac.app"

pkill -x ScrollForMac 2>/dev/null
# Retire l'appli des « Ouverture » (lancement au démarrage), si elle y est.
osascript -e 'tell application "System Events" to delete login item "Scroll for Mac"' >/dev/null 2>&1
rm -rf "$APP"
tccutil reset Accessibility local.scrollformac >/dev/null 2>&1
defaults delete local.scrollformac >/dev/null 2>&1

echo "🗑  Scroll for Mac a été désinstallé."
echo "   S'il apparaît encore dans Réglages Système → Général → Ouverture,"
echo "   tu peux l'y retirer à la main."
