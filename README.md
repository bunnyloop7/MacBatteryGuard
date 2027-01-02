# MacBatteryGuard

**English** · [한국어](docs/README.ko.md) · [日本語](docs/README.ja.md) · [简体中文](docs/README.zh-CN.md)

<p>
  <a href="https://github.com/bunnyloop7/MacBatteryGuard/releases/latest"><img src="https://img.shields.io/github/v/release/bunnyloop7/MacBatteryGuard?style=for-the-badge&logo=apple&label=Download&color=2da44e" alt="Download Latest Release" /></a>
  <a href="https://buymeacoffee.com/bunnyloop"><img src="https://img.shields.io/badge/Buy_me_a_coffee-FFDD00?style=for-the-badge&logo=buymeacoffee&logoColor=black" alt="Buy me a coffee" /></a>
</p>

**Keep coding agents running on your MacBook with the lid closed, without root or `pmset disablesleep` hacks, while protecting your battery from sitting hot at 100%.**

A free, MIT-licensed native SwiftUI menu bar app and JSON CLI for **Apple Silicon MacBooks (`arm64`, M1–M4+, macOS 14+ / Sequoia / Tahoe / 27+)**. Runs 100% locally with zero telemetry or background network calls, and switches live between English, 한국어, 日本語, and 简体中文.

<p align="center">
  <img src="Assets/screenshots/en-awake.png" alt="MacBatteryGuard Awake Tab" width="340" />
  <img src="Assets/screenshots/en-battery.png" alt="MacBatteryGuard Battery Tab" width="340" />
</p>

---

## Install with Your Agent

Paste this into Codex, Claude Code, OpenCode, Antigravity, or Kiro on your Mac:

```text
Install MacBatteryGuard and its bundled agent skill on my Mac. Follow https://raw.githubusercontent.com/bunnyloop7/MacBatteryGuard/main/docs/install-agent.md
```

Or install directly via **Homebrew**:

```zsh
brew install --cask bunnyloop7/tap/macbatteryguard
```

<sub>Current builds are ad-hoc signed (before paid Apple Developer ID notarization). If Gatekeeper blocks first launch, open <strong>System Settings → Privacy &amp; Security → Open Anyway</strong> or run <code>xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app</code> once.</sub>

<details>
<summary><strong>Manual install (.dmg), bundled Agent Skill, or build from source</strong></summary>

### Download `.dmg`
1. Download `MacBatteryGuard-*-arm64.dmg` (and optional `.sha256`) from [GitHub Releases](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest).
2. Verify checksum (optional): `shasum -a 256 -c MacBatteryGuard-*-arm64.dmg.sha256`
3. Drag `MacBatteryGuard.app` into `/Applications/`.
4. On first launch, clear quarantine once if prompted: `xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app`

### Install the Bundled Agent Skill
With Node.js installed, run:

```zsh
npx skills add /Applications/MacBatteryGuard.app/Contents/Resources/Skills/macbatteryguard --skill macbatteryguard -g -a '*'
```

### Build from Source (Command Line Tools Only, No Full Xcode)

```zsh
swift run macbatteryguardd probe
swift run macbatteryguardd selftest
bash scripts/build-app.sh
cp -R dist/MacBatteryGuard.app /Applications/
```

</details>

---

## Closed-Lid Awake & Coding Agents (No Root Required)

- **Unprivileged closed-lid hold:** Uses `caffeinate -ims` plus IOKit clamshell sleep hold (`kPMSetClamshellSleepState`) with a child watcher process. Unlike `pmset disablesleep 1` utilities, it needs no administrator password and restores normal sleep automatically when stopped, exited, or killed.
- **Automatic prompt detection:** Keeps CPU and network awake only while a prompt is actively running in **Codex, Claude Code, Antigravity, OpenCode, or Kiro** (desktop apps and CLIs; idle open apps are ignored), plus optional triggers for watched apps, CPU load (`30/50/70%`), active audio/calls, or external displays.
- **Built-in thermal & battery cutoffs:** Stops sleep prevention automatically on critical overheating or when battery drops to your cutoff (default `20%`), with optional stop-on-unplug (15s dock-glitch debounce). Keep the MacBook ventilated; never put an active MacBook in a closed bag.
- **Experimental closed-lid display awake (default off, unverified across hardware):** For GUI/browser agents, an opt-in toggle keeps display awake with the lid closed, attempts to dim a lone built-in screen to 0%, persists the original brightness to disk, and restores it on reopen, stop, or app relaunch unless you raised brightness manually (if the app is not relaunched after a crash, press the MacBook brightness-up key to restore manually).

