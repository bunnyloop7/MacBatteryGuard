# MacBatteryGuard

Apple Silicon MacBook(M1–M4+, macOS Sequoia / Tahoe / 27+)의 **배터리 수명 극대화**와 **코딩 에이전트 실행 중 절전 방지**를 하나로 통합한 네이티브 SwiftUI 메뉴바 앱입니다.

> A native SwiftUI macOS menu bar utility for Apple Silicon battery longevity (**Auto-Optimal 70–80% Sailing, Thermal Guard, Plugged-in Calibration, One-Click Top Up**) paired with **Coding Agent Sleep Prevention** that follows running prompts in desktop apps and CLIs, and an optional lid-closed mode. On macOS 27+ it controls the charge limit built into macOS (80–100%), with no root helper.

---

## 주요 기능 (Features)

충전 제어 방식은 macOS 버전에 따라 자동으로 정해집니다.

| | macOS 27 이상 | macOS 26 이하 |
| :--- | :--- | :--- |
| 충전 제한 | `80%–100%` (macOS에 있는 충전 제한 기능을 앱에서 변경) | `50%–100%` (SMC 직접 제어) |
| Root Helper 설치 | 필요 없음 | 필요 |
| 앱 종료 후 | macOS가 제한을 계속 유지 | Helper가 계속 제어 (앱의 "안전 종료"는 기본 충전 상태로 복원) |
| Top Up (100%) | 지원 | 지원 |
| Sailing · 발열 보호 · 캘리브레이션 · MagSafe LED | 지원 안 함 | 지원 |

macOS 27부터는 충전용 SMC 키가 막혀 있어 아래 1·2번 기능은 macOS 26 이하에서만 동작합니다. macOS 27 이상에서는 다음과 같이 동작합니다.
- 잔량이 제한보다 높으면 충전기를 꽂아도 제한까지 배터리를 먼저 사용합니다.
- Top Up은 100% 충전 후 충전기를 빼거나 앱을 종료하면 이전 제한으로 돌아갑니다.
- 고른 제한을 기억해 두고, 앱을 켤 때와 맥이 깨어날 때 다른 값으로 바뀌어 있으면 되돌린 뒤 알려 줍니다. 시스템 설정에서 바꾼 값도 되돌리므로 제한은 앱에서 바꿔 주세요.
- 다른 배터리 제한 앱이 실행 중이면 제한을 바꾸지 않고 알려 주며, 바꾼 직후 다른 값으로 덮어써져도 알려 줍니다.

### 1. 오토 수명 최적화 모드 (Auto-Optimal Mode — 기본)
리튬이온 배터리 노화의 3대 원인(**고전압 유지 · 고온 충전 · 미세 재충전 반복**)을 자동으로 차단합니다.
- **Sailing 구간 `70%–80%`:** 80%에서 충전을 멈추고 어댑터 전원으로 직결 구동 → 70% 이하로 떨어질 때만 다시 80%까지 충전
- **발열 보호 (Thermal Guard):** 배터리 온도 `≥ 36°C` 시 충전 일시 정지 → `≤ 33°C`로 식으면 자동 재개
- **원클릭 외출용 Top Up (100%):** 외출 전 100%까지 충전, 케이블 분리 후 자동 복귀
- **플러그인 캘리브레이션:** 충전기를 꽂은 채 `100% → 15% 강제 방전 → 100% 재충전 → 80% 복귀` 4단계 자동 보정
- **안전 자동 복구:** 앱 안전 종료 또는 데몬 종료(`SIGTERM`/`SIGINT`) 시 macOS 기본 충전 상태로 자동 복원

### 2. 수동 커스텀 설정 (Manual Mode)
- 충전 상한 (`50%–100%`), Sailing 하한 (`40%–95%`), 발열 정지/재개 온도, MagSafe LED 연동을 직접 슬라이더로 조절
- 언제든 **"오토 최적값 복원"** 버튼으로 추천 세팅 복구

### 3. 코딩 에이전트 절전 방지 (Coding Agent Awake Guard)
- Codex, Claude Code, Antigravity, OpenCode, Kiro가 **프롬프트를 실행하는 동안에만** 절전을 막습니다. 데스크톱 앱과 터미널을 모두 감지하고, 앱을 켜 두기만 한 상태는 세지 않습니다.
- 각 프로그램이 디스크에 남기는 작업 시작·종료 표시만 읽습니다. 대화 내용은 읽거나 저장하지 않습니다. 한 시간 동안 새 기록이 없는 작업은 멈춘 것으로 봅니다.
- **화면은 평소처럼 까맣게 꺼지고**, CPU·네트워크·에이전트 작업만 계속 유지합니다 (`caffeinate -ims`).

