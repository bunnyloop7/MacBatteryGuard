# MacBatteryGuard (한국어)

[English](../README.md) · **한국어** · [日本語](README.ja.md) · [简体中文](README.zh-CN.md)

**root 권한이나 `pmset disablesleep` 우회 없이 덮개를 닫은 채 코딩 에이전트를 돌리면서, 100% 충전과 발열로 인한 맥북 배터리 열화까지 함께 막아주는 메뉴바 앱입니다.**

**Apple Silicon MacBook(`arm64`, M1–M4+, macOS 14+ / Sequoia / Tahoe / 27+)** 전용 무료 오픈소스(MIT) 네이티브 SwiftUI 앱 + JSON CLI입니다. 텔레메트리와 백그라운드 네트워크 통신이 전혀 없으며, English·한국어·日本語·简体中文 4개국어를 재시작 없이 실시간 전환합니다.

<p align="center">
  <img src="../Assets/screenshots/ko-awake.png" alt="MacBatteryGuard 절전 방지 탭 (한국어)" width="340" />
  <img src="../Assets/screenshots/ko-battery.png" alt="MacBatteryGuard 배터리 탭 (한국어)" width="340" />
</p>

---

## 설치 방법

### 방법 A: 코딩 에이전트로 설치 (앱 + 스킬 일괄)

맥의 Codex, Claude Code, OpenCode, Antigravity, Kiro에 그대로 붙여넣으세요:

```text
Install MacBatteryGuard and its bundled agent skill on my Mac. Follow https://raw.githubusercontent.com/bunnyloop7/MacBatteryGuard/main/docs/install-agent.md
```

### 방법 B: Homebrew로 설치 (권장)

```zsh
brew install --cask bunnyloop7/tap/macbatteryguard
```

### 방법 C: `.dmg` 수동 설치 / 소스 빌드

1. [GitHub Releases](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest)에서 최신 `MacBatteryGuard-*-arm64.dmg`를 내려받아 `/Applications/`로 복사합니다.
2. **최초 실행 (ad-hoc 서명 빌드):** 유료 Apple Developer ID 공증 전 단계이므로 Gatekeeper 경고가 뜨면 *시스템 설정 → 개인정보 보호 및 보안 → 그래도 열기* 또는 터미널에서 1회 실행합니다:
   ```zsh
   xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
   ```
3. **번들 에이전트 스킬 설치 (선택):**
   ```zsh
   npx skills add /Applications/MacBatteryGuard.app/Contents/Resources/Skills/macbatteryguard --skill macbatteryguard -g -a '*'
   ```
4. **소스 빌드 (Xcode 불필요, Command Line Tools만 필요):**
   ```zsh
   swift run macbatteryguardd probe
   swift run macbatteryguardd selftest
   bash scripts/build-app.sh
   cp -R dist/MacBatteryGuard.app /Applications/
   ```

---

## 덮개 닫힘 절전 방지 & 코딩 에이전트 (관리자 권한 불필요)

- **무권한 덮개 닫힘 유지:** `caffeinate -ims`와 IOKit 클램쉘 제어(`kPMSetClamshellSleepState`) + 자식 감시 프로세스를 사용합니다. `pmset disablesleep 1` 방식과 달리 관리자 권한이 필요 없고, 종료·크래시 시 기본 절전 상태로 자동 복원됩니다.
- **프롬프트 실행 자동 감지:** **Codex, Claude Code, Antigravity, OpenCode, Kiro**가 실제로 프롬프트를 실행하는 동안에만 절전을 막고 유휴 앱은 무시합니다. 감시 앱·CPU 사용률(`30/50/70%`)·활성 오디오/통화·외장 모니터 트리거도 지원합니다.
- **과열·저배터리 안전 차단:** 심각한 발열 또는 배터리 기준 이하(기본 `20%`) 도달 시 자동 해제됩니다. 덮개 닫힘 상태에서도 통풍이 되는 곳에 두고, 활성 상태로 닫힌 가방에 넣지 마세요.
- **실험 기능 — 덮개 닫힘 화면 유지 + 0% 디밍(기본 꺼짐, 실기 미검증):** GUI·브라우저 에이전트용 선택 옵션입니다. 단독 내장 화면 밝기를 0%로 낮추기 전에 원래 밝기와 디스플레이 UUID를 디스크에 저장하고, 덮개 개방·세션 종료·앱 재실행 시 자동 복원합니다(사용자가 이미 밝기를 높였으면 덮어쓰지 않으며, 크래시 후 앱을 다시 열지 않으면 맥북 밝기 올림 키로 직접 복구할 수 있습니다).

### 에이전트·터미널용 `awake` JSON CLI