### Use from Agents or Terminal (`awake` JSON CLI)

The bundled CLI talks to the running menu bar app over a user-only Unix socket (`~/Library/Caches/com.bunnyloop7.mbg/app.sock`, `0700` dir, `0600` socket, `getpeereid` verified). No root or Helper required.

```zsh
CLI="/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd"

$CLI awake status --json       # read-only state (exit 69 if app is closed)
$CLI awake ensure 2h --json    # start or extend without shortening an existing timer
$CLI awake preflight --json    # require exit 0 + readyToCloseLid: true before closing lid
$CLI awake stop --session <id> --json
$CLI awake schema              # full JSON contract & exit codes
```

With the bundled skill installed, start a new chat and ask:
- *"Keep my Mac awake for 2 hours while tests run. Can I close the lid?"*
- *"Is MacBatteryGuard keeping my Mac awake, and how much battery is left?"*

---

## Battery Longevity Protection

Leaving a MacBook plugged in overnight for long agent runs accelerates wear through **high voltage (100%), heat during charging, and micro-cycling**. MacBatteryGuard handles both sides in one app.

| One-Click Preset | Desk 60% *(requires Helper)* | Portable 80% *(default)* |
| :--- | :--- | :--- |
| Best for | Mostly plugged in (~1 unplug/week) | Daily mix of desk & battery |
| Charge Limit / Sailing | `60%` (`50–60%` Sailing) | `80%` (`70–80%` Sailing) |
| Thermal Guard | Heat pause `36°C` / resume `33°C` (+ optional Cold Guard `<5°C`) | Same |
| Top Up (`100%`) | 1-click Top Up, auto-resets after `4h` or unplug | Same |
| Sleep charging | Pauses charging while asleep | Safe `80%` cap on macOS 27+/FW |
| Low Power Mode | Auto below `20%` on battery | Auto below `20%` on battery |

### Platform Support Matrix

| Feature | macOS 27+ (No Helper) | macOS 27+ + Helper | macOS 26 or earlier + Helper |
| :--- | :--- | :--- | :--- |
| Closed-lid Awake, Agent Auto-Awake & `awake` CLI | Supported | Supported | Supported |
| Charge Limit | `80%–100%` (macOS native) | `50%–100%` | `50%–100%` (direct SMC) |
| Top Up (`100%` + auto-reset) | Supported | Supported | Supported |
| Sailing · Heat/Cold Guard · Pause · Discharge · Calibration | — | Supported | Supported |
| MagSafe LED · Auto Low/High Power Mode | — | Supported | Supported |
| Pause Charging While Asleep / App Closed | — | Supported | Asleep only |

<details>
<summary><strong>Full feature set: Automation, CLI, Shortcuts, Monitoring &amp; Hardware Scope</strong></summary>

