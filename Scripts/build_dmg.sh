#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="uClip"
UNIVERSAL=false
VERSION_TAG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --universal) UNIVERSAL=true ;;
        --version)
            VERSION_TAG="${2:-}"
            shift
            ;;
        *)
            echo "Unknown option: $1"
            echo "Usage: $0 [--universal] [--version v1.0.0]"
            exit 1
            ;;
    esac
    shift
done

cd "$ROOT_DIR"

BUILD_ARGS=(--release)
ARCH_SUFFIX="$(uname -m)"
if [[ "$UNIVERSAL" == true ]]; then
    BUILD_ARGS+=(--universal)
    ARCH_SUFFIX="universal"
fi
if [[ -n "$VERSION_TAG" ]]; then
    BUILD_ARGS+=(--version "$VERSION_TAG")
fi

"$ROOT_DIR/Scripts/build_app.sh" "${BUILD_ARGS[@]}"

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_LABEL="${VERSION_TAG:-local}"
DMG_NAME="${APP_NAME}-${DMG_LABEL}-macos-${ARCH_SUFFIX}.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"

STAGING_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGING_DIR"' EXIT

cp -R "$APP_BUNDLE" "$STAGING_DIR/$APP_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"

rm -f "$DMG_PATH" "${DMG_PATH}.sha256"

echo "==> Packaging $DMG_NAME..."
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH"

(cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256")

echo "==> DMG ready: $DMG_PATH"
ls -lh "$DMG_PATH" "${DMG_PATH}.sha256"
