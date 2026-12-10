#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="uClip"
TARGET_ARCH="$(uname -m)"
VERSION_TAG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --arch)
            TARGET_ARCH="${2:-}"
            shift
            ;;
        --version)
            VERSION_TAG="${2:-}"
            shift
            ;;
        *)
            echo "Unknown option: $1"
            echo "Usage: $0 [--arch arm64|x86_64|all] [--version v1.0.2]"
            exit 1
            ;;
    esac
    shift
done

cd "$ROOT_DIR"

package_single_arch() {
    local arch="$1"
    local build_args=(--release --arch "$arch")
    if [[ -n "$VERSION_TAG" ]]; then
        build_args+=(--version "$VERSION_TAG")
    fi

    "$ROOT_DIR/Scripts/build_app.sh" "${build_args[@]}"

    local dist_dir="$ROOT_DIR/dist"
    local app_bundle="$dist_dir/$APP_NAME.app"
    local dmg_label="${VERSION_TAG:-local}"
    local dmg_name="${APP_NAME}-${dmg_label}-macos-${arch}.dmg"
    local dmg_path="$dist_dir/$dmg_name"

    local staging_dir
    staging_dir="$(mktemp -d)"
    cp -R "$app_bundle" "$staging_dir/$APP_NAME.app"
    ln -s /Applications "$staging_dir/Applications"

    rm -f "$dmg_path" "${dmg_path}.sha256"

    echo "==> Packaging $dmg_name..."
    hdiutil create \
        -volname "$APP_NAME" \
        -srcfolder "$staging_dir" \
        -ov \
        -format UDZO \
        -imagekey zlib-level=9 \
        "$dmg_path"

    rm -rf "$staging_dir"
    (cd "$dist_dir" && shasum -a 256 "$dmg_name" > "${dmg_name}.sha256")

    echo "==> DMG ready: $dmg_path"
    ls -lh "$dmg_path" "${dmg_path}.sha256"
}

if [[ "$TARGET_ARCH" == "all" ]]; then
    package_single_arch "arm64"
    package_single_arch "x86_64"
else
    package_single_arch "$TARGET_ARCH"
fi