- **Manual Battery Controls:** `1%` slider (`50–100%`), Sailing lower bound (`40–95%`), Heat/Cold Guard thresholds, 1-click Top Up (`80/90/100%`), Pause, Discharge (`20–95%`), and 4-stage plugged-in Calibration (`100% → 15% → 100% → limit`) with crash/reboot recovery.
- **Monitoring & Throttling:** Real-time and `5/15/30m` Power Flow averages, `24h/7d` telemetry & 3-year daily health charts, BMS vs OS gauge drift analysis, Energy Impact Apps with 1-click **E-Core background throttling** on battery, and high-drain alerts.
- **Auto Profiles & Schedules:** Switch policies automatically by external display, charger wattage, local network gateway fingerprint, or time window, plus weekday/one-time schedules with daemon handoff deduplication.
- **Battery Helper CLI (`macbatteryguardd`):** `status`, `limit <50-100>`, `auto`, `topup [55-100]`, `pause`, `discharge <20-95>`, `resume`, `calibrate [start|pause|resume|cancel]`, `powermode <auto|low|high>` (all support `--json`).
- **Apple Shortcuts URL Scheme:** `macbatteryguard://limit/85`, `auto`, `topup`, `topup/90`, `normal`, `pause`, `discharge/60`, `calibrate`, `powermode/auto|low|high`, `sailing/on|off`, `awake`, `awake/3`, `awake/off`.
- **Global Shortcuts (opt-in, no Accessibility permission):** `⌃⌥⌘T` Top Up · `⌃⌥⌘P` Pause/Resume · `⌃⌥⌘A` Awake · `⌃⌥⌘L` Low Power Mode.
- **Backup & Manual Update Check:** JSON settings backup/import, CSV history export, and strictly on-click **Check for Updates** in Settings (no automatic background requests).
- **Hardware Verification Scope (macOS 27.4, Apple Silicon):** Live hardware verified: `80–85%` limits, Helper-assisted `80%→75%` and `62%→60%` discharge & hold, pause, Sailing, Heat Guard, Low Power rules, MagSafe LED, and coding-agent `caffeinate` auto-awake. Full calibration cycles, macOS 26 and earlier SMC backends (`CHTE`/`CH0B`), user-level `awake` socket IPC, brightness recovery coordinator, and SemVer checker are verified via release build and the automated `selftest` suite. Closed-lid display-awake 0% dimming is marked experimental until verified across MacBook models.

</details>

---

## Security, Privacy & Limitations

- **Offline by default:** Zero telemetry and zero background network requests. Coding-agent detection reads only local turn markers and never reads prompt or conversation content. **Check for Updates** in Settings contacts GitHub Releases only when you click it.
- **Two-tier IPC:** `awake` CLI commands use a user-owned `0600` socket inside a `0700` directory (`getpeereid` verified) with no root privileges. The optional Root Helper (`/Library/PrivilegedHelperTools/com.bunnyloop7.macbatteryguardd`) listens on `/var/run/macbatteryguard.sock`, accepts only `root` or the active `/dev/console` user, and executes only fixed typed battery/power commands.
- **Signing & Control Center roadmap:** Releases are currently ad-hoc signed and built with Command Line Tools alone (no Xcode). Paid Apple Developer ID signing, Apple notarization, code-signature-verified helper IPC, and a macOS 27+ Control Center toggle extension (which requires an Apple Developer Team ID and App Groups entitlement) are planned for a future signed release.
- **Clean uninstall:**
  1. If you installed the optional Helper, remove it first in **Settings → Extended Control (Helper) → Remove** (or `sudo bash /Applications/MacBatteryGuard.app/Contents/Resources/uninstall-helper.sh`).
  2. Quit MacBatteryGuard and run `brew uninstall --cask macbatteryguard` (or move `/Applications/MacBatteryGuard.app` to Trash).
  3. *(Optional)* Remove local settings & history: `rm -rf ~/Library/Application\ Support/MacBatteryGuard ~/Library/Caches/com.bunnyloop7.mbg`.

<details>
<summary><strong>Troubleshooting &amp; Architecture</strong></summary>

- **Gatekeeper blocks launch:** Run `xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app` once, or use *System Settings → Privacy & Security → Open Anyway*.
- **Another battery app is installed (`AlDente`, `BatFi`, `Energiza`, `Battery Toolkit`, `batt`):** MacBatteryGuard pauses charge control automatically and provides removal steps in the warning banner.
- **Charged past limit while fully shut down:** Apple Silicon firmware does not hold custom charge limits while powered off; keep the Mac sleeping instead of shut down when plugged in.

```text
Assets/                         # AppIcon.icns and 4-language Retina screenshots
Skills/macbatteryguard/         # Bundled MIT Agent Skill (SKILL.md + LICENSE)
Sources/
├── CSMC/                       # 80-byte C ABI AppleSMC struct definitions
├── MacBatteryGuardCore/        # Charge limits, SMC, Telemetry, Policy, AgentAwake, LidSleepHold, AppControlProtocol, DisplayDimRecovery, VersionCheck
├── MacBatteryGuardDaemon/      # macbatteryguardd (root helper + battery & awake JSON CLI + selftest)
└── MacBatteryGuardApp/         # Native SwiftUI MenuBarExtra app (unprivileged, 4-language L10n)
scripts/                        # build-app.sh, package-release.sh, install-helper.sh, uninstall-helper.sh
```

</details>

## License

MIT License. See [LICENSE](LICENSE).
