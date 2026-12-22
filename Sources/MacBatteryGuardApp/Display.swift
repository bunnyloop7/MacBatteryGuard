import MacBatteryGuardCore
import SwiftUI

// Wording and colors shown for the app's state.
extension AppViewModel {
    var menuBarSymbol: String {
        if decision?.phase == .thermalPaused { return "flame.fill" }
        if decision?.phase == .calibrating { return "arrow.triangle.2.circlepath" }
        if awakeStatus.isPreventingSleep { return "bolt.shield.fill" }
        if decision?.phase == .paused { return "pause.circle" }
        if snapshot.isCharging { return "battery.100percent.bolt" }
        switch snapshot.percentage {
        case 80...100: return "battery.100percent"
        case 55..<80: return "battery.75percent"
        case 30..<55: return "battery.50percent"
        case 15..<30: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    var shownPercentage: Int {
        guard settings.extra.usesHardwarePercentage, let hardware = snapshot.hardwarePercentage else {
            return snapshot.percentage
        }
        return Int(hardware.rounded())
    }

    var activePowerMode: PowerModeLevel {
        powerMode?.activeLevel(externalConnected: snapshot.externalConnected) ?? .automatic
    }

    func formatTemperature(_ celsius: Double, decimals: Int = 1) -> String {
        guard celsius > 0 else { return settings.extra.usesFahrenheit ? "--°F" : "--°C" }
        if settings.extra.usesFahrenheit {
            let f = celsius * 9.0 / 5.0 + 32.0
            return String(format: "%.\(decimals)f°F", f)
        }
        return String(format: "%.\(decimals)f°C", celsius)
    }

    var menuBarText: String {
        let extra = settings.extra
        var parts: [String] = []
        if extra.menuBarStyle != .icon {
            if extra.menuBarShowsLimit {
                parts.append("\(shownPercentage)%/\(currentLimit)%")
            } else {
                parts.append("\(shownPercentage)%")
            }
        } else if extra.menuBarShowsLimit {
            parts.append("≤\(currentLimit)%")
        }
        if extra.menuBarShowsTemperature, snapshot.temperatureC > 0 {
            parts.append(formatTemperature(snapshot.temperatureC, decimals: 0))
        }
        if extra.menuBarShowsPower, let watts = snapshot.systemPowerW { parts.append(String(format: "%.0fW", watts)) }
        if extra.menuBarShowsTime, let minutes = remainingMinutes { parts.append(Self.clock(minutes)) }
        return parts.joined(separator: " ")
    }

    var calibrationElapsedText: String? {
        guard let started = calibrationStartedAt, decision?.calibrationStage != .idle else { return nil }
        let mins = max(0, Int(Date().timeIntervalSince(started) / 60))
        return Self.duration(mins)
    }

    var nextCalibrationDate: Date? {
        guard let last = settings.lastCalibrationDate else { return nil }
        return last.addingTimeInterval(Double(settings.effectivePolicy.calibrationIntervalDays) * 86_400)
    }

    /// Time to the limit while charging, or to empty on battery.
    var remainingMinutes: Int? {
        if snapshot.externalConnected {
            return snapshot.minutesToReach(currentLimit)
        }
        return snapshot.minutesToEmpty ?? powerAverage.estimatedMinutesToEmpty(snapshot: snapshot, minutes: 15)
    }

    var remainingText: String? {
        remainingMinutes.map { minutes in
            snapshot.externalConnected
                ? "\(currentLimit)%까지 \(Self.duration(minutes))"
                : "\(Self.duration(minutes)) 사용 가능"
        }
    }

    private static func clock(_ minutes: Int) -> String { String(format: "%d:%02d", minutes / 60, minutes % 60) }

    private static func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes)분" : "\(minutes / 60)시간 \(minutes % 60)분"
    }

    var nativePhase: NativeChargePhase {
        NativeChargePhase(snapshot: snapshot, limit: nativeLimit?.effectiveLimit ?? 100)
    }

    var limitOptions: [Int] {
        Set(nativeLimitOptions + [nativeLimit?.effectiveLimit].compactMap { $0 }).sorted()
    }

