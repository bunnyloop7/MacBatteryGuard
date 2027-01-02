import Foundation
import MacBatteryGuardCore

/// Live-switchable UI copy for English (default), Korean, Japanese, and Simplified Chinese.
struct L10n: Sendable {
    let lang: AppLanguage

    init(_ lang: AppLanguage) { self.lang = lang }

    func t(_ en: String, _ ko: String, _ ja: String, _ zh: String) -> String {
        switch lang {
        case .english: return en
        case .korean: return ko
        case .japanese: return ja
        case .chinese: return zh
        }
    }

    // MARK: - Tabs & Footer

    var tabBattery: String { t("Battery", "배터리", "バッテリー", "电池") }
    var tabAwake: String { t("Awake", "절전 방지", "スリープ防止", "防休眠") }
    var tabAutomation: String { t("Automate", "자동화", "自動化", "自动化") }
    var tabSettings: String { t("Settings", "설정", "設定", "设置") }
    var launchAtLogin: String { t("Launch at login", "로그인 시 실행", "ログイン時に起動", "登录时启动") }
    var quit: String { t("Quit", "종료", "終了", "退出") }
    var safeQuit: String { t("Safe Quit", "안전 종료", "安全終了", "安全退出") }
    var languageLabel: String { t("Language", "언어", "言語", "语言") }
    var helpLanguage: String {
        t("Switch the app interface language immediately.",
          "앱 화면 언어를 즉시 전환합니다.",
          "アプリの表示言語をすぐに切り替えます。",
          "立即切换应用界面语言。")
    }

