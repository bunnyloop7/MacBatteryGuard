#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

SKIP_BUILD=0
if [[ "${1:-}" == "--skip-build" ]]; then
    SKIP_BUILD=1
fi

APP_DIR="$ROOT_DIR/dist/MacBatteryGuard.app"
if [[ "$SKIP_BUILD" -eq 0 || ! -d "$APP_DIR" ]]; then
    bash "$ROOT_DIR/scripts/build-app.sh"
fi

PLIST="$APP_DIR/Contents/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")"
DMG_NAME="MacBatteryGuard-${VERSION}-arm64.dmg"
DMG_PATH="$ROOT_DIR/dist/${DMG_NAME}"
SHA_PATH="${DMG_PATH}.sha256"

STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/mbg-dmg.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT

cp -R "$APP_DIR" "$STAGE_DIR/MacBatteryGuard.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_PATH" "$SHA_PATH"
echo "==> Creating DMG installer: $DMG_NAME"
hdiutil create \
    -volname "MacBatteryGuard ${VERSION}" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null

(cd "$ROOT_DIR/dist" && shasum -a 256 "$DMG_NAME" > "$(basename "$SHA_PATH")")

echo "==> Packaged:"
echo "    $DMG_PATH"
echo "    $SHA_PATH"
cat "$SHA_PATH"