    var phaseBadgeText: String {
        if usesNativeLimit {
            let limit = nativeLimit?.effectiveLimit ?? 100
            switch nativePhase {
            case .onBattery: return "배터리 사용 중"
            case .charging: return settings.topUp != nil ? "Top Up 100% 충전 중" : "\(limit)%까지 충전 중"
            case .chargingPastLimit: return "macOS 보정 충전 중"
            case .full: return "충전 완료 (100%)"
            case .holding: return "\(limit)% 유지 중"
            case .drainingToLimit: return "\(limit)%까지 낮추는 중"
            case .waiting: return "충전 대기 중"
            }
        }
        guard let phase = decision?.phase else {
            return snapshot.externalConnected ? "모니터링 중" : "배터리 사용 중"
        }
        if isMacOSCalibrating { return "macOS 보정 충전 중" }
        let policy = settings.effectivePolicy
        switch phase {
        case .onBattery: return "배터리 사용 중"
        case .charging: return "\(policy.upperLimit)%까지 충전 중"
        case .holdingAtLimit:
            return isDrainingToLimit ? "\(policy.upperLimit)%까지 낮추는 중" : "\(policy.upperLimit)% 유지 중"
        case .sailingResting: return "Sailing 대기 (\(policy.sailingLower)%–\(policy.upperLimit)%)"
        case .thermalPaused: return "발열 보호 중"
        case .topUpCharging: return "Top Up 100% 충전 중"
        case .topUpFull: return "Top Up 완료 (100%)"
        case .calibrating: return "보정 중"
        case .paused: return "충전 일시정지"
        case .discharging: return "방전 중"
        case .unsupported: return "충전 제어 미지원"
        }
    }

    var isDrainingToLimit: Bool {
        capabilities?.chargeBackend == .macOSLimit && settings.extra.drainsToLimit != false
            && snapshot.percentage > settings.effectivePolicy.upperLimit + 1
    }

    /// One line that explains a state the badge alone does not.
    var phaseDetail: String? {
        if usesNativeLimit {
            return nativePhase == .chargingPastLimit
                ? "macOS가 배터리 잔량을 다시 재려고 가끔 제한을 넘겨 충전합니다. 끝나면 제한으로 돌아갑니다." : nil
        }
        if isMacOSCalibrating {
            return "macOS가 배터리 잔량을 다시 재려고 100%까지 충전 중입니다. 완료 후 설정한 동작('\(settings.extra.afterMacOSCalibration.title)')을 실행합니다."
        }
        let policy = settings.effectivePolicy
        switch decision?.phase {
        case .thermalPaused:
            return "배터리가 \(formatTemperature(snapshot.temperatureC))라 충전을 멈췄습니다. \(formatTemperature(policy.thermalResumeC, decimals: 0)) 이하로 식으면 다시 충전합니다."
        case .sailingResting: return "\(policy.sailingLower)% 이하로 내려가면 다시 충전합니다."
        case .paused: return "다시 시작하거나 충전기를 뺄 때까지 충전하지 않습니다."
        case .discharging: return "충전기를 꽂은 채 배터리를 먼저 씁니다."
        case .topUpFull:
            let hrs = settings.extra.topUpAutoCancelHours
            return hrs > 0
                ? "충전기를 빼거나 \(hrs)시간이 지나면 원래 제한으로 돌아갑니다."
                : "충전기를 빼면 원래 제한으로 돌아갑니다."
        case .calibrating:
            let step: String
            switch decision?.calibrationStage {
            case .chargingTo100: step = "1/4 · 100%까지 충전"
            case .dischargingTo15: step = "2/4 · 15%까지 방전"
            case .rechargingTo100: step = "3/4 · 100%까지 다시 충전"
            default: step = "4/4 · \(policy.upperLimit)%까지 방전"
            }
            return snapshot.externalConnected ? step : "\(step) · 충전기를 꽂으면 이어집니다."
        default: return nil
        }
    }

