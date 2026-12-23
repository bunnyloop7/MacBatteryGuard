# MacBatteryGuard

[English](#english) · [한국어](#한국어) · [日本語](#日本語) · [简体中文](#简体中文)

---

## English

A native SwiftUI macOS menu bar app for Apple Silicon MacBooks (M1–M4+, macOS Sequoia / Tahoe / 27+) that combines **battery longevity protection** with **coding-agent sleep prevention**.

- **Interface languages:** English (default), 한국어, 日本語, 简体中文 — switchable live from the popover footer (`🌐`) or **Settings** (low-level OS/daemon hardware error messages remain in system language/English).
- **macOS 27+ ready:** Uses macOS's built-in charge limit (`80–100%` without root Helper; `50–100%` and full charging controls with the optional Helper).

### Platform Support Matrix

| Feature | macOS 27+ | macOS 27+ + Helper | macOS 26 or earlier + Helper |
| :--- | :--- | :--- | :--- |
| Charge Limit | `80%–100%` | `50%–100%` | `50%–100%` |
| Backend | macOS Charge Limit | macOS Charge Limit | Direct SMC Control |
| Top Up (`100%` + auto-reset) | Supported | Supported | Supported |
| Sailing · Heat Guard · Pause · Discharge · Calibration | — | Supported | Supported |
| MagSafe LED · Auto Low/High Power Mode | — | Supported | Supported |
| Pause Charging While Asleep | — | Supported | Supported |
| Pause Charging While App Closed | — | Supported | — |
| After Quitting App | macOS holds limit | Helper keeps control | Restores normal charging |

On macOS 26 and earlier without the Helper, battery telemetry and sleep prevention remain available.

Notes for macOS 27+:
- When charge is above your limit, macOS drains down to the limit even while plugged in (toggleable in Settings when Helper is installed).
- Without the Helper, the app remembers your chosen limit and restores it on launch and wake if changed elsewhere. Change limits inside the app rather than System Settings.
- Top Up started without Helper returns to your prior limit after reaching 100% and unplugging, or when quitting the app.
- If another charge-limiting app is detected, MacBatteryGuard pauses charge control to avoid conflicts and offers a one-click quit button.
- macOS may occasionally charge past your limit to recalibrate the gauge.

> **Hardware verification scope (macOS 27.4):** Verified live on Apple Silicon: 80–85% limits, Helper-assisted plugged-in 80%→75% discharge and hold, pause, Sailing idle/refill, Heat Guard, Low Power Mode rules, and MagSafe LED values. Full 100%→15%→100% calibration cycles, Top Up auto-cancel, post-macOS-calibration actions, High Power Mode switching, global hotkeys, clamshell discharge, and sleep-charging pause were verified via build and unit self-tests.

### Key Features

#### 1. One-Click Longevity Presets & Auto-Optimal Mode
Targets the three main causes of Li-ion wear (**high voltage, high-temperature charging, and constant micro-cycling**) with instant **Undo**:
- **Desk 60% (mostly plugged in, ~1 unplug/week; requires Helper):** `50–60%` Sailing, `36°C / 33°C` Heat Guard, pause charging while asleep, auto-drain above limit, `60-day` calibration reminder (non-forced), `Top Up 4h` auto-reset, `20%` Low Power trigger, overheat/low-battery awake safety ON, and core alerts. Click **Top Up** before long outings.
- **Portable 80% (mixed desk & mobile use — default Auto-Optimal):** `70–80%` Sailing, `36°C / 33°C` Heat Guard, sleep-safe 80% cap (allows overnight charging up to 80% on macOS 27+/firmware hysteresis; pauses asleep on legacy SMC), `30-day` calibration reminder, `Top Up 4h` auto-reset, `20%` Low Power trigger, awake safety ON, and core alerts. Works both with and without Helper.
- **One-Click Top Up (`100%`):** Temporarily charges to 100% before travel and reverts automatically on unplug or after 2 / 4 / 8 hours.
- **4-Stage Plugged-In Calibration:** `100% → 15% → 100% → limit` with progress card, overdue reminder banner with 7-day snooze, and configurable **After macOS Calibration** behavior.

#### 2. Manual Custom Mode
- Quick profiles (`Desk 60%`, `Rec 80%`, `Bal 90%`, `100%`), `1%`-precision limit (`50–100%`) with `−`/`+` buttons, custom Sailing lower bound (`40–95%`), independent Heat Guard pause/resume temperatures, MagSafe LED sync, Pause, Discharge to target, and **Reset to Auto**.

#### 3. Coding Agent Auto-Awake
- Keeps the Mac awake **only while prompts are actively running** in **Codex, Claude Code, Antigravity, OpenCode, and Kiro** (desktop apps & CLIs; idle open apps are ignored).
- Reads only turn start/end markers on disk — never reads or stores conversation text.
- Display turns off normally while CPU & network stay active (`caffeinate -ims`). Optional lid-closed keep-awake while agents work.

#### 4. Manual Sleep Prevention (Lid-Closed Built In)
- Keep awake for **1–12 hours** or **Indefinitely** — clicking starts sleep prevention with display sleep intact and **lid-closed operation included** (no Helper or root required; restored automatically on quit).
- **Auto-stop on overheat or low battery (default ON):** Stops automatically on critical heat or below your battery cutoff (default `20%`). Uncheck if you deliberately want it to keep running through heat/low battery (avoid closed bags). Optional immediate stop on unplug.
- Optional extras: stay awake until charge limit, stay awake during discharge/calibration (+ clamshell support), lock screen on lid close while awake, mute audio when display sleeps.

#### 5. Telemetry, Charts, Alerts, Hotkeys & Export
- **Power Flow** (`Charger → Mac → Battery`) with Live and `5 / 15 / 30 min` rolling averages + weak-charger alert.
- **Multi-Metric Charts:** `24h / 7d` **Charge (%), Temp (°C/°F), Power (W)** and long-term daily **Health (%) & Cycles**.
- **Energy Impact Apps** (Low/Med/High sensitivity, background process toggle, Quit button) and detailed battery/BMS/charger diagnostics.
- **10 configurable macOS notifications**, menu bar display customization, optional **Global Shortcuts** (`⌃⌥⌘T/P/A/L`, no Accessibility permission required), **JSON settings backup/restore**, and **CSV history export**.

#### 6. Automation (Schedules, Power Modes & Shortcuts)
- **Schedules:** Run limits, Auto-Optimal, Top Up, Discharge, Calibration, Sleep Prevention, or Power Mode changes on chosen days/times (with presets, editing, next-run preview, and 30-minute wake grace).
- **Power Modes:** Direct switch and automatic rules for **Low Power Mode** and supported MacBook Pro **High Power Mode**.
- **Apple Shortcuts URL Scheme:** Trigger via `Open URL`:
  - `macbatteryguard://limit/85` · `auto` · `topup` · `normal` · `pause` · `discharge/60` · `calibrate`
  - `macbatteryguard://lowpower/on|off` · `highpower/on|off` · `powermode/auto|low|high` · `sailing/on|off`
  - `macbatteryguard://awake/3` · `awake` · `awake/off`

### Download & Install

#### Option A: Download Installer (`.dmg`, Recommended)

Download the latest Apple Silicon `.dmg` from [**GitHub Releases**](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest):

1. Open `MacBatteryGuard-*-arm64.dmg` and drag `MacBatteryGuard.app` into **Applications**.
2. Because releases are currently ad-hoc signed (not notarized with a paid Apple Developer ID), if macOS Gatekeeper blocks first launch, clear the download quarantine flag once in Terminal:

```zsh
xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
```

3. Open `/Applications/MacBatteryGuard.app`. For optional `<80%` limits, Sailing, Heat Guard, discharge, calibration, and Power Modes, click **Install Now** in **Settings** (or the top banner) to install the Root Helper with Touch ID / admin password.

#### Option B: Build from Source

Requires only **macOS Command Line Tools (Swift 6+)** — no full Xcode needed.

```zsh
# 1. Read-only hardware probe & self-tests
swift run macbatteryguardd probe
swift run macbatteryguardd selftest

# 2. Build app bundle & install to /Applications (or run bash scripts/package-release.sh for a .dmg)
bash scripts/build-app.sh
cp -R dist/MacBatteryGuard.app /Applications/
```

**Root Helper (optional on macOS 27+, one-time):** Launch `/Applications/MacBatteryGuard.app` and click **Install Now / Reinstall / Remove** in Settings (or the top banner) to apply directly with Touch ID / admin password (runs only scripts bundled inside the app). Or install manually from Terminal:

```zsh
sudo bash scripts/install-helper.sh
# Test <80% support on macOS 27+ (briefly tests 75% and restores):
sudo .build/release/macbatteryguardd test-low-limit
# Remove Helper:
sudo bash scripts/uninstall-helper.sh
```

> **Note:** Ad-hoc signed builds installed in user-writable `/Applications` should only be run from a build you trust.

### Architecture & SMC Backends

```text
Sources/
├── CSMC/                   # 80-byte C ABI AppleSMC struct definitions (_Static_assert verified)
├── MacBatteryGuardCore/    # NativeChargeLimit·RootChargeLimit (macOS 27+), SMCClient, BatteryTelemetry, BatteryPolicyEngine, AgentActivity, AgentAwakeGuard, LidSleepHold, Automation, IPC
├── MacBatteryGuardDaemon/  # macbatteryguardd (root LaunchDaemon + probe/status/selftest/test-low-limit CLI)
└── MacBatteryGuardApp/     # Native SwiftUI MenuBarExtra GUI (unprivileged, 4-language L10n)
scripts/
├── build-app.sh            # Release build & dist/MacBatteryGuard.app bundler
├── package-release.sh      # Drag-and-drop .dmg installer + SHA256 packager
├── install-helper.sh       # LaunchDaemon installer (/Library/PrivilegedHelperTools)
└── uninstall-helper.sh     # Clean LaunchDaemon remover
```

| Generation | Charge Control Key | Force Discharge Key | Thermal / LED |
| :--- | :--- | :--- | :--- |
| **macOS 27+ (e.g. M4 Pro)** | Unused (macOS Charge Limit) | Unused (lowers limit) | `TB0T`/`TB1T`/`TB2T`, `ACLC` |
| **macOS Tahoe** | `CHTE` (4-byte) | `CHIE` (`0x00` / `0x08`) | `TB0T`/`TB1T`/`TB2T`, `ACLC` |
| **Legacy Apple Silicon** | `CH0B` + `CH0C` (1-byte) | `CH0I` / `CH0J` (`0x00` / `0x01`) | `AppleSmartBattery`, `ACLC` |

### Important Notes
- **Quit conflicting apps:** Do not run `AlDente`, `BatFi`, `Energiza`, or `batt` simultaneously; quit them from the in-app conflict banner or remove them.
- **macOS 26 and earlier:** Turn off **Optimized Battery Charging** under *System Settings → Battery → Battery Health (ⓘ)*.
- **Shut down caveat:** Apple Silicon Macs cannot keep a charge limit while completely powered off.

---

## 한국어

Apple Silicon MacBook(M1–M4+, macOS Sequoia / Tahoe / 27+)의 **배터리 수명 극대화**와 **코딩 에이전트 실행 중 절전 방지**를 하나로 통합한 네이티브 SwiftUI 메뉴바 앱입니다.

- **지원 언어:** English(기본), 한국어, 日本語, 简体中文 — 팝오버 하단 `🌐` 메뉴 또는 **설정** 탭에서 재시작 없이 즉시 전환할 수 있습니다(OS·데몬 저수준 하드웨어 오류 문구는 시스템 언어·영문으로 표시됩니다).
- **macOS 27+ 지원:** macOS 내장 충전 제한을 활용합니다(Helper 없이 `80–100%`, Helper 설치 시 `50–100%` 및 전체 고급 충전 기능).

### macOS 버전별 지원 범위

| 기능 | macOS 27 이상 | macOS 27 이상 + Helper | macOS 26 이하 + Helper |
| :--- | :--- | :--- | :--- |
| 충전 제한 | `80%–100%` | `50%–100%` | `50%–100%` |
| 제어 수단 | macOS 충전 제한 | macOS 충전 제한 | SMC 직접 제어 |
| Top Up (`100%` · 자동 해제) | 지원 | 지원 | 지원 |
| Sailing · 발열 보호 · 일시정지 · 방전 · 보정 | 미지원 | 지원 | 지원 |
| MagSafe LED · 저전력/고성능 모드 자동 전환 | 미지원 | 지원 | 지원 |
| 잠자는 동안 충전 멈추기 | 미지원 | 지원 | 지원 |
| 앱 종료 시 충전 멈추기 | 미지원 | 지원 | 미지원 |
| 앱 종료 후 | macOS가 제한 유지 | Helper가 계속 제어 | 기본 충전으로 복원 |

macOS 26 이하에서 Helper가 없으면 배터리 모니터링과 절전 방지 기능만 동작합니다.

macOS 27 이상 참고 사항:
- 잔량이 제한보다 높으면 충전기를 꽂아도 제한까지 배터리를 먼저 사용합니다(Helper가 있으면 설정에서 끌 수 있음).
- Helper 없이 쓸 때는 고른 제한을 기억해 앱 실행 및 잠자기 해제 시 되돌려 알려 줍니다. 제한은 시스템 설정이 아닌 앱에서 바꿔 주세요.
- Helper 없이 시작한 Top Up은 100% 도달 후 케이블 분리 또는 앱 종료 시 이전 제한으로 복귀합니다.
- 다른 배터리 제한 앱이 감지되면 충돌을 막기 위해 제어를 잠시 멈추고 배너에서 바로 종료할 수 있습니다.

> **실제 맥 확인 범위 (macOS 27.4):** 80–85% 제한, Helper를 통한 80%→75% 방전·유지, 일시정지, Sailing 대기·재충전, 발열 보호, 저전력 규칙, MagSafe LED 값을 실기 확인했습니다. 전체 100%→15%→100% 보정 사이클, Top Up 자동 해제, macOS 자동 보정 후속 동작, 고성능 모드 실전환, 전역 단축키, 클램쉘 방전, 수면 중 충전 중지는 빌드 및 셀프 테스트로 검증했습니다.

### 주요 기능

#### 1. 원클릭 수명 세팅 2종 & 오토 수명 최적화
리튬이온 배터리 열화의 3대 원인(**고전압 유지 · 고온 충전 · 미세 재충전**)을 차단하며, 적용 직후 **되돌리기(Undo)** 를 지원합니다.
- **상시 거치 (60%) — 일주일 1회 이하 분리·데스크 거치용 (Helper 필요):** `50–60%` Sailing · `36°C/33°C` 발열 보호 · **잠자는 동안 충전 멈춤** · 상한 초과 시 자동 방전 · **60일** 보정 권장 알림(강제 아님) · Top Up 4시간 자동 복귀 · 20% 저전력 전환 · 과열/저배터리 안전 해제 켜짐 · 핵심 보호 알림. 긴 외출 전에는 **Top Up**만 누르면 됩니다.
- **이동 겸용 (80%) — 거치·외출 겸용 기본 권장:** `70–80%` Sailing · `36°C/33°C` 발열 보호 · 잠자기 중 안전 상한 유지(macOS 27+/펌웨어 히스테리시스는 80%까지 야간 충전 허용, 구형 SMC는 잠자기 중 멈춤) · **30일** 보정 권장 알림 · Top Up 4시간 자동 복귀 · 20% 저전력 전환 · 안전 해제 켜짐 · 핵심 보호 알림. Helper 유무와 관계없이 동작합니다.
- **외출용 Top Up (`100%`):** 외출 전 100%까지 충전하고 케이블 분리 또는 2·4·8시간 경과 후 원래 제한으로 복귀합니다.
- **플러그인 4단계 보정:** `100% → 15% → 100% → 제한` 진행률 카드, 주기 도래 배너(7일 스누즈), macOS 자체 보정 후 후속 동작 선택.

#### 2. 수동 커스텀 설정
- 빠른 프로파일(`거치 60%` · `추천 80%` · `균형 90%` · `100%`), `1%` 단위 상한(`50–100%`) 및 `−`/`+` 버튼, Sailing 하한(`40–95%`), 발열 정지/재개 온도 독립 조절, MagSafe LED, 일시정지·방전·보정, **오토 최적값 복원**.

#### 3. 코딩 에이전트 자동 절전 방지
- **Codex, Claude Code, Antigravity, OpenCode, Kiro**가 **프롬프트를 실제로 실행하는 동안에만** 절전을 막습니다(앱을 켜 두기만 한 대기 상태 제외).
- 디스크의 작업 시작/종료 표시만 확인하며 대화 내용은 읽거나 저장하지 않습니다.
- 화면은 평소처럼 꺼지고 CPU·네트워크만 유지(`caffeinate -ims`)하며, 원하면 에이전트 작업 중 덮개 닫힘 유지도 켤 수 있습니다.

#### 4. 직접 절전 방지 (덮개 닫힘 통합)
- **1~12시간** 또는 **계속 유지** 버튼을 누르면 화면은 꺼진 채 **덮개를 닫아도** 작업이 이어집니다(Helper·관리자 권한 불필요, 앱 종료 시 원복).
- **과열·저배터리 시 자동 해제(기본 켜짐):** 과열되거나 배터리가 설정 기준(기본 20%) 이하로 떨어지면 자동으로 끕니다. 체크를 해제하면 과열·저배터리 상황에서도 끝까지 유지할 수 있습니다(가방 보관 주의). 충전기 분리 시 즉시 끄기 지원.
- 추가 동작: 제한 도달까지 절전 방지, 방전·보정 중 절전 방지 및 클램쉘 허용, 덮개 닫을 때 화면 잠금, 화면 꺼짐 시 음소거.

#### 5. 모니터링 · 그래프 · 알림 · 단축키 · 백업
- **전력 흐름**(실시간 및 5·15·30분 이동평균), 저출력 충전기 경고.
- **다중 그래프:** 최근 24시간·7일 **잔량(%) · 온도(°C/°F) · 전력(W)** 및 일별 **수명(%)·사이클 추이**.
- 전력을 많이 쓰는 앱(민감도 3단계, 백그라운드 포함, 종료 버튼) 및 상세 배터리·BMS·충전기 정보.
- 10종 macOS 알림, 메뉴 막대 커스텀 표시, 전역 단축키(`⌃⌥⌘T/P/A/L`, 손쉬운 사용 권한 불필요), **설정 JSON 백업/복원**, **기록 CSV 내보내기**.

#### 6. 자동화 (예약 · 전원 모드 · 단축어)
- **예약:** 요일·시각별 자동 실행, 템플릿, 수정, 다음 실행 시각 표시, 잠자기 후 30분 내 보정 실행.
- **전원 모드:** 저전력·고성능(지원 MacBook Pro) 수동 전환 및 자동 규칙.
- **단축어 URL:** `macbatteryguard://limit/85`, `auto`, `topup`, `normal`, `pause`, `discharge/60`, `calibrate`, `lowpower/on|off`, `highpower/on|off`, `powermode/auto|low|high`, `sailing/on|off`, `awake/3`, `awake`, `awake/off`.

### 다운로드 및 설치

#### 방법 A: 설치 파일 다운로드 (`.dmg`, 권장)

[**GitHub Releases**](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest)에서 최신 Apple Silicon용 `.dmg` 설치 파일을 내려받습니다.

1. `MacBatteryGuard-*-arm64.dmg`를 열고 `MacBatteryGuard.app`을 **응용 프로그램(Applications)** 폴더로 끌어다 놓습니다.
2. 현재 배포본은 유료 Apple Developer ID 공증 대신 ad-hoc 서명 빌드입니다. 최초 실행 시 macOS Gatekeeper 경고가 뜨면 터미널에서 아래 명령을 한 번 실행해 다운로드 격리 속성을 해제합니다.

```zsh
xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
```

3. `/Applications/MacBatteryGuard.app`을 실행합니다. 80% 미만 제한·Sailing·발열 보호·방전·보정·전원 모드를 쓰려면 **설정** 탭(또는 상단 배너)에서 **바로 설치**를 눌러 Touch ID·관리자 암호로 Helper를 설치합니다.

#### 방법 B: 소스에서 직접 빌드

Xcode 전체 없이 **macOS Command Line Tools (Swift 6+)** 만으로 빌드됩니다.

```zsh
swift run macbatteryguardd probe
swift run macbatteryguardd selftest
bash scripts/build-app.sh
cp -R dist/MacBatteryGuard.app /Applications/
```

**Root Helper 설치 (macOS 27 이상은 선택, 최초 1회):** `/Applications/MacBatteryGuard.app` 실행 후 **설정** 탭(또는 상단 배너)에서 **바로 설치 / 다시 설치 / 제거**를 누르면 Touch ID·관리자 암호로 터미널 없이 적용됩니다. 터미널 수동 실행:

```zsh
sudo bash scripts/install-helper.sh
sudo .build/release/macbatteryguardd test-low-limit   # macOS 27+ 80% 미만 테스트
sudo bash scripts/uninstall-helper.sh                # 제거
```

> **참고:** ad-hoc 서명 빌드는 신뢰할 수 있는 직접 빌드만 `/Applications`에 설치해 사용하세요.

### 주의 사항
- **충돌 앱 종료:** `AlDente`, `BatFi`, `Energiza`, `batt` 등 다른 충전 제한 앱과 동시에 실행하지 마세요.
- **macOS 26 이하:** *시스템 설정 → 배터리 → 배터리 성능 상태 (ⓘ)* 에서 **최적화된 배터리 충전**을 꺼 주세요.
- **완전 종료 시:** Apple Silicon 맥은 전원을 완전히 끄면 하드웨어 특성상 충전 제한이 유지되지 않습니다.

---

## 日本語

Apple Silicon MacBook（M1–M4+、macOS Sequoia / Tahoe / 27+）向けの、**バッテリー長寿命保護**と**コーディングエージェント稼働中のスリープ防止**を一体化したネイティブ SwiftUI メニューバーアプリです。

- **対応言語:** English（デフォルト）・한국어・日本語・简体中文 — ポップオーバー下部の `🌐` または**設定**タブから再起動なしで即時に切り替えられます（OS・デーモンの低レベルエラーは英語/システム言語のまま表示されます）。
- **macOS 27+ 対応:** macOS 標準の充電上限を利用（Helper なしで `80–100%`、Helper 導入で `50–100%` と全充電機能）。

### 対応環境・機能一覧

| 機能 | macOS 27 以上 | macOS 27 以上 + Helper | macOS 26 以下 + Helper |
| :--- | :--- | :--- | :--- |
| 充電上限 | `80%–100%` | `50%–100%` | `50%–100%` |
| 制御方式 | macOS 充電制限 | macOS 充電制限 | SMC 直接制御 |
| Top Up（`100%`・自動解除） | 対応 | 対応 | 対応 |
| Sailing・発熱保護・一時停止・放電・キャリブ | 非対応 | 対応 | 対応 |
| MagSafe LED・低電力/高出力モード自動切替 | 非対応 | 対応 | 対応 |
| スリープ中の充電停止 | 非対応 | 対応 | 対応 |
| アプリ終了中の充電停止 | 非対応 | 対応 | 非対応 |
| アプリ終了後 | macOS が上限維持 | Helper が継続制御 | 通常充電へ復帰 |

macOS 26 以下で Helper 未導入の場合は、バッテリー監視とスリープ防止のみ動作します。

> **実機確認範囲（macOS 27.4）:** 80–85% 上限、Helper による電源接続下での 80%→75% 放電・維持、一時停止、Sailing 待機・再充電、発熱保護、低電力ルール、MagSafe LED 値を実機検証済み。100%→15%→100% 全工程、Top Up 自動解除、macOS 自動補正後処理、高出力切替、グローバルショートカット、クラムシェル放電、スリープ充電停止はビルドおよびセルフテストで検証しています。

### 主な機能

#### 1. ワンクリック長寿命プリセット & 自動最適モード
リチウムイオン劣化の3大要因（**高電圧維持・高温充電・微小再充電の繰り返し**）を抑え、適用直後の**元に戻す（Undo）**にも対応します。
- **常時接続 (60%) — 週1回以下の持ち出し・デスク据置向け（Helper 必要）:** `50–60%` Sailing・`36°C/33°C` 発熱保護・**スリープ中の充電停止**・上限超過時の自動放電・**60日**キャリブ推奨通知・Top Up 4時間自動解除・20%低電力切替・過熱/低残量安全停止ON・保護通知。外出前のみ **Top Up** を押してください。
- **携帯兼用 (80%) — デスクと持ち出し兼用の標準推奨:** `70–80%` Sailing・`36°C/33°C` 発熱保護・スリープ時安全上限維持（macOS 27+/FW ヒステリシスは夜間 80% まで許可、旧 SMC はスリープ停止）・**30日**キャリブ推奨通知・Top Up 4時間自動解除・20%低電力切替・安全停止ON・保護通知。Helper の有無を問わず利用できます。
- **Top Up（`100%`）:** 外出前に一時的に満充電し、電源切断または 2・4・8 時間後に元の制限へ戻ります。
- **4段階キャリブレーション:** 接続のまま `100% → 15% → 100% → 上限` を実行（進捗カード・7日スヌーズ・macOS 自動補正後動作設定）。

#### 2. 手動詳細設定
- クイック設定（`据置 60%`・`推奨 80%`・`余裕 90%`・`100%`）、`1%` 刻みの上限（`50–100%`）と `−`/`+` ボタン、Sailing 下限（`40–95%`）、発熱停止/再開温度、MagSafe LED、一時停止・放電・キャリブレーション、**推奨値へ戻す**。

#### 3. コーディングエージェント自動スリープ防止
- **Codex・Claude Code・Antigravity・OpenCode・Kiro** が**プロンプトを実際に実行中の間だけ**スリープを防ぎます（起動中の待機状態は対象外）。
- ディスク上の開始・終了マーカーのみを参照し、会話内容は読み取り・保存しません。
- 画面は通常通り消灯し CPU と通信のみ維持（`caffeinate -ims`）。作業中の蓋閉じ維持も選択可能です。

#### 4. 手動スリープ防止（蓋閉じ対応統合）
- **1〜12時間**または**無期限**ボタンを押すだけで、画面は消灯したまま**蓋を閉じても**処理を継続します（Helper・管理者権限不要、アプリ終了で復元）。
- **過熱・低残量で自動解除（標準ON）:** 過熱や設定残量（既定 20%）以下で自動停止。チェックを外すと過熱・残量切れまで強制維持できます（バッグ収納厳禁）。電源切断時の即時停止にも対応。
- 追加動作：上限到達までスリープ防止、放電・キャリブ中のスリープ防止/クラムシェル許可、蓋閉じ時ロック、画面消灯中ミュート。

#### 5. グラフ・監視・通知・書き出し
- **電力フロー**（現在および 5・15・30分移動平均）と充電器出力不足アラート。
- **グラフ:** 直近 24時間・7日の**残量 (%)・温度 (°C/°F)・電力 (W)** および日次**最大容量 (%)・サイクル推移**。
- 高消費電力アプリ一覧、BMS/充電器詳細、10種類の macOS 通知、メニューバー表示カスタム、グローバルショートカット（`⌃⌥⌘T/P/A/L`、アクセシビリティ権限不要）、**設定 JSON バックアップ/復元**、**履歴 CSV 書き出し**。

#### 6. 自動化（スケジュール・電源モード・ショートカット）
- 曜日・時刻指定スケジュール（テンプレート・編集・次回表示・復帰30分猶予）、低電力・高出力モード自動切替、Apple ショートカット URL スキーム（`macbatteryguard://limit/85`, `auto`, `topup`, `normal`, `pause`, `discharge/60`, `calibrate`, `lowpower/on|off`, `highpower/on|off`, `powermode/auto|low|high`, `sailing/on|off`, `awake/3`, `awake`, `awake/off`）。

### ダウンロードとインストール

#### 方法 A: インストーラーをダウンロード（`.dmg`、推奨）

[**GitHub Releases**](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest) から最新の Apple Silicon 用 `.dmg` をダウンロードします。

1. `MacBatteryGuard-*-arm64.dmg` を開き、`MacBatteryGuard.app` を **アプリケーション (Applications)** へドラッグします。
2. 現在は有料 Apple Developer ID による公証なしの ad-hoc 署名ビルドです。初回起動時に macOS Gatekeeper でブロックされた場合は、ターミナルで一度だけ次を実行してください。

```zsh
xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
```

3. `/Applications/MacBatteryGuard.app` を起動します。80% 未満の上限・Sailing・発熱保護・放電・キャリブ・電源モードを使う場合は、**設定**タブ（または上部バナー）の**すぐインストール**から Touch ID・管理者パスワードで Helper を導入できます。

#### 方法 B: ソースからビルド

フル Xcode 不要、**macOS Command Line Tools（Swift 6+）** のみでビルドできます。

```zsh
swift run macbatteryguardd probe
swift run macbatteryguardd selftest
bash scripts/build-app.sh
cp -R dist/MacBatteryGuard.app /Applications/
```

**Root Helper（macOS 27 以上は任意・初回のみ）:** `/Applications/MacBatteryGuard.app` を起動し、**設定**タブ（または上部バナー）の**すぐインストール / 再インストール / 削除**から Touch ID・管理者パスワードで直接実行できます。手動コマンド：

```zsh
sudo bash scripts/install-helper.sh
sudo .build/release/macbatteryguardd test-low-limit
sudo bash scripts/uninstall-helper.sh
```

### 注意事項
- **競合アプリの終了:** `AlDente`・`BatFi`・`Energiza`・`batt` など他の充電制御アプリとの併用は避けてください。
- **macOS 26 以下:** *システム設定 → バッテリー → バッテリーの状態 (ⓘ)* で**バッテリー充電の最適化**をオフにしてください。
- **完全シャットダウン時:** Apple Silicon Mac のハードウェア仕様により、完全電源オフ中は充電上限を維持できません。

---

## 简体中文

专为 Apple Silicon MacBook（M1–M4+，macOS Sequoia / Tahoe / 27+）打造的原生 SwiftUI 菜单栏工具，将**电池长寿命保护**与**编程代理运行期防休眠**融为一体。

- **多语言界面：** English（默认）、한국어、日本語、简体中文 — 可在弹窗底部 `🌐` 菜单或**设置**页即时切换，无需重启（系统及底层守护进程硬件报错仍以系统语言或英文显示）。
- **适配 macOS 27+：** 直接利用 macOS 内置充电上限（无需 Helper 即可 `80–100%`；安装可选 Helper 后解锁 `50–100%` 与全部高级充电功能）。

### 系统与功能支持矩阵

| 功能 | macOS 27 及以上 | macOS 27 及以上 + Helper | macOS 26 及以下 + Helper |
| :--- | :--- | :--- | :--- |
| 充电上限 | `80%–100%` | `50%–100%` | `50%–100%` |
| 控制后端 | macOS 充电限制 | macOS 充电限制 | SMC 直接控制 |
| Top Up（`100%` · 自动恢复） | 支持 | 支持 | 支持 |
| Sailing · 过热保护 · 暂停 · 放电 · 校准 | 不支持 | 支持 | 支持 |
| MagSafe 指示灯 · 自动低电量/高功率模式 | 不支持 | 支持 | 支持 |
| 休眠时暂停充电 | 不支持 | 支持 | 支持 |
| 退出应用后暂停充电 | 不支持 | 支持 | 不支持 |
| 退出应用后 | macOS 保持上限 | Helper 持续接管 | 恢复正常充电 |

在 macOS 26 及以下未安装 Helper 时，仍可使用电池监控与防休眠功能。

> **实机验证范围（macOS 27.4）：** 已在 Apple Silicon 实机验证 80–85% 限制、Helper 插电 80%→75% 放电与保持、暂停充电、Sailing 待机与补电、过热保护、低电量规则及 MagSafe 指示灯值。完整 100%→15%→100% 校准流程、Top Up 超时恢复、macOS 自动校准后续动作、高功率模式实机切换、全局快捷键、合盖放电与休眠暂停充电已完成构建与单元测试验证。

### 核心功能

#### 1. 一键护电方案（双预设）与自动寿命优化
针对锂电池老化的三大主因（**长期高压、高温充电、频繁微循环**），一键完成全套配置并支持即时**撤销（Undo）**：
- **常驻电源 (60%) — 适合每周仅拔电约 1 次的桌面使用（需 Helper）：** `50–60%` Sailing、`36°C/33°C` 过热保护、**休眠时暂停充电**、超限自动放电、**60 天**校准提醒（非强制）、Top Up 4 小时自动恢复、20% 低电量模式、过热/低电量防休眠安全停止开启与核心提醒。长时间外出前点一次 **Top Up** 即可。
- **移动兼顾 (80%) — 适合插电与外出交替的均衡推荐：** `70–80%` Sailing、`36°C/33°C` 过热保护、休眠安全上限保护（macOS 27+/固件滞回允许夜间充至 80%，传统 SMC 休眠时暂停）、**30 天**校准提醒、Top Up 4 小时自动恢复、20% 低电量模式、安全停止开启与核心提醒。有无 Helper 均可使用。
- **一键 Top Up（`100%`）：** 外出前临时充至 100%，拔电或满电 2 / 4 / 8 小时后自动恢复原上限。
- **插电 4 阶段校准：** `100% → 15% → 100% → 上限` 进度卡片、到期提醒与 7 天延后、以及 **macOS 自动校准后**行为选择。

#### 2. 手动自定义模式
- 快捷档位（`常驻 60%` · `推荐 80%` · `均衡 90%` · `100%`）、`1%` 步进上限（`50–100%`）与 `−`/`+` 微调、Sailing 下限（`40–95%`）、独立过热暂停/恢复温度、MagSafe 指示灯、暂停/指定电量放电/校准、**恢复推荐值**。

#### 3. 编程代理自动防休眠
- 仅在 **Codex、Claude Code、Antigravity、OpenCode、Kiro** **实际执行任务期间**阻止休眠（仅打开空闲不触发）。
- 仅检测磁盘上的运行状态标记，不读取或保存任何对话内容。
- 屏幕照常熄灭，仅保持 CPU 与网络运行（`caffeinate -ims`）；可选代理运行时合盖保持唤醒。

#### 4. 手动防休眠（原生整合合盖运行）
- 一键开启 **1–12 小时**或**持续保持**，屏幕熄灭的同时**合盖也可继续运行**（无需 Helper 或管理员权限，退出应用自动恢复）。
- **过热或低电量时自动停止（默认开启）：** 过热或电量低于阈值（默认 20%）自动停止；取消勾选则可强制运行到底（切勿装入封闭包中）。支持拔电即停。
- 附加选项：充至上限前防休眠、放电/校准防休眠及合盖支持、防休眠合盖锁屏、熄屏自动静音。

#### 5. 监控、图表、通知、快捷键与备份
- **功率流向**（实时及 5 / 15 / 30 分钟滑动平均）与充电器功率不足告警。
- **多维图表：** 24 小时 / 7 天**电量 (%)、温度 (°C/°F)、功率 (W)** 及长期每日**健康度 (%) 与循环次数**趋势。
- 高耗电应用列表（三档灵敏度、后台进程开关、快捷退出）、详细电池/BMS/充电器诊断。
- 10 项可定制 macOS 通知、菜单栏自定义显示、可选全局快捷键（`⌃⌥⌘T/P/A/L`，无需辅助功能权限）、**JSON 设置备份/恢复**与 **CSV 历史记录导出**。

#### 6. 自动化（定时任务、电源模式与快捷指令）
- **定时任务：** 按星期与时间自动执行（含模板、编辑、下次执行时间显示、休眠 30 分钟内补执行）。
- **电源模式：** 低电量与高功率模式（支持的 MacBook Pro）手动切换及自动规则。
- **Apple 快捷指令 URL：** `macbatteryguard://limit/85`、`auto`、`topup`、`normal`、`pause`、`discharge/60`、`calibrate`、`lowpower/on|off`、`highpower/on|off`、`powermode/auto|low|high`、`sailing/on|off`、`awake/3`、`awake`、`awake/off`。

### 下载与安装

#### 方式 A：下载安装包（`.dmg`，推荐）

前往 [**GitHub Releases**](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest) 下载最新的 Apple Silicon `.dmg` 安装包：

1. 打开 `MacBatteryGuard-*-arm64.dmg`，将 `MacBatteryGuard.app` 拖入 **应用程序 (Applications)** 文件夹。
2. 当前发布包为 ad-hoc 签名（未使用付费 Apple Developer ID 公证）。若首次打开被 macOS Gatekeeper 拦截，在终端执行一次以下命令清除下载隔离属性即可：

```zsh
xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
```

3. 打开 `/Applications/MacBatteryGuard.app`。如需低于 80% 上限、Sailing、过热保护、放电、校准与电源模式，在**设置**页（或顶部横幅）点击**立即安装**，通过触控 ID 或管理员密码安装 Helper 即可。

#### 方式 B：从源码编译

仅需 **macOS Command Line Tools（Swift 6+）**，无需完整 Xcode。

```zsh
swift run macbatteryguardd probe
swift run macbatteryguardd selftest
bash scripts/build-app.sh
cp -R dist/MacBatteryGuard.app /Applications/
```

**Root Helper（macOS 27+ 可选，仅首次需要）：** 运行 `/Applications/MacBatteryGuard.app`，在**设置**页（或顶部横幅）点击**立即安装 / 重新安装 / 卸载**，通过触控 ID 或管理员密码即可直接完成。也可在终端手动执行：

```zsh
sudo bash scripts/install-helper.sh
sudo .build/release/macbatteryguardd test-low-limit
sudo bash scripts/uninstall-helper.sh
```

### 注意事项
- **退出冲突应用：** 请勿与 `AlDente`、`BatFi`、`Energiza`、`batt` 等其他充电控制应用同时运行。
- **macOS 26 及以下：** 请在*系统设置 → 电池 → 电池健康 (ⓘ)* 中关闭**优化电池充电**。
- **完全关机限制：** 受 Apple Silicon 硬件机制限制，完全关机期间无法维持充电上限。

---

## License

MIT License — see [LICENSE](LICENSE).
