#!/usr/bin/env bash
set -euo pipefail

if [[ "$EUID" -ne 0 ]]; then
  echo "Please run with sudo: sudo bash \"$0\""
  exit 1
fi

# Runs from the repository and from inside the app (Contents/Resources).
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_BIN=""
for candidate in \
  "$SCRIPT_DIR/../MacOS/macbatteryguardd" \
  "$SCRIPT_DIR/../.build/release/macbatteryguardd" \
  "$SCRIPT_DIR/../dist/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd"; do
  if [[ -x "$candidate" ]]; then
    DAEMON_BIN="$candidate"
    break
  fi
done
if [[ -z "$DAEMON_BIN" ]]; then
  echo "ERROR: macbatteryguardd was not found. Run scripts/build-app.sh first."
  exit 1
fi

LABEL="com.bunnyloop7.macbatteryguardd"
# Only root can write here, unlike /usr/local, which Homebrew may hand to a user.
INSTALL_DIR="/Library/PrivilegedHelperTools"
TARGET_BIN="$INSTALL_DIR/$LABEL"
PLIST_PATH="/Library/LaunchDaemons/$LABEL.plist"

launchctl bootout "system/$LABEL" 2>/dev/null || true
# bootout returns before the old helper is gone, and bootstrap fails until then.
for _ in {1..20}; do
  launchctl print "system/$LABEL" >/dev/null 2>&1 || break
  sleep 0.5
done

mkdir -p "$INSTALL_DIR" "/Library/Application Support/MacBatteryGuard"
rm -f "$TARGET_BIN" /usr/local/libexec/macbatteryguardd
install -o root -g wheel -m 755 "$DAEMON_BIN" "$TARGET_BIN"

cat > "$PLIST_PATH" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$TARGET_BIN</string>
        <string>serve</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardErrorPath</key>
    <string>/var/log/macbatteryguardd.err.log</string>
</dict>
</plist>
EOF
chown root:wheel "$PLIST_PATH"
chmod 644 "$PLIST_PATH"

launchctl enable "system/$LABEL"
launchctl bootstrap system "$PLIST_PATH"

for _ in {1..20}; do
  if [[ -S /var/run/macbatteryguard.sock ]]; then
    echo "==> Installed and started $LABEL"
    exit 0
  fi
  sleep 0.5
done
echo "ERROR: the helper did not start. See /var/log/macbatteryguardd.err.log"
exit 1