메뉴바 앱 내부 사용자 전용 소켓(`~/Library/Caches/com.bunnyloop7.mbg/app.sock`, `0700`/`0600` + `getpeereid` 검증)으로 통신하며 Root Helper가 필요 없습니다.

```zsh
CLI="/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd"

$CLI awake status --json       # 현재 상태 조회 (앱 미실행 시 exit 69)
$CLI awake ensure 2h --json    # 기존 더 긴 타이머를 줄이지 않고 생성·연장
$CLI awake preflight --json    # 덮개 닫기 직전 점검 (exit 0 + readyToCloseLid: true 확인)
$CLI awake stop --session <id> --json
$CLI awake schema              # 전체 JSON 계약 및 종료 코드 출력
```

---

## 배터리 수명 보호

밤샘 에이전트 실행 중 충전기를 꽂아 두면 **100% 고전압·충전 발열·미세 재충전**으로 배터리가 빨리 열화됩니다.

| 원클릭 수명 세팅 | 상시 거치 (60%) *(Helper 필요)* | 이동 겸용 (80%) *(기본 권장)* |
| :--- | :--- | :--- |
| 추천 환경 | 주 1회 이하 분리·데스크 거치 | 거치와 외출을 병행하는 일상 |
| 충전 제한 / Sailing | `60%` (`50–60%` Sailing) | `80%` (`70–80%` Sailing) |
| 온도 보호 | 발열 `36°C` 멈춤 / `33°C` 재개 (+ 선택 저온 보호 `<5°C`) | 동일 |
| Top Up (`100%`) | 1클릭 Top Up, `4시간` 후 또는 분리 시 자동 복귀 | 동일 |
| 잠자기 중 충전 | 잠자는 동안 충전 멈춤 | macOS 27+/펌웨어 `80%` 안전 유지 |
| 저전력 모드 | 배터리 `20%` 이하 자동 전환 | 배터리 `20%` 이하 자동 전환 |

### macOS 버전별 지원 범위

| 기능 | macOS 27+ (Helper 없음) | macOS 27+ + Helper | macOS 26 이하 + Helper |
| :--- | :--- | :--- | :--- |
| 덮개 닫힘 절전 방지 · 에이전트 자동 감지 · `awake` CLI | 지원 | 지원 | 지원 |
| 충전 제한 | `80%–100%` (macOS 내장) | `50%–100%` | `50%–100%` (SMC 직접) |
| Top Up (`100%` · 자동 해제) | 지원 | 지원 | 지원 |
| Sailing · 발열/저온 보호 · 일시정지 · 방전 · 보정 | 미지원 | 지원 | 지원 |
| MagSafe LED · 저전력/고성능 모드 자동 전환 | 미지원 | 지원 | 지원 |
| 잠자기 중 / 앱 종료 시 충전 멈춤 | 미지원 | 둘 다 지원 | 잠자기 중 지원 |

- **추가 기능:** 전력 흐름 이동평균(`5/15/30분`), `24h/7d`·3년 수명 그래프, BMS–OS 잔량 편차 분석, 배터리 모드 고전력 앱 E-Core 백그라운드 스로틀링, 외장 모니터·충전기 출력·네트워크 게이트웨이·시간대 기반 자동 프로파일, 예약 실행, Apple 단축어 URL(`macbatteryguard://...`), 전역 단축키(`⌃⌥⌘T/P/A/L`), JSON 백업/CSV 내보내기, **설정 탭 수동 업데이트 확인(클릭 시 1회 조회)**.

---

## 보안 · 프라이버시 · 로드맵 · 제거

- **기본 오프라인:** 백그라운드 통신·텔레메트리 없음. 에이전트 감지는 로컬 턴 상태만 확인하며 대화 원문을 읽지 않습니다. 설정의 **업데이트 확인**도 사용자가 눌렀을 때만 GitHub Releases를 1회 조회합니다.
- **서명 및 제어 센터 로드맵:** 현재 배포본은 CLT 단독·ad-hoc 서명 빌드입니다. Apple Developer ID 정식 서명·공증, 호출자 코드서명 검증 IPC, macOS 27+ 제어 센터 위젯(Team ID 및 App Groups 권한 필요)은 추후 정식 서명 릴리스에서 추가할 예정입니다.
- **완전 제거:**
  1. Helper를 설치했다면 **설정 → 확장 제어 (Helper) → 제거** (또는 `sudo bash /Applications/MacBatteryGuard.app/Contents/Resources/uninstall-helper.sh`)
  2. 앱 종료 후 `brew uninstall --cask macbatteryguard` (또는 `/Applications/MacBatteryGuard.app` 휴지통 이동)
  3. *(선택)* `rm -rf ~/Library/Application\ Support/MacBatteryGuard ~/Library/Caches/com.bunnyloop7.mbg`
