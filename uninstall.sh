#!/bin/bash
# Désinstalle complètement ScrollFlip.
set -uo pipefail

pkill -x ScrollFlip 2>/dev/null
rm -rf "$HOME/Applications/ScrollFlip.app"
tccutil reset Accessibility local.scrollflip >/dev/null 2>&1
defaults delete local.scrollflip >/dev/null 2>&1

echo "🗑  ScrollFlip a été désinstallé."
echo "   Pense à le retirer des « Ouverture » (Réglages Système → Général → Ouverture)"
echo "   si tu l'y avais ajouté."
