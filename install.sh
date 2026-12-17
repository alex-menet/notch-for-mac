#!/bin/bash
# Compile Scroll for Mac à partir du code source et l'installe dans ~/Applications.
# Rien n'est téléchargé : tout est compilé localement avec le compilateur Swift d'Apple.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Scroll for Mac"
EXECUTABLE="ScrollForMac"
BUNDLE_ID="local.scrollformac"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
DEST_DIR="$HOME/Applications"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "❌ Le compilateur Swift est introuvable."
    echo "   Installe les outils de développement d'Apple avec :  xcode-select --install"
    echo "   puis relance :  ./install.sh"
    exit 1
fi

echo "🔨 Compilation…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 Sources/*.swift -o "$APP/Contents/MacOS/$EXECUTABLE"
cp Info.plist "$APP/Contents/Info.plist"

echo "✍️  Signature locale (ad hoc, sans compte développeur)…"
codesign --force --sign - "$APP"

echo "📦 Installation dans $DEST_DIR…"
pkill -x "$EXECUTABLE" 2>/dev/null || true
mkdir -p "$DEST_DIR"
rm -rf "$DEST_DIR/$APP_NAME.app"
cp -R "$APP" "$DEST_DIR/"

# Chaque recompilation change la signature : macOS considère l'appli comme
# « nouvelle » et l'ancienne autorisation ne marche plus. On la remet à zéro
# pour repartir proprement.
tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true

echo "🚀 Lancement…"
open "$DEST_DIR/$APP_NAME.app"

echo ""
echo "✅ Scroll for Mac est installé (icône ⇅ dans la barre des menus)."
echo "   macOS va te demander l'autorisation Accessibilité : active « Scroll for Mac »"
echo "   dans Réglages Système → Confidentialité et sécurité → Accessibilité."
