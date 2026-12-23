# MacBatteryGuard

Apple Silicon MacBook(M1–M4+, macOS Sequoia / Tahoe / 27+)의 **배터리 수명 극대화**와 **코딩 에이전트 실행 중 절전 방지**를 하나로 통합한 네이티브 SwiftUI 메뉴바 앱입니다.

> A native SwiftUI macOS menu bar utility for Apple Silicon battery longevity (**charge limit, Sailing, Heat Protection, Calibration, Top Up, schedules and Shortcuts links**) paired with **Coding Agent Sleep Prevention** that follows running prompts in desktop apps and CLIs, and an optional lid-closed mode. On macOS 27+ it uses the charge limit built into macOS: 80–100% without a root helper, 50–100% and every charging feature with it.

---

## 주요 기능 (Features)

충전 제어 방식은 macOS 버전과 Helper 설치 여부에 따라 자동으로 정해집니다.

| | macOS 27 이상 | macOS 27 이상 + Helper | macOS 26 이하 + Helper |
| :--- | :--- | :--- | :--- |
| 충전 제한 | `80%–100%` | `50%–100%` | `50%–100%` |
| 제어 수단 | macOS 충전 제한 | macOS 충전 제한 | SMC 직접 제어 |
| Top Up (100% · 자동 해제) | 지원 | 지원 | 지원 |
| Sailing · 발열 보호 · 일시정지 · 방전 · 보정 | 지원 안 함 | 지원 | 지원 |
| MagSafe LED · 저전력/고성능 모드 자동 전환 | 지원 안 함 | 지원 | 지원 |
| 잠자는 동안 충전 멈추기 | 지원 안 함 | 지원 | 지원 |
| 앱 종료 시 충전 멈추기 | 지원 안 함 | 지원 | 지원 안 함 |
| 앱 종료 후 | macOS가 제한을 유지 | Helper가 계속 제어 | 기본 충전 상태로 복원 |

macOS 26 이하는 Helper가 없으면 배터리 정보와 절전 방지만 동작합니다.

macOS 27 이상에서는 다음과 같이 동작합니다.
- 잔량이 제한보다 높으면 충전기를 꽂아도 제한까지 배터리를 먼저 사용합니다. Helper가 있으면 설정에서 끌 수 있습니다.
- Helper 없이 쓸 때는 고른 제한을 기억해 두고, 앱을 켤 때와 맥이 깨어날 때 다른 값으로 바뀌어 있으면 되돌린 뒤 알려 줍니다. Helper가 있으면 늘 고른 값으로 맞춥니다. 제한은 시스템 설정이 아니라 앱에서 바꿔 주세요.
- Helper 없이 시작한 Top Up은 100% 충전 후 충전기를 빼거나 앱을 종료하면 이전 제한으로 돌아갑니다.
- 다른 배터리 제한 앱이 실행 중이면 제한을 바꾸지 않고 알려 줍니다.
- macOS가 잔량을 다시 재려고 가끔 제한을 넘겨 충전할 수 있습니다.

> **실제 맥에서 확인한 범위 (macOS 27.4):** 80–85% 제한, Helper로 충전기를 꽂은 채 80%→75% 방전과 유지, 일시정지, Sailing 대기와 재충전, 발열 보호, 저전력 모드 규칙, MagSafe LED 제어 값을 확인했습니다. Top Up과 보정은 시작과 취소까지만 확인했고, 100%까지 채우거나 15%까지 내리는 전체 과정, Top Up 자동 해제, macOS 자동 보정 후속 동작, 고성능 모드 실전환, 전역 단축키, 클램쉘 방전, 잠자는 동안 충전 멈추기는 모의 시험과 빌드 검증만 마쳤습니다.

