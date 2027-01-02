---
name: macbatteryguard
license: MIT
description: Check or manage MacBatteryGuard closed-lid sleep prevention and battery protection on macOS without root or pmset overrides. Use when keeping a MacBook awake for coding agents, verifying lid-close readiness, or checking battery safety limits.
---

Use the bundled CLI at `/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd` as the logged-in macOS user. Awake commands talk to the running menu bar app over its user-only socket and require neither root nor the optional Helper.

1. **Inspect first (read-only):**
   Run `/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd awake status --json`.
   - Report whether protection is active (`status.active`, `status.protected`, `status.isHoldingLid`), active timer (`status.endsAt`, `null` means indefinite), `status.sessionId`, working agents, battery percentage, AC status, and any `status.safetyBlocker`.
   - Exit `69` means `MacBatteryGuard.app` is not running. Ask the user to open `/Applications/MacBatteryGuard.app` and retry. Never run `pmset disablesleep` or edit macOS power settings as a fallback.

2. **Check command contract when needed:**
   Run `/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd awake schema` for exact subcommands, durations (`15m`, `30m`, `1h`–`12h`, `forever`), and exit codes (`0`, `1`, `64`, `69`).

3. **Start or extend a shared session:**
   Run `/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd awake ensure 2h --json` (use the requested duration or `forever`).
   - `ensure` creates or extends a shared session without shortening an existing longer timer or downgrading display flags.
   - Require exit `0` and `protected: true`. Record the returned `sessionId` and `created` value (`created == true` only when you started a brand-new session; extending an existing user/agent session returns `created: false, changed: true`).
   - Do not poll `ensure` in a loop. If a call times out or returns an unclear error, run `awake status --json` first to verify whether the session took effect before retrying. If `ok` is `false` (for example `BLOCKED_BY_SAFETY` or `LID_HOLD_FAILED`), report the error and `nextSteps` instead of working around it.

4. **Verify immediately before closing the lid:**
   Run `/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd awake preflight --json`.
   - Require exit `0` and `preflight.readyToCloseLid == true` before telling the user it is safe to close the lid.
   - Otherwise keep the lid open and report `preflight.blockers` and `preflight.nextSteps`.
   - While the lid is already closed (`ALREADY_CLOSED`), monitor via `awake status --json`.

5. **Stopping safely (shared session ownership):**
   - Only stop a session when explicitly authorized by the user, OR when your own job created it (`created == true`). Never stop a session that already existed before you ran `ensure` (`created == false`), even if you extended its timer (`changed == true`).
   - Always pass your recorded ID: `/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd awake stop --session <sessionId> --json`.
   - If the command returns `SESSION_MISMATCH`, leave the other session running and inform the user; never pass `--force` without explicit user permission.

6. **GUI / display options (only with user permission):**
   - Use `awake display on --json` to prevent display sleep while open or on an external monitor.
   - Closed-lid display-awake + 0% dimming (`--closed-lid` / `--closed-lid-display`) is an unverified experimental feature, off by default, and may leave the desktop unlocked. Brightness restores automatically on reopen, stop, or app relaunch (if the app crashes without relaunching, raise brightness manually with the MacBook brightness-up key). Only enable when explicitly requested by the user, and verify `lastDimStatus` and actual GUI job progress.

7. **Battery status & limits (optional Helper):**
   - If the optional Root Helper is installed, you can inspect battery policy with `/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd status --json` or adjust limits (`limit <50-100>`, `auto`, `topup [55-100]`, `pause`, `resume`) when the user asks.
