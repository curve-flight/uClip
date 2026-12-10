#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="uClip"
BUILD_CONFIG="release"
TARGET_ARCH="$(uname -m)"
RUN_AFTER=false
INSTALL_AFTER=false
APP_VERSION=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug) BUILD_CONFIG="debug" ;;
        --release) BUILD_CONFIG="release" ;;
        --arch)
            TARGET_ARCH="${2:-}"
            shift
            ;;
        --run) RUN_AFTER=true ;;
        --install) INSTALL_AFTER=true ;;
        --version)
            APP_VERSION="${2:-}"
            shift
            ;;
        *)
            echo "Unknown option: $1"
            echo "Usage: $0 [--debug|--release] [--arch arm64|x86_64] [--version X.Y.Z] [--run] [--install]"
            exit 1
            ;;
    esac
    shift
done

if [[ "$TARGET_ARCH" != "arm64" && "$TARGET_ARCH" != "x86_64" ]]; then
    echo "Unsupported architecture: $TARGET_ARCH (expected arm64 or x86_64)"
    exit 1
fi

cd "$ROOT_DIR"

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
ICON_PATH="$ROOT_DIR/Resources/AppIcon.icns"

echo "==> Building $APP_NAME + uClipOCR ($BUILD_CONFIG, $TARGET_ARCH)..."
swift build -c "$BUILD_CONFIG" --arch "$TARGET_ARCH"
BIN_DIR="$(swift build -c "$BUILD_CONFIG" --arch "$TARGET_ARCH" --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"
OCR_BIN_PATH="$BIN_DIR/uClipOCR"

if [[ ! -f "$ICON_PATH" ]]; then
    echo "==> Generating AppIcon.icns..."
    TMP_ICONSET="$(mktemp -d)/AppIcon.iconset"
    swift "$ROOT_DIR/Scripts/pack_icon.swift" "$TMP_ICONSET"
    iconutil -c icns "$TMP_ICONSET" -o "$ICON_PATH"
    rm -rf "$(dirname "$TMP_ICONSET")"
fi

echo "==> Assembling $APP_BUNDLE ($TARGET_ARCH)..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$OCR_BIN_PATH" "$APP_BUNDLE/Contents/MacOS/uClipOCR"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ICON_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/uClipOCR"

if [[ -n "$APP_VERSION" ]]; then
    CLEAN_VER="${APP_VERSION#v}"
    if [[ "$CLEAN_VER" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
        /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $CLEAN_VER" "$APP_BUNDLE/Contents/Info.plist"
    fi
fi

echo "==> Ad-hoc code signing..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --verbose "$APP_BUNDLE"

echo "==> Built successfully: $APP_BUNDLE ($TARGET_ARCH)"

if [[ "$INSTALL_AFTER" == true ]]; then
    echo "==> Installing to /Applications/$APP_NAME.app..."
    pkill -x "$APP_NAME" 2>/dev/null || true
    rm -rf "/Applications/$APP_NAME.app"
    cp -R "$APP_BUNDLE" "/Applications/$APP_NAME.app"
    echo "==> Installed to /Applications/$APP_NAME.app"
fi

if [[ "$RUN_AFTER" == true ]]; then
    echo "==> Launching $APP_NAME..."
    pkill -x "$APP_NAME" 2>/dev/null || true
    sleep 0.2
    if [[ "$INSTALL_AFTER" == true ]]; then
        open "/Applications/$APP_NAME.app"
    else
        open "$APP_BUNDLE"
    fi
fi