### 1. 원클릭 수명 극대화 & 오토 수명 최적화 모드 (Auto-Optimal Mode — 기본)
리튬이온 배터리 노화의 3대 원인(**고전압 유지 · 고온 충전 · 미세 재충전 반복**)을 자동으로 차단합니다.
- **상단 원클릭 수명 극대화 자동 세팅:** 설정을 하나씩 고르기 어려운 사용자를 위해 한 번의 클릭으로 80% 상한 · 70–80% Sailing · 36°C/33°C 발열 보호 · 수면 중 충전 멈춤 · Top Up 4시간 자동 복귀 · 20% 이하 저전력 전환 · 과열/저배터리 안전 해제 · 핵심 보호 알림을 일괄 적용합니다(적용 직후 **되돌리기** 지원).
- **Sailing 구간 `70%–80%`:** 80%에서 충전을 멈추고 어댑터 전원으로 직결 구동 → 70% 이하로 떨어질 때만 다시 80%까지 충전
- **발열 보호 (Thermal Guard):** 배터리 온도 `≥ 36°C` 시 충전 일시 정지 → `≤ 33°C`로 식으면 자동 재개
- **원클릭 외출용 Top Up (100%):** 외출 전 100%까지 충전, 케이블 분리 또는 설정한 시간(2/4/8시간) 경과 후 자동 복귀
- **플러그인 캘리브레이션:** 충전기를 꽂은 채 `100% → 15% 강제 방전 → 100% 재충전 → 80% 복귀` 4단계 자동 보정, 진행률 카드, 주기 도래 권장 배너/스누즈, macOS 자체 보정 후 후속 동작(방전·유지·보정 이어가기) 선택
- **안전 자동 복구:** macOS 26 이하는 앱이나 Helper를 종료하면 기본 충전 상태로 복원합니다. macOS 27 이상은 일시정지·보정 중이던 값이 아니라 고른 제한을 남기고, Helper를 제거하면 80% 이상의 5% 단위 값으로 돌려놓습니다. Apple Silicon 맥은 전원을 완전히 끄면 하드웨어 특성상 충전 제한이 유지되지 않습니다.

### 2. 수동 커스텀 설정 (Manual Mode)
- 빠른 프로파일(`보관 60%` · `추천 80%` · `균형 90%` · `100%`) 및 1% 단위 충전 상한 (`50%–100%`), Sailing 하한 (`40%–95%`), 발열 정지/재개 온도 독립 조절, MagSafe LED 연동
- **일시정지**, 현재 제한 또는 정한 잔량까지 **방전**, 직접 시작하는 **보정**
- 언제든 **"오토 최적값 복원"** 버튼으로 추천 세팅 복구

### 3. 코딩 에이전트 절전 방지 (Coding Agent Awake Guard)
- Codex, Claude Code, Antigravity, OpenCode, Kiro가 **프롬프트를 실행하는 동안에만** 절전을 막습니다. 데스크톱 앱과 터미널을 모두 감지하고, 앱을 켜 두기만 한 상태는 세지 않습니다.
- 각 프로그램이 디스크에 남기는 작업 시작·종료 표시만 읽습니다. 대화 내용은 읽거나 저장하지 않습니다. 한 시간 동안 새 기록이 없는 작업은 멈춘 것으로 봅니다.
- **화면은 평소처럼 까맣게 꺼지고**, CPU·네트워크·에이전트 작업만 계속 유지합니다 (`caffeinate -ims`). 원하면 에이전트 작업 중 덮개 닫힘 유지도 켤 수 있습니다(기본 꺼짐).