    func formatTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: lang.locale))
    }

    func formatDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: lang.locale))
    }

    func formatDateTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: lang.locale))
    }

    func formatMonthDayWeekday(_ date: Date) -> String {
        date.formatted(Date.FormatStyle.dateTime.month().day().weekday(.abbreviated).locale(lang.locale))
    }

    // MARK: - Time & Units

    func duration(_ minutes: Int) -> String {
        let h = minutes / 60
        let m = minutes % 60
        switch lang {
        case .english: return h == 0 ? "\(m)m" : "\(h)h \(m)m"
        case .korean: return h == 0 ? "\(m)분" : "\(h)시간 \(m)분"
        case .japanese: return h == 0 ? "\(m)分" : "\(h)時間\(m)分"
        case .chinese: return h == 0 ? "\(m)分钟" : "\(h)小时\(m)分钟"
        }
    }

    func remainingToLimit(_ limit: Int, _ dur: String) -> String {
        t("\(dur) to \(limit)%", "\(limit)%까지 \(dur)", "\(limit)%まで\(dur)", "距\(limit)%还需\(dur)")
    }

    func remainingOnBattery(_ dur: String) -> String {
        t("\(dur) left", "\(dur) 사용 가능", "残り\(dur)", "剩余\(dur)")
    }

    func hours(_ n: Int) -> String {
        t("\(n)h", "\(n)시간", "\(n)時間", "\(n)小时")
    }

    func daysCount(_ n: Int) -> String {
        t("\(n)d", "\(n)일", "\(n)日", "\(n)天")
    }

    // MARK: - Header & One-Click Presets

    func healthSummary(_ pct: Double) -> String {
        let v = String(format: "%.1f%%", pct)
        return t("Health \(v)", "수명 \(v)", "最大容量 \(v)", "健康度 \(v)")
    }

    func cycleSummary(_ count: Int, rated: Int?) -> String {
        if let rated {
            return t("\(count)/\(rated) cycles", "사이클 \(count)/\(rated)회", "充放電 \(count)/\(rated)回", "循环 \(count)/\(rated)次")
        }
        return t("\(count) cycles", "사이클 \(count)회", "充放電 \(count)回", "循环 \(count)次")
    }

    var presetSectionLabel: String { t("One-Click Longevity", "원클릭 수명 세팅", "ワンクリック長寿命", "一键护电方案") }
    var presetDeskTitle: String { t("Desk 60%", "상시 거치 (60%)", "常時接続 (60%)", "常驻电源 (60%)") }
    var presetPortableTitle: String { t("Portable 80%", "이동 겸용 (80%)", "携帯兼用 (80%)", "移动兼顾 (80%)") }

    var helpPresetDesk: String {
        t("Best when plugged in ~6 days/week (unplugging ~once a week): 50–60% Sailing, 36°C heat guard, pause charging while asleep, auto-drain above limit, 60-day calibration reminder, Top Up 4h auto-reset, 20% low power & core alerts. Use Top Up before long outings.",
          "일주일에 1회 이하로 충전기를 빼는 상시 거치 환경의 수명 극대화 세팅: 50–60% Sailing · 36°C 발열 보호 · 잠자는 동안 충전 멈춤 · 상한 초과 방전 · 60일 보정 권장 알림 · Top Up 4시간 자동 복귀 · 20% 저전력 · 보호 알림. 긴 외출 전엔 Top Up을 누르세요.",
          "週1回以下の持ち出し・デスク常時接続向けの長寿命設定：50–60% Sailing・36°C発熱保護・スリープ中充電停止・超過放電・60日キャリブ通知・Top Up 4時間自動解除・20%低電力・保護通知。外出前のみTop Upを使用。",
          "适合每周仅拔电约1次的常驻桌面环境：50–60% Sailing、36°C过热保护、休眠时暂停充电、超限自动放电、60天校准提醒、Top Up 4小时自动恢复、20%低电量模式与核心提醒。长时间外出前点击Top Up即可。")
    }

    var presetNeedsHelperInline: String {
        t("Charge-limit presets require Helper on this macOS (install in Settings).",
          "이 macOS에서는 충전 제한 프리셋에 Helper가 필요합니다(설정 탭에서 설치).",
          "このmacOSでは充電制限プリセットにHelperが必要です（設定タブで導入）。",
          "此macOS版本需安装Helper才能使用护电方案（在设置页安装）。")
    }

    var helpPresetNeedsHelper: String {
        t("Install the root Helper in Settings to enable charge-limit control on macOS 26 and earlier.",
          "macOS 26 이하에서 충전 제한을 제어하려면 설정 탭에서 Helper를 설치해 주세요.",
          "macOS 26以前で充電制限を制御するには設定タブからHelperをインストールしてください。",
          "在macOS 26及以下版本控制充电上限，请在设置页安装Helper。")
    }

    var presetDeskNeedsHelperInline: String {
        t("Desk 60% requires Helper (install in Settings).",
          "상시 거치(60%)는 설정 탭에서 Helper 설치 후 사용할 수 있습니다.",
          "常時接続(60%)は設定タブでHelperを導入すると有効になります。",
          "常驻电源(60%)需在设置页安装Helper后启用。")
    }

    var helpPresetDeskNeedsHelper: String {
        t("Requires the root Helper for limits below 80%. Install it in Settings.",
          "80% 미만 상시 거치(60%) 세팅에는 확장 제어(Helper)가 필요합니다. 설정 탭에서 바로 설치할 수 있습니다.",
          "80%未満の上限設定にはHelperが必要です。設定タブからワンクリックでインストールできます。",
          "低于80%的上限需要安装Helper。可在设置标签页一键安装。")
    }

    var helpPresetPortable: String {
        t("Best when moving between desk and battery often: 70–80% Sailing, 36°C heat guard, auto-drain above limit, sleep-safe 80% cap, 30-day calibration reminder, Top Up 4h auto-reset, 20% low power & core alerts.",
          "충전과 외출을 자주 오가는 일반 사용 권장 세팅: 70–80% Sailing · 36°C 발열 보호 · 잠자기 중 안전 상한 유지 · 30일 보정 권장 알림 · Top Up 4시간 자동 복귀 · 20% 저전력 · 보호 알림.",
          "デスクと持ち出しを行き来する標準設定：70–80% Sailing・36°C発熱保護・スリープ時安全上限維持・30日キャリブ通知・Top Up 4時間自動解除・20%低電力・保護通知。",
          "适合经常在插电与外出间切换的均衡设置：70–80% Sailing、36°C过热保护、休眠安全上限保护、30天校准提醒、Top Up 4小时自动恢复、20%低电量模式与核心提醒。")
    }

    var helpPowerLowPill: String {
        t("macOS Low Power Mode is active to extend battery life and reduce heat.",
          "현재 macOS 저전력 모드가 켜져 있어 전력 소비와 발열을 줄입니다.",
          "現在macOS低電力モードが有効で、消費電力と発熱を抑えています。",
          "当前已开启macOS低电量模式，以延长续航并降低发热。")
    }

    var helpPowerHighPill: String {
        t("macOS High Power Mode is active for sustained peak performance.",
          "현재 macOS 고성능 모드가 켜져 있어 냉각·성능을 최대로 유지합니다.",
          "現在macOS高出力モードが有効で、最大性能を維持しています。",
          "当前已开启macOS高功率模式，以维持持续峰值性能。")
    }

    var helpPhaseDefault: String {
        t("Current battery charging and protection state.",
          "현재 배터리 충전 및 보호 상태입니다.",
          "現在のバッテリー充電・保護状態です。",
          "当前电池充电与保护状态。")
    }

    var helpHardwarePercent: String {
        t("Raw charge percentage reported directly by the battery gauge.",
          "배터리 칩이 직접 측정한 원시 잔량입니다.",
          "バッテリーチップが直接計測した生の残量です。",
          "电池芯片直接上报的原始电量百分比。")
    }

    var helpMacOSPercent: String {
        t("Current battery percentage reported by macOS.",
          "macOS가 표시하는 현재 배터리 잔량입니다.",
          "macOSが表示する現在のバッテリー残量です。",
          "macOS显示的当前电池电量。")
    }

    var helpTemperature: String {
        t("Current battery pack temperature. Charging above 36°C accelerates wear.",
          "현재 배터리 팩 온도입니다. 36°C 이상 고온 충전은 수명 저하를 가속합니다.",
          "現在のバッテリー温度です。36°C以上での充電は劣化を早めます。",
          "当前电池组温度。高于36°C充电会加速电池老化。")
    }

    var helpPowerCharging: String {
        t("Live power flowing into the battery.",
          "배터리로 들어가는 실시간 충전 전력입니다.",
          "バッテリーへ充電中のリアルタイム電力です。",
          "当前充入电池的实时功率。")
    }

    var helpPowerDischarging: String {
        t("Live power drawn from the battery.",
          "배터리에서 나가는 실시간 방전 전력입니다.",
          "バッテリーから放電中のリアルタイム電力です。",
          "当前电池输出的实时功率。")
    }

    func helpHealth(_ design: Int, _ maxCap: Int) -> String {
        t("Current max capacity (\(maxCap) mAh) vs factory design capacity (\(design) mAh).",
          "공장 설계 용량(\(design) mAh) 대비 현재 최대 충전 용량(\(maxCap) mAh) 비율입니다.",
          "設計容量(\(design) mAh)に対する現在の最大容量(\(maxCap) mAh)の割合です。",
          "当前最大容量（\(maxCap) mAh）与出厂设计容量（\(design) mAh）的比值。")
    }

    func helpCycles(_ rated: Int?) -> String {
        if let rated {
            return t("Completed charge cycles out of Apple's \(rated)-cycle rating.",
                     "누적 완전 충방전 횟수 / Apple 설계 수명 기준(\(rated)회)입니다.",
                     "累計充放電サイクル数 / Apple設計基準（\(rated)回）です。",
                     "累计完整充放电循环次数 / Apple设计标准（\(rated)次）。")
        }
        return t("Total completed charge cycles.",
                 "누적 완전 충방전 횟수입니다.",
                 "累計充放電サイクル数です。",
                 "累计完整充放电循环次数。")
    }

    var helpBackend: String {
        t("Active charge-control backend for this Mac and macOS version.",
          "현재 사용 중인 충전 제어 방식입니다.",
          "現在使用中の充電制御方式です。",
          "当前使用的充电控制后端。")
    }

    // MARK: - Banners

    func conflictTitle(_ names: String) -> String {
        t("Conflicting app detected: \(names)",
          "충돌 앱 감지: \(names)",
          "競合アプリを検出: \(names)",
          "检测到冲突应用：\(names)")
    }

    var conflictNote: String {
        t("Charge control is paused so apps don't overwrite each other.",
          "서로 충전 제한을 덮어쓰지 않도록 제어를 멈췄습니다.",
          "設定の上書き競合を防ぐため制御を一時停止しています。",
          "已暂停充电控制，避免多个应用互相覆盖限制。")
    }

    var quitConflictApps: String { t("Quit Conflicting Apps", "충돌 앱 종료", "競合アプリを終了", "退出冲突应用") }
    var helpQuitConflict: String {
        t("Sends a normal quit request to detected conflicting battery apps.",
          "감지된 다른 배터리 제어 앱에 정상 종료를 요청합니다.",
          "検出された他のバッテリー制御アプリに通常終了を要求します。",
          "向检测到的冲突电池控制应用发送正常退出请求。")
    }

    var slowChargerTitle: String { t("Weak Charger", "충전기 출력 부족", "充電器出力不足", "充电器功率不足") }
    func slowChargerNote(_ watts: Double) -> String {
        let w = String(format: "%.1fW", watts)
        return t("Plugged in, but system load exceeds charger input (draining at \(w)).",
                 "충전기가 연결되어 있지만 소비 전력이 더 커서 배터리가 \(w)로 소모되고 있습니다.",
                 "電源接続中ですが消費電力が上回り、バッテリーが\(w)で減少しています。",
                 "已连接电源，但系统负载高于充电器输入，电池正以\(w)消耗。")
    }

    var calDueTitle: String { t("Calibration Recommended", "배터리 보정 권장", "バッテリーキャリブ推奨", "建议进行电池校准") }
    func calDueNote(_ days: Int) -> String {
        t("\(days) days have passed since the last calibration. Run a cycle to keep battery readings accurate.",
          "마지막 보정 이후 \(days)일이 지났습니다. 잔량 정확도를 유지하려면 보정을 진행해 주세요.",
          "前回のキャリブレーションから\(days)日経過しました。残量精度を保つため実行を推奨します。",
          "距离上次校准已过去\(days)天。建议执行一次校准以保持电量读数准确。")
    }

    var calibrateNow: String { t("Calibrate Now", "지금 보정", "今すぐ開始", "立即校准") }
    var snooze7Days: String { t("Remind in 7d", "7일 뒤 알림", "7日後に再通知", "7天后提醒") }
    var helpCalibrateNow: String {
        t("Runs a plugged-in 100%→15%→100%→limit calibration cycle.",
          "충전기를 꽂은 채 100%→15%→100%→제한 순서로 잔량 센서를 보정합니다.",
          "電源接続のまま100%→15%→100%→上限の順で残量センサーを補正します。",
          "在插电状态下执行100%→15%→100%→上限的校准周期。")
    }
    var helpSnooze7d: String {
        t("Hides the calibration reminder for 7 days.",
          "보정 권장 알림을 7일 동안 숨깁니다.",
          "キャリブレーション推奨通知を7日間非表示にします。",
          "将校准提醒延后7天。")
    }

    var noChargeControlTitle: String {
        t("Charge control unavailable on this macOS",
          "이 macOS에서는 충전을 제어할 수 없습니다",
          "このmacOSでは充電制御を利用できません",
          "当前macOS无法控制充电")
    }
    var noChargeControlNote: String {
        t("The charge-limit interface appears to have changed. Awake Guard and battery telemetry still work.",
          "충전 제한 방식이 바뀐 것 같습니다. 앱을 업데이트해야 하며, 절전 방지와 배터리 정보는 그대로 동작합니다.",
          "充電制限の仕組みが変更された可能性があります。スリープ防止とバッテリー監視は動作します。",
          "系统充电限制接口可能已变更，但防休眠与电池监控仍可正常使用。")
    }

    var helperUpdateTitle: String {
        t("Helper Update Required", "확장 제어(Helper) 업데이트 필요", "Helperの更新が必要", "需要更新Helper")
    }
    var helperUpdateNote: String {
        t("App and Helper versions differ. Reinstall with one admin prompt.",
          "앱과 Helper 버전이 다릅니다. 관리자 인증 한 번으로 바로 업데이트할 수 있습니다.",
          "アプリとHelperのバージョンが異なります。管理者認証1回ですぐ更新できます。",
          "应用与Helper版本不一致，点击一次管理员授权即可更新。")
    }
    var helperMissingTitle: String {
        t("Helper Not Connected (Monitor Only)",
          "충전 제어 Helper 미연결 (모니터링 전용)",
          "Helper未接続（監視のみ）",
          "未连接Helper（仅监控）")
    }
    var helperMissingNote: String {
        t("Install the Helper with one admin prompt to enable charge control.",
          "관리자 인증 한 번으로 Helper를 설치하면 충전 제어가 바로 켜집니다.",
          "管理者認証1回でHelperをインストールすると充電制御が有効になります。",
          "通过一次管理员授权安装Helper即可开启充电控制。")
    }

    var installing: String { t("Installing...", "설치 중...", "インストール中...", "安装中...") }
    var uninstalling: String { t("Removing...", "제거 중...", "削除中...", "卸载中...") }
    var reinstallNow: String { t("Reinstall Now", "지금 다시 설치", "今すぐ再インストール", "立即重新安装") }
    var installNow: String { t("Install Now", "지금 설치", "今すぐインストール", "立即安装") }
    var openNotificationSettings: String { t("Notification Settings", "알림 설정 열기", "通知設定を開く", "打开通知设置") }
    var revealInFinder: String { t("Show in Finder", "Finder에서 보기", "Finderで表示", "在访达中显示") }
    var undo: String { t("Undo", "되돌리기", "元に戻す", "撤销") }
    var helpUndoPreset: String {
        t("Restore the settings from right before applying the preset.",
          "방금 적용한 수명 프리셋 직전의 설정으로 복원합니다.",
          "プリセット適用直前の設定に戻します。",
          "恢复应用预设之前的原有设置。")
    }
    var helpInstallHelper: String {
        t("Uses macOS administrator password or Touch ID to install the bundled Helper directly.",
          "macOS 관리자 암호 또는 Touch ID 인증으로 확장 제어 Helper를 바로 설치합니다.",
          "macOS管理者パスワードまたはTouch IDで同梱Helperを直接インストールします。",
          "通过macOS管理员密码或触控ID直接安装内置Helper。")
    }

    // MARK: - Phases & Details

    var phaseOnBattery: String { t("On Battery", "배터리 사용 중", "バッテリー駆動", "电池供电") }
    func phaseChargingTo(_ limit: Int) -> String { t("Charging to \(limit)%", "\(limit)%까지 충전 중", "\(limit)%まで充電中", "正在充电至\(limit)%") }
    var phaseTopUpCharging: String { t("Top Up to 100%", "Top Up 100% 충전 중", "Top Up 100%充電中", "Top Up 充至100%中") }
    var phaseTopUpFull: String { t("Top Up Complete (100%)", "Top Up 완료 (100%)", "Top Up 完了 (100%)", "Top Up 已充满 (100%)") }
    var phaseMacOSCalibrating: String { t("macOS Calibrating", "macOS 보정 충전 중", "macOS補正充電中", "macOS校准充电中") }
    var phaseFull: String { t("Full (100%)", "충전 완료 (100%)", "満充電 (100%)", "已充满 (100%)") }
    func phaseHolding(_ limit: Int) -> String { t("Holding at \(limit)%", "\(limit)% 유지 중", "\(limit)%で維持中", "保持在\(limit)%") }
    func phaseDrainingTo(_ limit: Int) -> String { t("Draining to \(limit)%", "\(limit)%까지 낮추는 중", "\(limit)%まで放電中", "正在放电至\(limit)%") }
    var phaseWaiting: String { t("Waiting", "충전 대기 중", "充電待機中", "等待充电") }
    var phaseMonitoring: String { t("Monitoring", "모니터링 중", "監視中", "监控中") }
    func phaseSailing(_ lo: Int, _ hi: Int) -> String { t("Sailing (\(lo)%–\(hi)%)", "Sailing 대기 (\(lo)%–\(hi)%)", "Sailing待機 (\(lo)%–\(hi)%)", "Sailing待机 (\(lo)%–\(hi)%)") }
    var phaseThermalPaused: String { t("Heat Guard Paused", "발열 보호 중", "発熱保護で一時停止", "过热保护已暂停") }
    var phaseCalibrating: String { t("Calibrating", "보정 중", "キャリブ中", "校准中") }
    var phasePaused: String { t("Charging Paused", "충전 일시정지", "充電一時停止", "充电已暂停") }
    var phaseDischarging: String { t("Discharging", "방전 중", "放電中", "放电中") }
    var phaseUnsupported: String { t("Unsupported", "충전 제어 미지원", "制御非対応", "不支持充电控制") }

    var detailNativePastLimit: String {
        t("macOS occasionally charges past the limit to recalibrate the battery, then returns to your limit.",
          "macOS가 배터리 잔량을 다시 재려고 가끔 제한을 넘겨 충전합니다. 끝나면 제한으로 돌아갑니다.",
          "macOSは残量計測のため稀に上限を超えて充電し、完了後に上限へ戻ります。",
          "macOS偶尔会超过上限充电以重新校准电量，完成后会自动回到上限。")
    }

    func detailMacOSCalibrating(_ actionTitle: String) -> String {
        t("macOS is charging to 100% to recalibrate. Afterward: \(actionTitle).",
          "macOS가 잔량을 다시 재려고 100%까지 충전 중입니다. 완료 후 '\(actionTitle)'을 실행합니다.",
          "macOSが残量補正のため100%まで充電中です。完了後「\(actionTitle)」を実行します。",
          "macOS正在充至100%进行校准，完成后将执行“\(actionTitle)”。")
    }

    func detailThermalPaused(_ nowTemp: String, _ resumeTemp: String) -> String {
        t("Charging paused at \(nowTemp). Resumes automatically at \(resumeTemp) or below.",
          "배터리가 \(nowTemp)라 충전을 멈췄습니다. \(resumeTemp) 이하로 식으면 다시 충전합니다.",
          "バッテリーが\(nowTemp)のため充電を停止中です。\(resumeTemp)以下で再開します。",
          "电池温度已达\(nowTemp)，已暂停充电；降至\(resumeTemp)以下自动恢复。")
    }

    func detailSailing(_ lo: Int) -> String {
        t("Will resume charging once battery drops to \(lo)% or below.",
          "\(lo)% 이하로 내려가면 다시 충전합니다.",
          "\(lo)%以下になると再び充電を開始します。",
          "电量降至\(lo)%或以下时将重新开始充电。")
    }

    var detailPaused: String {
        t("Charging stays paused until you resume or unplug.",
          "다시 시작하거나 충전기를 뺄 때까지 충전하지 않습니다.",
          "再開するか電源を外すまで充電を停止します。",
          "在手动恢复或拔掉电源前将保持暂停充电。")
    }

    var detailDischarging: String {
        t("Running on battery power while plugged in.",
          "충전기를 꽂은 채 배터리를 먼저 씁니다.",
          "電源接続のままバッテリーを優先消費しています。",
          "插电状态下优先消耗电池电量。")
    }

    func detailTopUpFull(_ hours: Int) -> String {
        if hours > 0 {
            return t("Returns to your limit on unplug or after \(hours)h.",
                     "충전기를 빼거나 \(hours)시간이 지나면 원래 제한으로 돌아갑니다.",
                     "電源を外すか\(hours)時間経過後に元の制限へ戻ります。",
                     "拔掉电源或\(hours)小时后将自动恢复原充电上限。")
        }
        return t("Returns to your limit automatically when unplugged.",
                 "충전기를 빼면 원래 제한으로 돌아갑니다.",
                 "電源を外すと元の制限へ自動的に戻ります。",
                 "拔掉电源后自动恢复原充电上限。")
    }

    func calStep(_ stage: CalibrationStage, upper: Int) -> String {
        switch stage {
        case .chargingTo100: return t("1/4 · Charging to 100%", "1/4 · 100%까지 충전", "1/4 · 100%まで充電", "1/4 · 充电至100%")
        case .dischargingTo15: return t("2/4 · Discharging to 15%", "2/4 · 15%까지 방전", "2/4 · 15%まで放電", "2/4 · 放电至15%")
        case .rechargingTo100: return t("3/4 · Recharging to 100%", "3/4 · 100%까지 다시 충전", "3/4 · 100%まで再充電", "3/4 · 重新充至100%")
        case .dischargingToTarget, .idle: return t("4/4 · Returning to \(upper)%", "4/4 · \(upper)%까지 방전", "4/4 · \(upper)%へ戻し中", "4/4 · 恢复至\(upper)%")
        }
    }

    func calStepWaiting(_ step: String) -> String {
        t("\(step) · Plug in charger to continue.",
          "\(step) · 충전기를 꽂으면 이어집니다.",
          "\(step) · 充電器を接続すると再開します。",
          "\(step) · 插上充电器后将继续。")
    }

    var backendNative: String { t("macOS Limit", "macOS 충전 제한", "macOS制限", "macOS限制") }
    var backendDetecting: String { t("Detecting", "감지 중", "検出中", "检测中") }
    var backendUnsupported: String { t("Unsupported", "미지원", "非対応", "不支持") }

    // MARK: - Domain Titles

    func alertTitle(_ kind: AlertKind) -> String {
        switch kind {
        case .limitReached: return t("Charge Limit Reached", "충전 제한 도달", "充電上限に到達", "已达充电上限")
        case .topUpComplete: return t("Top Up Complete (100%)", "Top Up (100%) 완료", "Top Up (100%) 完了", "Top Up 已充满 (100%)")
        case .lowBattery: return t("Low Battery", "배터리 부족", "バッテリー残量低下", "电池电量低")
        case .hot: return t("High Battery Temperature", "배터리 고온", "バッテリー高温", "电池温度过高")
        case .thermalPaused: return t("Heat Protection Activated", "발열 보호 작동", "発熱保護が作動", "过热保护已触发")
        case .chargeLimitDrift: return t("Charge Limit Drift Detected", "충전 제한 이탈 감지", "充電上限の逸脱を検出", "检测到充电上限偏移")
        case .calibrationDue: return t("Calibration Recommended", "배터리 보정 권장", "キャリブレーション推奨", "建议校准电池")
        case .calibrationComplete: return t("Calibration Complete", "배터리 보정 완료", "キャリブレーション完了", "电池校准完成")
        case .slowCharger: return t("Weak Charger Detected", "충전기 출력 부족", "充電器出力不足", "充电器功率不足")
        case .highEnergyApp: return t("High Battery Drain App", "배터리 전력 폭주 앱 감지", "高消費電力アプリを検出", "检测到高耗电应用")
        case .awakeEnded: return t("Sleep Prevention Ended", "절전 방지 종료", "スリープ防止終了", "防休眠已结束")
        case .schedule: return t("Schedule Executed", "예약 실행", "スケジュール実行", "定时任务已执行")
        }
    }

    func alertTip(_ kind: AlertKind) -> String {
        switch kind {
        case .limitReached: return t("Notifies when battery reaches your charge limit.", "배터리가 설정한 충전 상한에 도달했을 때 알립니다.", "設定した充電上限に達した時に通知します。", "电量达到设定的充电上限时通知。")
        case .topUpComplete: return t("Notifies when Top Up finishes charging to 100%.", "외출용 Top Up이 100% 충전 완료되었을 때 알립니다.", "Top Upが100%充電完了した時に通知します。", "Top Up充满至100%时通知。")
        case .lowBattery: return t("Notifies on battery when charge drops below your threshold.", "충전기 없이 사용 중 잔량이 설정 기준 이하로 떨어질 때 알립니다.", "バッテリー駆動時に残量が基準以下になると通知します。", "使用电池且电量低于阈值时通知。")
        case .hot: return t("Notifies when battery temperature rises above your threshold.", "배터리 온도가 설정 기준 이상으로 높아질 때 알립니다.", "バッテリー温度が基準以上になった時に通知します。", "电池温度高于设定阈值时通知。")
        case .thermalPaused: return t("Notifies when Heat Protection pauses charging.", "발열 보호가 작동해 충전을 일시 정지했을 때 알립니다.", "発熱保護により充電が一時停止した時に通知します。", "过热保护暂停充电时通知。")
        case .chargeLimitDrift: return t("Notifies if battery keeps charging past your limit for over 10 minutes.", "충전 제한이 10분 이상 유지되지 않을 때 알립니다.", "充電上限の逸脱が10分以上続いた時に通知します。", "充电上限失效持续超过10分钟时通知。")
        case .calibrationDue: return t("Notifies when the recommended calibration interval has elapsed.", "마지막 보정 이후 권장 주기가 지났을 때 알립니다.", "前回のキャリブレーションから推奨期間が経過した時に通知します。", "距离上次校准达到建议周期时通知。")
        case .calibrationComplete: return t("Notifies when a 4-stage calibration cycle finishes.", "4단계 배터리 보정이 완료되었을 때 알립니다.", "4段階キャリブレーションが完了した時に通知します。", "4阶段电池校准完成时通知。")
        case .slowCharger: return t("Notifies if battery drains while plugged in due to high load.", "충전기 연결 중 소비 전력이 더 커서 배터리가 줄어들 때 알립니다.", "充電中にもかかわらず消費電力が上回り残量が減る時に通知します。", "插电状态下因负载过高导致掉电时通知。")
        case .highEnergyApp: return t("Notifies when running on battery and sustained drain exceeds your wattage threshold for 3 minutes.", "배터리 사용 중 설정 전력 이상 소비가 3분 지속될 때 원인 앱을 찾아 알립니다.", "バッテリー駆動時に設定W以上の消費が3分続くと原因アプリを通知します。", "使用电池时若持续3分钟超出设定功耗，自动查找并通知高耗电应用。")
        case .awakeEnded: return t("Notifies when a manual awake session ends by timer or safety guard.", "직접 절전 방지가 시간 만료나 안전 조건으로 종료될 때 알립니다.", "手動スリープ防止が時間切れや安全解除で終了した時に通知します。", "手动防休眠因定时结束或安全保护停止时通知。")
        case .schedule: return t("Notifies whenever a scheduled automation rule runs.", "예약해 둔 자동화 규칙이 실행되었을 때 알립니다.", "予約した自動化ルールが実行された時に通知します。", "定时自动化规则执行时通知。")
        }
    }

    func afterMacOSCalTitle(_ action: AfterMacOSCalibrationAction) -> String {
        switch action {
        case .dischargeToLimit: return t("Discharge to limit", "제한까지 방전", "上限まで放電", "放电至上限")
        case .holdWithoutDischarge: return t("Hold without draining", "현재 잔량 유지", "現在残量を維持", "保持当前电量")
        case .continueCalibration: return t("Continue full calibration", "전체 보정 이어서 진행", "フルキャリブを続行", "继续完整校准")
        }
    }

    func powerModeTitle(_ level: PowerModeLevel) -> String {
        switch level {
        case .automatic: return t("Auto", "자동", "自動", "自动")
        case .lowPower: return t("Low Power", "저전력", "低電力", "低电量")
        case .highPower: return t("High Power", "고성능", "高出力", "高功率")
        }
    }

    func energyThresholdTitle(_ threshold: EnergyThreshold) -> String {
        switch threshold {
        case .low: return t("Low", "낮음", "低", "低")
        case .medium: return t("Med", "보통", "標準", "中")
        case .high: return t("High", "높음", "高", "高")
        }
    }

    func homeSectionTitle(_ section: HomeSection) -> String {
        switch section {
        case .powerFlow: return t("Power Flow", "전력 흐름", "電力フロー", "功率流向")
        case .history: return t("Charts & Health", "잔량·온도·수명 기록", "グラフ・履歴", "电量/温度/健康图表")
        case .energyApps: return t("Energy Impact Apps", "전력을 많이 쓰는 앱", "高消費電力アプリ", "高耗电应用")
        case .details: return t("Battery & Charger Details", "배터리·충전기 정보", "バッテリー・充電器詳細", "电池与充电器详情")
        }
    }

    func actionTitle(_ action: AutomationAction) -> String {
        switch action {
        case .setLimit(let p): return t("Set limit to \(p)%", "충전 제한 \(p)%", "充電上限 \(p)%", "设置充电上限 \(p)%")
        case .autoOptimal: return t("Auto-Optimal Mode", "오토 수명 최적화", "自動最適モード", "自动寿命优化")
        case .topUp: return t("Top Up (100%)", "Top Up (100%)", "Top Up (100%)", "Top Up (100%)")
        case .topUpTarget(let p): return t("One-Time Charge to \(p)%", "1회 \(p)%까지 충전", "1回のみ\(p)%まで充電", "单次充至 \(p)%")
        case .normalCharging: return t("Resume Normal Charging", "평소 충전으로 돌아가기", "通常充電へ戻す", "恢复正常充电")
        case .pauseCharging: return t("Pause Charging", "충전 일시정지", "充電一時停止", "暂停充电")
        case .discharge(let p): return t("Discharge to \(p)%", "\(p)%까지 방전", "\(p)%まで放電", "放电至 \(p)%")
        case .calibrate: return t("Start Calibration", "보정 시작", "キャリブ開始", "开始校准")
        case .lowPower(let on): return on ? t("Low Power On", "저전력 모드 켜기", "低電力モードON", "开启低电量模式") : t("Low Power Off", "저전력 모드 끄기", "低電力モードOFF", "关闭低电量模式")
        case .highPower(let on): return on ? t("High Power On", "고성능 모드 켜기", "高出力モードON", "开启高功率模式") : t("High Power Off", "고성능 모드 끄기", "高出力モードOFF", "关闭高功率模式")
        case .powerMode(let level): return t("Power Mode: \(powerModeTitle(level))", "전원 모드: \(powerModeTitle(level))", "電源モード: \(powerModeTitle(level))", "电源模式：\(powerModeTitle(level))")
        case .sailing(let on): return on ? t("Sailing On", "Sailing 켜기", "Sailing ON", "开启 Sailing") : t("Sailing Off", "Sailing 끄기", "Sailing OFF", "关闭 Sailing")
        case .keepAwake(let h): return h.map { t("Keep Awake \($0)h", "\($0)시간 절전 방지", "\($0)時間スリープ防止", "防休眠 \($0)小时") } ?? t("Keep Awake Indefinitely", "계속 절전 방지", "無期限スリープ防止", "持续防休眠")
        case .allowSleep: return t("Allow Sleep", "절전 방지 끄기", "スリープ防止OFF", "关闭防休眠")
        }
    }

    func hotkeyLabel(_ shortcut: GlobalHotkeyManager.Shortcut) -> String {
        switch shortcut {
        case .toggleTopUp: return t("⌃⌥⌘T · Toggle Top Up", "⌃⌥⌘T · Top Up 토글", "⌃⌥⌘T · Top Up切替", "⌃⌥⌘T · 切换 Top Up")
        case .togglePause: return t("⌃⌥⌘P · Pause / Resume", "⌃⌥⌘P · 충전 일시정지/재개", "⌃⌥⌘P · 充電停止/再開", "⌃⌥⌘P · 暂停/恢复充电")
        case .toggleAwake: return t("⌃⌥⌘A · Toggle Awake", "⌃⌥⌘A · 직접 절전 방지 토글", "⌃⌥⌘A · スリープ防止切替", "⌃⌥⌘A · 切换防休眠")
        case .toggleLowPower: return t("⌃⌥⌘L · Toggle Low Power", "⌃⌥⌘L · 저전력 모드 토글", "⌃⌥⌘L · 低電力モード切替", "⌃⌥⌘L · 切换低电量模式")
        }
    }

    // MARK: - Battery Tab

    var modeAutoOptimal: String { t("Auto-Optimal", "오토 수명 최적화", "自動最適", "自动优化") }
    var modeManual: String { t("Manual", "수동 설정", "手動設定", "手动设置") }
    var helpModePicker: String {
        t("Auto applies 70–80% Sailing and 36°C Heat Guard; Manual lets you customize every limit.",
          "오토는 권장 70–80% Sailing과 36°C 발열 보호를 자동 적용하고, 수동은 모든 한계값을 직접 지정합니다.",
          "自動は推奨70–80% Sailingと36°C発熱保護を適用し、手動では全数値を個別に設定できます。",
          "自动模式应用推荐的70–80% Sailing与36°C过热保护；手动模式可自定义各项参数。")
    }

    var chargeLimit: String { t("Charge Limit", "충전 제한", "充電上限", "充电上限") }
    var stopTopUp: String { t("Stop Top Up", "Top Up 중지", "Top Up 停止", "停止 Top Up") }
    var startTopUp: String { t("Top Up to 100%", "외출용 Top Up (100%)", "外出用 Top Up (100%)", "外出充至 100% (Top Up)") }
    var helpTopUp: String {
        t("Temporarily charges to 100% before going out, then automatically returns to your limit on unplug or timeout.",
          "외출 전 일시적으로 100%까지 충전합니다. 충전기를 빼거나 자동 해제 시간이 지나면 원래 제한으로 돌아갑니다.",
          "外出前に一時的に100%まで充電します。電源を外すか設定時間後に自動で元の制限に戻ります。",
          "外出前临时充至100%，拔掉电源或超时后自动恢复原充电上限。")
    }

    func nativeTopUpNote(_ restore: Int) -> String {
        t("Returns to \(restore)% after reaching 100% and unplugging, or when quitting the app.",
          "100% 충전 후 충전기를 빼거나 앱을 종료하면 \(restore)% 제한으로 돌아갑니다.",
          "100%充電後に電源を外すかアプリを終了すると\(restore)%制限に戻ります。",
          "充满100%并拔掉电源或退出应用后将恢复为\(restore)%上限。")
    }

    var nativeLimitNote: String {
        t("macOS enforces this limit even after quitting. If changed elsewhere, the app restores your choice on launch and wake. Battery drains down to the limit if plugged in above it.",
          "macOS가 제한을 유지하므로 앱을 종료해도 적용됩니다. 다른 곳에서 제한을 바꾸면 앱을 켤 때와 맥이 깨어날 때 고른 값으로 되돌립니다. 잔량이 제한보다 높으면 충전기를 꽂아도 제한까지 배터리를 씁니다.",
          "macOSが制限を維持するためアプリ終了後も有効です。外部で変更された場合は起動・復帰時に元へ戻します。残量が上限超の場合は接続中でも上限まで放電します。",
          "macOS会在应用退出后继续保持该限制；若在其他地方被更改，应用会在启动与唤醒时恢复。电量高于上限时即使插电也会优先消耗至上限。")
    }

    var resumeCharging: String { t("Resume", "다시 충전", "充電再開", "恢复充电") }
    var pauseCharging: String { t("Pause", "일시정지", "一時停止", "暂停") }
    var discharge: String { t("Discharge", "방전", "放電", "放电") }
    var calibrate: String { t("Calibrate", "보정", "キャリブ", "校准") }
    var stopCalibrate: String { t("Stop", "보정 중지", "中止", "停止校准") }
    var stopShort: String { t("Stop", "중지", "停止", "停止") }

    func toCurrentLimit(_ limit: Int) -> String { t("To current limit (\(limit)%)", "현재 제한(\(limit)%)까지", "現在の上限(\(limit)%)まで", "放至当前上限 (\(limit)%)") }
    func toLevel(_ level: Int) -> String { t("To \(level)%", "\(level)%까지", "\(level)%まで", "放至 \(level)%") }

    var helpResume: String { t("Ends pause/discharge and resumes your normal charge-limit policy.", "일시정지·방전을 끝내고 설정된 충전 제한 정책으로 돌아갑니다.", "一時停止・放電を終了し通常の充電制限へ戻します。", "结束暂停或放电，恢复正常充电限制策略。") }
    var helpPause: String { t("Holds battery at the current level and powers the Mac from the adapter.", "현재 잔량에서 충전을 멈추고 어댑터 전원으로만 맥을 사용합니다.", "現在の残量で充電を止め、アダプタ電源のみで駆動します。", "保持当前电量暂停充电，仅使用电源适配器供电。") }
    var helpDischarge: String { t("Uses battery power down to a target level even while plugged in.", "충전기를 꽂은 상태에서 목표 잔량까지 배터리를 먼저 사용합니다.", "電源接続中でも目標残量までバッテリーを優先使用します。", "插电状态下优先消耗电池电量直至目标百分比。") }
    var helpCalibrate: String { t("Runs a 4-stage 100%→15%→100%→limit cycle to keep battery gauge readings accurate.", "100%→15%→100%→제한 4단계 자동 사이클로 배터리 잔량 표시 오차를 보정합니다.", "100%→15%→100%→上限の4段階で残量表示の誤差を補正します。", "执行100%→15%→100%→上限的4阶段周期以校准电量计读数。") }

    var calInProgress: String { t("Calibration in Progress", "배터리 보정 진행 중", "キャリブレーション実行中", "电池校准进行中") }
    func elapsed(_ dur: String) -> String { t("Elapsed \(dur)", "경과 \(dur)", "経過 \(dur)", "已耗时 \(dur)") }
    var calRunningNote: String {
        t("Idle sleep is prevented by the Helper while plugged in (enable Clamshell Discharge in Awake to continue with the lid closed). Unplugging pauses; reconnecting resumes.",
          "충전기 연결 중에는 앱을 닫아도 Helper가 유휴 절전을 방지합니다(덮개 닫힘 유지는 절전 방지 탭의 클램쉘 방전 옵션 필요). 충전기를 빼면 잠시 대기하고 다시 꽂으면 이어집니다.",
          "電源接続中はアプリを閉じてもHelperがアイドルスリープを防止します（蓋閉じ維持はスリープ防止タブのクラムシェル放電設定が必要）。電源を外すと待機し、再接続で再開します。",
          "插电时即使退出应用也会由Helper防止空闲休眠（合盖继续需在防休眠页开启合盖放电）；拔电会暂停，重插后继续。")
    }

    var autoActiveTitle: String { t("Auto-Optimal Protection Active", "오토 수명 최적화 적용 중", "自動最適保護が有効", "自动寿命优化已启用") }
    var autoBulletSailing: String { t("70–80% Sailing window (avoids high voltage & micro-cycles)", "70–80% 사이만 사용 (고전압·잦은 재충전 방지)", "70–80%で維持（高電圧と微小再充電を防止）", "70–80% 区间运行（减少高压与频繁微循环）") }
    func autoBulletThermal(_ pause: String, _ resume: String) -> String {
        t("Heat Guard: pauses at \(pause), resumes at \(resume)",
          "\(pause) 이상이면 충전을 멈추고 \(resume)에서 재개",
          "\(pause)以上で充電一時停止、\(resume)で再開",
          "达到 \(pause) 暂停充电，降至 \(resume) 自动恢复")
    }
    var autoBulletCal: String { t("30-day calibration reminder", "30일마다 보정 권장", "30日ごとにキャリブ推奨", "每30天建议校准一次") }

    var manualTitle: String { t("Manual Settings", "수동 세부 설정", "手動詳細設定", "手动详细设置") }
    var resetOptimal: String { t("Reset to Auto", "오토 최적값 복원", "推奨値へ戻す", "恢复推荐值") }
    var helpResetOptimal: String { t("Restores 80% limit, 70% Sailing, and 36°C/33°C Heat Guard defaults.", "충전 상한 80%, Sailing 70%, 발열 보호 36°C/33°C 기본값으로 되돌립니다.", "上限80%・Sailing 70%・発熱保護36°C/33°Cの標準値へ戻します。", "恢复80%上限、70% Sailing与36°C/33°C过热保护默认值。") }

    var quickDesk60: String { t("Desk 60%", "거치 60%", "据置 60%", "常驻 60%") }
    var quickRec80: String { t("Rec 80%", "추천 80%", "推奨 80%", "推荐 80%") }
    var quickBal90: String { t("Bal 90%", "균형 90%", "余裕 90%", "均衡 90%") }
    var helpQuick60: String { t("Best for desk-bound plugged-in use (50–60%).", "충전기를 거의 꽂아 두는 데스크톱·상시 거치에 가장 유리합니다(50–60%).", "常時電源接続のデスク利用に最適です（50–60%）。", "最适合长期插电桌面使用（50–60%）。") }
    var helpQuick80: String { t("Best balance of longevity and everyday battery life (70–80%).", "일상 사용과 배터리 수명 보호의 가장 균형 잡힌 권장 구간입니다(70–80%).", "寿命と実用性のバランスが最も良い推奨範囲です（70–80%）。", "兼顾电池寿命与日常续航的最佳推荐区间（70–80%）。") }
    var helpQuick90: String { t("Extra mobility buffer when frequently on the go (80–90%).", "외출이 잦아 여유 잔량이 필요할 때 적합합니다(80–90%).", "外出が多く余裕残量が必要な場合に適しています（80–90%）。", "适合频繁外出需要更高续航余量的场景（80–90%）。") }
    var helpQuick100: String { t("Removes the charge cap and charges to 100%.", "충전 제한을 해제하고 100%까지 충전합니다.", "上限を解除し100%まで充電します。", "取消充电上限，正常充至100%。") }

    var upperLimitLabel: String { t("Upper Limit", "충전 상한", "充電上限", "充电上限") }
    var helpUpperLimit: String { t("Stops charging at this level and runs the Mac from the adapter.", "배터리가 이 잔량에 도달하면 충전을 멈추고 어댑터 전원으로 직결 구동합니다.", "この残量で充電を止め、アダプタ電源のみで駆動します。", "电量达到此值时停止充电，改由电源适配器直供。") }
    var helpSliderCommit: String { t("Applied when you release the slider.", "드래그 후 손을 떼면 적용됩니다.", "ドラッグを離すと適用されます。", "拖动松手后生效。") }
    var calLocksSlider: String { t("Upper limit cannot be changed during calibration.", "보정이 진행되는 동안에는 충전 상한을 바꿀 수 없습니다.", "キャリブレーション中は充電上限を変更できません。", "校准进行期间无法修改充电上限。") }
    var lowLimitRefused: String { t("macOS refused limits below 80%; holding at 80% and retrying in 1 hour.", "macOS가 80% 미만을 받아들이지 않아 80%로 유지하고 있습니다. 한 시간 뒤 다시 시도합니다.", "macOSが80%未満を拒否したため80%で維持し、1時間後に再試行します。", "macOS拒绝低于80%的限制，当前保持80%并在1小时后重试。") }

    var sailingToggle: String { t("Sailing Mode (buffer before refilling)", "Sailing (하한까지 쓴 뒤 다시 충전)", "Sailing（下限まで待って再充電）", "Sailing模式（降至下限后再充）") }
    var helpSailing: String { t("Lets charge drift down to the lower bound before refilling to prevent constant micro-cycles.", "상한 도달 후 1%만 줄어도 바로 재충전하는 미세 사이클을 막기 위해, 하한까지 떨어질 때만 다시 충전합니다.", "上限到達後に1%減るたび再充電する微小サイクルを防ぎ、下限まで落ちてから再充電します。", "达到上限后允许电量自然下降至下限再补电，避免频繁微循环。") }
    var sailingLower: String { t("Sailing Lower Bound", "Sailing 하한", "Sailing下限", "Sailing下限") }
    var helpSailingLower: String { t("Charging resumes once battery drops to or below this percentage.", "이 잔량 이하로 내려가면 충전 상한까지 다시 충전합니다.", "この残量以下になると上限まで再充電します。", "电量降至此值或以下时将重新充至上限。") }

    var thermalToggle: String { t("Heat Protection (pause when hot)", "발열 보호 (뜨거우면 충전 멈춤)", "発熱保護（高温時に充電停止）", "过热保护（高温暂停充电）") }
    var helpThermal: String { t("Pauses charging when battery temperature exceeds your threshold to prevent thermal wear.", "고온에서 충전하면 리튬이온 배터리 열화가 빨라집니다. 기준 온도 이상이면 충전을 잠시 멈춥니다.", "高温での充電は劣化を早めるため、基準温度を超えると充電を一時停止します。", "高温充电会加速电池老化，超过阈值时自动暂停充电。") }
    var thermalPause: String { t("Pause Temperature", "충전 멈춤 온도", "停止温度", "暂停温度") }
    var thermalResume: String { t("Resume Temperature", "충전 재개 온도", "再開温度", "恢复温度") }
    var helpThermalPause: String { t("Pauses charging when battery reaches or exceeds this temperature.", "배터리 온도가 이 값 이상이면 충전을 일시 정지합니다.", "この温度以上になると充電を一時停止します。", "电池达到或超过此温度时暂停充电。") }
    var helpThermalResume: String { t("Resumes charging once battery cools to or below this temperature.", "충전이 멈춘 뒤 배터리가 이 온도 이하로 식으면 충전을 다시 시작합니다.", "この温度以下まで冷えると充電を再開します。", "电池冷却至该温度或以下时恢复充电。") }

    // Power Flow
    var powerFlowTitle: String { t("Power Flow", "전력 흐름", "電力フロー", "功率流向") }
    var pwInstant: String { t("Live", "실시간", "現在", "实时") }
    var pw5m: String { t("5m", "5분", "5分", "5分") }
    var pw15m: String { t("15m", "15분", "15分", "15分") }
    var pw30m: String { t("30m", "30분", "30分", "30分") }
    var helpPowerWindow: String { t("Smooths power spikes using 5/15/30-minute rolling averages.", "순간 전력 출렁임을 줄여 최근 5·15·30분 평균 소비 전력과 예상 사용 시간을 봅니다.", "瞬間的な変動を抑え、5・15・30分平均の消費電力と推定残り時間を表示します。", "使用5/15/30分钟滑动平均平滑功耗波动并估算续航。") }
    var nodeCharger: String { t("Charger", "충전기", "充電器", "充电器") }
    var nodeMac: String { t("Mac", "맥", "Mac", "Mac") }
    var nodeCharging: String { t("Charging", "충전", "充電", "充电") }
    var nodeBattery: String { t("Battery", "배터리", "バッテリー", "电池") }
    var helpNodeCharger: String { t("Live power supplied by the charger (W).", "어댑터에서 맥으로 실제 유입되는 전력(W)입니다.", "充電器からMacへ供給中の電力(W)です。", "充电器实际输入至Mac的功率(W)。") }
    var helpNodeMac: String { t("Total power consumed by Mac components (W).", "CPU·GPU·화면 등 맥 시스템 전체가 소비하는 전력(W)입니다.", "CPU・GPU・画面などMac全体が消費中の電力(W)です。", "Mac整机当前消耗的功率(W)。") }
    var helpNodeBattery: String { t("Power entering (→) or leaving (←) the battery (W).", "배터리로 충전되거나(→) 배터리에서 소모되는(←) 전력(W)입니다.", "バッテリーへ充電(→)または放電(←)されている電力(W)です。", "充入(→)或流出(←)电池的功率(W)。") }
    func avgRemainingNote(_ win: String, _ dur: String) -> String {
        t("Est. battery life (\(win) avg): ~\(dur)",
          "\(win) 평균 소비 기준 예상 사용 시간: 약 \(dur)",
          "\(win)平均消費ベース推定残り時間: 約\(dur)",
          "按\(win)平均功耗估算续航：约\(dur)")
    }

    // Charts
    var historyTitle: String { t("History", "기록", "履歴", "记录") }
    var metricCharge: String { t("Charge", "잔량", "残量", "电量") }
    var metricTemp: String { t("Temp", "온도", "温度", "温度") }
    var metricPower: String { t("Power", "전력", "電力", "功率") }
    var metricHealth: String { t("Health", "수명", "容量", "健康") }
    var range24h: String { t("24h", "24시간", "24時間", "24小时") }
    var range7d: String { t("7d", "7일", "7日", "7天") }
    var axisDate: String { t("Date", "날짜", "日付", "日期") }
    var axisZero: String { t("Zero", "기준", "基準", "基准") }
    var axisBaseline: String { t("Baseline", "바닥", "基準", "基线") }
    var helpChartMetric: String { t("Switch between 7-day charge/temp/power logs and long-term daily health trends.", "최근 7일 잔량·온도·전력 추이 또는 일별 배터리 수명 장기 추이를 전환해 봅니다.", "直近7日の残量・温度・電力推移と長期的な最大容量推移を切り替えます。", "在7天电量/温度/功率曲线与长期每日健康趋势之间切换。") }
    var helpExportCSV: String { t("Export battery history to CSV", "배터리 기록 CSV 내보내기", "バッテリー履歴をCSV出力", "导出电池记录为CSV") }
    var historyCollecting: String { t("Samples every 5 minutes while running. Chart appears shortly.", "앱을 켜 두면 5분마다 기록합니다. 조금 뒤에 그래프가 나타납니다.", "起動中5分ごとに記録します。間もなくグラフが表示されます。", "运行期间每5分钟记录一次，稍后将显示图表。") }
    var tempCollecting: String { t("Chart appears once valid temperature samples accumulate.", "유효한 온도 기록이 쌓이면 그래프가 나타납니다.", "有効な温度データが蓄積するとグラフが表示されます。", "收集到有效温度样本后将显示图表。") }
    var healthEmpty: String { t("Daily health, capacity, and cycle snapshots are recorded once per day.", "일별 배터리 수명·용량·사이클 추이가 하루에 한 번씩 누적 기록됩니다.", "日次の最大容量・サイクル履歴が1日1回記録されます。", "每天记录一次电池健康度、容量与循环次数。") }
    var healthNeeds2Days: String { t("Trend chart appears once 2+ days of records exist.", "2일 이상 기록이 쌓이면 수명 추이 그래프가 표시됩니다.", "2日以上の履歴が貯まると推移グラフが表示されます。", "累计2天以上记录后将显示健康趋势图。") }
    func healthSummaryLeft(_ days: Int, _ c1: Int, _ c2: Int) -> String {
        t("\(days)d logged · cycles \(c1)→\(c2)", "\(days)일 기록 · 사이클 \(c1)→\(c2)회", "\(days)日記録・サイクル \(c1)→\(c2)回", "已记录\(days)天 · 循环 \(c1)→\(c2)次")
    }
    func healthSummaryRight(_ h: Double, _ mah: Int) -> String {
        let v = String(format: "%.1f%%", h)
        return t("Now \(v) (\(mah) mAh)", "현재 \(v) (\(mah) mAh)", "現在 \(v) (\(mah) mAh)", "当前 \(v) (\(mah) mAh)")
    }

    // Energy Apps
    var energyTitle: String { t("Energy Impact Apps", "전력을 많이 쓰는 앱", "高消費電力アプリ", "高耗电应用") }
    var helpEnergyThreshold: String { t("Minimum impact threshold: Low (5+), Med (15+), High (30+).", "에너지 영향 표시 기준입니다. 낮음(5+)은 더 많은 앱을, 높음(30+)은 전력 소모가 큰 앱만 보여줍니다.", "表示しきい値：低(5+)・標準(15+)・高(30+)。", "能量影响筛选阈值：低(5+)、中(15+)、高(30+)。") }
    var helpRefreshEnergy: String { t("Measure now", "지금 다시 측정", "今すぐ再計測", "立即刷新检测") }
    var includeBgProcesses: String { t("Include background processes", "백그라운드 프로세스 포함", "バックグラウンド処理を含める", "包含后台进程") }
    var helpIncludeBg: String { t("Also lists non-.app system daemons and CLI tools.", "일반 앱(.app) 외에 시스템 데몬이나 CLI 도구 같은 백그라운드 프로세스도 목록에 포함합니다.", "通常アプリ(.app)以外にシステムデーモンやCLIも表示します。", "同时显示非.app的系统守护进程与命令行工具。") }
    var energyNote: String { t("Relative energy impact score, similar to Activity Monitor.", "숫자는 활성 상태 보기의 '에너지 영향'과 같은 종류의 상대 값입니다.", "アクティビティモニタの「エネルギー影響」と同様の相対値です。", "数值与“活动监视器”中的能量影响含义相同。") }
    var energyMeasuring: String { t("Measuring...", "측정하는 중입니다.", "計測中です...", "正在检测...") }
    func energyNone(_ level: String) -> String { t("No apps above the \(level) threshold.", "기준(\(level))을 넘는 앱이 없습니다.", "基準（\(level)）を超えるアプリはありません。", "暂无超过\(level)阈值的高耗电应用。") }

    // Details
    var detailsTitle: String { t("Battery & Charger Info", "배터리·충전기 정보", "バッテリー・充電器情報", "电池与充电器信息") }
    var rowHardwarePct: String { t("Hardware Charge", "하드웨어 잔량", "ハードウェア残量", "硬件电量") }
    var rowOfficialCap: String { t("Official Capacity", "공식 용량 (수명)", "公称最大容量", "系统最大容量") }
    var rowRawCap: String { t("Raw BMS Capacity", "실측 원시 용량", "実測生容量", "原始BMS容量") }
    var rowVoltAmp: String { t("Voltage · Current", "전압 · 전류", "電圧・電流", "电压 · 电流") }
    var rowCycleRating: String { t("Cycle Count", "사이클 수명", "充放電サイクル", "循环寿命") }
    var rowPeakTemp: String { t("Peak Battery Temp", "배터리 최고 온도", "バッテリー最高温度", "电池历史最高温") }
    var rowRecordedTemp: String { t("Recorded Temp Range", "기록 온도 범위", "記録温度範囲", "记录温度范围") }
    var rowPackVoltage: String { t("Pack Voltage Range", "팩 전압 범위", "パック電圧範囲", "电池组电压范围") }
    var rowLastFull: String { t("Last Full Charge", "마지막 완전 충전", "最終満充電", "上次充满") }
    var rowLastCal: String { t("Last Calibration", "마지막 보정", "最終キャリブ", "上次校准") }
    var rowNextCal: String { t("Next Recommended", "다음 권장 보정", "次回推奨日", "下次建议校准") }
    var rowCharger: String { t("Charger", "충전기", "充電器", "充电器") }
    var rowSupply: String { t("Rated Output", "공급", "定格出力", "额定输出") }
    var rowFirmware: String { t("Charger Firmware", "충전기 펌웨어", "充電器ファームウェア", "充电器固件") }
    var noRecord: String { t("None", "기록 없음", "記録なし", "无记录") }
    func appRecorded(_ lo: String, _ hi: String) -> String { t(" (app \(lo)–\(hi))", " (앱 기록 \(lo)–\(hi))", "（アプリ記録 \(lo)–\(hi)）", "（应用记录 \(lo)–\(hi)）") }
    var helpRawCap: String { t("Uncorrected battery gauge max capacity. Large drift from official capacity suggests calibrating.", "배터리 게이지의 비보정 최대 용량입니다. 공식 용량과 차이가 크면 보정을 권장합니다.", "補正前の最大容量です。公称値と差が大きい場合はキャリブを推奨します。", "电池计量芯片的未平滑最大容量，与系统值差异较大时建议校准。") }
    var helpVoltAmp: String { t("Live battery pack voltage (V) and charge (+)/discharge (-) current (A).", "현재 배터리 팩 전압(V)과 충전(+)/방전(-) 전류(A)입니다.", "現在のバッテリー電圧(V)と充電(+)/放電(-)電流(A)です。", "当前电池组电压(V)与充电(+)/放电(-)电流(A)。") }
    var helpPeakTemp: String { t("Lifetime peak temperature recorded by the battery pack.", "배터리 칩이 출고 이후 기록한 역대 최고 온도입니다.", "出荷以降にバッテリーチップが記録した最高温度です。", "电池出厂以来芯片记录的历史最高温度。") }
    var helpPackVoltage: String { t("Lifetime minimum–maximum pack voltage observed.", "배터리 출고 이후 관측된 최저–최고 전압 범위입니다.", "出荷以降に記録された最小〜最大パック電圧です。", "电池出厂以来记录的最低至最高电压范围。") }

    // MARK: - Awake Tab

    var manualAwakeTitle: String { t("Manual Sleep Prevention", "직접 절전 방지", "手動スリープ防止", "手动防休眠") }
    var helpManualAwake: String { t("Clicking a button keeps CPU & network awake even with the lid closed while letting the screen turn off.", "버튼을 누르면 화면은 꺼지고 덮개를 닫아도 CPU·네트워크 작업이 계속 실행됩니다.", "ボタンを押すと画面は消灯したまま、蓋を閉じてもCPU・通信を維持します。", "点击后屏幕照常熄灭，合盖也可保持CPU与网络持续运行。") }
    func untilTime(_ time: String) -> String { t("Until \(time)", "\(time)까지", "\(time)まで", "至 \(time)") }
    var indefiniteOn: String { t("Indefinite", "계속 켜짐", "無期限ON", "持续开启") }
    var stopAwake: String { t("Turn Off Sleep Prevention", "절전 방지 끄기", "スリープ防止を停止", "关闭防休眠") }
    var helpStopAwake: String { t("Ends sleep prevention immediately and restores normal macOS sleep & lid behavior.", "절전 방지를 즉시 종료하고 macOS 기본 절전·덮개 동작으로 되돌립니다.", "スリープ防止を直ちに終了し、通常のスリープ・蓋動作へ戻します。", "立即停止防休眠并恢复macOS默认休眠与合盖行为。") }
    func keepForHours(_ h: Int) -> String { t("Keep \(h)h", "\(h)시간 유지", "\(h)時間維持", "保持 \(h)小时") }
    var keepIndefinitely: String { t("Keep On", "계속 유지", "無期限維持", "持续保持") }
    var helpKeepHours: String { t("Prevents sleep (including closed lid) for the chosen hours. Display still turns off.", "정한 시간 동안 덮개를 닫아도 잠들지 않습니다. 화면은 평소처럼 꺼집니다.", "指定時間、蓋を閉じてもスリープしません。画面は通常通り消灯します。", "在设定时长内合盖也不休眠，屏幕照常熄灭。") }
    var helpKeepIndef: String { t("Prevents sleep (including closed lid) until stopped or app quits.", "직접 끌 때까지 덮개를 닫아도 잠들지 않습니다. 앱을 종료하면 원래대로 돌아갑니다.", "手動停止またはアプリ終了まで蓋を閉じてもスリープしません。", "合盖也不休眠，直至手动关闭或退出应用。") }

    var safetyAutoStopToggle: String { t("Auto-stop on overheat or low battery", "과열·저배터리 시 자동 해제", "過熱・低残量で自動解除", "过热或低电量时自动停止") }
    var helpSafetyAutoStop: String { t("Default ON: stops sleep prevention automatically if Mac overheats or battery drops below threshold. Uncheck to keep running no matter what (do not store in a bag).", "기본 켜짐: 맥이 과열되거나 배터리가 기준 이하로 떨어지면 자동으로 절전 방지를 끕니다. 체크를 해제하면 과열·저배터리 상황에서도 끝까지 유지합니다.", "標準ON：過熱や低残量時に自動停止します。OFFにすると過熱・残量切れまで強制維持します（バッグ収納厳禁）。", "默认开启：过热或低于设定电量时自动解除。取消勾选则会一直运行到底（切勿装包）。") }
    var lowBatteryLimitPicker: String { t("Battery cutoff", "배터리 기준", "残量基準", "电量阈值") }
    func percentOrLess(_ p: Int) -> String { t("≤ \(p)%", "\(p)% 이하", "\(p)%以下", "≤ \(p)%") }
    var ignoreLowBattery: String { t("Ignore low battery", "저배터리 무시", "低残量を無視", "忽略低电量") }
    var helpLowBatteryCutoff: String { t("Stops sleep prevention on battery at or below this level.", "배터리 사용 중 이 잔량 이하가 되면 절전 방지를 자동으로 끕니다.", "バッテリー駆動時にこの残量以下になると自動停止します。", "使用电池且电量降至此阈值以下时自动停止防休眠。") }
    var stopWhenUnplugged: String { t("Stop on unplug", "충전기 빠지면 끄기", "電源切断で停止", "拔电即停") }
    var helpStopUnplugged: String { t("Ends sleep prevention immediately when the charger is disconnected.", "전원 어댑터가 분리되면 즉시 절전 방지를 종료합니다.", "電源アダプタが外れると即座にスリープ防止を解除します。", "断开电源适配器时立即停止防休眠。") }
    var safetyOffWarning: String { t("Safety cutoff is OFF: stays awake through overheating and battery drain. Avoid placing in a closed bag.", "안전 해제 꺼짐: 과열되거나 배터리가 바닥날 때까지 끝까지 동작합니다. 가방 보관을 피하세요.", "安全解除OFF：過熱や残量ゼロまで動作し続けます。バッグへの収納は避けてください。", "安全停止已关闭：过热或电量耗尽前都将持续运行，请勿装入包中。") }

    var agentAwakeTitle: String { t("Coding Agent Auto-Awake", "코딩 에이전트 자동 절전 방지", "コーディングエージェント自動防止", "编程代理自动防休眠") }
    var helpAgentAwake: String { t("Prevents sleep only while supported coding agents are actively running a prompt.", "지원 코딩 에이전트가 실제로 응답을 생성하거나 명령을 실행하는 동안에만 절전을 막습니다.", "対応エージェントが実際にプロンプトを実行中の間だけスリープを防ぎます。", "仅在支持的编程代理实际执行任务期间防止休眠。") }
    var awakeActive: String { t("Awake Active", "절전 방지 활성", "防止中", "防休眠生效") }
    var awakeIdle: String { t("Idle", "대기 중", "待機中", "待机中") }
    var agentAwakeToggle: String { t("Prevent sleep while a prompt runs", "프롬프트 실행 중 자동 절전 방지", "プロンプト実行中に自動防止", "运行任务期间自动防休眠") }
    var agentAwakeSub: String { t("Ignores idle open apps; screen turns off normally.", "켜 두기만 한 상태는 제외하고, 화면은 평소처럼 꺼집니다.", "起動中の待機状態は除外し、画面は通常通り消灯します。", "仅打开未运行不触发；屏幕照常熄灭。") }
    var helpAgentPrivacy: String { t("Reads only turn start/end markers on disk; never reads or stores conversation content.", "대화 내용은 읽지 않고 각 에이전트의 실행 상태 표시만 감지합니다.", "会話内容は読まず、ディスク上の実行開始・終了マーカーのみ検知します。", "仅检测磁盘上的运行状态标记，不读取或保存对话内容。") }
    var helpAgentChips: String { t("Highlighted green while an agent is actively running a prompt.", "초록색으로 켜진 에이전트가 현재 작업을 실행 중입니다.", "緑色で点灯しているエージェントが現在実行中です。", "绿色高亮表示该代理当前正在执行任务。") }
    var agentCoversLid: String { t("Keep awake with lid closed while working", "에이전트 작업 중 덮개를 닫아도 유지", "作業中は蓋を閉じても維持", "代理运行时合盖也保持唤醒") }
    var helpAgentCoversLid: String { t("Allows coding agents to finish with the lid closed. Turns off the built-in display immediately when no external monitor is attached.", "코딩 에이전트가 자동으로 절전을 막는 동안 덮개를 닫아도 작업이 멈추지 않게 합니다. 외장 모니터가 없으면 내장 화면을 즉시 끕니다.", "エージェント稼働中に蓋を閉じても処理が止まらないようにします。外部モニター未接続時は内蔵画面を即座に消灯します。", "允许编程代理自动防休眠期间合盖继续运行；未连接外接显示器时立即熄灭内置屏幕。") }
    var agentSafetyOffNote: String { t("Note: overheat/low-battery safety cutoff is disabled above, so agent auto-awake will not stop automatically either.", "주의: 위에서 과열·저배터리 자동 해제가 꺼져 있어 에이전트 작업 중에도 자동 중단되지 않습니다.", "注意：上で過熱・低残量自動解除がOFFのため、エージェント稼働中も自動停止しません。", "注意：上方已关闭过热/低电量自动停止，代理运行时也不会自动中断。") }

    var extraActionsTitle: String { t("Extra Actions", "추가 동작", "追加動作", "附加行为") }
    var optAwakeUntilLimit: String { t("Prevent sleep until charge limit reached", "충전이 제한에 닿을 때까지 잠들지 않기", "充電上限までスリープ防止", "充至上限前防止休眠") }
    var optAwakeDischarging: String { t("Prevent sleep while discharging / calibrating", "방전·보정 중 잠들지 않기", "放電・キャリブ中はスリープ防止", "放电/校准期间防止休眠") }
    var optClamshellDischarge: String { t("Allow clamshell (lid closed) discharge", "방전·보정 중 덮개 닫힘(클램쉘) 허용", "放電・キャリブ中のクラムシェル許可", "允许合盖（桌面模式）放电/校准") }
    var optLockOnLid: String { t("Lock screen when closing lid while awake", "깨어 있는 채 덮개를 닫으면 화면 잠그기", "スリープ防止中に蓋を閉じたらロック", "防休眠期间合盖立即锁屏") }
    var optMuteDisplaySleep: String { t("Mute audio while display is off", "화면이 꺼지면 소리 끄기", "画面消灯中は消音", "熄屏时自动静音") }
    var helpOptAwakeLimit: String { t("Prevents idle sleep from delaying charging before reaching your cap.", "충전 중 잠자기로 들어가 충전이 늦어지거나 중단되는 것을 막습니다.", "充電中のスリープによる充電遅延・中断を防ぎます。", "防止充至上限前因休眠导致充电变慢或中断。") }
    var helpOptAwakeDischarge: String { t("Keeps the Mac awake until manual discharge or calibration finishes.", "직접 시작한 방전이나 배터리 보정이 끝날 때까지 유휴 절전을 막습니다.", "手動放電やキャリブレーション完了までアイドルスリープを防ぎます。", "手动放电或校准完成前保持系统唤醒。") }
    var helpOptClamshell: String { t("Keeps discharge & calibration running even with the lid closed on an external display.", "덮개를 닫고 외부 모니터를 쓰는 상태에서도 방전·보정이 끊기지 않게 합니다.", "外部モニター接続で蓋を閉じた状態でも放電・キャリブを継続します。", "连接外接显示器合盖使用时也能持续放电与校准。") }
    var helpOptLockLid: String { t("Locks the screen immediately when you close the lid during sleep prevention.", "절전 방지 중 덮개를 닫아 자리를 비울 때 화면을 즉시 잠급니다.", "スリープ防止中に蓋を閉じて離席する際、即座に画面ロックします。", "防休眠期间合盖离开时立即锁屏保护隐私。") }
    var helpOptMute: String { t("Mutes system audio when the display sleeps and restores it on wake.", "화면이 꺼져 있는 동안 알림음·소리를 음소거하고, 화면이 켜지면 원래대로 복원합니다.", "画面消灯中はシステム音を消音し、点灯時に元へ戻します。", "熄屏期间自动静音，亮屏后自动恢复。") }

    // MARK: - Automation Tab

    var scheduleTitle: String { t("Schedules", "예약", "スケジュール", "定时任务") }
    var templatesLabel: String { t("Templates", "템플릿", "テンプレート", "模板") }
    var helpTemplates: String { t("Add common commute, overnight, or calibration schedules in one click.", "자주 쓰는 출근·야간·보정 예약을 한 번에 추가합니다.", "定番の通勤前・夜間・キャリブ予定をワンクリック追加します。", "一键添加常用通勤、夜间或校准定时任务。") }
    var tplCommuteTopUp: String { t("Weekday Top Up (Mon–Fri 07:00)", "출근 전 Top Up (평일 07:00)", "平日出勤前 Top Up (月〜金 07:00)", "工作日出行前 Top Up（周一至五 07:00）") }
    var tplNight80: String { t("Overnight 80% Limit (Daily 23:00)", "야간 80% 수명 보호 (매일 23:00)", "夜間80%保護 (毎日 23:00)", "夜间80%保护（每日 23:00）") }
    var tplSundayCal: String { t("Weekend Calibration (Sun 10:00)", "주말 배터리 보정 (일 10:00)", "週末キャリブ (日 10:00)", "周末电池校准（周日 10:00）") }
    var tplWorkHighPower: String { t("Workday High Power (Mon–Fri 09:00)", "작업 시간 고성능 (평일 09:00)", "平日高出力モード (月〜金 09:00)", "工作时段高功率（周一至五 09:00）") }

    var cancel: String { t("Cancel", "취소", "キャンセル", "取消") }
    var add: String { t("Add", "추가", "追加", "添加") }
    var save: String { t("Save", "저장", "保存", "保存") }
    var updateDone: String { t("Update", "수정 완료", "更新", "完成修改") }
    var scheduleEmptyNote: String { t("Automatically run charge limits, Top Up, awake sessions, or power mode changes on selected days and times.", "정한 요일과 시각에 충전 제한, Top Up, 절전 방지, 전원 모드 전환 등을 자동으로 실행합니다.", "指定曜日・時刻に充電制限、Top Up、スリープ防止、電源モード切替を自動実行します。", "在指定星期和时间自动切换充电上限、Top Up、防休眠或电源模式。") }
    var scheduleGraceNote: String { t("Requires the app to be running. Rules missed during sleep run if the Mac wakes within 30 minutes.", "앱이 켜져 있어야 실행됩니다. 맥이 잠들어 놓친 예약은 30분 안에 깨어나면 실행합니다.", "アプリ起動中に実行されます。スリープで逃した予約も30分以内の復帰なら実行します。", "需保持应用运行；休眠错过的任务若在30分钟内唤醒仍会补执行。") }

    var actionLabel: String { t("Action", "동작", "動作", "动作") }
    var kindSetLimit: String { t("Set Charge Limit", "충전 제한 설정", "充電上限を設定", "设置充电上限") }
    var kindAutoOptimal: String { t("Auto-Optimal Mode", "오토 수명 최적화", "自動最適モード", "自动寿命优化") }
    var kindTopUp: String { t("Top Up (100%)", "Top Up (100%)", "Top Up (100%)", "Top Up (100%)") }
    var kindNormalCharging: String { t("Resume Normal Charging", "평소 충전으로 돌아가기", "通常充電へ戻す", "恢复正常充电") }
    var kindPauseCharging: String { t("Pause Charging", "충전 일시정지", "充電一時停止", "暂停充电") }
    var kindDischarge: String { t("Discharge to Level", "정한 잔량까지 방전", "指定残量まで放電", "放电至指定电量") }
    var kindCalibrate: String { t("Start Calibration", "보정 시작", "キャリブ開始", "开始校准") }
    var kindPowerMode: String { t("Change Power Mode", "전원 모드 변경", "電源モード変更", "切换电源模式") }
    var kindSailing: String { t("Toggle Sailing", "Sailing 전환", "Sailing切替", "切换 Sailing") }
    var kindKeepAwake: String { t("Start Sleep Prevention", "절전 방지 시작", "スリープ防止開始", "开始防休眠") }
    var kindAllowSleep: String { t("Stop Sleep Prevention", "절전 방지 끄기", "スリープ防止停止", "停止防休眠") }
    var timeLabel: String { t("Time", "시각", "時刻", "时间") }
    var onceNote: String { t("Leave all days unselected to run once.", "요일을 고르지 않으면 한 번만 실행합니다.", "曜日未選択の場合は1回のみ実行します。", "不选星期则仅执行一次。") }
    func limitValue(_ p: Int) -> String { t("Limit: \(p)%", "상한: \(p)%", "上限: \(p)%", "上限：\(p)%") }
    func targetValue(_ p: Int) -> String { t("Target: \(p)%", "목표: \(p)%", "目標: \(p)%", "目标：\(p)%") }
    var durationLabel: String { t("Duration", "유지 시간", "時間", "时长") }
    var indefiniteLabel: String { t("Indefinite", "계속", "無期限", "持续") }
    var modeLabel: String { t("Mode", "모드", "モード", "模式") }
    var sailingOnLabel: String { t("Enable Sailing", "Sailing 켜기", "Sailingを有効", "开启 Sailing") }

    var dayNames: [String] {
        switch lang {
        case .english: return ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        case .korean: return ["일", "월", "화", "수", "목", "금", "토"]
        case .japanese: return ["日", "月", "火", "水", "木", "金", "土"]
        case .chinese: return ["日", "一", "二", "三", "四", "五", "六"]
        }
    }

    func daysSummary(_ days: Set<Int>) -> String {
        switch days {
        case []: return t("Once", "한 번", "1回", "单次")
        case Set(1...7): return t("Daily", "매일", "毎日", "每天")
        case Set(2...6): return t("Weekdays", "평일", "平日", "工作日")
        case [1, 7]: return t("Weekends", "주말", "週末", "周末")
        default: return days.sorted().map { dayNames[$0 - 1] }.joined(separator: "·")
        }
    }

    var today: String { t("Today", "오늘", "今日", "今天") }
    var tomorrow: String { t("Tomorrow", "내일", "明日", "明天") }
    func nextRun(_ rel: String, _ time: String) -> String { t("Next: \(rel) \(time)", "다음: \(rel) \(time)", "次回: \(rel) \(time)", "下次：\(rel) \(time)") }
    var helpEditRule: String { t("Edit schedule", "예약 수정", "スケジュール編集", "编辑定时任务") }
    var helpDeleteRule: String { t("Delete schedule", "예약 삭제", "スケジュール削除", "删除定时任务") }

    var powerModeSectionTitle: String { t("Power Mode Control", "전원 모드 제어", "電源モード制御", "电源模式控制") }
    func currentPowerMode(_ title: String) -> String { t("Now: \(title)", "현재: \(title)", "現在: \(title)", "当前：\(title)") }
    var helpPMAuto: String { t("Lets macOS balance performance and efficiency automatically.", "macOS가 작업 부하에 맞춰 전력과 성능을 자동 조절합니다.", "macOSが負荷に応じて電力と性能を自動調整します。", "由macOS根据负载自动平衡性能与能效。") }
    var helpPMLow: String { t("Reduces CPU and display power to save battery and cut heat.", "CPU·화면 전력을 아껴 배터리 사용 시간을 늘리고 발열을 낮춥니다.", "CPU・画面の電力を抑え、駆動時間延長と発熱低減を図ります。", "降低CPU与屏幕功耗以延长续航并减少发热。") }
    var helpPMHigh: String { t("Maximizes cooling and sustained performance on supported MacBook Pros.", "팬 속도와 전력을 최대로 풀어 고부하 작업 성능을 극대화합니다(지원 모델).", "対応MacBook Proで冷却と性能を最大化します。", "在支持的MacBook Pro上释放最大散热与持续性能。") }

    var lowPowerAutoLabel: String { t("Auto Low Power", "저전력 자동 전환", "低電力の自動切替", "低电量自动切换") }
    var lowPowerLevelLabel: String { t("Low Power threshold", "저전력 기준 잔량", "低電力しきい値", "低电量触发阈值") }
    var highPowerAutoLabel: String { t("Auto High Power", "고성능 자동 전환", "高出力の自動切替", "高功率自动切换") }
    var helpLowPowerAuto: String { t("Automatically toggles macOS Low Power Mode based on power source or charge.", "설정한 조건이 될 때 macOS 저전력 모드를 자동으로 켜거나 끕니다.", "条件に応じてmacOS低電力モードを自動切替します。", "按供电状态或电量自动切换macOS低电量模式。") }
    var helpHighPowerAuto: String { t("Automatically enables macOS High Power Mode on adapter or always.", "충전기 연결 시 또는 항상 macOS 고성능 모드로 자동 전환합니다.", "電源接続時または常時、macOS高出力モードへ自動切替します。", "在插电时或始终自动开启macOS高功率模式。") }
    var ruleUnmanaged: String { t("Off (Manual)", "관리 안 함", "自動管理なし", "不自动管理") }
    var ruleAlways: String { t("Always", "항상", "常時", "始终") }
    var ruleOnBattery: String { t("On Battery", "배터리 사용 중", "バッテリー駆動時", "使用电池时") }
    var ruleOnAdapter: String { t("On Charger", "충전기 연결 중", "電源接続時", "连接充电器时") }
    var ruleBelowLevel: String { t("Below Battery Level", "배터리가 낮을 때", "低残量時", "低于指定电量时") }
    var powerModeNeedsHelper: String { t("Install the Helper in Settings to switch or automate Power Mode.", "확장 제어(Helper)를 설치하면 전원 모드를 직접 바꾸거나 자동 전환할 수 있습니다.", "設定タブでHelperをインストールすると電源モード制御が使えます。", "在设置中安装Helper后即可切换或自动管理电源模式。") }

    var shortcutsTitle: String { t("Shortcuts (URL Scheme)", "단축어 연결 (URL)", "ショートカット連携 (URL)", "快捷指令联动 (URL)") }
    var openShortcutsApp: String { t("Open Shortcuts", "단축어 앱 열기", "ショートカットを開く", "打开快捷指令") }
    var helpOpenShortcuts: String { t("Opens Apple Shortcuts to build time, location, Wi-Fi, or charger automations.", "Apple 단축어 앱을 열어 시간·장소·Wi-Fi 자동화에 URL 열기 동작을 추가합니다.", "Appleショートカットを開き、場所・Wi-Fi・充電自動化のURL起動を設定できます。", "打开Apple快捷指令，搭配时间/地点/Wi-Fi自动化调用URL。") }
    var shortcutsNote: String { t("Use 'Open URL' in Apple Shortcuts to trigger actions from location, Wi-Fi, Focus, or charger events.", "단축어 앱의 'URL 열기' 동작에 주소를 넣으면 장소·Wi-Fi·집중모드 자동화와 연동됩니다.", "ショートカットの「URLを開く」で場所・Wi-Fi・集中モード自動化と連携できます。", "在快捷指令中使用“打开URL”操作，即可与地点、Wi-Fi、专注模式联动。") }
    func urlListTitle(_ count: Int) -> String { t("URL Actions (\(count))", "URL 주소 목록 (\(count)개)", "URL一覧 (\(count)件)", "URL 操作列表（\(count)项）") }
    var copied: String { t("Copied", "복사됨", "コピー済", "已复制") }
    var helpCopyURL: String { t("Click to copy this URL for Apple Shortcuts.", "클릭하면 단축어용 URL 주소를 복사합니다.", "クリックでショートカット用URLをコピーします。", "点击复制快捷指令专用URL。") }
    var helpRunURL: String { t("Run this action now", "이 동작을 지금 바로 실행합니다.", "この動作を今すぐ実行します。", "立即执行此操作") }

    // MARK: - Settings Tab

    var helperTitle: String { t("Extended Control (Helper)", "확장 제어 (Helper)", "拡張制御 (Helper)", "扩展控制 (Helper)") }
    var helpHelperTitle: String { t("Background service enabling 50–79% limits, Sailing, Heat Guard, discharge, calibration, MagSafe LED, and Power Mode.", "50–79% 제한, Sailing, 발열 보호, 일시정지, 방전, 보정, MagSafe LED, 전원 모드 전환을 담당하는 백그라운드 서비스입니다.", "50–79%上限、Sailing、発熱保護、一時停止、放電、キャリブ、MagSafe LED、電源モード制御を担うサービスです。", "负责50–79%上限、Sailing、过热保护、暂停、放电、校准、MagSafe指示灯和电源模式的后台服务。") }
    var helperConnected: String { t("Connected", "연결됨", "接続中", "已连接") }
    var helperOutdated: String { t("Update Needed", "업데이트 필요", "更新が必要", "需要更新") }
    var helperNotInstalled: String { t("Not Installed", "설치 안 됨", "未インストール", "未安装") }
    var helperNoteNative: String { t("80–100% limits work without Helper. Below 80%, Sailing, Heat Guard, discharge, calibration, and Power Mode require Helper.", "80–100% 제한은 Helper 없이 되며, 80% 미만·Sailing·발열 보호·방전·보정·전원 모드에는 Helper가 필요합니다.", "80–100%上限はHelper不要。80%未満・Sailing・発熱保護・放電・キャリブ・電源モードにはHelperが必要です。", "80–100%上限无需Helper；低于80%、Sailing、过热保护、放电、校准与电源模式需要Helper。") }
    var helperNoteLegacy: String { t("The privileged Helper is required for charge control on this macOS.", "이 macOS에서 충전을 제어하려면 관리자 권한 Helper가 필요합니다.", "このmacOSで充電制御を行うには管理者権限Helperが必要です。", "当前macOS版本需要安装管理员Helper以控制充电。") }
    var helperReinstall: String { t("Reinstall", "다시 설치", "再インストール", "重新安装") }
    var helperInstall: String { t("Install Now", "바로 설치", "すぐインストール", "立即安装") }
    var helperRemove: String { t("Remove", "제거", "削除", "卸载") }
    var helpRemoveHelper: String { t("Safely removes Helper and restores macOS limit to 80%+ (5% step).", "Helper를 안전하게 제거하고 macOS 충전 제한을 시스템 설정에서 조절 가능한 80% 이상으로 복원합니다.", "Helperを安全に削除し、macOS充電上限を80%以上の5%刻みに復元します。", "安全卸载Helper，并将macOS充电上限恢复至80%以上（5%步进）。") }
    var copyInstallCmd: String { t("Copy Install Command", "설치 명령 복사", "インストールコマンドをコピー", "复制安装命令") }
    var copyUninstallCmd: String { t("Copy Remove Command", "제거 명령 복사", "削除コマンドをコピー", "复制卸载命令") }
    var openMacBatterySettings: String { t("Open macOS Battery Settings", "macOS 배터리 설정 열기", "macOSバッテリー設定を開く", "打开macOS电池设置") }
    var helpHelperMore: String { t("Copy Terminal commands or open macOS Battery Settings.", "터미널용 수동 명령을 복사하거나 macOS 시스템 설정 → 배터리를 엽니다.", "ターミナル用コマンドのコピーやmacOSバッテリー設定を開きます。", "复制终端手动命令或打开macOS系统电池设置。") }
    var copiedInstallNote: String { t("Install command copied to clipboard.", "설치 명령을 클립보드에 복사했습니다.", "インストールコマンドをコピーしました。", "已复制安装命令到剪贴板。") }
    var copiedUninstallNote: String { t("Remove command copied to clipboard.", "제거 명령을 클립보드에 복사했습니다.", "削除コマンドをコピーしました。", "已复制卸载命令到剪贴板。") }

    var chargingExtraTitle: String { t("Charging Options", "충전 추가 설정", "充電追加設定", "充电高级设置") }
    var ledSystem: String { t("macOS Default", "macOS 기본", "macOS標準", "macOS默认") }
    var ledStatus: String { t("Match Status", "충전 상태 표시", "充電状態に連動", "跟随充电状态") }
    var ledOff: String { t("Always Off", "항상 끄기", "常に消灯", "始终熄灭") }
    var helpLED: String { t("Let macOS control MagSafe LED or sync orange (charging), green (holding), off (discharging).", "MagSafe 충전기 불빛을 macOS 기본값에 맡기거나 충전(주황)·유지(초록)·방전(꺼짐)에 맞춰 표시합니다.", "MagSafe LEDをmacOS任せにするか、充電(橙)・維持(緑)・放電(消灯)へ連動します。", "交由macOS控制MagSafe指示灯，或按充电(橙)/保持(绿)/放电(灭)联动。") }
    var drainAboveLimit: String { t("Auto-drain down to limit when above it", "제한보다 높으면 제한까지 배터리 쓰기", "上限超なら上限までバッテリー消費", "高于上限时自动放至上限") }
    var helpDrainAbove: String { t("Uses battery down to your limit even while plugged in when charge starts higher.", "현재 잔량이 설정한 충전 상한보다 높으면 충전기를 꽂아 두어도 상한까지 배터리를 먼저 사용합니다.", "残量が設定上限より高い場合、接続中でも上限までバッテリーを優先消費します。", "当前电量高于上限时，即使插电也优先消耗电池至上限。") }
    var topUpAutoCancel: String { t("Top Up Auto-Reset", "Top Up 100% 자동 해제", "Top Up 自動解除", "Top Up 自动恢复") }
    var topUpKeepUntilUnplug: String { t("Until unplugged", "충전기 분리 시까지 유지", "電源を外すまで維持", "拔掉电源前保持") }
    func topUpAfterHours(_ h: Int) -> String { t("After \(h)h at 100%", "100% 도달 \(h)시간 후 복귀", "100%到達\(h)時間後に解除", "满电\(h)小时后恢复") }
    var helpTopUpAutoCancel: String { t("Prevents leaving the battery at 100% all day if you forget to unplug after Top Up.", "외출용 Top Up으로 100%가 된 뒤 충전기를 빼지 않고 방치해도 지정 시간 후 원래 제한으로 자동 복귀합니다.", "Top Upで100%になった後、抜き忘れても指定時間後に元の制限へ戻します。", "防止Top Up充满100%后忘记拔电而长期高压闲置。") }
    var afterMacOSCalLabel: String { t("After macOS Calibration", "macOS 자동 보정 후", "macOS自動補正後", "macOS自动校准后") }
    var helpAfterMacOSCal: String { t("Choose whether to drain back to limit, hold, or continue full calibration after macOS charges to 100%.", "macOS가 잔량 측정을 위해 스스로 100%까지 충전한 뒤 제한으로 방전할지, 유지할지, 전체 보정을 이어갈지 정합니다.", "macOSが独自に100%まで補正充電した後の動作を選びます。", "选择macOS自行充至100%校准后的后续行为。") }
    var pauseAsleep: String { t("Pause charging while asleep", "맥이 잠자는 동안 충전 멈추기", "スリープ中は充電を停止", "休眠时暂停充电") }
    var helpPauseAsleep: String { t("Stops charging at current level when the Mac enters sleep.", "맥이 잠자기에 들어갈 때 현재 잔량에서 충전을 멈춰 밤사이 과충전을 막습니다.", "スリープ移行時の残量で充電を停止し、夜間の過充電を防ぎます。", "进入休眠时保持当前电量暂停充电。") }
    var pauseWithoutApp: String { t("Pause charging while app is closed", "앱을 종료하면 충전 멈추기", "アプリ終了中は充電停止", "退出应用后暂停充电") }
    var helpPauseNoApp: String { t("Helper prevents further charging while the menu bar app is quit.", "메뉴바 앱이 종료되어 있는 동안 Helper가 추가 충전을 막아 현재 잔량을 유지합니다.", "メニューバーアプリ終了中、Helperが追加充電を止めます。", "菜单栏应用退出期间由Helper阻止继续充电。") }
    func autoCalToggle(_ days: Int) -> String { t("Auto-calibrate every \(days) days", "\(days)일마다 자동 보정", "\(days)日ごとに自動キャリブ", "每\(days)天自动校准") }
    var helpAutoCal: String { t("Automatically starts a 4-stage calibration when plugged in after the interval elapses.", "충전기가 연결된 상태에서 정해진 주기가 지나면 자동으로 4단계 배터리 보정을 시작합니다.", "指定期間経過後、電源接続時に4段階キャリブを自動開始します。", "到达周期且插电时自动开始4阶段电池校准。") }
    var calIntervalLabel: String { t("Calibration Cycle", "보정 권장·실행 주기", "キャリブ推奨・実行間隔", "校准提醒/自动周期") }
    var helpCalInterval: String { t("Interval for the calibration reminder banner and (when enabled above) automatic calibration.", "보정 권장 배너가 뜨는 기준 주기이며, 위 자동 보정을 켜면 해당 주기로 자동 실행됩니다.", "キャリブ推奨通知の間隔です。上の自動キャリブがONの場合は自動実行にも使われます。", "控制校准提醒周期；开启上方自动校准时也将按此周期执行。") }
    var powerOffCaveat: String { t("Apple Silicon Macs cannot maintain charge limits when completely shut down.", "Apple Silicon 맥은 전원을 완전히 끄면 하드웨어 특성상 충전 제한이 유지되지 않습니다.", "Apple Silicon Macは完全シャットダウン時の充電上限維持にハードウェア上非対応です。", "受硬件机制限制，Apple Silicon Mac完全关机时无法维持充电上限。") }

    var menuBarSectionTitle: String { t("Menu Bar & Display", "메뉴 막대 · 표시", "メニューバー・表示", "菜单栏与显示") }
    var styleLabel: String { t("Style", "표시", "表示形式", "显示样式") }
    var styleIconPercent: String { t("Icon + %", "아이콘 + 잔량", "アイコン + 残量", "图标 + 电量") }
    var styleIcon: String { t("Icon only", "아이콘만", "アイコンのみ", "仅图标") }
    var stylePercent: String { t("% only", "잔량만", "残量のみ", "仅电量") }
    var showLimitMenuBar: String { t("Show charge limit (e.g. 78%/80%)", "충전 제한 함께 표시 (예: 78%/80%)", "充電上限を併記 (例: 78%/80%)", "显示充电上限（如 78%/80%）") }
    var showTempMenuBar: String { t("Show battery temperature", "배터리 온도 표시", "バッテリー温度を表示", "显示电池温度") }
    var showPowerMenuBar: String { t("Show system power (W)", "사용 전력 표시 (W)", "消費電力を表示 (W)", "显示系统功耗 (W)") }
    var showTimeMenuBar: String { t("Show remaining time", "남은 시간 표시", "残り時間を表示", "显示剩余时间") }
    var showHardwarePct: String { t("Use hardware percentage", "하드웨어 잔량으로 표시", "ハードウェア残量で表示", "显示硬件原始电量") }
    var useFahrenheit: String { t("Display temperature in °F", "온도를 화씨(°F)로 표시", "温度を華氏(°F)で表示", "使用华氏度(°F)显示温度") }
    var helpMBShowLimit: String { t("Displays your active cap beside percentage in the menu bar.", "메뉴 막대에 현재 충전 상한을 함께 보여줍니다.", "メニューバーに現在の充電上限を併記します。", "在菜单栏电量旁同时显示当前充电上限。") }
    var helpMBShowTemp: String { t("Displays live battery temperature in the menu bar.", "메뉴 막대에 실시간 배터리 온도를 표시합니다.", "メニューバーにリアルタイム温度を表示します。", "在菜单栏显示实时电池温度。") }
    var helpMBShowPower: String { t("Displays live Mac system power draw in watts.", "메뉴 막대에 현재 맥 시스템 소비 전력(W)을 표시합니다.", "メニューバーに消費電力(W)を表示します。", "在菜单栏显示当前整机功耗(W)。") }
    var helpMBShowTime: String { t("Displays time remaining to limit or empty.", "메뉴 막대에 제한 도달 또는 방전까지 남은 예상 시간을 표시합니다.", "メニューバーに上限到達または残り駆動時間を表示します。", "在菜单栏显示距上限或耗尽的预计时间。") }
    var helpMBHardware: String { t("Shows raw BMS percentage. Charge limiting still uses macOS percentage.", "macOS 보정값이 아닌 배터리 칩의 원시 잔량을 표시합니다. 충전 제한 기준은 macOS 값 그대로입니다.", "BMS生の残量を表示します。充電制御は引き続きmacOS基準です。", "显示BMS原始电量；充电上限控制仍以macOS读数为准。") }

    func alertsSectionTitle(_ count: Int) -> String { t("Notifications (\(count) on)", "알림 (\(count)개 켜짐)", "通知 (\(count)件ON)", "通知（已开启 \(count)项）") }
    var alertLowThreshold: String { t("Low battery alert at", "배터리 부족 기준", "残量低下の基準", "低电量提醒阈值") }
    var alertHotThreshold: String { t("High temp alert at", "배터리 고온 기준", "高温アラートの基準", "高温提醒阈值") }
    func tempOrAbove(_ tStr: String) -> String { t("≥ \(tStr)", "\(tStr) 이상", "\(tStr)以上", "≥ \(tStr)") }
    var openMacNotifSettings: String { t("Open macOS Notification Settings", "macOS 알림 설정 열기", "macOS通知設定を開く", "打开macOS通知设置") }
    var helpOpenNotif: String { t("Opens macOS Notifications settings if alerts aren't appearing.", "알림이 뜨지 않을 때 시스템 설정의 알림 권한 화면으로 바로 이동합니다.", "通知が届かない場合にシステム設定の通知画面を開きます。", "若未收到通知，可直接前往系统通知权限设置。") }

    var globalHotkeysToggle: String { t("Global Keyboard Shortcuts", "전역 단축키 사용", "グローバルショートカット", "全局快捷键") }
    var helpGlobalHotkeys: String { t("Trigger Top Up, Pause, Awake, or Low Power from any app (no Accessibility permission needed).", "다른 앱을 쓰는 중에도 단축키로 Top Up·일시정지·절전 방지·저전력 모드를 바로 전환합니다(손쉬운 사용 권한 불필요).", "他アプリ使用中でもショートカットで即座に操作できます（アクセシビリティ権限不要）。", "在任意应用中通过快捷键切换Top Up、暂停、防休眠或低电量（无需辅助功能权限）。") }

    func sectionsTitle(_ visible: Int, _ total: Int) -> String { t("Battery Tab Sections (\(visible)/\(total))", "배터리 탭 항목 표시 (\(visible)/\(total))", "バッテリータブ表示項目 (\(visible)/\(total))", "电池页显示模块（\(visible)/\(total)）") }
    var backupTitle: String { t("Backup & Export", "백업 · 데이터 내보내기", "バックアップ・書き出し", "备份与数据导出") }
    var exportSettings: String { t("Export JSON", "설정 내보내기", "設定書き出し", "导出设置") }
    var importSettings: String { t("Import JSON", "설정 가져오기", "設定読み込み", "导入设置") }
    var exportCSV: String { t("Export CSV", "기록 CSV", "履歴 CSV", "导出 CSV") }
    var helpExportSettings: String { t("Saves all charge rules, schedules, and alert settings to a JSON file.", "현재 모든 충전 규칙·예약·알림 설정을 JSON 파일로 백업합니다.", "充電ルール・スケジュール・通知設定をJSONへバックアップします。", "将全部充电规则、定时任务和通知设置备份为JSON文件。") }
    var helpImportSettings: String { t("Restores settings from a previously exported JSON file.", "백업해 둔 JSON 설정 파일을 불러와 바로 적용합니다.", "バックアップしたJSON設定ファイルを読み込んで適用します。", "从备份的JSON文件恢复全部设置。") }
    var helpExportCSVBtn: String { t("Exports 7-day telemetry and daily health history as CSV.", "최근 7일 잔량·온도·전력 및 일별 수명 추이를 CSV 파일로 저장합니다.", "直近7日のテレメトリと日次容量推移をCSV出力します。", "将7天监测数据与每日健康趋势导出为CSV文件。") }

    // MARK: - ViewModel Messages, Alerts & Errors

    func awakeReason(_ block: AwakeBlock) -> String {
        switch block {
        case .overheated: return t("the Mac overheated", "맥이 너무 뜨거워", "Macが高温になったため", "Mac温度过高")
        case .lowBattery(let limit): return t("battery dropped to \(limit)%", "배터리가 \(limit)% 이하라", "バッテリーが\(limit)%以下になったため", "电量降至\(limit)%以下")
        case .unplugged: return t("charger was unplugged", "충전기가 빠져", "充電器が外れたため", "电源已断开")
        }
    }

    func awakeEndedReason(_ block: AwakeBlock?) -> String {
        if let block {
            let r = awakeReason(block)
            return t("Sleep prevention ended because \(r).", "\(r) 절전 방지를 껐습니다.", "\(r)スリープ防止を終了しました。", "因\(r)，已停止防休眠。")
        }
        return t("Sleep prevention ended after the scheduled duration.", "정한 시간이 지나 절전 방지를 껐습니다.", "指定時間が経過したためスリープ防止を終了しました。", "定时已到，已停止防休眠。")
    }

    func agentPausedReason(_ block: AwakeBlock) -> String {
        let r = awakeReason(block)
        return t("Auto-awake paused because \(r).", "\(r) 작업 중에도 절전을 막지 않습니다.", "\(r)作業中もスリープ防止を停止しています。", "因\(r)，代理运行时暂不阻止休眠。")
    }

    func presetAppliedBanner(_ preset: LongevityPreset, usesNative: Bool) -> String {
        switch preset {
        case .desk60:
            return t("Desk 60% preset applied (50–60% Sailing · 36°C Heat Guard · sleep pause · 60d reminder)",
                     "상시 거치(60%) 세팅 적용 완료 (50–60% Sailing · 36°C 발열보호 · 수면중 멈춤 · 60일 알림)",
                     "常時接続(60%)を適用しました（50–60% Sailing・36°C発熱保護・スリープ停止・60日通知）",
                     "已应用常驻电源(60%)方案（50–60% Sailing · 36°C过热保护 · 休眠暂停 · 60天提醒）")
        case .portable80:
            if usesNative {
                return t("Portable 80% preset applied (80% limit · Top Up 4h reset · alerts)",
                         "이동 겸용(80%) 세팅 적용 완료 (80% 제한 · Top Up 4시간 자동복귀 · 보호 알림)",
                         "携帯兼用(80%)を適用しました（80%上限・Top Up 4h解除・保護通知）",
                         "已应用移动兼顾(80%)方案（80%上限 · Top Up 4小时恢复 · 核心提醒）")
            }
            return t("Portable 80% preset applied (70–80% Sailing · 36°C Heat Guard · 20% low power)",
                     "이동 겸용(80%) 세팅 적용 완료 (70–80% Sailing · 36°C 발열보호 · 20% 저전력)",
                     "携帯兼用(80%)を適用しました（70–80% Sailing・36°C発熱保護・20%低電力）",
                     "已应用移动兼顾(80%)方案（70–80% Sailing · 36°C过热保护 · 20%低电量）")
        }
    }

    var presetUndone: String { t("Previous settings restored.", "이전 설정으로 되돌렸습니다.", "前の設定に戻しました。", "已恢复之前的设置。") }
    func conflictQuitSent(_ count: Int) -> String { t("Sent quit request to \(count) conflicting app(s).", "충돌 앱 \(count)개에 종료 요청을 보냈습니다.", "競合アプリ\(count)件に終了を要求しました。", "已向\(count)个冲突应用发送退出请求。") }
    var conflictOnlyHelper: String { t("Only a background helper is running. Uninstall it from that app.", "백그라운드 Helper만 실행 중입니다. 해당 앱에서 Helper를 제거해 주세요.", "バックグラウンドHelperのみ実行中です。該当アプリから削除してください。", "当前仅剩后台Helper在运行，请在对应应用中卸载。") }
    var errNeedsHelper: String { t("This feature requires the Helper. Install it in Settings.", "이 기능은 확장 제어(Helper)가 필요합니다. 설정 탭에서 바로 설치할 수 있습니다.", "この機能にはHelperが必要です。設定タブからインストールしてください。", "此功能需要Helper，请在设置标签页中直接安装。") }
    var errNoHighPower: String { t("This Mac does not support High Power Mode.", "이 Mac은 고성능 모드를 지원하지 않습니다.", "このMacは高出力モードに非対応です。", "此Mac不支持高功率模式。") }
    func errUnknownURL(_ url: String) -> String { t("Ignored unknown URL: \(url)", "알 수 없는 주소라 실행하지 않았습니다: \(url)", "不明なURLのため無視しました: \(url)", "忽略未知URL：\(url)") }
    func errHotkeyConflict(_ labels: String) -> String { t("Some shortcuts conflicted with another app: \(labels)", "일부 단축키가 다른 앱과 충돌해 등록되지 않았습니다: \(labels)", "一部ショートカットが他アプリと競合しました: \(labels)", "部分快捷键与其他应用冲突未能注册：\(labels)") }

    var savedCSVBanner: String { t("Battery history saved as CSV.", "배터리 기록을 CSV로 저장했습니다.", "バッテリー履歴をCSV保存しました。", "已将电池记录导出为CSV。") }
    func errExportCSV(_ detail: String) -> String { t("CSV export failed: \(detail)", "기록 내보내기 실패: \(detail)", "CSV書き出し失敗: \(detail)", "导出CSV失败：\(detail)") }
    var savedJSONBanner: String { t("Settings exported to JSON.", "설정을 파일로 내보냈습니다.", "設定をJSONに書き出しました。", "已将设置导出为JSON。") }
    func errExportJSON(_ detail: String) -> String { t("Settings export failed: \(detail)", "설정 내보내기 실패: \(detail)", "設定書き出し失敗: \(detail)", "导出设置失败：\(detail)") }
    var importedJSONBanner: String { t("Settings restored from file.", "설정을 복원했습니다.", "設定を復元しました。", "已从文件恢复设置。") }
    func errImportJSON(_ detail: String) -> String { t("Invalid settings file: \(detail)", "설정 파일 형식이 올바르지 않습니다: \(detail)", "設定ファイルの形式が不正です: \(detail)", "设置文件格式无效：\(detail)") }

    var errNotifDenied: String { t("Notifications are disabled. Allow MacBatteryGuard in System Settings.", "알림이 꺼져 있습니다. 시스템 설정에서 MacBatteryGuard 알림을 허용해 주세요.", "通知が無効です。システム設定でMacBatteryGuardを許可してください。", "通知已关闭，请在系统设置中允许MacBatteryGuard发送通知。") }
    var errLaunchAtLogin: String { t("Launch at login works after installing the app in /Applications.", "로그인 시 자동 실행 설정은 /Applications에 앱 설치 후 동작합니다.", "ログイン時起動は/Applicationsへアプリをインストール後に有効になります。", "将应用安装到 /Applications 后才能开启登录时启动。") }
    var errHelperBundleOnly: String { t("Direct install works when running /Applications/MacBatteryGuard.app. Use Copy Command otherwise.", "앱 번들(/Applications/MacBatteryGuard.app)에서 실행할 때만 바로 설치할 수 있습니다. 터미널 명령 복사를 이용해 주세요.", "直接インストールは/Applications/MacBatteryGuard.app起動時のみ対応です。コマンドコピーをご利用ください。", "仅从 /Applications/MacBatteryGuard.app 运行时支持一键安装，请使用复制命令。") }
    var helperInstalledBanner: String { t("Helper installed successfully.", "확장 제어(Helper)를 설치했습니다.", "Helperをインストールしました。", "Helper安装成功。") }
    var helperRemovedBanner: String { t("Helper removed.", "확장 제어(Helper)를 제거했습니다.", "Helperを削除しました。", "已卸载Helper。") }
    func errHelperScript(isInstall: Bool, detail: String) -> String {
        if isInstall {
            return t("Helper install failed: \(detail)", "Helper 설치 실패: \(detail)", "Helperインストール失敗: \(detail)", "Helper安装失败：\(detail)")
        }
        return t("Helper removal failed: \(detail)", "Helper 제거 실패: \(detail)", "Helper削除失敗: \(detail)", "Helper卸载失败：\(detail)")
    }
    func errHoldTooLow(_ percent: Int) -> String {
        t("This Mac's firmware cannot hold the battery below \(percent)%.",
          "이 Mac의 펌웨어는 배터리를 \(percent)% 미만으로 유지할 수 없습니다.",
          "このMacのファームウェアはバッテリーを\(percent)%未満で維持できません。",
          "此Mac的固件无法将电量保持在\(percent)%以下。")
    }
    var errHelperNoResponse: String { t("Helper did not respond.", "Helper가 응답하지 않습니다.", "Helperから応答がありません。", "Helper无响应。") }
    var errReadNativeLimit: String { t("Could not read macOS charge limit.", "macOS 충전 제한을 읽지 못했습니다.", "macOS充電上限を読み取れませんでした。", "无法读取macOS充电上限。") }
    func errNativeOverwritten(_ wanted: Int, _ actual: Int) -> String {
        t("Set \(wanted)%, but another app or System Settings changed it to \(actual)%.",
          "\(wanted)%로 설정했지만 다른 앱이나 시스템 설정이 \(actual)%로 바꿨습니다.",
          "\(wanted)%に設定しましたが、他のアプリやシステム設定が\(actual)%へ変更しました。",
          "已设为\(wanted)%，但其他应用或系统设置将其改为了\(actual)%。")
    }
    func errConflictBlocked(_ names: String) -> String {
        t("Did not change charge limit because \(names) is running.",
          "\(names)이(가) 실행 중이라 충전 제한을 바꾸지 않았습니다.",
          "\(names)が実行中のため充電上限を変更しませんでした。",
          "由于\(names)正在运行，未更改充电上限。")
    }
    func limitRestoredNotice(_ time: String, _ changed: Int, _ wanted: Int) -> String {
        t("\(time) Limit was changed to \(changed)%; restored your \(wanted)% choice.",
          "\(time) 제한이 \(changed)%로 바뀌어 있어 고른 \(wanted)%로 되돌렸습니다.",
          "\(time) 上限が\(changed)%に変わっていたため\(wanted)%へ戻しました。",
          "\(time) 检测到上限变为\(changed)%，已恢复为您选择的\(wanted)%。")
    }
    func errWriteNativeLimit(_ detail: String) -> String {
        t("Could not change charge limit: \(detail)",
          "충전 제한을 바꾸지 못했습니다: \(detail)",
          "充電上限を変更できませんでした: \(detail)",
          "无法修改充电上限：\(detail)")
    }

    func notificationBody(_ kind: AlertKind, percentage: Int, tempStr: String, calDays: Int, upperLimit: Int, detail: String?) -> String {
        switch kind {
        case .limitReached: return t("Battery reached \(percentage)% (charge limit).", "배터리가 \(percentage)%입니다. 충전 제한에 도달했습니다.", "バッテリーが\(percentage)%（充電上限）に達しました。", "电量已达\(percentage)%（充电上限）。")
        case .topUpComplete: return t("Battery reached 100%. Limit restores automatically when unplugged.", "배터리가 100%까지 충전되었습니다. 외출 시 충전기를 분리하면 원래 제한으로 돌아갑니다.", "100%まで充電されました。電源を外すと元の制限へ戻ります。", "已充满100%，拔掉电源后自动恢复原上限。")
        case .lowBattery: return t("Battery is down to \(percentage)%.", "배터리가 \(percentage)% 남았습니다.", "バッテリー残量が\(percentage)%です。", "电池电量仅剩\(percentage)%。")
        case .hot: return t("Battery temperature is \(tempStr).", "배터리 온도가 \(tempStr)입니다.", "バッテリー温度が\(tempStr)です。", "电池温度达到\(tempStr)。")
        case .thermalPaused: return t("Charging paused because battery reached \(tempStr).", "배터리 온도가 \(tempStr)에 도달해 충전을 일시 정지했습니다.", "バッテリーが\(tempStr)に達したため充電を一時停止しました。", "电池温度达到\(tempStr)，已暂停充电。")
        case .chargeLimitDrift: return t("Battery is still charging at \(percentage)% despite your \(upperLimit)% limit. Check conflicting tools or Helper status.", "충전 상한(\(upperLimit)%)에도 \(percentage)%에서 충전이 계속되고 있습니다. 충돌 앱이나 Helper 상태를 확인해 주세요.", "上限(\(upperLimit)%)にもかかわらず\(percentage)%で充電が続いています。競合アプリやHelperを確認してください。", "尽管设置了\(upperLimit)%上限，电量仍在\(percentage)%继续充电，请检查冲突应用或Helper状态。")
        case .calibrationDue: return t("\(calDays) days since last calibration. Calibration is recommended.", "마지막 보정 이후 \(calDays)일이 지났습니다. 배터리 보정을 권장합니다.", "前回のキャリブから\(calDays)日経過しました。実行を推奨します。", "距上次校准已过\(calDays)天，建议进行电池校准。")
        case .calibrationComplete: return t("Calibration complete. Returned to \(upperLimit)% limit.", "배터리 보정이 완료되어 \(upperLimit)% 제한으로 돌아왔습니다.", "キャリブレーションが完了し\(upperLimit)%制限に戻りました。", "电池校准完成，已恢复\(upperLimit)%上限。")
        case .slowCharger: return t("Charger connected, but battery is draining under load.", "충전기가 연결되어 있지만 소비 전력이 더 커서 배터리가 소모되고 있습니다.", "充電中ですが負荷が高くバッテリーが減少しています。", "已连接充电器，但高负载下电池仍在掉电。")
        case .highEnergyApp, .awakeEnded, .schedule: return detail ?? ""
        }
    }

    // Helper script runner errors
    var errScriptMissing: String { t("Bundled script not found.", "설치 스크립트를 찾을 수 없습니다.", "同梱スクリプトが見つかりません。", "找不到内置安装脚本。") }
    func errAdminPrompt(_ detail: String) -> String { t("Could not open admin prompt: \(detail)", "관리자 인증 창을 열지 못했습니다: \(detail)", "管理者認証ダイアログを開けませんでした: \(detail)", "无法打开管理员授权窗口：\(detail)") }
    func errScriptExit(_ code: Int32) -> String { t("Command exited with code \(code).", "실행이 완료되지 않았습니다 (코드 \(code)).", "コマンドが終了コード\(code)で失敗しました。", "命令执行失败（退出码 \(code)）。") }

    // MARK: - v0.3.0 Additions (Drift, Standby, Target Top Up, Calibration Pause, Throttling, Context Profiles, App/CPU Awake, Conflict Footprints)

    var driftBannerTitle: String {
        t("Charge Limit Not Holding", "충전 제한 유지 이상 감지", "充電上限が維持されていません", "充电上限未能保持")
    }
    func driftBannerNote(_ limit: Int) -> String {
        t("Re-applying the \(limit)% limit repeatedly failed to stop charging for over 10 minutes. Check conflicting battery tools or reinstall Helper.",
          "\(limit)% 제한을 반복 재적용했지만 10분 넘게 충전이 멈추지 않았습니다. 충돌 배터리 도구나 Helper 상태를 확인해 주세요.",
          "\(limit)%制限を再適用しても10分以上充電が止まりません。競合アプリやHelperの状態を確認してください。",
          "反复重新应用\(limit)%上限后仍已持续充电超过10分钟，请检查冲突电池工具或重新安装Helper。")
    }

    var phaseStandby0W: String {
        t("Standby (0W)", "대기 (0W)", "待機 (0W)", "待机 (0W)")
    }
    var detailStandbyAboveLimit: String {
        t("Holding above limit on adapter power (0W battery flow).",
          "어댑터 전원으로 유지 중이며 배터리는 방전되지 않고 대기(0W) 상태입니다.",
          "アダプタ電源で駆動しており、バッテリーは放電せず待機(0W)状態です。",
          "当前由适配器供电，电池保持待机(0W)不放电。")
    }

    func phaseTopUpChargingTarget(_ target: Int) -> String {
        target >= 100 ? phaseTopUpCharging : t("Top Up to \(target)%", "1회 \(target)% 충전 중", "\(target)%へ一時充電中", "单次充至 \(target)% 中")
    }
    func phaseTopUpFullTarget(_ target: Int) -> String {
        target >= 100 ? phaseTopUpFull : t("Top Up Ready (\(target)%)", "1회 \(target)% 도달", "\(target)%到達 (Top Up)", "单次充至 \(target)% 完成")
    }
    func nativeTopUpTargetNote(_ target: Int, _ restore: Int) -> String {
        t("Returns to \(restore)% after reaching \(target)% and unplugging, or when quitting the app.",
          "\(target)% 도달 후 충전기를 빼거나 앱을 종료하면 \(restore)% 제한으로 돌아갑니다.",
          "\(target)%到達後に電源を外すかアプリ終了で\(restore)%制限に戻ります。",
          "充至\(target)%并拔掉电源或退出应用后将恢复为\(restore)%上限。")
    }
    func topUpToTarget(_ target: Int) -> String {
        t("Charge once to \(target)%", "1회 \(target)%까지 충전", "1回のみ\(target)%まで充電", "单次充至 \(target)%")
    }
    var helpTopUpMenu: String {
        t("Pick a one-time target charge level (80%, 90%, or 100%). Automatically reverts after unplugging.",
          "1회성 목표 잔량(80%·90%·100%)까지 충전한 뒤 분리 시 원래 제한으로 자동 복귀합니다.",
          "1回限りの目標残量（80%・90%・100%）まで充電し、電源切断後に自動で元の上限へ戻ります。",
          "选择单次目标电量（80%、90%或100%），拔电后自动恢复原充电上限。")
    }
    var kindTopUpTarget: String {
        t("One-Time Target Charge", "1회 목표 잔량 충전", "1回目標残量充電", "单次目标电量充电")
    }

    var phaseCalibratingPaused: String {
        t("Calibration Paused", "보정 일시정지", "キャリブ一時停止", "校准已暂停")
    }
    var calPausedNote: String {
        t("Calibration is paused at the current charge. Adapter power is active; click Resume to continue.",
          "보정이 현재 단계에서 일시정지되었습니다. 어댑터 전원으로 유지 중이며 '재개'를 누르면 이어서 진행합니다.",
          "キャリブレーションは現在の段階で一時停止中です。「再開」を押すと続行します。",
          "校准已在当前阶段暂停并保持适配器供电，点击“恢复”即可继续。")
    }
    var resumeShort: String { t("Resume", "재개", "再開", "恢复") }
    var pauseShort: String { t("Pause", "일시정지", "一時停止", "暂停") }
    var helpCalPauseResume: String {
        t("Pause or resume calibration without losing the current stage.",
          "현재 보정 단계를 유지한 채 일시정지하거나 다시 이어갑니다.",
          "現在のキャリブ段階を保持したまま一時停止・再開します。",
          "在不丢失当前校准阶段的前提下暂停或恢复校准。")
    }

    // Background App Throttling
    var appThrottleTitle: String {
        t("Background App Throttling (E-Core)", "배터리 백그라운드 앱 스로틀링", "バッテリー駆動時バックグラウンド制限", "电池模式后台应用降频")
    }
    var appThrottleToggle: String {
        t("Throttle registered background apps on battery", "배터리 사용 중 등록 앱 백그라운드 효율 코어 제한", "バッテリー駆動時に登録アプリをEコアへ制限", "使用电池时将已注册后台应用限制至能效核")
    }
    var appThrottleNote: String {
        t("Demotes non-frontmost registered apps (and their helpers) to background priority on battery. Skips apps playing audio or active in the last 5s, and restores automatically on AC or quit.",
          "배터리 사용 중 전면이 아닌 등록 앱과 하위 프로세스를 백그라운드 우선순위로 낮춥니다. 오디오 재생 중이거나 5초 내 활성 앱은 제외되며, 충전기 연결·전면 복귀·앱 종료 시 자동 복원됩니다.",
          "バッテリー駆動中、非アクティブな登録アプリと子プロセスをバックグラウンド優先度に下げます。音声再生中や直前5秒以内のアプリは除外され、電源接続や終了時に自動復元されます。",
          "使用电池时将非前台的已注册应用及其子进程降至后台优先级；跳过正在播放音频或5秒内活跃的应用，插电或退出时自动恢复。")
    }
    var addRunningApp: String { t("Add Running App", "실행 중인 앱 추가", "実行中アプリを追加", "添加运行中的应用") }
    var noEligibleApps: String { t("No eligible running apps", "추가 가능한 실행 앱 없음", "追加可能なアプリなし", "无符合条件的运行中应用") }
    var throttledAppsEmpty: String {
        t("No apps registered. Add from here or click the tortoise icon in Energy Impact Apps.",
          "등록된 앱이 없습니다. 여기서 추가하거나 '전력을 많이 쓰는 앱' 목록의 거북이 아이콘으로 바로 등록할 수 있습니다.",
          "登録済みアプリはありません。ここから追加するか、高消費電力アプリ一覧のカメアイコンで登録できます。",
          "尚未注册应用。可在此添加，或在“高耗电应用”列表中点击乌龟图标一键添加。")
    }
    var helpThrottleAppBtn: String {
        t("Toggle background E-Core throttling for this app while on battery.",
          "배터리 사용 중 이 앱이 백그라운드일 때 효율 코어로 자동 스로틀링합니다.",
          "バッテリー駆動時にこのアプリをバックグラウンド制限する対象へ切替えます。",
          "切换此应用在使用电池且位于后台时自动降频。")
    }
    var throttledNowBadge: String { t("Throttled", "스로틀 중", "制限中", "已降频") }

    // Context Profiles
    var contextProfilesTitle: String {
        t("Auto Profiles", "자동 프로파일", "自動プロファイル", "自动情景配置")
    }
    var contextProfilesEmpty: String {
        t("Automatically adjust charge limit by external display, charger wattage, or time window — and restore your base policy when conditions end.",
          "외장 모니터 연결, 충전기 출력, 시간대에 따라 충전 제한을 자동 전환하고 조건이 해제되면 원래 정책으로 자동 복귀합니다.",
          "外部ディスプレイ・充電器出力・時間帯に応じて充電上限を自動切替し、条件解除時に元の設定へ自動復元します。",
          "根据外接显示器、充电器功率或时间段自动调整充电上限，条件解除后自动恢复原策略。")
    }
    var tplDisplay60: String {
        t("External Display → 60%", "외장 모니터 연결 → 60%", "外部ディスプレイ接続 → 60%", "连接外接显示器 → 60%")
    }
    var tplNightWindow80: String {
        t("Night 23:00–07:00 → 80%", "야간 23:00–07:00 → 80%", "夜間 23:00–07:00 → 80%", "夜间 23:00–07:00 → 80%")
    }
    var profileActiveBadge: String { t("Active", "적용 중", "適用中", "生效中") }
    var profileOverriddenBadge: String { t("Manual Override", "수동 우선", "手動優先", "手动覆盖") }
    var profileReapply: String { t("Reapply Rule", "규칙 재적용", "ルール再適用", "重新应用规则") }
    var profileNameLabel: String { t("Profile Name", "프로파일 이름", "プロファイル名", "配置名称") }
    var profileDisplayLabel: String { t("External Display", "외장 모니터", "外部ディスプレイ", "外接显示器") }
    var profileDisplayAny: String { t("Any", "무관", "指定なし", "不限") }
    var profileDisplayConnected: String { t("Connected", "연결됨", "接続中", "已连接") }
    var profileDisplayBuiltin: String { t("Built-in Only", "내장 화면만", "内蔵のみ", "仅内置屏") }
    var profileAdapterFilter: String { t("Filter by charger wattage", "충전기 출력(W) 조건 사용", "充電器出力(W)条件を使用", "按充电器功率(W)匹配") }
    var profileMinWatts: String { t("Min W", "최소 W", "最小 W", "最低 W") }
    var profileMaxWatts: String { t("Max W", "최대 W", "最大 W", "最高 W") }
    var profileTimeFilter: String { t("Filter by time window", "시간 구간 조건 사용", "時間帯条件を使用", "按时间段匹配") }
    var profileStartTime: String { t("From", "시작", "開始", "开始") }
    var profileEndTime: String { t("To", "종료", "終了", "结束") }
    var profileSailingToggle: String { t("Custom Sailing lower", "Sailing 하한 지정", "Sailing下限を指定", "指定 Sailing 下限") }
    var profilePowerModeLabel: String { t("Power Mode", "전원 모드", "電源モード", "电源模式") }
    var profilePowerModeKeep: String { t("Keep current", "변경 안 함", "変更しない", "保持不变") }
    var profileNeedCondition: String {
        t("Select at least one condition (display, charger wattage, or time window).",
          "외장 모니터·충전기 출력·시간 구간 중 하나 이상의 조건을 선택해 주세요.",
          "外部ディスプレイ・充電器出力・時間帯のいずれか1つ以上を設定してください。",
          "请至少选择一个触发条件（显示器、充电器功率或时间段）。")
    }
    var profileCondDisplayOn: String { t("Ext Display", "외장 모니터", "外部モニタ", "外接屏") }
    var profileCondDisplayOff: String { t("Built-in", "내장만", "内蔵のみ", "仅内屏") }
    var helpMoveRuleUp: String { t("Move higher priority", "우선순위 올리기", "優先度を上げる", "提高优先级") }
    var helpMoveRuleDown: String { t("Move lower priority", "우선순위 내리기", "優先度を下げる", "降低优先级") }

    // App & CPU Auto-Awake
    var customAwakeTitle: String {
        t("App & CPU Auto-Awake", "앱·CPU 자동 절전 방지", "アプリ・CPU自動スリープ防止", "应用与CPU自动防休眠")
    }
    var customAwakeNote: String {
        t("Keeps the Mac awake while any watched app is running or total CPU load stays above your threshold for 30s. Respects the safety cutoff above.",
          "등록한 앱이 실행 중이거나 전체 CPU 사용률이 30초 이상 임계치를 넘으면 자동으로 절전을 막습니다. 위 과열·저배터리 안전 해제를 동일하게 따릅니다.",
          "登録アプリの実行中、またはCPU使用率が30秒以上しきい値を超えると自動でスリープを防ぎます。上の安全自動停止に従います。",
          "当监控应用正在运行或整机CPU占用连续30秒超过阈值时自动防休眠，并遵循上方安全停止规则。")
    }
    var watchedAppsLabel: String { t("Watched Apps", "감시 앱", "監視アプリ", "监控应用") }
    var watchedAppsEmpty: String { t("No apps added", "등록된 앱 없음", "登録アプリなし", "未添加应用") }
    var cpuThresholdLabel: String { t("CPU Load Trigger", "CPU 부하 기준", "CPU負荷しきい値", "CPU负载触发") }
    var cpuOff: String { t("Off", "끔", "OFF", "关闭") }
    func cpuNowLabel(_ pct: Double) -> String {
        let s = String(format: "%.0f%%", pct)
        return t("CPU now \(s)", "현재 CPU \(s)", "現在CPU \(s)", "当前CPU \(s)")
    }
    var runningBadge: String { t("Running", "실행 중", "実行中", "运行中") }
    var cpuTriggerActiveBadge: String { t("CPU Trigger Active", "CPU 트리거 활성", "CPUトリガー作動中", "CPU触发已生效") }

    // Conflict Footprints & Removal Guide
    var residualConflictTitle: String {
        t("Installed Battery Tool Traces", "설치된 충돌 배터리 도구 흔적 감지", "他のバッテリー制御ツールの残存を検出", "检测到其他电池工具残留")
    }
    var residualConflictNote: String {
        t("Not currently running (charge control stays active), but leftover LaunchDaemons or CLIs can wake later and interfere.",
          "현재 실행 중은 아니므로 충전 제어는 정상 유지되지만, 남은 LaunchDaemon·CLI가 나중에 깨어나 간섭할 수 있습니다.",
          "現在は停止中のため充電制御は継続していますが、残存するLaunchDaemonやCLIが後から干渉する可能性があります。",
          "当前未运行（充电控制正常保持），但残留的后台服务或CLI日后启动可能会产生冲突。")
    }
    var scopeChargeLimit: String {
        t("Charge limit conflict", "충전 제한 충돌", "充電上限が競合", "充电上限冲突")
    }
    var scopeLedDischarge: String {
        t("LED / discharge only", "LED·방전 간섭", "LED・放電のみ干渉", "仅LED/放电干扰")
    }
    var removalGuideLabel: String {
        t("Removal Guide", "제거 방법", "削除ガイド", "卸载指南")
    }
    var copyCommand: String {
        t("Copy Command", "명령 복사", "コマンドをコピー", "复制命令")
    }
    func conflictRemovalSteps(_ id: String) -> String {
        switch id {
        case "aldente":
            return t("Quit AlDente, remove its Helper in AlDente settings (or run the Terminal command below), then move AlDente.app to Trash.",
                     "AlDente를 종료하고 앱 설정에서 Helper를 제거(또는 아래 터미널 명령 실행)한 뒤 AlDente.app을 휴지통으로 옮기세요.",
                     "AlDenteを終了し設定からHelperを削除（または下記コマンドを実行）してからアプリを削除してください。",
                     "退出AlDente，在其设置中卸载Helper（或运行下方终端命令），再将应用移至废纸篓。")
        case "opendente":
            return t("Quit OpenDente, unload its helper with the command below, then remove OpenDente.app.",
                     "OpenDente를 종료하고 아래 명령으로 Helper를 언로드·삭제한 뒤 OpenDente.app을 제거하세요.",
                     "OpenDenteを終了し下記コマンドでHelperを削除後、OpenDente.appを削除してください。",
                     "退出OpenDente，运行下方命令卸载Helper，再删除OpenDente.app。")
        case "batfi":
            return t("Quit BatFi, unload its helper daemon with the command below, then move BatFi.app to Trash.",
                     "BatFi를 종료하고 아래 명령으로 백그라운드 Helper를 제거한 뒤 BatFi.app을 삭제하세요.",
                     "BatFiを終了し下記コマンドでHelperを削除後、BatFi.appを削除してください。",
                     "退出BatFi，运行下方命令移除后台Helper，再将BatFi.app移至废纸篓。")
        case "batt":
            return t("Run the uninstall command below to stop and remove the batt daemon.",
                     "아래 명령으로 batt 데몬을 중지하고 제거하세요.",
                     "下記コマンドでbattデーモンを停止・アンインストールしてください。",
                     "运行下方命令停止并卸载batt守护进程。")
        case "battery-toolkit":
            return t("Quit Battery Toolkit, remove its daemon with the command below, then delete Battery Toolkit.app.",
                     "Battery Toolkit을 종료하고 아래 명령으로 데몬을 제거한 뒤 앱을 삭제하세요.",
                     "Battery Toolkitを終了し下記コマンドでデーモンを削除後、アプリを削除してください。",
                     "退出Battery Toolkit，运行下方命令移除守护进程，再删除应用。")
        case "energiza":
            return t("Quit Energiza, remove its privileged helper with the command below, then remove the app.",
                     "Energiza를 종료하고 아래 명령으로 Helper를 제거한 뒤 앱을 삭제하세요.",
                     "Energizaを終了し下記コマンドでHelperを削除後、アプリを削除してください。",
                     "退出Energiza，运行下方命令卸载Helper，再删除应用。")
        case "battery-cli":
            return t("Stop the battery maintain agent and remove its LaunchAgent using the command below.",
                     "아래 명령으로 battery 유지 에이전트를 중지하고 LaunchAgent를 제거하세요.",
                     "下記コマンドでbatteryエージェントを停止しLaunchAgentを削除してください。",
                     "运行下方命令停止battery后台任务并删除LaunchAgent。")
        case "bclm":
            return t("Run the command below to unpersist and uninstall bclm.",
                     "아래 명령으로 bclm 영구 설정을 해제하고 제거하세요.",
                     "下記コマンドでbclmの永続設定を解除しアンインストールしてください。",
                     "运行下方命令取消bclm持久化并卸载。")
        default:
            return t("Quit the conflicting app and remove its background helper daemon.",
                     "충돌 앱을 종료하고 백그라운드 Helper 데몬을 제거해 주세요.",
                     "競合アプリを終了し、バックグラウンドHelperを削除してください。",
                     "退出冲突应用并移除其后台Helper服务。")
        }
    }

    // MARK: - v0.3.1 Additions (Network Profiles, Awake Extensions, High Energy Alerts, Sailing Quick Charge, Discharge ETA, Stall Guard, Cold Guard & Health Analysis)

    func remainingToDischarge(_ target: Int, _ dur: String) -> String {
        t("\(dur) to \(target)% (drain)", "\(target)%까지 방전 \(dur)", "\(target)%まで放電\(dur)", "放至\(target)%约需\(dur)")
    }

    func chargeToLimitNow(_ limit: Int) -> String {
        t("Charge to \(limit)% Limit Now", "지금 상한(\(limit)%)까지 충전", "今すぐ上限(\(limit)%)まで充電", "立即充至上限 (\(limit)%)")
    }
    func helpChargeToLimitNow(_ limit: Int) -> String {
        t("Ends Sailing rest early and charges once up to your \(limit)% charge limit.",
          "Sailing 대기를 잠시 풀고 설정해 둔 \(limit)% 상한까지 지금 바로 충전합니다.",
          "Sailing待機を終了し、現在の充電上限(\(limit)%)まで今すぐ充電します。",
          "提前结束Sailing待机，立即充电至当前\(limit)%上限。")
    }

    var calStallTitle: String {
        t("Calibration Progress Stalled", "배터리 보정 진행 정체 감지", "キャリブレーション進行停滞", "电池校准进度停滞")
    }
    var calStallNote: String {
        t("Battery percentage has not moved for over 45 minutes. Check charger power or pause/stop calibration to restore your normal limit.",
          "45분 이상 잔량 변화가 없습니다. 충전기 연결이나 출력 상태를 확인하거나 보정을 일시정지·중지해 원래 충전 제한으로 복구하세요.",
          "45分以上残量が変化していません。充電器の接続・出力を確認するか、一時停止または中止して通常の上限へ戻してください。",
          "电量已超过45分钟无变化。请检查充电器状态，或暂停/停止校准以恢复原有充电上限。")
    }

    // Network-Based Auto Profiles
    func tplCurrentNetwork(_ limit: Int) -> String {
        t("Current Network → \(limit)%", "현재 네트워크 → \(limit)%", "現在のネットワーク → \(limit)%", "当前网络 → \(limit)%")
    }
    var profileNetworkFilter: String {
        t("Filter by local network (place)", "네트워크(장소) 조건 사용", "ネットワーク（場所）条件を使用", "按本地网络（地点）匹配")
    }
    var helpProfileNetwork: String {
        t("Matches your router's local salted gateway fingerprint offline with zero Location permission.",
          "위치 권한이나 외부 통신 없이 공유기 게이트웨이 로컬 지문으로 집·사무실 등 장소를 구분합니다.",
          "位置情報権限や外部通信なしで、ルーターのローカル指紋により自宅・職場などを自動判別します。",
          "无需定位权限或联网，通过路由器网关本地指纹自动识别家/办公室等场景。")
    }
    var profileNetworkLabelPlaceholder: String {
        t("Place label (e.g. Home, Office)", "장소 이름 (예: 집, 사무실)", "場所名（例：自宅、職場）", "地点名称（如：家、办公室）")
    }
    var useCurrentNetwork: String {
        t("Use Current", "현재 네트워크", "現在の接続を使用", "使用当前网络")
    }
    func bindCurrentNetwork(_ tag: String) -> String {
        t("Bind Current Network (\(tag))", "현재 네트워크 등록 (\(tag))", "現在のネットワークを登録 (\(tag))", "绑定当前网络 (\(tag))")
    }
    func profileNetworkMatchedHint(_ suffix: String) -> String {
        t("Bound locally to gateway fingerprint #\(suffix) (never exported as raw MAC).",
          "로컬 게이트웨이 지문 #\(suffix)에 연결됨(원본 MAC은 저장·내보내기되지 않음).",
          "ローカルゲートウェイ指紋 #\(suffix) に紐付け済（生MACは保存されません）。",
          "已绑定本地网关指纹 #\(suffix)（不会明文保存路由器MAC）。")
    }
    var profileNetworkUnavailable: String {
        t("No local Ethernet/Wi-Fi gateway detected right now (VPN/IPv6-only/offline).",
          "현재 인식 가능한 로컬 Wi-Fi/유선 게이트웨이가 없습니다(오프라인·VPN·IPv6 전용).",
          "現在ローカルWi-Fi/有線ゲートウェイを検出できません（オフライン・VPN・IPv6のみ）。",
          "当前未检测到本地Wi-Fi/以太网网关（离线、VPN或纯IPv6环境）。")
    }

    // Awake Extensions
    var displayAwakeBadge: String {
        t("Display On", "화면 유지", "画面維持", "屏幕常亮")
    }
    var untilClockLabel: String {
        t("Until time", "시각 지정", "時刻指定", "保持至指定时间")
    }
    var startUntilClock: String {
        t("Start", "시작", "開始", "开始")
    }
    var helpStartUntilClock: String {
        t("Keeps the Mac awake until the chosen wall-clock time (today or tomorrow).",
          "선택한 시각(오늘 또는 내일)까지 절전을 방지합니다.",
          "指定した時刻（今日または明日）までスリープを防止します。",
          "保持Mac唤醒直至所选时间点（今天或明天）。")
    }
    var keepDisplayAwakeToggle: String {
        t("Also keep display awake (presentations / reading)", "화면도 켜 두기 (발표·대시보드·읽기용)", "ディスプレイも点灯維持（プレゼン・閲覧用）", "同时保持屏幕常亮（演示/阅读）")
    }
    var helpKeepDisplayAwake: String {
        t("Prevents display sleep during manual awake sessions. Built-in display still sleeps automatically if the lid closes without an external monitor.",
          "직접 절전 방지 중 화면 꺼짐도 막습니다. 외장 모니터 없이 덮개를 닫으면 안전을 위해 내장 화면은 자동으로 꺼집니다.",
          "手動スリープ防止中に画面消灯も防ぎます。外部モニタなしで蓋を閉じた場合は内蔵画面は自動消灯します。",
          "手动防休眠期间阻止屏幕熄灭；未接外接屏合盖时内置屏仍会自动熄屏以保安全。")
    }
    var awakeOnAudioToggle: String {
        t("Keep awake during active audio / calls", "오디오 재생·화상회의 중 자동 유지", "音声再生・通話中は自動で維持", "播放音频或通话时自动防休眠")
    }
    var helpAwakeOnAudio: String {
        t("Prevents sleep while any app is actively outputting audio (meetings, calls, media).",
          "화상회의·통화·미디어 등 오디오 출력이 활성화된 동안 자동으로 절전을 막습니다.",
          "オンライン会議・通話・メディア等の音声出力中は自動的にスリープを防ぎます。",
          "当任意应用正在输出音频（会议、通话、媒体）时自动防止休眠。")
    }
    var awakeOnExtDisplayToggle: String {
        t("Keep awake while external display connected", "외장 모니터 연결 중 자동 유지", "外部ディスプレイ接続中は自動で維持", "连接外接显示器时自动防休眠")
    }
    var helpAwakeOnExtDisplay: String {
        t("Automatically prevents idle sleep whenever an external monitor is connected.",
          "외장 모니터가 연결되어 있는 동안 자동으로 절전을 방지합니다.",
          "外部ディスプレイが接続されている間、自動でスリープを防止します。",
          "连接外接显示器期间自动防止系统休眠。")
    }

    // High Energy Drain Alert
    var alertHighEnergyThreshold: String {
        t("High drain alert at", "전력 폭주 알림 기준", "高消費アラート基準", "高耗电提醒阈值")
    }
    func highEnergyAppBody(name: String, impact: Double, watts: Double) -> String {
        let w = String(format: "%.1fW", watts)
        let imp = String(format: "%.0f", impact)
        return t("\(name) (impact \(imp)) is sustaining \(w) battery drain. Open Battery tab to throttle or quit it.",
                 "\(name)(영향도 \(imp))이(가) 배터리에서 \(w) 고전력을 지속 소비 중입니다. 배터리 탭에서 스로틀링하거나 종료할 수 있습니다.",
                 "\(name)（影響度 \(imp)）がバッテリー駆動で\(w)の高消費を続けています。バッテリータブで制限または終了できます。",
                 "\(name)（影响值 \(imp)）正在电池模式下持续消耗 \(w) 高功耗，可在电池页降频或退出。")
    }
    func highEnergyGenericBody(watts: Double) -> String {
        let w = String(format: "%.1fW", watts)
        return t("Sustained \(w) battery drain detected for 3+ minutes. Check Energy Impact Apps.",
                 "배터리에서 \(w) 고전력 소비가 3분 이상 지속되고 있습니다. 전력을 많이 쓰는 앱을 확인해 주세요.",
                 "バッテリー駆動で\(w)の高消費が3分以上続いています。高消費電力アプリを確認してください。",
                 "电池模式已连续3分钟以上维持 \(w) 高功耗，请检查高耗电应用。")
    }

    // Cold Protection & Health Analysis
    var coldGuardToggle: String {
        t("Cold Protection (prevent sub-5°C charging)", "저온 충전 보호 (영하·저온 리튬 도금 방지)", "低温充電保護（低温劣化を防止）", "低温充电保护（防止低温析锂）")
    }
    var helpColdGuard: String {
        t("Pauses charging when the battery pack is too cold to prevent permanent lithium plating.",
          "겨울철 이동 직후 등 배터리 온도가 너무 낮을 때 충전을 잠시 멈춰 영구적인 리튬 도금 손상을 막습니다.",
          "冬場の移動直後などバッテリー温度が低すぎる時に充電を一時停止し、リチウム析出による劣化を防ぎます。",
          "电池温度过低时暂停充电，避免低温充电造成的永久性析锂损伤。")
    }
    var coldPauseLabel: String { t("Pause at or below", "충전 멈춤 저온", "停止温度(低温)", "低温暂停阈值") }
    var coldResumeLabel: String { t("Resume at or above", "충전 재개 온도", "再開温度", "恢复充电阈值") }
    var helpColdPause: String {
        t("Pauses charging when valid battery temperature drops to or below this value (including below 0°C).",
          "정상 측정된 배터리 온도가 이 온도 이하(영하 포함)로 내려가면 충전을 멈춥니다.",
          "バッテリー温度がこの値以下（氷点下含む）になると充電を停止します。",
          "有效电池温度降至此值或以下（含零下）时暂停充电。")
    }
    var helpColdResume: String {
        t("Resumes charging once battery warms back up to this temperature.",
          "배터리 온도가 이 온도 이상으로 회복되면 충전을 다시 시작합니다.",
          "バッテリー温度がこの値以上に回復すると充電を再開します。",
          "电池回温至此温度或以上时自动恢复充电。")
    }
    var phaseColdPaused: String { t("Cold Guard Paused", "저온 보호 중", "低温保護で一時停止", "低温保护已暂停") }
    func detailColdPaused(_ nowTemp: String, _ resumeTemp: String) -> String {
        t("Battery is too cold (\(nowTemp)). Charging resumes automatically at \(resumeTemp) or above.",
          "배터리가 너무 차가워(\(nowTemp)) 충전을 멈췄습니다. \(resumeTemp) 이상으로 데워지면 다시 충전합니다.",
          "バッテリー温度が低いため(\(nowTemp))充電を停止中です。\(resumeTemp)以上で再開します。",
          "电池温度过低（\(nowTemp)），已暂停充电；回温至\(resumeTemp)以上自动恢复。")
    }
    var coldGuardAlertTitle: String { t("Cold Protection Activated", "저온 충전 보호 작동", "低温保護が作動", "低温保护已触发") }
    func coldGuardAlertBody(_ tempStr: String) -> String {
        t("Charging paused because battery temperature is \(tempStr).",
          "배터리 온도가 \(tempStr)로 낮아 충전을 일시 정지했습니다.",
          "バッテリー温度が\(tempStr)と低いため充電を一時停止しました。",
          "电池温度降至\(tempStr)，已暂停充电以保护电芯。")
    }

    var healthWearPer100Cycles: String { t("Wear / 100 cycles", "100사이클당 열화", "100回あたり劣化", "每100循环损耗") }
    var healthMonthlyTrend: String { t("Monthly health trend", "월간 수명 추세", "月間容量推移", "月度健康趋势") }
    var healthEstCyclesTo80: String { t("Est. cycles left to 80%", "80%까지 예상 잔여", "80%まで推定残り", "预计距80%剩余") }
    func cyclesCount(_ n: Int) -> String { t("~\(n) cycles", "약 \(n)회", "約\(n)回", "约 \(n) 次") }
    var healthBmsDrift: String { t("BMS vs OS gauge drift", "BMS–OS 잔량 편차", "BMSとOSの容量差", "BMS与系统读数偏差") }
    var healthDriftCalibrationHint: String {
        t("Raw BMS capacity differs by ≥3% from macOS health — consider running Calibration.",
          "원시 BMS 용량과 macOS 표시 수명의 차이가 3% 이상입니다. 배터리 보정을 권장합니다.",
          "BMS生容量とmacOS表示の差が3%以上あります。キャリブレーションをおすすめします。",
          "原始BMS容量与macOS显示偏差≥3%，建议执行一次电池校准。")
    }
    var rowEnergyCapacity: String { t("Energy Capacity", "에너지 용량", "電力量容量", "能量容量") }
    var rowPeakPower: String { t("Recorded Peak Power", "관측 최대 충·방전", "記録最大充放電", "记录峰值充放功率") }

    // Header Awake Indicator, Closed-Lid Display Dimming, Manual Updates & Bundled Skill
    var headerAwakePill: String { t("Awake", "절전 방지", "起動中", "防休眠") }
    var headerAwakeLidPill: String { t("Lid-Closed", "덮개 유지", "蓋閉じ維持", "合盖运行") }
    var helpHeaderAwake: String {
        t("Sleep prevention is currently active.",
          "현재 절전 방지가 작동 중입니다.",
          "現在スリープ防止が有効です。",
          "当前正在阻止系统休眠。")
    }
    var helpHeaderAwakeLid: String {
        t("Closed-lid sleep prevention is active (unprivileged IOKit hold).",
          "덮개 닫힘 절전 방지가 작동 중입니다(무권한 IOKit 유지).",
          "蓋閉じスリープ防止が有効です（管理者権限不要のIOKit制御）。",
          "合盖防休眠正在运行（无需管理员权限的IOKit保持）。")
    }
    var awakeClosedLidOn: String {
        t("Closed-Lid Mode On", "덮개 닫힘 유지 중", "蓋閉じモード稼働中", "合盖防休眠已开启")
    }
    var awakeLidIncludedSub: String {
        t("Works with the lid closed (no root helper required).",
          "덮개를 닫아도 유지됩니다(Helper·관리자 권한 불필요).",
          "蓋を閉じても動作します（Helper・管理者権限不要）。",
          "合盖也能持续运行（无需Helper或管理员权限）。")
    }
    var customDurationTitle: String {
        t("Custom hours or specific time", "직접 시간·종료 시각 지정", "時間指定・終了時刻", "自定义时长或指定时间")
    }
    var closedLidDisplayToggle: String {
        t("Experimental: keep display awake when lid closes & dim to 0%",
          "실험 기능: 덮개를 닫아도 화면 유지 + 내장 화면 0% 디밍",
          "実験的機能: 蓋を閉じても画面を維持し内蔵画面を0%に減光",
          "实验功能：合盖时保持屏幕唤醒并将内置屏调暗至 0%")
    }
    var helpClosedLidDisplay: String {
        t("For GUI/browser agents. Attempts to dim a lone built-in screen to 0% and restore brightness when reopened. Unverified on all hardware; safety cutoffs still take precedence.",
          "GUI·브라우저 에이전트용 실험 옵션입니다. 단독 내장 화면 밝기를 0%로 낮추고 덮개를 열면 원래 밝기로 복원합니다. 모든 기기에서 실기 보장되지 않으며 과열·저배터리 차단이 항상 우선합니다.",
          "GUI・ブラウザエージェント向け実験機能です。単独内蔵画面を0%に減光し開いた際に元の明るさへ戻します。過熱・低残量停止が常に優先されます。",
          "面向GUI/浏览器代理的实验选项。尝试将单独的内置屏亮度调至0%，开盖后恢复原亮度；过热与低电量保护始终优先。")
    }
    var closedLidDisplayWarning: String {
        t("Unverified experimental feature. A dimmed screen may stay unlocked, and Lock Screen on lid close can block GUI agents. Brightness restores on reopen or app relaunch (or press the brightness-up key if the app is closed). Never store in a closed bag.",
          "실기 미검증 실험 기능입니다. 화면이 어두워져도 잠금이 풀려 있을 수 있으며, 덮개 잠금을 함께 켜면 GUI 에이전트가 막힐 수 있습니다. 밝기는 덮개 개방·앱 재실행 시 복원되며 앱이 꺼진 경우 밝기 올림 키로 직접 복구할 수 있습니다. 닫힌 가방에 넣지 마세요.",
          "実機未検証の実験機能です。減光中でもロック解除状態が続く場合があり、蓋閉じロック併用でGUI操作が止まることがあります。明るさは開蓋・アプリ再起動時に復元されます（アプリ終了時は輝度アップキーで手動回復）。閉じたバッグに入れないでください。",
          "未经全机型实测的实验功能：屏幕变暗后可能仍处于解锁状态，同时开启合盖锁屏可能阻塞GUI代理。亮度会在开盖或重新打开应用时恢复（若应用未运行可按亮度加键手动恢复）。切勿放入密闭包中。")
    }

    var updatesAndSkillTitle: String {
        t("Updates & Agent Skill", "업데이트 및 에이전트 스킬", "アップデートとエージェントSkill", "更新与代理技能")
    }
    var checkForUpdates: String {
        t("Check for Updates", "업데이트 확인", "アップデートを確認", "检查更新")
    }
    var checkingUpdates: String {
        t("Checking…", "확인 중…", "確認中…", "正在检查…")
    }
    var helpCheckForUpdates: String {
        t("Checks GitHub Releases once on click. No automatic background network requests are ever made.",
          "클릭할 때만 GitHub Releases 최신 버전을 1회 조회합니다. 백그라운드 자동 통신은 하지 않습니다.",
          "クリック時のみGitHub Releasesを1回確認します。自動バックグラウンド通信は一切行いません。",
          "仅在点击时查询一次GitHub Releases最新版本，绝不进行后台自动联网。")
    }
    var copyAgentSkillCmd: String {
        t("Copy Agent Skill Command", "에이전트 스킬 명령 복사", "Skill導入コマンドをコピー", "复制代理技能安装命令")
    }
    var helpCopyAgentSkillCmd: String {
        t("Copies the `npx skills add` command to install the bundled MacBatteryGuard skill for Codex, Claude Code, OpenCode, and other agents.",
          "번들된 MacBatteryGuard 스킬을 Codex·Claude Code·OpenCode 등에 설치하는 `npx skills add` 명령을 복사합니다.",
          "同梱のMacBatteryGuardスキルをCodex・Claude Code・OpenCode等へ導入する `npx skills add` コマンドをコピーします。",
          "复制 `npx skills add` 命令，为 Codex、Claude Code、OpenCode 等代理安装内置 MacBatteryGuard 技能。")
    }
    var manualUpdatePrivacyNote: String {
        t("Manual check only (zero background telemetry). Bundled CLI & Skill let agents run `awake ensure` and `preflight`.",
          "수동 확인 전용(백그라운드 통신 없음). 번들 CLI와 스킬로 에이전트가 `awake ensure`·`preflight`를 직접 호출할 수 있습니다.",
          "手動確認のみ（バックグラウンド通信なし）。同梱CLIとSkillでエージェントが `awake ensure`・`preflight` を利用できます。",
          "仅手动检查（无后台联网）。内置 CLI 与技能支持代理直接调用 `awake ensure` 与 `preflight`。")
    }
    func upToDateLabel(_ version: String) -> String {
        t("You're up to date (v\(version)).",
          "최신 버전입니다 (v\(version)).",
          "最新バージョンです (v\(version))。",
          "已是最新版本 (v\(version))。")
    }
    func updateAvailableLabel(_ latest: String) -> String {
        t("New version available: v\(latest)",
          "새 버전이 있습니다: v\(latest)",
          "新しいバージョンがあります: v\(latest)",
          "发现新版本：v\(latest)")
    }
    var openReleasePage: String {
        t("Open Release", "릴리스 열기", "リリースを開く", "打开下载页")
    }
    var copyBrewUpgrade: String {
        t("Copy brew upgrade", "brew 업그레이드 복사", "brew更新コマンドをコピー", "复制 brew 更新命令")
    }
    func updateCheckFailed(_ detail: String) -> String {
        t("Could not check for updates: \(detail)",
          "업데이트 확인 실패: \(detail)",
          "アップデート確認に失敗しました: \(detail)",
          "检查更新失败：\(detail)")
    }
}
