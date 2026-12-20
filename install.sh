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

compile() {
    # $1: SDK path, or empty for the default SDK.
    local sdk_args=()
    [ -n "$1" ] && sdk_args=(-sdk "$1")
    swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
        ${sdk_args[@]+"${sdk_args[@]}"} \
        Sources/*.swift -o "$APP/Contents/MacOS/$EXECUTABLE" 2>"$BUILD_LOG"
}

# Lists the macOS SDKs of the Command Line Tools, newest first, one path per line.
older_sdks() {
    local sdk_dir="$1/SDKs" default_sdk="$2" sdk version
    [ -d "$sdk_dir" ] || return 0
    for sdk in "$sdk_dir"/MacOSX[0-9]*.sdk; do
        [ -d "$sdk" ] || continue
        # Skip the SDK that was already tried (MacOSX.sdk is a link to it).
        [ "$(cd -P "$sdk" && pwd)" = "$default_sdk" ] && continue
        version="${sdk##*/MacOSX}"
        version="${version%.sdk}"
        printf '%s\t%s\n' "$version" "$sdk"
    done | sort -t. -k1,1nr -k2,2nr | cut -f2-
}

BUILD_LOG="$(mktemp)"
trap 'rm -f "$BUILD_LOG"' EXIT
if ! compile ""; then
    # Without Xcode, a newer SDK can need compiler plugins that only Xcode ships.
    # On macOS 27, @State became a macro whose plugin (SwiftUIMacros) is missing
    # from the Command Line Tools. An older SDK of the Command Line Tools still
    # builds the app, so try those, newest first.
    BUILT=0
    DEVELOPER_DIR_PATH="$(xcode-select -p 2>/dev/null || true)"
    case "$DEVELOPER_DIR_PATH" in
        *CommandLineTools*)
            DEFAULT_SDK="$(xcrun --show-sdk-path 2>/dev/null || true)"
            [ -n "$DEFAULT_SDK" ] && DEFAULT_SDK="$(cd -P "$DEFAULT_SDK" 2>/dev/null && pwd || true)"
            echo "   The build failed with the default SDK (Xcode is not installed)."
            while IFS= read -r SDK; do
                [ -n "$SDK" ] || continue
                echo "   Retrying with the older ${SDK##*/}…"
                if compile "$SDK"; then
                    BUILT=1
                    break
                fi
            done <<EOF
$(older_sdks "$DEVELOPER_DIR_PATH" "$DEFAULT_SDK")
EOF
            ;;
    esac
    if [ "$BUILT" != "1" ]; then
        cat "$BUILD_LOG" >&2
        echo ""
        echo "❌ The build failed."
        if grep -q "SwiftUIMacros" "$BUILD_LOG"; then
            echo "   Your macOS SDK needs a compiler plugin (SwiftUIMacros) that the"
            echo "   Command Line Tools do not include, and no older SDK could be used."
            echo "   Install Xcode from the App Store, then run:"
            echo "      sudo xcode-select -s /Applications/Xcode.app"
            echo "   and run again:  ./install.sh"
        else
            echo "   Copy the messages above into an issue on GitHub so it can be fixed."
        fi
        exit 1
    fi
fi
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Remember where this build comes from, so the app can check GitHub for updates.
COMMIT="${NFM_COMMIT:-$(git rev-parse HEAD 2>/dev/null || true)}"
REPOSITORY="${NFM_REPOSITORY:-}"
if [ -z "$REPOSITORY" ]; then
    REMOTE="$(git config --get remote.origin.url 2>/dev/null || true)"
    REPOSITORY="$(printf '%s' "$REMOTE" | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##; s#/$##')"
fi
# The repository was renamed from scroll-for-mac.
[ "$REPOSITORY" = "alex-menet/scroll-for-mac" ] && REPOSITORY="alex-menet/notch-for-mac"
if ! printf '%s' "$REPOSITORY" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'; then
    REPOSITORY="alex-menet/notch-for-mac"
fi
/usr/libexec/PlistBuddy -c "Add :NFMCommit string ${COMMIT}" \
    -c "Add :NFMRepository string ${REPOSITORY}" "$APP/Contents/Info.plist"

# ── Signing ────────────────────────────────────────────────────────────────
# macOS ties permissions (Accessibility, Screen Recording…) to the app's
# signature. An "ad hoc" signature changes on every build, so the permissions
# were lost after each update. Instead, we sign with a personal certificate
# that is created once, stays only on this Mac (login keychain), and is reused
# for every build: permissions are then kept.
CERT_NAME="Notch for Mac Local Signing"
SIGN_STATE_DIR="$HOME/Library/Application Support/Notch for Mac"
SIGN_STATE="${SIGN_STATE_DIR}/signing-identity"