### 4. 직접 절전 방지 (덮개를 닫아도 유지)
- **1~12시간** 중에서 고르거나, 직접 끌 때까지 **계속** 절전을 막습니다. 버튼을 누르면 화면은 꺼지고 **덮개를 닫아도** 작업이 이어지며, 관리자 권한이나 Helper는 필요 없습니다.
- 앱을 종료하거나 앱이 비정상 종료되면 덮개 동작은 원래대로 돌아갑니다.
- **과열·저배터리 시 자동 해제(기본 켜짐):** 맥이 과열되거나 배터리가 정한 값(기본 20%) 이하로 떨어지면 절전 방지를 자동으로 끕니다. 필요하면 체크를 해제해 과열·저배터리 상황에서도 끝까지 유지할 수 있습니다(가방 보관 주의). (선택) 충전기 분리 시 즉시 끄기.
- (선택) 충전이 제한에 닿을 때까지 잠들지 않기, 방전·보정 중 절전 방지 및 클램쉘 허용, 깨어 있는 채 덮개를 닫으면 화면 잠그기, 화면이 꺼지면 소리 끄기

### 5. 배터리 정보 · 그래프 · 알림 · 내보내기
- 충전기 → 맥 → 배터리 **전력 흐름**(실시간 및 5·15·30분 이동평균), 제한까지 남은 충전 시간, 남은 사용 시간, 저출력 충전기(충전해야 하는데 1분 넘게 방전) 경고
- **다중 그래프:** 최근 24시간·7일 **잔량(%) · 온도(°C/°F) · 전력(W)** 및 일별 **수명(%)·사이클 장기 추이**
- 전력을 많이 쓰는 앱 목록(민감도 낮음/보통/높음, 백그라운드 프로세스 포함 토글, 종료 버튼), 하드웨어 잔량, 공식/원시 용량 비교, 전압·전류·설계 사이클·누적 최고온도·충전기 정보
- 충전 제한 도달, Top Up 완료, 배터리 부족/고온(임계치 조절 가능), 발열 보호 작동, 보정 권장/완료, 충전기 출력 부족, 절전 방지 종료, 예약 실행 **알림**
- 메뉴 막대 표시 항목(아이콘/잔량/제한/온도/전력/남은 시간/하드웨어%/화씨), 전역 단축키(`⌃⌥⌘T/P/A/L`, 선택), **설정 JSON 백업/복원** 및 **배터리 기록 CSV 내보내기**

### 6. 자동화
- **예약:** 정한 요일과 시각에 충전 제한, 오토 최적화, Top Up, 절전 방지, 방전, 보정, 전원 모드 전환 등을 실행합니다. 기존 예약 수정, 추천 템플릿, 다음 실행 시각 표시를 지원하며, 맥이 잠들어 놓친 예약은 30분 안에 깨어나면 실행합니다.
- **전원 모드 (저전력 · 고성능):** 저전력 모드 규칙(항상/배터리/충전기/잔량 이하)과 지원 MacBook Pro의 고성능 모드 규칙(충전기/항상) 및 원클릭 수동 전환을 지원합니다.
- **단축어:** 단축어 앱의 'URL 열기' 동작에 아래 주소를 넣습니다. 시간·장소·Wi-Fi·충전기 연결 같은 단축어 자동화 조건과 함께 쓸 수 있습니다.

| 주소 | 동작 |
| :--- | :--- |
| `macbatteryguard://limit/85` | 충전 제한 (50–100) |
| `macbatteryguard://auto` | 오토 수명 최적화 모드로 전환 |
| `macbatteryguard://topup` | 100%까지 충전 |
| `macbatteryguard://normal` | 평소 충전으로 돌아가기 |
| `macbatteryguard://pause` | 충전 일시정지 |
| `macbatteryguard://discharge/60` | 정한 잔량까지 방전 |
| `macbatteryguard://calibrate` | 보정 시작 |
| `macbatteryguard://lowpower/on` · `lowpower/off` | 저전력 모드 켜기·끄기 |
| `macbatteryguard://highpower/on` · `highpower/off` | 고성능 모드 켜기·끄기 (지원 모델) |
| `macbatteryguard://powermode/auto` · `low` · `high` | 전원 모드 전환 |
| `macbatteryguard://sailing/on` · `sailing/off` | Sailing 켜기·끄기 |
| `macbatteryguard://awake/3` · `awake` · `awake/off` | 3시간(1–12) · 계속 절전 방지 · 끄기 |

---

