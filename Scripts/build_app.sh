#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="uClip"
BUILD_CONFIG="release"
UNIVERSAL=false
RUN_AFTER=false
INSTALL_AFTER=false
APP_VERSION=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug) BUILD_CONFIG="debug" ;;
        --release) BUILD_CONFIG="release" ;;
        --universal) UNIVERSAL=true ;;
        --run) RUN_AFTER=true ;;
        --install) INSTALL_AFTER=true ;;
        --version)
            APP_VERSION="${2:-}"
            shift
            ;;
        *)
            echo "Unknown option: $1"
            echo "Usage: $0 [--debug|--release] [--universal] [--version X.Y.Z] [--run] [--install]"
            exit 1
            ;;
    esac
    shift
done

cd "$ROOT_DIR"

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
ICON_PATH="$ROOT_DIR/Resources/AppIcon.icns"

if [[ "$UNIVERSAL" == true ]]; then
    echo "==> Building $APP_NAME ($BUILD_CONFIG, Universal arm64 + x86_64)..."
    swift build -c "$BUILD_CONFIG" --arch arm64
    swift build -c "$BUILD_CONFIG" --arch x86_64
    ARM_BIN="$(swift build -c "$BUILD_CONFIG" --arch arm64 --show-bin-path)/$APP_NAME"
    X86_BIN="$(swift build -c "$BUILD_CONFIG" --arch x86_64 --show-bin-path)/$APP_NAME"
else
    echo "==> Building $APP_NAME ($BUILD_CONFIG)..."
    swift build -c "$BUILD_CONFIG"
    BIN_PATH="$(swift build -c "$BUILD_CONFIG" --show-bin-path)/$APP_NAME"
fi

if [[ ! -f "$ICON_PATH" ]]; then
    echo "==> Generating AppIcon.icns..."
    TMP_ICONSET="$(mktemp -d)/AppIcon.iconset"
    swift "$ROOT_DIR/Scripts/pack_icon.swift" "$TMP_ICONSET"
    iconutil -c icns "$TMP_ICONSET" -o "$ICON_PATH"
    rm -rf "$(dirname "$TMP_ICONSET")"
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

if [[ "$UNIVERSAL" == true ]]; then
    lipo -create "$ARM_BIN" "$X86_BIN" -output "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
else
    cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
fi
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ICON_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

if [[ -n "$APP_VERSION" ]]; then
    CLEAN_VER="${APP_VERSION#v}"
    if [[ "$CLEAN_VER" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
        /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $CLEAN_VER" "$APP_BUNDLE/Contents/Info.plist"
    fi
fi

echo "==> Ad-hoc code signing..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --verbose "$APP_BUNDLE"

echo "==> Built successfully: $APP_BUNDLE"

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
