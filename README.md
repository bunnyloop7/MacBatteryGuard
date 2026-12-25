# MacBatteryGuard

[English](#english) · [한국어](#한국어) · [日本語](#日本語) · [简体中文](#简体中文)

<p>
  <a href="https://github.com/bunnyloop7/MacBatteryGuard/releases/latest"><img src="https://img.shields.io/github/v/release/bunnyloop7/MacBatteryGuard?style=for-the-badge&logo=apple&label=Download&color=2da44e" alt="Download Latest Release" /></a>
  <a href="https://buymeacoffee.com/bunnyloop"><img src="https://img.shields.io/badge/Buy_me_a_coffee-FFDD00?style=for-the-badge&logo=buymeacoffee&logoColor=black" alt="Buy me a coffee" /></a>
</p>

---

## English

A free, open-source native SwiftUI macOS menu bar app for **Apple Silicon MacBooks (M1–M4+, macOS 14+ / Sequoia / Tahoe / 27+)** that combines **battery longevity protection** with **coding-agent & lid-closed sleep prevention**.

- **100% local & open source (MIT):** Zero telemetry, zero network requests, no account or subscription.
- **4-language UI:** English (default), 한국어, 日本語, 简体中文 — switchable live from the popover footer (`🌐`) or **Settings** (low-level OS/daemon hardware errors remain in system language/English).
- **macOS 27+ ready:** Uses macOS's built-in charge limit (`80–100%` without root Helper; `50–100%` and full charging controls with the optional Root Helper).

<p align="center">
  <img src="Assets/screenshots/en-battery.png" alt="MacBatteryGuard Battery Tab (English)" width="340" />
  <img src="Assets/screenshots/en-awake.png" alt="MacBatteryGuard Awake Tab (English)" width="340" />
</p>

---

### Quick Start (Download & Install)

> **Compatibility:** **Apple Silicon (`arm64`, M1–M4+) and macOS 14+ only.** Intel Macs are not supported.

#### Option A: Install via Homebrew (Recommended)

```zsh
brew install --cask bunnyloop7/tap/macbatteryguard
```

- **First launch (ad-hoc signed build):** Releases are currently **ad-hoc signed** (not notarized with a paid Apple Developer ID yet). If macOS Gatekeeper blocks first launch, clear the quarantine flag once in Terminal:

```zsh
xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
```

- **Upgrade / Uninstall later:** `brew upgrade --cask macbatteryguard` · `brew uninstall --cask macbatteryguard` *(if you installed the optional Root Helper, remove it first in **Settings** before uninstalling)*.

#### Option B: Download Installer (`.dmg`)

Download the latest Apple Silicon `.dmg` (and optional `.sha256` checksum) from [**GitHub Releases**](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest):

1. *(Optional)* Verify the download checksum in Terminal:

```zsh
shasum -a 256 -c MacBatteryGuard-*-arm64.dmg.sha256
```

2. Open `MacBatteryGuard-*-arm64.dmg` and drag `MacBatteryGuard.app` into **Applications**.
3. **First launch (ad-hoc signed build):** Releases are currently **ad-hoc signed** (not notarized with a paid Apple Developer ID yet; signed & notarized builds are planned later). If macOS Gatekeeper blocks first launch ("cannot be verified" or "damaged"), clear the download quarantine flag once in Terminal:

```zsh
xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
```

4. Launch `/Applications/MacBatteryGuard.app` (appears in the top menu bar).
5. **Recommended initial setup:**
   - Enable **Launch at login** (bottom-left of the popover) so schedules, history, and agent auto-awake stay active after reboots.
   - Click **Portable 80%** or **Desk 60%** in the top card.
   - To unlock `<80%` limits (including **Desk 60%**), Sailing, Heat Guard, discharge, calibration, MagSafe LED, and Power Modes — or to enable charge control on macOS 26 and earlier — click **Install Now** in **Settings** (or the top blue banner) and authorize once with Touch ID / admin password.

#### Option C: Build from Source

Requires only **macOS Command Line Tools (Swift 6+)** — no full Xcode required.

```zsh
# 1. Read-only hardware probe & self-test suite
swift run macbatteryguardd probe
swift run macbatteryguardd selftest

# 2. Build app bundle & install to /Applications (or run bash scripts/package-release.sh for a .dmg)
bash scripts/build-app.sh
cp -R dist/MacBatteryGuard.app /Applications/
```

Manual Root Helper install/test/remove via Terminal (optional — same action as the in-app **Settings** buttons):

```zsh
sudo bash scripts/install-helper.sh
sudo .build/release/macbatteryguardd test-low-limit   # macOS 27+: briefly tests 75% and restores
sudo bash scripts/uninstall-helper.sh
```

---

### Platform Support Matrix

| Feature | macOS 27+ (No Helper) | macOS 27+ + Helper | macOS 26 or earlier + Helper |
| :--- | :--- | :--- | :--- |
| Charge Limit | `80%–100%` | `50%–100%` | `50%–100%` |
| Control Backend | macOS Charge Limit | macOS Charge Limit | Direct SMC Control |
| Top Up (`100%` + auto-reset) | Supported | Supported | Supported |
| Sailing · Heat Guard · Pause · Discharge · Calibration | — | Supported | Supported |
| MagSafe LED · Auto Low/High Power Mode | — | Supported | Supported |
| Pause Charging While Asleep | — | Supported | Supported |
| Pause Charging While App Closed | — | Supported | — |
| After Quitting App | macOS holds limit | Helper keeps control | Restores normal charging |

On macOS 26 and earlier without the Helper, battery monitoring and sleep prevention remain active while charge-limit controls stay disabled until the Helper is installed. Intel Macs are not supported.

> **Hardware verification scope (macOS 27.4, Apple Silicon):** Verified live on hardware: `80–85%` limits, Helper-assisted plugged-in `80%→75%` and `62%→60%` discharge & hold, pause, Sailing idle/refill, Heat Guard, Low Power Mode rules, MagSafe LED values, and coding-agent `caffeinate` auto-awake. Full `100%→15%→100%` calibration cycles, Top Up auto-cancel, post-macOS-calibration actions, High Power Mode switching, global hotkeys, clamshell discharge, sleep-charging pause, and macOS 26 or earlier SMC direct backends (`CHTE`/`CH0B`) were verified via release build and the 75-case self-test suite.

---

### Usage Guide

#### 1. One-Click Longevity Presets (`Header Card`)
Targets the three main causes of Li-ion wear (**high voltage, high-temperature charging, and constant micro-cycling**) with instant **Undo** if you want to revert:

| Setting | Desk 60% *(requires Helper)* | Portable 80% *(default recommendation)* |
| :--- | :--- | :--- |
| Best for | Mostly plugged in (~1 unplug/week) | Daily mix of desk & battery |
| Charge Limit / Sailing | `60%` (`50–60%` Sailing) | `80%` (`70–80%` Sailing) |
| Heat Guard | Pause `36°C` / Resume `33°C` | Pause `36°C` / Resume `33°C` |
| Auto-drain above limit | ON | ON |
| Sleep charging | Pauses charging while asleep | Safe `80%` cap on macOS 27+/FW; pauses asleep on legacy SMC |
| Calibration reminder | Every `60 days` (non-forced) | Every `30 days` (non-forced) |
| Top Up auto-reset | `4 hours` after 100% (or unplug) | `4 hours` after 100% (or unplug) |
| Auto Low Power Mode | Below `20%` on battery | Below `20%` on battery |
| Awake safety & core alerts | Overheat/low-battery cutoff ON + 5 core alerts | Overheat/low-battery cutoff ON + 5 core alerts |

- **Going out / traveling:** Click **Top Up to 100%** in the **Battery** tab. It charges to `100%` and automatically returns to your normal limit when you unplug or after the configured timeout (`2 / 4 / 8h`).

#### 2. Manual Control, Discharge & Calibration (`Battery` Tab)
- **Manual Mode:** Quick profiles (`Desk 60%`, `Rec 80%`, `Bal 90%`, `100%`), `1%`-precision slider + `−`/`+` buttons (`50–100%`), custom Sailing lower bound (`40–95%`), independent Heat Guard pause/resume temperatures, and **Reset to Auto**.
- **Quick Actions:** **Top Up** (1-click `100%` or one-time `80% / 90% / 100%` target menu with 15s unplug glitch debounce), **Pause / Resume** (holds current level on adapter power), **Discharge** (drains to current limit or `20–90%` while plugged in), and **Calibrate**.
- **4-Stage Plugged-In Calibration:** Runs `100% → 15% → 100% → limit` with a live progress card, elapsed timer, **Pause / Resume**, and crash/reboot state persistence (recovers safely in paused state). Sleep is automatically prevented while calibrating; unplugging pauses it and reconnecting resumes. Overdue reminder banners can be snoozed for 7 days, stopping an overdue automatic calibration postpones it for 7 days, and **After macOS Calibration** (Settings) controls what happens after macOS performs its own periodic 100% calibration.
- **macOS 27 Reliability & Drift Protection:** Cross-checks `powerd` enforced limits and SMC `CHNC` / `PSTR` / `SBAP` live power readings to cleanly separate charging, discharging, and `0W` standby above limit, automatically nudges stalled charging, reapplies/alerts on sustained limit drift, and restores daemon-owned Power Modes on stop/uninstall.
- **Monitoring & Background App Throttling:** **Power Flow** (`Charger → Mac → Battery`, Live / `5 / 15 / 30 min` averages + weak-charger alert), **Multi-Metric Charts** (`24h / 7d` Charge, Temp, Power + daily Health & Cycles up to 3 years), **Energy Impact Apps** (Low/Med/High filter, background toggle, 1-click **E-Core background throttling** on battery, Quit button), and **Battery & Charger Info** (official vs raw BMS capacity, pack peak temp/voltage, charger rating & firmware).

#### 3. Sleep Prevention & Coding Agent Auto-Awake (`Awake` Tab)
- **Manual Sleep Prevention (Lid-Closed Built In):** Choose `1–12h` or **Keep On** (indefinite). Uses `caffeinate -ims` + native IOKit lid-sleep hold (no Helper or root required). The screen turns off normally, the built-in display sleeps automatically when you close the lid without an external monitor, and normal sleep is restored automatically when stopped or on quit.
- **Safety Auto-Stop (default ON):** Automatically turns off sleep prevention if the Mac overheats or battery drops to your cutoff (default `20%`). Uncheck to force running through heat/low battery (never store in a closed bag). Optional **Stop on unplug** (with 15s dock-glitch debounce).
- **Coding Agent & App/CPU Auto-Awake:** Keeps CPU & network awake **only while a prompt is actively running** in **Codex, Claude Code, Antigravity, OpenCode, or Kiro** (desktop apps & CLIs; idle open apps are ignored), or while any **watched app** is running / total **CPU load** stays above `30% / 50% / 70%` for 30s. Optionally toggle **Keep awake with lid closed while working**.
- **Extra Actions:** Stay awake until charge limit, stay awake during discharge/calibration (+ clamshell support), lock screen on lid close while awake, mute audio while display is off.

#### 4. Auto Profiles, Schedules, Power Modes, Shortcuts, CLI & Hotkeys (`Automate` & `Settings` Tabs)
- **Auto Profiles:** Automatically switch charge limits/Sailing/Power Mode based on **external display**, **charger wattage**, or **time window** (including overnight ranges), and automatically restore your base policy when conditions end. Includes 1-click templates (`External Display → 60%`, `Night 23:00–07:00 → 80%`).
- **Schedules:** Create weekday/daily/one-time rules or add 1-click templates (e.g. Weekday `07:00` Top Up, Overnight `23:00` `80%` limit, Weekend calibration). Missed rules run if the Mac wakes within 30 minutes. **Enable `Launch at login`** because schedules run while the app is open.
- **Power Modes (Helper):** Switch directly between **Low Power**, **Automatic**, and **High Power** (supported MacBook Pro), or set automatic rules (`On Battery`, `Below Level`, `On Charger`, `Always`).
- **Local CLI Control (`macbatteryguardd`):** Query status or control the running Helper from Terminal/scripts (all commands support `--json`, and changes sync back to the menu bar app): `status`, `limit <50-100>`, `auto`, `topup [55-100]`, `pause`, `discharge <20-95>`, `resume`, `calibrate [start|pause|resume|cancel]`, `powermode <auto|low|high>`.
- **Apple Shortcuts URL Scheme:** In **Shortcuts**, add **Open URLs** and paste any action below (or copy/test directly inside the **Automate** tab):

| Action | URL | Requires Helper? |
| :--- | :--- | :--- |
| Set Charge Limit (`50–100%`) | `macbatteryguard://limit/85` | `<80%` only (on macOS 27+) |
| Auto-Optimal (`80%` on native) | `macbatteryguard://auto` | macOS ≤ 26 only |
| Top Up (`100%` or `55–100%`) / Resume Normal | `macbatteryguard://topup` · `macbatteryguard://topup/90` · `macbatteryguard://normal` | `<80%` or macOS ≤ 26 |
| Pause / Discharge (`20–95%`) / Calibrate | `macbatteryguard://pause` · `macbatteryguard://discharge/60` · `macbatteryguard://calibrate` | Yes |
| Power Modes | `macbatteryguard://lowpower/on\|off` · `highpower/on\|off` · `powermode/auto\|low\|high` | Yes |
| Sailing Toggle | `macbatteryguard://sailing/on\|off` | Yes |
| Sleep Prevention (`1–12h` / on / off) | `macbatteryguard://awake/3` · `macbatteryguard://awake` · `macbatteryguard://awake/off` | No |

- **Optional Global Shortcuts** (enable in **Settings**, no Accessibility permission required):
  - `⌃⌥⌘T` — Toggle Top Up (`100%`)
  - `⌃⌥⌘P` — Pause / Resume Charging
  - `⌃⌥⌘A` — Toggle Manual Sleep Prevention
  - `⌃⌥⌘L` — Toggle Low Power Mode *(requires Helper)*
- **Backup & Export (`Settings`):** Export/import all rules and schedules as JSON, or export telemetry & daily health logs as CSV.

---

### Security, Privacy & Clean Uninstall

- **Privacy:** Runs 100% offline. Coding-agent detection checks only disk turn start/end status markers and never reads or stores prompt/conversation text.
- **Root Helper scope:** Installed at `/Library/PrivilegedHelperTools/com.bunnyloop7.macbatteryguardd` (root-owned, `0755`). Listens on `/var/run/macbatteryguard.sock`, accepts only `root` or the active local console user (`getpeereid` vs `/dev/console`), executes only fixed typed battery/power commands, and sanitizes all settings. Because ad-hoc builds have no Apple Team ID, the daemon does not enforce caller code-signature verification yet — any local process running as the signed-in console user can invoke those fixed battery/power commands (it cannot execute arbitrary shell commands).
- **Signing roadmap:** Current `.dmg` releases are ad-hoc signed so anyone can inspect the code, verify SHA-256, or build from source. Paid Apple Developer ID signing, Apple notarization, and code-signature-verified helper IPC are planned for a future release.
- **Uninstall completely:**
  1. Open **Settings → Extended Control (Helper) → Remove** (or run `sudo bash /Applications/MacBatteryGuard.app/Contents/Resources/uninstall-helper.sh`) — restores standard macOS charge limit and removes the LaunchDaemon.
  2. Quit MacBatteryGuard and move `/Applications/MacBatteryGuard.app` to Trash (or run `brew uninstall --cask macbatteryguard` if installed via Homebrew).
  3. *(Optional)* Remove saved settings & history: `rm -rf ~/Library/Application\ Support/MacBatteryGuard`.

---

### Troubleshooting & FAQ

- **Gatekeeper says the app "cannot be verified" or "is damaged":** Run `xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app` once in Terminal (on macOS 15+, Control-click "Open" no longer bypasses Gatekeeper; clearing quarantine or using *System Settings → Privacy & Security → Open Anyway* is required for ad-hoc signed builds).
- **Another battery app is running (`AlDente`, `BatFi`, `Energiza`, `Battery Toolkit`, `batt`):** MacBatteryGuard automatically pauses charge control to prevent conflicts. Click **Quit Conflicting Apps** on the yellow banner, and remove the other app's background helper if it stays active.
- **macOS charged past my limit on its own:** macOS 27+ periodically charges to 100% to recalibrate the battery gauge. Configure **After macOS Calibration** in **Settings** (`Drain back to limit`, `Hold without draining`, or `Continue full calibration`).
- **Schedules did not run:** Schedules execute inside the menu bar app — enable **Launch at login** in the popover footer so the app stays running.
- **Mac charged past limit while completely shut down:** Apple Silicon firmware cannot maintain custom charge limits while fully powered off; keep the Mac sleeping instead of shut down when plugged in.
- **macOS 26 or earlier:** Turn off **Optimized Battery Charging** under *System Settings → Battery → Battery Health (ⓘ)* and install the Helper in **Settings**.

---

### Architecture & SMC Backends

```text
Assets/
├── AppIcon.icns            # Native macOS app icon
└── screenshots/            # 4-language Retina UI screenshots (EN / KO / JA / ZH)
Sources/
├── CSMC/                   # 80-byte C ABI AppleSMC struct definitions (_Static_assert verified)
├── MacBatteryGuardCore/    # NativeChargeLimit·RootChargeLimit (macOS 27+), SMCClient, BatteryTelemetry, BatteryPolicyEngine, AgentActivity, AgentAwakeGuard, LidSleepHold, Automation, IPC
├── MacBatteryGuardDaemon/  # macbatteryguardd (root LaunchDaemon + probe/status/selftest/test-low-limit/release CLI)
└── MacBatteryGuardApp/     # Native SwiftUI MenuBarExtra GUI (unprivileged, 4-language L10n)
scripts/
├── build-app.sh            # Release build & dist/MacBatteryGuard.app bundler
├── package-release.sh      # Drag-and-drop .dmg installer + SHA256 packager
├── install-helper.sh       # LaunchDaemon installer (/Library/PrivilegedHelperTools)
└── uninstall-helper.sh     # Clean LaunchDaemon remover & charge-limit restorer
```

| Generation | Charge Control Key | Force Discharge Key | Thermal / LED |
| :--- | :--- | :--- | :--- |
| **macOS 27+ (e.g. M4 Pro)** | Unused (macOS Charge Limit) | Unused (lowers limit) | `TB0T`/`TB1T`/`TB2T`, `ACLC` |
| **macOS Tahoe** | `CHTE` (4-byte) | `CHIE` (`0x00` / `0x08`) | `TB0T`/`TB1T`/`TB2T`, `ACLC` |
| **Legacy Apple Silicon** | `CH0B` + `CH0C` (1-byte) | `CH0I` / `CH0J` (`0x00` / `0x01`) | `AppleSmartBattery`, `ACLC` |

---

## 한국어

**Apple Silicon MacBook(M1–M4+, macOS 14+ / Sequoia / Tahoe / 27+)** 의 **배터리 수명 극대화**와 **코딩 에이전트·덮개 닫힘 절전 방지**를 하나로 통합한 무료 오픈소스 네이티브 SwiftUI 메뉴바 앱입니다.

- **100% 로컬 · 오픈소스(MIT):** 네트워크 통신·텔레메트리·계정·구독이 전혀 없습니다.
- **4개국어 실시간 전환:** English(기본), 한국어, 日本語, 简体中文 — 팝오버 하단 `🌐` 메뉴 또는 **설정** 탭에서 재시작 없이 즉시 전환됩니다(OS·데몬 저수준 오류 문구는 시스템 언어·영문으로 표시됩니다).
- **macOS 27+ 대응:** macOS 내장 충전 제한을 활용합니다(Helper 없이 `80–100%`, 선택 Helper 설치 시 `50–100%` 및 전체 고급 충전 제어).

<p align="center">
  <img src="Assets/screenshots/ko-battery.png" alt="MacBatteryGuard 배터리 탭 (한국어)" width="340" />
  <img src="Assets/screenshots/ko-awake.png" alt="MacBatteryGuard 절전 방지 탭 (한국어)" width="340" />
</p>

---

### 빠른 시작 (다운로드 및 설치)

> **지원 기기:** **Apple Silicon (`arm64`, M1–M4+) 및 macOS 14 이상 전용**입니다. Intel Mac은 지원하지 않습니다.

#### 방법 A: Homebrew로 설치 (권장)

```zsh
brew install --cask bunnyloop7/tap/macbatteryguard
```

- **최초 실행 (ad-hoc 서명 빌드):** 현재 배포본은 유료 Apple Developer ID 공증 전 단계의 ad-hoc 서명 빌드입니다. 최초 실행 시 Gatekeeper 경고가 뜨면 터미널에서 아래 명령을 한 번만 실행합니다.

```zsh
xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
```

- **업데이트 / 제거:** `brew upgrade --cask macbatteryguard` · `brew uninstall --cask macbatteryguard` *(선택 Helper를 설치했다면 앱 제거 전에 **설정** 탭에서 Helper를 먼저 제거하세요)*.

#### 방법 B: 설치 파일 다운로드 (`.dmg`)

[**GitHub Releases**](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest)에서 최신 Apple Silicon용 `.dmg`(및 선택 `.sha256` 체크섬)를 내려받습니다.

1. *(선택)* 터미널에서 다운로드 파일 무결성 검증:

```zsh
shasum -a 256 -c MacBatteryGuard-*-arm64.dmg.sha256
```

2. `MacBatteryGuard-*-arm64.dmg`를 열고 `MacBatteryGuard.app`을 **응용 프로그램(Applications)** 폴더로 끌어다 놓습니다.
3. **최초 실행 (ad-hoc 서명 빌드):** 현재 배포본은 유료 Apple Developer ID 공증 전 단계의 **ad-hoc 서명** 빌드입니다(추후 Developer ID 등록 시 정식 서명·공증 빌드로 전환 예정). 최초 실행 시 macOS Gatekeeper 경고("확인할 수 없는 개발자" 또는 "손상됨")가 뜨면 터미널에서 아래 명령을 한 번만 실행해 다운로드 격리 속성을 해제합니다.

```zsh
xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
```

4. `/Applications/MacBatteryGuard.app`을 실행합니다(상단 메뉴 막대에 아이콘이 나타납니다).
5. **권장 초기 세팅:**
   - 팝오버 좌측 하단 **로그인 시 실행**을 켜 두면 재부팅 후에도 예약·기록·에이전트 자동 절전 방지가 유지됩니다.
   - 상단 카드에서 **이동 겸용 (80%)** 또는 **상시 거치 (60%)** 를 클릭합니다.
   - 80% 미만 제한(**상시 거치 60%** 포함)·Sailing·발열 보호·방전·보정·MagSafe LED·전원 모드를 쓰거나 macOS 26 이하에서 충전 제한을 쓰려면 **설정** 탭(또는 상단 파란 배너)에서 **바로 설치**를 눌러 Touch ID 또는 관리자 암호로 Helper를 설치합니다.

#### 방법 C: 소스에서 직접 빌드

전체 Xcode 없이 **macOS Command Line Tools (Swift 6+)** 만으로 빌드됩니다.

```zsh
# 1. 읽기 전용 하드웨어 점검 및 셀프테스트
swift run macbatteryguardd probe
swift run macbatteryguardd selftest

# 2. 앱 번들 빌드 및 설치 (.dmg 생성은 bash scripts/package-release.sh)
bash scripts/build-app.sh
cp -R dist/MacBatteryGuard.app /Applications/
```

터미널에서 수동으로 Helper를 설치·테스트·제거할 때(앱 **설정** 탭 버튼과 동일 동작):

```zsh
sudo bash scripts/install-helper.sh
sudo .build/release/macbatteryguardd test-low-limit   # macOS 27+: 75% 적용을 잠시 시험 후 복원
sudo bash scripts/uninstall-helper.sh
```

---

### macOS 버전별 지원 범위

| 기능 | macOS 27 이상 (Helper 없음) | macOS 27 이상 + Helper | macOS 26 이하 + Helper |
| :--- | :--- | :--- | :--- |
| 충전 제한 | `80%–100%` | `50%–100%` | `50%–100%` |
| 제어 수단 | macOS 충전 제한 | macOS 충전 제한 | SMC 직접 제어 |
| Top Up (`100%` · 자동 해제) | 지원 | 지원 | 지원 |
| Sailing · 발열 보호 · 일시정지 · 방전 · 보정 | 미지원 | 지원 | 지원 |
| MagSafe LED · 저전력/고성능 모드 자동 전환 | 미지원 | 지원 | 지원 |
| 잠자는 동안 충전 멈추기 | 미지원 | 지원 | 지원 |
| 앱 종료 시 충전 멈추기 | 미지원 | 지원 | 미지원 |
| 앱 종료 후 | macOS가 제한 유지 | Helper가 계속 제어 | 기본 충전으로 복원 |

macOS 26 이하에서 Helper가 없으면 배터리 모니터링과 절전 방지 기능만 동작하며, 충전 제한 컨트롤은 Helper 설치 전까지 비활성 상태로 안전하게 잠깁니다. Intel Mac은 지원하지 않습니다.

> **실제 맥 확인 범위 (macOS 27.4, Apple Silicon):** `80–85%` 제한, Helper를 통한 `80%→75%` 및 `62%→60%` 방전·유지, 일시정지, Sailing 대기·재충전, 발열 보호, 저전력 규칙, MagSafe LED 값, 코딩 에이전트 실행 중 `caffeinate` 자동 절전 방지를 실기 확인했습니다. 전체 `100%→15%→100%` 보정 사이클, Top Up 자동 해제, macOS 자동 보정 후속 동작, 고성능 모드 실전환, 전역 단축키, 클램쉘 방전, 수면 중 충전 중지, macOS 26 이하 SMC 직접 제어(`CHTE`/`CH0B`)는 릴리스 빌드 및 75개 셀프테스트로 검증했습니다.

---

### 사용법 총정리

#### 1. 원클릭 수명 세팅 (`상단 카드`)
리튬이온 배터리 열화의 3대 원인(**고전압 유지 · 고온 충전 · 미세 재충전**)을 한 번에 차단하며, 적용 직후 **되돌리기(Undo)** 로 이전 설정을 복구할 수 있습니다.

| 항목 | 상시 거치 (60%) *(Helper 필요)* | 이동 겸용 (80%) *(기본 권장)* |
| :--- | :--- | :--- |
| 추천 사용 패턴 | 일주일 1회 이하 분리·데스크 거치 | 거치와 외출을 자주 오가는 일상 |
| 충전 상한 / Sailing | `60%` (`50–60%` Sailing) | `80%` (`70–80%` Sailing) |
| 발열 보호 | `36°C` 멈춤 / `33°C` 재개 | `36°C` 멈춤 / `33°C` 재개 |
| 상한 초과 자동 방전 | 켜짐 | 켜짐 |
| 잠자기 중 충전 | 잠자는 동안 충전 멈춤 | macOS 27+/펌웨어 `80%` 안전 유지 (구형 SMC는 멈춤) |
| 보정 권장 주기 | `60일` 알림(강제 실행 아님) | `30일` 알림(강제 실행 아님) |
| Top Up 자동 복귀 | 100% 도달 후 `4시간` (또는 분리 시) | 100% 도달 후 `4시간` (또는 분리 시) |
| 저전력 모드 자동 전환 | 배터리 `20%` 이하 | 배터리 `20%` 이하 |
| 안전 해제 · 알림 | 과열/저배터리 자동 해제 켜짐 + 핵심 알림 5종 | 과열/저배터리 자동 해제 켜짐 + 핵심 알림 5종 |

- **긴 외출·출장 전:** **배터리** 탭에서 **외출용 Top Up (100%)** 만 누르면 됩니다. 100%까지 충전된 뒤 케이블을 빼거나 설정한 시간(`2/4/8시간`)이 지나면 원래 제한으로 자동 복귀합니다.

#### 2. 수동 제어 · 방전 · 보정 · 모니터링 (`배터리` 탭)
- **수동 세부 설정:** 빠른 프로파일(`거치 60%` · `추천 80%` · `균형 90%` · `100%`), `1%` 단위 슬라이더와 `−`/`+` 버튼(`50–100%`), Sailing 하한(`40–95%`), 발열 멈춤/재개 온도 개별 조절, **오토 최적값 복원**.
- **빠른 동작:** **Top Up**(원클릭 `100%` 및 1회성 `80%·90%·100%` 목표 충전, 충전기 순간 분리 15초 유예), **일시정지 / 다시 충전**(현재 잔량 고정 후 어댑터 직결), **방전**(충전기 연결 상태에서 현재 제한 또는 `20–90%`까지 방전), **보정**.
- **플러그인 4단계 보정:** `100% → 15% → 100% → 제한` 순서로 자동 진행되며 진행률 카드, 경과 시간, **일시정지 / 재개**, 상태 영속화(재시작 시 일시정지 상태로 안전 복구)를 지원합니다. 보정 중에는 절전이 자동 방지되고, 충전기를 빼면 잠시 대기했다가 다시 꽂으면 이어집니다. 보정 주기 배너는 **7일 뒤 알림**으로 미룰 수 있고, 주기가 지나 자동으로 시작된 보정을 중지하면 7일 뒤로 미뤄지며, **설정** 탭에서 **macOS 자동 보정 후 동작**을 고를 수 있습니다.
- **macOS 27 실집행 검증 · 드리프트 보호:** `powerd` 실집행 한도와 SMC `CHNC`·`PSTR`·`SBAP` 실전력을 함께 검증해 상한 초과 시 충전·방전·`0W` 대기를 정확히 분리하고, 충전 고착 자동 재개 넛지, 제한 이탈 자동 재적용·경고, 종료 시 자동 전원 모드 원복을 수행합니다.
- **모니터링 및 백그라운드 앱 스로틀링:** **전력 흐름**(실시간 및 `5/15/30분` 이동평균 + 저출력 충전기 경고), **다중 그래프**(`24시간/7일` 잔량·온도·전력 + 최대 3년 일별 수명·사이클 추이), **전력을 많이 쓰는 앱**(민감도 3단계·백그라운드 포함·배터리 모드 **효율 코어 스로틀링 토글**·종료 버튼), **배터리·충전기 상세 정보**(공식 용량 vs 원시 BMS 용량, 출고 후 최고 온도/전압, 어댑터 출력·펌웨어).

#### 3. 절전 방지 및 코딩 에이전트·앱·CPU 자동 절전 방지 (`절전 방지` 탭)
- **직접 절전 방지 (덮개 닫힘 통합):** `1–12시간` 또는 **계속 유지**를 누르면 화면은 평소처럼 꺼지고 **덮개를 닫아도** 작업이 계속됩니다(Helper·관리자 권한 불필요). 외장 모니터가 없으면 덮개를 닫을 때 내장 화면을 자동으로 끄며, 중지하거나 앱을 종료하면 macOS 기본 동작으로 복원됩니다.
- **과열·저배터리 자동 해제(기본 켜짐):** 맥이 과열되거나 배터리가 기준(기본 `20%`) 이하로 떨어지면 자동으로 끕니다. 끝까지 실행해야 하면 체크를 해제할 수 있습니다(닫힌 가방 보관 금지). **충전기 빠지면 끄기**(15초 순간 분리 유예 포함)도 지원합니다.
- **코딩 에이전트 · 앱 · CPU 자동 절전 방지:** **Codex, Claude Code, Antigravity, OpenCode, Kiro**가 **실제로 프롬프트를 실행하는 동안에만** 절전을 막거나, 등록한 **감시 앱**이 실행 중일 때 / 전체 **CPU 사용률**이 30초 이상 `30%·50%·70%`를 넘을 때 자동으로 절전을 방지합니다. 원하면 **작업 중 덮개를 닫아도 유지**를 켤 수 있습니다.
- **추가 동작:** 충전 상한 도달까지 절전 방지, 방전·보정 중 절전 방지 및 클램쉘 허용, 절전 방지 중 덮개 닫을 때 화면 잠금, 화면 꺼짐 시 음소거.

#### 4. 자동 프로파일 · 예약 · 전원 모드 · 단축어 · CLI · 단축키 (`자동화` · `설정` 탭)
- **자동 프로파일:** **외장 모니터 연결**, **충전기 출력(W)**, **시간 구간**(자정 넘김 포함)에 따라 충전 제한·Sailing·전원 모드를 자동 전환하고, 조건이 해제되면 원래 정책으로 자동 복귀합니다(`외장 모니터 연결 → 60%`, `야간 23:00–07:00 → 80%` 원클릭 템플릿 제공).
- **예약:** 요일·시각별 자동 규칙 또는 1클릭 템플릿(평일 07:00 Top Up, 매일 23:00 80% 제한, 주말 보정 등)을 추가·수정합니다. 잠자기로 놓친 예약도 30분 내 깨어나면 실행됩니다. **예약은 앱이 실행 중일 때 동작하므로 하단의 `로그인 시 실행`을 켜 두세요.**
- **전원 모드 (Helper):** **저전력 · 자동 · 고성능**(지원 MacBook Pro) 직접 전환 및 자동 규칙(`배터리 사용 중`, `기준 잔량 이하`, `충전기 연결 중`, `항상`).
- **로컬 CLI 제어 (`macbatteryguardd`):** 터미널·스크립트에서 실행 중인 Helper를 직접 제어·조회할 수 있으며(`--json` 지원, 변경 사항은 메뉴바 앱에도 자동 역동기화): `status`, `limit <50-100>`, `auto`, `topup [55-100]`, `pause`, `discharge <20-95>`, `resume`, `calibrate [start|pause|resume|cancel]`, `powermode <auto|low|high>`.
- **Apple 단축어 URL 연동:** Apple **단축어** 앱에서 **URL 열기** 동작에 아래 주소를 넣거나 **자동화** 탭에서 바로 복사·테스트할 수 있습니다.

| 동작 | URL 주소 | Helper 필요 여부 |
| :--- | :--- | :--- |
| 충전 제한 설정 (`50–100%`) | `macbatteryguard://limit/85` | `80%` 미만만 필요 (macOS 27+) |
| 오토 수명 최적화 (네이티브 `80%`) | `macbatteryguard://auto` | macOS 26 이하만 |
| Top Up (`100%` 또는 `55–100%`) / 평소 충전 복귀 | `macbatteryguard://topup` · `macbatteryguard://topup/90` · `macbatteryguard://normal` | `80%` 미만 또는 macOS 26 이하 |
| 일시정지 / 방전 (`20–95%`) / 보정 | `macbatteryguard://pause` · `macbatteryguard://discharge/60` · `macbatteryguard://calibrate` | 필요 |
| 전원 모드 전환 | `macbatteryguard://lowpower/on\|off` · `highpower/on\|off` · `powermode/auto\|low\|high` | 필요 |
| Sailing 전환 | `macbatteryguard://sailing/on\|off` | 필요 |
| 절전 방지 (`1–12시간` / 켜기 / 끄기) | `macbatteryguard://awake/3` · `macbatteryguard://awake` · `macbatteryguard://awake/off` | 불필요 |

- **전역 단축키** (**설정**에서 켜기, 손쉬운 사용 권한 불필요):
  - `⌃⌥⌘T` — Top Up (`100%`) 전환
  - `⌃⌥⌘P` — 충전 일시정지 / 재개
  - `⌃⌥⌘A` — 직접 절전 방지 켜기 / 끄기
  - `⌃⌥⌘L` — 저전력 모드 전환 *(Helper 필요)*
- **백업 및 내보내기 (`설정`):** 모든 설정·예약을 JSON으로 백업/복원하고, 배터리 기록과 일별 수명 추이를 CSV로 저장합니다.

---

### 보안 · 프라이버시 · 깔끔한 제거

- **프라이버시:** 100% 오프라인 동작. 코딩 에이전트 감지는 디스크의 턴 시작/종료 상태 표시만 읽으며 대화 원문을 읽거나 저장하지 않습니다.
- **Root Helper 보안 범위:** `/Library/PrivilegedHelperTools/com.bunnyloop7.macbatteryguardd`에 설치되며, `/var/run/macbatteryguard.sock`에서 `root` 또는 현재 맥 콘솔 사용자(`getpeereid` ↔ `/dev/console`)의 고정된 배터리·전원 명령만 허용하고 모든 입력값을 범위 검증합니다. 현재 ad-hoc 서명에는 Apple Team ID가 없어 호출 앱의 코드서명 검증은 수행하지 않으므로, 로그인한 콘솔 사용자의 다른 로컬 프로세스도 고정된 배터리·전원 제어 명령을 보낼 수 있습니다(임의 셸 명령 실행은 불가).
- **서명·공증 계획:** 현재 `.dmg`는 유료 Apple Developer ID 등록 전 단계의 ad-hoc 서명 빌드입니다. `.dmg.sha256` 검증 또는 소스 직접 빌드를 이용할 수 있으며, 추후 Developer ID 등록 후 정식 서명·공증 및 호출자 코드서명 검증으로 업데이트될 예정입니다.
- **완전 제거 방법:**
  1. **설정 → 확장 제어 (Helper) → 제거** 클릭(또는 `sudo bash /Applications/MacBatteryGuard.app/Contents/Resources/uninstall-helper.sh`) — macOS 기본 충전 제한을 복원하고 LaunchDaemon을 깨끗이 제거합니다.
  2. 앱을 종료한 뒤 `/Applications/MacBatteryGuard.app`을 휴지통으로 이동합니다(Homebrew로 설치한 경우 `brew uninstall --cask macbatteryguard`).
  3. *(선택)* 설정·기록 파일 삭제: `rm -rf ~/Library/Application\ Support/MacBatteryGuard`.

---

### 문제 해결 (FAQ)

- **"확인할 수 없는 개발자" 또는 "앱이 손상됨" 경고가 뜰 때:** macOS 15 이상에서는 우클릭 "열기"로 Gatekeeper를 넘길 수 없으므로 최초 1회 터미널에서 `xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app`을 실행하거나 *시스템 설정 → 개인정보 보호 및 보안 → 그래도 열기*를 이용해 주세요.
- **다른 배터리 앱(`AlDente`, `BatFi`, `Energiza`, `Battery Toolkit`, `batt`)과 충돌할 때:** 충돌 배너의 **충돌 앱 종료**를 누르고, 백그라운드 Helper가 남아 있다면 해당 앱에서 Helper를 제거해 주세요.
- **제한을 넘겨 100%까지 충전될 때:** macOS 27+가 배터리 게이지 보정을 위해 가끔 자체 100% 충전을 수행할 수 있습니다. **설정 → macOS 자동 보정 후 동작**에서 이후 동작을 지정할 수 있습니다.
- **예약이 실행되지 않을 때:** 예약은 메뉴바 앱 실행 중에 동작합니다. 팝오버 좌측 하단의 **로그인 시 실행**을 켜 두세요.
- **전원을 완전히 껐을 때 제한이 유지되지 않을 때:** Apple Silicon 하드웨어 특성상 완전 종료 상태에서는 충전 제한을 유지할 수 없습니다. 충전기를 꽂아 둘 때는 종료 대신 잠자기 상태를 유지하세요.
- **macOS 26 이하 사용 시:** *시스템 설정 → 배터리 → 배터리 성능 상태 (ⓘ)* 에서 **최적화된 배터리 충전**을 끄고 **설정** 탭에서 Helper를 설치하세요.

---

## 日本語

**Apple Silicon MacBook（M1–M4+、macOS 14+ / Sequoia / Tahoe / 27+）** 向けに、**バッテリー長寿命保護**と**コーディングエージェント・蓋閉じスリープ防止**を一体化した無料・オープンソース（MIT）のネイティブ SwiftUI メニューバーアプリです。

- **100% ローカル動作:** 通信・テレメトリ・アカウント登録なし。
- **4言語ライブ切替:** English（既定）・한국어・日本語・简体中文 — 下部 `🌐` または**設定**タブから再起動なしで即切替。
- **macOS 27+ 対応:** macOS 標準の充電上限を利用（Helper なしで `80–100%`、任意 Helper 導入で `50–100%` と全充電機能）。

<p align="center">
  <img src="Assets/screenshots/ja-battery.png" alt="MacBatteryGuard バッテリータブ (日本語)" width="340" />
  <img src="Assets/screenshots/ja-awake.png" alt="MacBatteryGuard スリープ防止タブ (日本語)" width="340" />
</p>

### クイックスタート（インストール）

#### 方法 A: Homebrew でインストール（推奨）

```zsh
brew install --cask bunnyloop7/tap/macbatteryguard
```

初回起動時に Gatekeeper でブロックされた場合（ad-hoc 署名ビルドのため）、ターミナルで一度だけ `xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app` を実行してください。更新は `brew upgrade --cask macbatteryguard` です。

#### 方法 B: インストーラーをダウンロード（`.dmg`）

[**GitHub Releases**](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest) から最新の Apple Silicon 用 `.dmg` を取得します。

1. *(任意)* SHA-256 を検証：`shasum -a 256 -c MacBatteryGuard-*-arm64.dmg.sha256`
2. `MacBatteryGuard-*-arm64.dmg` を開き、`MacBatteryGuard.app` を **アプリケーション (Applications)** にドラッグします。
3. **初回起動（ad-hoc 署名ビルド）:** 現在は有料 Apple Developer ID 公証前の ad-hoc 署名ビルドです（将来的に Developer ID 署名・公証へ移行予定）。Gatekeeper にブロックされた場合は、ターミナルで一度だけ以下を実行してください。

```zsh
xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
```

4. `/Applications/MacBatteryGuard.app` を起動し、左下の**ログイン時に起動**をオンにします。
5. 上部カードで **携帯兼用 (80%)** または **常時接続 (60%)** を選択します。80% 未満制限・Sailing・発熱保護・放電・キャリブ・電源モードを使う場合（または macOS 26 以下）は、**設定**タブの**すぐインストール**から Touch ID／管理者パスワードで Helper を導入できます。

#### 方法 C: ソースからビルド（Command Line Tools のみ・フル Xcode 不要）

```zsh
swift run macbatteryguardd probe
swift run macbatteryguardd selftest
bash scripts/build-app.sh
cp -R dist/MacBatteryGuard.app /Applications/
```

### 対応環境・機能一覧

| 機能 | macOS 27+（Helper なし） | macOS 27+ + Helper | macOS 26 以下 + Helper |
| :--- | :--- | :--- | :--- |
| 充電上限 | `80%–100%` | `50%–100%` | `50%–100%` |
| 制御方式 | macOS 充電制限 | macOS 充電制限 | SMC 直接制御 |
| Top Up（`100%`・自動解除） | 対応 | 対応 | 対応 |
| Sailing・発熱保護・一時停止・放電・キャリブ | 非対応 | 対応 | 対応 |
| MagSafe LED・低電力/高出力モード自動切替 | 非対応 | 対応 | 対応 |
| スリープ中の充電停止 | 非対応 | 対応 | 対応 |
| アプリ終了中の充電停止 | 非対応 | 対応 | 非対応 |
| アプリ終了後 | macOS が上限維持 | Helper が継続制御 | 通常充電へ復帰 |

macOS 26 以下で Helper 未導入時は監視とスリープ防止のみ動作し、充電制限操作は安全のため無効化されます。Intel Mac 非対応。

> **実機確認範囲（macOS 27.4）:** `80–85%` 上限、Helper による `80%→75%`・`62%→60%` 放電・維持、一時停止、Sailing、発熱保護、低電力ルール、MagSafe LED 値、エージェント稼働時の `caffeinate` 動作を実機検証済み。全工程キャリブ、Top Up 自動解除、macOS 自動補正後動作、高出力実切替、グローバルショートカット、クラムシェル放電、スリープ中停止、macOS 26 以下 SMC 直接制御はビルドと 75 件のセルフテストで検証済みです。

### 主な使い方

- **ワンクリック長寿命プリセット（Undo 対応）:**
  - **常時接続 (60%)（Helper 必要）:** `50–60%` Sailing・`36°C/33°C` 発熱保護・スリープ中停止・超過自動放電・60日キャリブ通知・Top Up 4h 自動解除・20% 低電力。外出前だけ **Top Up** を押します。
  - **携帯兼用 (80%)（標準推奨）:** `70–80%` Sailing・`36°C/33°C` 発熱保護・スリープ安全上限・30日キャリブ通知・Top Up 4h 自動解除・20% 低電力。
- **手動制御・キャリブレーション・バッテリー保護強化:** `50–100%` 1% 刻み設定、1回目標残量充電（`80% / 90% / 100%`・瞬断15秒猶予）、一時停止、目標残量放電、4段階プラグインキャリブ（一時停止/再開・再起動時の状態永続化対応）、macOS 27 `powerd`/`CHNC`/`PSTR`/`SBAP` 検証による0W待機判定・ドリフト自動再適用・充電再開ナッジ、電力フロー、24時間/7日＆日次容量グラフ、高消費電力アプリのバッテリー駆動時**バックグラウンド E-Core 制限**、競合ツールの残存検出＆削除ガイド。
- **スリープ防止 & エージェント・アプリ・CPU 自動防止:** 手動 `1–12時間`／無期限（画面消灯・蓋閉じ対応・過熱/低残量自動停止 ON 既定）、**Codex・Claude Code・Antigravity・OpenCode・Kiro** の実行中自動防止に加え、指定**監視アプリ**実行中や**CPU使用率**しきい値（`30%/50%/70%`・30秒継続）による自動防止に対応。
- **自動プロファイル・自動化・CLI・バックアップ:** 外部ディスプレイ・充電器出力・時間帯（深夜またぎ対応）による**自動プロファイル**（条件解除で自動復元）、曜日/時刻スケジュール、低電力/高出力自動切替（終了時復元）、ローカル CLI（`macbatteryguardd status|limit|auto|topup|pause|discharge|resume|calibrate|powermode [--json]`、アプリへ自動逆同期）、Apple ショートカット URL（`topup/90` 追加）、グローバルショートカット（`⌃⌥⌘T/P/A/L`）、JSON バックアップ／CSV 出力。

### アンインストール・注意事項
- **アンインストール:** **設定 → 拡張制御 (Helper) → 削除**（または `sudo bash scripts/uninstall-helper.sh`）で標準充電へ戻してデーモンを削除し、`MacBatteryGuard.app` をゴミ箱へ移します（Homebrew で導入した場合は `brew uninstall --cask macbatteryguard`）。
- **競合アプリ:** `AlDente`・`BatFi`・`Energiza`・`Battery Toolkit`・`batt` との同時使用は避け、警告バナーの終了ボタンを使用してください。
- **完全シャットダウン時:** Apple Silicon の仕様上、完全電源オフ中は充電上限を維持できません。

---

## 简体中文

专为 **Apple Silicon MacBook（M1–M4+，macOS 14+ / Sequoia / Tahoe / 27+）** 打造的免费开源（MIT）原生 SwiftUI 菜单栏应用，将**电池长寿命保护**与**编程代理及合盖防休眠**融为一体。

- **100% 本地运行：** 无联网、无遥测、无账号与订阅。
- **4 语言实时切换：** English（默认）、한국어、日本語、简体中文 — 在底部 `🌐` 或**设置**页即时切换，无需重启。
- **适配 macOS 27+：** 利用 macOS 内置充电上限（无需 Helper 即可 `80–100%`；安装可选 Helper 后解锁 `50–100%` 及全部高级充电控制）。

<p align="center">
  <img src="Assets/screenshots/zh-battery.png" alt="MacBatteryGuard 电池页 (简体中文)" width="340" />
  <img src="Assets/screenshots/zh-awake.png" alt="MacBatteryGuard 防休眠页 (简体中文)" width="340" />
</p>

### 快速开始（下载与安装）

#### 方式 A：通过 Homebrew 安装（推荐）

```zsh
brew install --cask bunnyloop7/tap/macbatteryguard
```

由于当前为 ad-hoc 签名版本，若首次打开被 Gatekeeper 拦截，在终端执行一次 `xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app` 即可。后续更新执行 `brew upgrade --cask macbatteryguard`。

#### 方式 B：下载安装包（`.dmg`）

前往 [**GitHub Releases**](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest) 下载最新的 Apple Silicon `.dmg` 安装包：

1. *(可选)* 校验 SHA-256：`shasum -a 256 -c MacBatteryGuard-*-arm64.dmg.sha256`
2. 打开 `MacBatteryGuard-*-arm64.dmg`，将 `MacBatteryGuard.app` 拖入 **应用程序 (Applications)**。
3. **首次启动（ad-hoc 签名）：** 当前版本尚未购买 Apple Developer ID 公证，使用 ad-hoc 签名发布（后续加入开发者计划后将提供正式签名与公证版）。若首次打开被 Gatekeeper 拦截，在终端执行一次以下命令即可：

```zsh
xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
```

4. 启动 `/Applications/MacBatteryGuard.app`，并开启左下角**登录时启动**。
5. 在顶部选择**移动兼顾 (80%)** 或**常驻电源 (60%)**；如需低于 80% 上限、Sailing、过热保护、放电、校准、电源模式（或使用 macOS 26 及以下系统），在**设置**页点击**立即安装**，通过触控 ID 或管理员密码安装 Helper。

#### 方式 C：源码编译（仅需 Command Line Tools，无需完整 Xcode）

```zsh
swift run macbatteryguardd probe
swift run macbatteryguardd selftest
bash scripts/build-app.sh
cp -R dist/MacBatteryGuard.app /Applications/
```

### 系统支持矩阵

| 功能 | macOS 27+（无 Helper） | macOS 27+ + Helper | macOS 26 及以下 + Helper |
| :--- | :--- | :--- | :--- |
| 充电上限 | `80%–100%` | `50%–100%` | `50%–100%` |
| 控制后端 | macOS 充电限制 | macOS 充电限制 | SMC 直接控制 |
| Top Up（`100%` · 自动恢复） | 支持 | 支持 | 支持 |
| Sailing · 过热保护 · 暂停 · 放电 · 校准 | 不支持 | 支持 | 支持 |
| MagSafe 指示灯 · 自动低电量/高功率模式 | 不支持 | 支持 | 支持 |
| 休眠时暂停充电 | 不支持 | 支持 | 支持 |
| 退出应用后暂停充电 | 不支持 | 支持 | 不支持 |
| 退出应用后 | macOS 保持上限 | Helper 持续接管 | 恢复正常充电 |

在 macOS 26 及以下未安装 Helper 时，仅启用电池监控与防休眠，充电限制控件保持禁用以避免误操作。不支持 Intel Mac。

> **实机验证范围（macOS 27.4）：** 已实机验证 `80–85%` 上限、Helper 插电 `80%→75%` 与 `62%→60%` 放电保持、暂停、Sailing、过热保护、低电量规则、MagSafe 指示灯值及代理防休眠 `caffeinate`；完整 4 阶段校准、Top Up 超时恢复、macOS 自动校准后行为、高功率实机切换、全局快捷键、合盖放电、休眠暂停及 macOS 26 以下 SMC 后端已通过构建与 75 项单元测试验证。

### 核心用法指南

- **一键护电方案（支持撤销 Undo）：**
  - **常驻电源 (60%)（需 Helper）：** `50–60%` Sailing、`36°C/33°C` 过热保护、休眠暂停充电、超限自动放电、60 天校准提醒、Top Up 4 小时恢复、20% 低电量模式。外出前点一次 **Top Up** 即可。
  - **移动兼顾 (80%)（默认推荐）：** `70–80%` Sailing、`36°C/33°C` 过热保护、休眠安全上限、30 天校准提醒、Top Up 4 小时恢复、20% 低电量模式。
- **手动微调、校准与 macOS 27 稳健性强化：** `50–100%` 1% 步进、单次目标电量充电（`80% / 90% / 100%` 及 15 秒瞬断防抖）、暂停、指定电量放电、插电 4 阶段校准（支持暂停/恢复与重启持久化恢复）、基于 `powerd`/`CHNC`/`PSTR`/`SBAP` 的超限 0W 待机精准识别、偏移自动重设告警与停充恢复微调、功率流向与多维图表、电池模式下高耗电应用**后台能效核降频**、冲突工具残留检测与卸载指南。
- **防休眠与代理/应用/CPU 自动防休眠：** 手动 `1–12 小时`或持续保持（熄屏且支持合盖运行、默认开启过热/低电量安全停止），支持 **Codex、Claude Code、Antigravity、OpenCode、Kiro** 运行期自动防休眠，以及指定**监控应用**或 **CPU 负载**（`30%/50%/70%` 持续 30 秒）自动触发防休眠。
- **自动情景配置、定时、CLI 与备份：** 按外接显示器、充电器功率或时间段（支持跨午夜）自动切换上限并在条件解除后自动恢复原策略，定时任务与低电量/高功率自动切换（退出时自动还原），本地 CLI 控制（`macbatteryguardd status|limit|auto|topup|pause|discharge|resume|calibrate|powermode [--json]` 并与菜单栏应用双向同步），Apple 快捷指令 URL（新增 `topup/90`）、全局快捷键（`⌃⌥⌘T/P/A/L`）、JSON 备份与 CSV 导出。

### 卸载与注意事项
- **完整卸载：** 在**设置 → 扩展控制 (Helper) → 卸载**（或执行 `sudo bash scripts/uninstall-helper.sh`）恢复默认充电限制并移除守护进程，随后将 `/Applications/MacBatteryGuard.app` 移至废纸篓（通过 Homebrew 安装则运行 `brew uninstall --cask macbatteryguard`）。
- **冲突应用：** 请勿与 `AlDente`、`BatFi`、`Energiza`、`Battery Toolkit`、`batt` 同时运行，可通过顶部横幅一键退出。
- **完全关机限制：** 受 Apple Silicon 硬件机制限制，完全关机期间无法维持自定义充电上限。

---

## License

MIT License — see [LICENSE](LICENSE).
