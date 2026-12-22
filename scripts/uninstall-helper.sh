#!/usr/bin/env bash
set -euo pipefail

if [[ "$EUID" -ne 0 ]]; then
  echo "Please run with sudo: sudo bash \"$0\""
  exit 1
fi

LABEL="com.bunnyloop7.macbatteryguardd"
TARGET_BIN="/Library/PrivilegedHelperTools/$LABEL"

launchctl bootout "system/$LABEL" 2>/dev/null || true
for _ in {1..20}; do
  launchctl print "system/$LABEL" >/dev/null 2>&1 || break
  sleep 0.5
done

# Leaves a charge limit that System Settings can show and change.
if [[ -x "$TARGET_BIN" ]]; then
  "$TARGET_BIN" release || echo "WARNING: the charge limit could not be restored. Check System Settings > Battery."
fi

rm -f "/Library/LaunchDaemons/$LABEL.plist" "$TARGET_BIN" /usr/local/libexec/macbatteryguardd \
  /var/run/macbatteryguard.sock /var/log/macbatteryguardd.log /var/log/macbatteryguardd.err.log
rm -rf "/Library/Application Support/MacBatteryGuard"

echo "==> Uninstalled $LABEL"
