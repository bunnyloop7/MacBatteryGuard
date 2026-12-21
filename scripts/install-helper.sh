#!/usr/bin/env bash
set -euo pipefail

if [[ "$EUID" -ne 0 ]]; then
  echo "Please run with sudo: sudo bash $0"
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DAEMON_BIN="$ROOT_DIR/.build/release/macbatteryguardd"
if [[ ! -x "$DAEMON_BIN" ]]; then
  DAEMON_BIN="$ROOT_DIR/dist/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd"
fi
if [[ ! -x "$DAEMON_BIN" ]]; then
  echo "ERROR: Built macbatteryguardd binary not found. Run scripts/build-app.sh first."
  exit 1
fi

INSTALL_DIR="/usr/local/libexec"
TARGET_BIN="$INSTALL_DIR/macbatteryguardd"
PLIST_PATH="/Library/LaunchDaemons/com.bunnyloop7.macbatteryguardd.plist"

mkdir -p "$INSTALL_DIR" "/Library/Application Support/MacBatteryGuard"
cp "$DAEMON_BIN" "$TARGET_BIN"
chmod 755 "$TARGET_BIN"
chown root:wheel "$TARGET_BIN"

launchctl bootout system "$PLIST_PATH" 2>/dev/null || true

cat > "$PLIST_PATH" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.bunnyloop7.macbatteryguardd</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/local/libexec/macbatteryguardd</string>
        <string>serve</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>/var/log/macbatteryguardd.log</string>
    <key>StandardErrorPath</key>
    <string>/var/log/macbatteryguardd.err.log</string>
</dict>
</plist>
EOF

chmod 644 "$PLIST_PATH"
chown root:wheel "$PLIST_PATH"

launchctl bootstrap system "$PLIST_PATH"
launchctl enable system/com.bunnyloop7.macbatteryguardd
echo "==> Installed and started com.bunnyloop7.macbatteryguardd"
echo "    Socket: /var/run/macbatteryguard.sock"