    var phaseBadgeColor: Color {
        if usesNativeLimit {
            switch nativePhase {
            case .holding, .full: return .green
            case .charging, .chargingPastLimit: return .orange
            case .onBattery, .drainingToLimit: return .blue
            case .waiting: return .secondary
            }
        }
        if isMacOSCalibrating { return .orange }
        switch decision?.phase {
        case .holdingAtLimit where isDrainingToLimit: return .blue
        case .holdingAtLimit, .sailingResting, .topUpFull: return .green
        case .charging, .topUpCharging: return .orange
        case .thermalPaused: return .red
        case .calibrating: return .purple
        case .onBattery, .discharging: return .blue
        case .paused: return .yellow
        case .unsupported: return .gray
        case nil: return .secondary
        }
    }

    var backendLabel: String {
        if usesNativeLimit { return "macOS 충전 제한" }
        guard let caps = capabilities else { return "감지 중" }
        switch caps.chargeBackend {
        case .firmwareHysteresis: return "SMC Firmware (bfF0)"
        case .tahoeCHTE: return "SMC Tahoe (CHTE)"
        case .legacyCH0BC: return "SMC Legacy (CH0B)"
        case .macOSLimit: return "macOS + Helper"
        case .unsupported: return "미지원"
        }
    }

    /// Neither macOS nor the SMC offers a way in, so installing the helper would not help.
    var hasNoChargeControl: Bool {
        !supportsNativeLimit && (capabilities?.chargeBackend ?? .unsupported) == .unsupported
    }
}

extension AlertKind {
    var title: String {
        switch self {
        case .limitReached: return "충전 제한 도달"
        case .topUpComplete: return "Top Up (100%) 완료"
        case .lowBattery: return "배터리 부족"
        case .hot: return "배터리 고온"
        case .thermalPaused: return "발열 보호 작동"
        case .calibrationDue: return "배터리 보정 권장"
        case .calibrationComplete: return "배터리 보정 완료"
        case .slowCharger: return "충전기 출력 부족"
        case .awakeEnded: return "절전 방지 종료"
        case .schedule: return "예약 실행"
        }
    }
}

extension AfterMacOSCalibrationAction {
    var title: String {
        switch self {
        case .dischargeToLimit: return "제한까지 방전"
        case .holdWithoutDischarge: return "현재 잔량 유지"
        case .continueCalibration: return "전체 보정 이어서 진행"
        }
    }
}

extension PowerModeLevel {
    var title: String {
        switch self {
        case .automatic: return "자동"
        case .lowPower: return "저전력"
        case .highPower: return "고성능"
        }
    }
}

extension EnergyThreshold {
    var title: String {
        switch self {
        case .low: return "낮음"
        case .medium: return "보통"
        case .high: return "높음"
        }
    }
}

extension HomeSection {
    var title: String {
        switch self {
        case .powerFlow: return "전력 흐름"
        case .history: return "잔량·온도·수명 기록"
        case .energyApps: return "전력을 많이 쓰는 앱"
        case .details: return "배터리·충전기 정보"
        }
    }
}

extension AutomationAction {
    var title: String {
        switch self {
        case .setLimit(let percent): return "충전 제한 \(percent)%"
        case .autoOptimal: return "오토 수명 최적화"
        case .topUp: return "Top Up (100%)"
        case .normalCharging: return "평소 충전으로 돌아가기"
        case .pauseCharging: return "충전 일시정지"
        case .discharge(let percent): return "\(percent)%까지 방전"
        case .calibrate: return "보정 시작"
        case .lowPower(let on): return on ? "저전력 모드 켜기" : "저전력 모드 끄기"
        case .highPower(let on): return on ? "고성능 모드 켜기" : "고성능 모드 끄기"
        case .powerMode(let level): return "전원 모드: \(level.title)"
        case .sailing(let on): return on ? "Sailing 켜기" : "Sailing 끄기"
        case .keepAwake(let hours): return hours.map { "\($0)시간 절전 방지" } ?? "계속 절전 방지"
        case .allowSleep: return "절전 방지 끄기"
        }
    }

    var needsHelper: Bool {
        switch self {
        case .pauseCharging, .discharge, .calibrate, .lowPower, .highPower, .powerMode, .sailing:
            return true
        case .setLimit(let percent): return percent < 80
        default: return false
        }
    }
}