### 4. 직접 절전 방지 (덮개를 닫아도 유지)
- **1~12시간** 중에서 고르거나, 직접 끌 때까지 **계속** 절전을 막습니다.
- "덮개를 닫아도 잠들지 않기"를 켜면 맥북을 덮어도 작업이 이어집니다. 관리자 권한이나 Helper는 필요 없습니다.
- 앱을 종료하거나 앱이 비정상 종료되면 덮개 동작은 원래대로 돌아갑니다.
- 배터리가 정한 값(기본 20%) 이하로 떨어지거나, 맥이 과열되거나, (선택) 충전기가 빠지면 절전 방지를 끕니다. 자동 절전 방지에도 같은 기준을 씁니다.

---

## Apple Silicon SMC 백엔드 자동 감지

하드웨어와 macOS 버전에 따라 지원하는 SMC 키를 자동으로 감지합니다:

| 세대 | 충전 제어 SMC 키 | 강제 방전(어댑터 차단) 키 | 온도 센서 / LED |
| :--- | :--- | :--- | :--- |
| **macOS 27+ (예: M4 Pro)** | 사용 안 함 (macOS 충전 제한 이용) | 사용 안 함 | `TB0T`/`TB1T`/`TB2T` |
| **macOS Tahoe** | `CHTE` (4-byte) | `CHIE` (`0x00` / `0x08`) | `TB0T`/`TB1T`/`TB2T`, `ACLC` |
| **Legacy Apple Silicon** | `CH0B` + `CH0C` (1-byte) | `CH0I` / `CH0J` (`0x00` / `0x01`) | `AppleSmartBattery`, `ACLC` |

---

## 아키텍처 (Architecture)

```text
Sources/
├── CSMC/                   # 80-byte C ABI AppleSMC struct definitions (_Static_assert verified)
├── MacBatteryGuardCore/    # NativeChargeLimit (macOS 27+), SMCClient, BatteryTelemetry, BatteryPolicyEngine, AgentActivity, AgentAwakeGuard, LidSleepHold, IPC
├── MacBatteryGuardDaemon/  # macbatteryguardd (root LaunchDaemon + probe/status/selftest CLI)
└── MacBatteryGuardApp/     # Native SwiftUI MenuBarExtra GUI (unprivileged)
scripts/
├── build-app.sh            # Release build & dist/MacBatteryGuard.app bundler
├── install-helper.sh       # Transparent LaunchDaemon installer (/usr/local/libexec/macbatteryguardd)
└── uninstall-helper.sh     # Clean LaunchDaemon remover
```

---

## 빌드 & 설치 (Build & Install)

Xcode 전체 설치 없이 **macOS Command Line Tools (Swift 6+)** 만으로 빌드할 수 있습니다.

### 1. 하드웨어 프로브(읽기 전용) & 셀프 테스트
```zsh
swift run macbatteryguardd probe
swift run macbatteryguardd selftest
```

### 2. 앱 번들 빌드 (`dist/MacBatteryGuard.app`)
```zsh
bash scripts/build-app.sh
cp -R dist/MacBatteryGuard.app /Applications/
```

### 3. Root Helper 데몬 설치 (macOS 26 이하만, 최초 1회)
macOS 27 이상에서는 이 단계가 필요 없습니다. macOS 26 이하에서는 실제 SMC 충전 제어를 위해 LaunchDaemon을 설치합니다:
```zsh
sudo bash scripts/install-helper.sh
```

제거 시:
```zsh
sudo bash scripts/uninstall-helper.sh
```

---

## 주의 사항 (Important Notes)
- **충돌 앱 종료:** `AlDente`, `BatFi`, `batt` 등 다른 충전 제한 앱과 동시에 실행하면 서로 설정을 덮어씁니다. `MacBatteryGuard`를 사용할 때는 기존 충전 제한 앱을 종료(또는 제거)해 주세요.
- **macOS 기본 옵션 (macOS 26 이하):** `시스템 설정 → 배터리 → 배터리 성능 상태 (ⓘ)`에서 **최적화된 배터리 충전**을 끄면 충전 제한과 충돌하지 않습니다.

## License
MIT License — see [LICENSE](LICENSE).