## Apple Silicon SMC 백엔드 자동 감지

하드웨어와 macOS 버전에 따라 지원하는 SMC 키를 자동으로 감지합니다:

| 세대 | 충전 제어 SMC 키 | 강제 방전(어댑터 차단) 키 | 온도 센서 / LED |
| :--- | :--- | :--- | :--- |
| **macOS 27+ (예: M4 Pro)** | 사용 안 함 (macOS 충전 제한 이용) | 사용 안 함 (제한을 낮춰 방전) | `TB0T`/`TB1T`/`TB2T`, `ACLC` |
| **macOS Tahoe** | `CHTE` (4-byte) | `CHIE` (`0x00` / `0x08`) | `TB0T`/`TB1T`/`TB2T`, `ACLC` |
| **Legacy Apple Silicon** | `CH0B` + `CH0C` (1-byte) | `CH0I` / `CH0J` (`0x00` / `0x01`) | `AppleSmartBattery`, `ACLC` |

---

## 아키텍처 (Architecture)

```text
Sources/
├── CSMC/                   # 80-byte C ABI AppleSMC struct definitions (_Static_assert verified)
├── MacBatteryGuardCore/    # NativeChargeLimit·RootChargeLimit (macOS 27+), SMCClient, BatteryTelemetry, BatteryPolicyEngine, AgentActivity, AgentAwakeGuard, LidSleepHold, Automation, IPC
├── MacBatteryGuardDaemon/  # macbatteryguardd (root LaunchDaemon + probe/status/selftest/test-low-limit CLI)
└── MacBatteryGuardApp/     # Native SwiftUI MenuBarExtra GUI (unprivileged)
scripts/
├── build-app.sh            # Release build & dist/MacBatteryGuard.app bundler
├── install-helper.sh       # Transparent LaunchDaemon installer (/Library/PrivilegedHelperTools)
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

### 3. Root Helper 설치 (macOS 27 이상은 선택, 최초 1회)
`/Applications/MacBatteryGuard.app`으로 실행한 뒤 설정 탭(또는 상단 배너)에서 **바로 설치 / 다시 설치 / 제거** 버튼을 누르면 macOS 관리자 암호(Touch ID) 인증으로 터미널 없이 즉시 적용됩니다(번들 내부 스크립트만 실행). 터미널에서 직접 실행하려면 설정 탭의 `...` 메뉴에서 명령을 복사하거나 아래 명령을 실행합니다. Helper는 관리자 권한으로 돌며, 지금 맥에 로그인해 있는 사용자의 요청에만 답합니다.

> **참고:** ad-hoc 서명 빌드 특성상 `/Applications/MacBatteryGuard.app`은 일반 사용자 쓰기 권한 위치에 설치되므로, 앱 번들을 신뢰할 수 있는 위치에 두고 직접 설치한 빌드만 사용하세요.
```zsh
sudo bash scripts/install-helper.sh
```

macOS 27 이상에서 80% 미만 제한이 되는지 먼저 확인하려면 다음을 실행합니다. 제한을 잠깐 75%로 바꿨다가 되돌립니다.
```zsh
sudo .build/release/macbatteryguardd test-low-limit
```

제거 시:
```zsh
sudo bash scripts/uninstall-helper.sh
```

---

## 주의 사항 (Important Notes)
- **충돌 앱 종료:** `AlDente`, `BatFi`, `Energiza`, `batt` 등 다른 충전 제한 앱과 동시에 실행하면 서로 설정을 덮어씁니다. `MacBatteryGuard`를 사용할 때는 기존 충전 제한 앱을 종료(또는 제거)해 주세요.
- **macOS 기본 옵션 (macOS 26 이하):** `시스템 설정 → 배터리 → 배터리 성능 상태 (ⓘ)`에서 **최적화된 배터리 충전**을 끄면 충전 제한과 충돌하지 않습니다.

## License
MIT License — see [LICENSE](LICENSE).
