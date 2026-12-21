#!/usr/bin/env bash
set -euo pipefail

if [[ "$EUID" -ne 0 ]]; then
  echo "Please run with sudo: sudo bash $0"
  exit 1
fi

PLIST_PATH="/Library/LaunchDaemons/com.bunnyloop7.macbatteryguardd.plist"
TARGET_BIN="/usr/local/libexec/macbatteryguardd"

launchctl bootout system "$PLIST_PATH" 2>/dev/null || true
rm -f "$PLIST_PATH" "$TARGET_BIN" /var/run/macbatteryguard.sock

echo "==> Uninstalled com.bunnyloop7.macbatteryguardd and restored default charging."
