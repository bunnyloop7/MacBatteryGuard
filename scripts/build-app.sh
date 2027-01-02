#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> Building release binaries (arm64)..."
swift build -c release

APP_DIR="$ROOT_DIR/dist/MacBatteryGuard.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$ROOT_DIR/.build/release/MacBatteryGuard" "$MACOS_DIR/MacBatteryGuard"
cp "$ROOT_DIR/.build/release/macbatteryguardd" "$MACOS_DIR/macbatteryguardd"
cp "$ROOT_DIR/scripts/install-helper.sh" "$ROOT_DIR/scripts/uninstall-helper.sh" "$RESOURCES_DIR/"
if [[ -d "$ROOT_DIR/Skills/macbatteryguard" ]]; then
    mkdir -p "$RESOURCES_DIR/Skills"
    cp -R "$ROOT_DIR/Skills/macbatteryguard" "$RESOURCES_DIR/Skills/macbatteryguard"
fi
if [[ -f "$ROOT_DIR/Assets/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Assets/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>ko</string>
        <string>ja</string>
        <string>zh-Hans</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>MacBatteryGuard</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.bunnyloop7.MacBatteryGuard</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MacBatteryGuard</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.3.0</string>
    <key>CFBundleVersion</key>
    <string>5</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.bunnyloop7.MacBatteryGuard</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>macbatteryguard</string>
            </array>
        </dict>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true

echo "==> Built: $APP_DIR"
echo "    To install GUI app: cp -R \"$APP_DIR\" /Applications/"
echo "    To install root helper (limits below 80%, Sailing, calibration...): sudo bash \"$APP_DIR/Contents/Resources/install-helper.sh\""