find_identity() {
    security find-identity -p codesigning 2>/dev/null \
        | grep "\"${CERT_NAME}\"" | head -n 1 | awk '{print $2}' || true
}

create_identity() {
    local tmp
    tmp="$(mktemp -d)"
    cat > "${tmp}/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = ${CERT_NAME}
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
    local pass
    pass="$(/usr/bin/openssl rand -hex 16)"
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
        -config "${tmp}/cert.cnf" -keyout "${tmp}/key.pem" -out "${tmp}/cert.pem" >/dev/null 2>&1 &&
    /usr/bin/openssl pkcs12 -export -inkey "${tmp}/key.pem" -in "${tmp}/cert.pem" \
        -name "${CERT_NAME}" -out "${tmp}/identity.p12" -passout "pass:${pass}" >/dev/null 2>&1 &&
    security import "${tmp}/identity.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
        -P "${pass}" -T /usr/bin/codesign >/dev/null 2>&1 &&
    {
        echo "   macOS may ask for your password once, to trust this certificate for signing."
        security add-trusted-cert -r trustRoot -p codeSign \
            -k "$HOME/Library/Keychains/login.keychain-db" "${tmp}/cert.pem" >/dev/null 2>&1 || true
    }
    local status=$?
    rm -rf "${tmp}"
    return $status
}

IDENTITY="$(find_identity)"
if [ -z "$IDENTITY" ]; then
    echo "🔐 Creating a personal signing certificate (once, stays on this Mac)…"
    create_identity || true
    IDENTITY="$(find_identity)"
fi

SIGNED_WITH=""
if [ -n "$IDENTITY" ]; then
    echo "✍️  Signing with your personal certificate…"
    echo "   If macOS asks whether codesign may use the key, click \"Always Allow\"."
    if codesign --force --sign "$IDENTITY" "$APP" 2>/dev/null; then
        SIGNED_WITH="$IDENTITY"
    fi
fi
if [ -z "$SIGNED_WITH" ]; then
    echo "⚠️  Personal certificate unavailable: signing ad hoc."
    echo "   Permissions will have to be granted again after each update."
    codesign --force --sign - "$APP"
    SIGNED_WITH="adhoc"
fi

echo "📦 Installing to ${DEST_DIR}…"
pkill -x "$EXECUTABLE" 2>/dev/null || true
# Wait until the old app is really gone (its keyboard/scroll hook goes with it).
for _ in $(seq 1 50); do
    pgrep -x "$EXECUTABLE" >/dev/null 2>&1 || break
    sleep 0.1
done
pkill -9 -x "$EXECUTABLE" 2>/dev/null || true
mkdir -p "$DEST_DIR"
rm -rf "$DEST_DIR/$APP_NAME.app"
cp -R "$APP" "$DEST_DIR/"

# Permissions only need a reset when the signature changes (first switch to the
# personal certificate, or ad hoc builds). Otherwise they are kept.
PREVIOUS=""
[ -f "$SIGN_STATE" ] && PREVIOUS="$(cat "$SIGN_STATE")"
if [ "$SIGNED_WITH" = "adhoc" ] || [ "$SIGNED_WITH" != "$PREVIOUS" ]; then
    for service in Accessibility ScreenCapture SystemPolicyAllFiles; do
        tccutil reset "$service" "$BUNDLE_ID" >/dev/null 2>&1 || true
    done
    NEED_PERMISSIONS=1
else
    NEED_PERMISSIONS=0
fi
mkdir -p "$SIGN_STATE_DIR"
printf '%s' "$SIGNED_WITH" > "$SIGN_STATE"

# Notch for Mac replaces Scroll for Mac: running both would cancel the reversal.
if pgrep -x ScrollForMac >/dev/null 2>&1 || [ -d "$HOME/Applications/Scroll for Mac.app" ]; then
    pkill -x ScrollForMac 2>/dev/null || true
    echo ""
    echo "ℹ️  Scroll for Mac was closed: its scrolling settings now live in"
    echo "   Notch for Mac (Settings → Scrolling)."
    echo "   👉 Reminder: once Notch for Mac works, remove Scroll for Mac for good"
    echo "      with:  rm -rf \"\$HOME/Applications/Scroll for Mac.app\""
fi

echo "🚀 Launching…"
open "$DEST_DIR/$APP_NAME.app"

echo ""
echo "✅ Notch for Mac is installed."
if [ "$NEED_PERMISSIONS" = "1" ]; then
    echo "   macOS will ask for the Accessibility permission: turn on \"Notch for Mac\""
    echo "   in System Settings → Privacy & Security → Accessibility."
    echo "   For window previews, also allow it in → Screen & System Audio Recording."
    if [ "$SIGNED_WITH" != "adhoc" ]; then
        echo "   This is the last time: future updates keep these permissions."
    fi
else
    echo "   Your permissions were kept."
fi
