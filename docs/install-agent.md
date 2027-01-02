# Install MacBatteryGuard with Your Coding Agent

This guide is written so coding agents (Codex, Claude Code, OpenCode, Antigravity, Kiro) or users can install **MacBatteryGuard** and its bundled agent skill cleanly on an Apple Silicon MacBook (`arm64`, macOS 14+).

## Prerequisites

- Apple Silicon MacBook (`arm64`, M1–M4+) running **macOS 14 or later**. (Intel Macs are not supported.)
- Keep the MacBook lid open during installation.
- Never run `pmset disablesleep` as a workaround.

## Step 1: Install the App

### Option A: Homebrew (Recommended)

Check whether Homebrew is installed (`command -v brew`). If available, install or upgrade the cask:

```zsh
brew install --cask bunnyloop7/tap/macbatteryguard
```

### Option B: GitHub Release `.dmg`

If Homebrew is unavailable, download the latest `MacBatteryGuard-*-arm64.dmg` and its `.sha256` file from:
`https://github.com/bunnyloop7/MacBatteryGuard/releases/latest`

Verify the checksum before mounting:

```zsh
shasum -a 256 -c MacBatteryGuard-*-arm64.dmg.sha256
```

Mount the `.dmg` and copy `MacBatteryGuard.app` into `/Applications/`.

## Step 2: First-Launch Gatekeeper Note (Ad-Hoc Signed Build)

Current releases are ad-hoc signed (not yet notarized with a paid Apple Developer ID). Do **not** bypass malware warnings. Only after verifying the release download or Homebrew install, let the owner either:

- Open **System Settings → Privacy & Security → Open Anyway**, or
- Run once in Terminal with user approval:

```zsh
xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
```

Then launch the app:

```zsh
open /Applications/MacBatteryGuard.app
```

## Step 3: Verify the Bundled CLI (No Root Required)

Wait 2 seconds for the menu bar app to open its local user socket, then verify:

```zsh
/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd awake schema
/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd awake status --json
```

Expected: `awake status --json` exits `0` with `"ok": true`. (Exit `69` means the app is not open yet.)

## Step 4: Install the Bundled Agent Skill

The MIT-licensed skill is bundled inside the app at:
`/Applications/MacBatteryGuard.app/Contents/Resources/Skills/macbatteryguard`

If Node.js (`npx`) is available (ask the user before installing Node.js if missing), install the skill globally for all supported agents:

```zsh
npx skills add /Applications/MacBatteryGuard.app/Contents/Resources/Skills/macbatteryguard --skill macbatteryguard -g -a '*'
npx skills list -g | grep -i -A 2 macbatteryguard
```

Without `npx`, copy `SKILL.md` and `LICENSE` from the bundled folder into each installed agent's user skills directory (for example `~/.agents/skills/macbatteryguard/` and `~/.claude/skills/macbatteryguard/`), preserving any local edits.

## Step 5: Optional Root Helper (Battery Controls Below 80%)

Closed-lid sleep prevention and `awake` CLI commands do **not** require root or the Helper.
If the user also wants `<80%` charge limits (such as **Desk 60%**), Sailing, Heat/Cold Guard, discharge, calibration, or macOS 26 and earlier charge control, guide the user to click **Install Now** inside **MacBatteryGuard → Settings** (uses Touch ID or admin password).

## Quick Verification Prompt

Start a new chat with your agent and ask:

```text
Is MacBatteryGuard keeping my Mac awake, and is it safe to close the lid?
```

The agent should run `/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd awake preflight --json` and report the live state.
