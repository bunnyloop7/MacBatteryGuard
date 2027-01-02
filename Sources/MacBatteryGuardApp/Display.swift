import AppKit
import MacBatteryGuardCore
import SwiftUI

// Wording and colors shown for the app's state.
extension AppViewModel {
    var l: L10n { L10n(settings.extra.language) }

    /// Keeps battery/charging state always visible; awake state renders as a secondary indicator via `menuBarAwakeSymbol`.
    var menuBarSymbol: String {
        if decision?.phase == .thermalPaused { return isColdPaused ? "snowflake" : "flame.fill" }
        if decision?.phase == .calibrating { return "arrow.triangle.2.circlepath" }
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

    /// Distinct secondary menu bar symbol while sleep prevention is active, verified against available macOS SF Symbols.
    var menuBarAwakeSymbol: String? {
        guard awakeStatus.isPreventingSleep else { return nil }
        let preferred = awakeStatus.isHoldingLid ? "laptopcomputer" : "cup.and.saucer.fill"
        if NSImage(systemSymbolName: preferred, accessibilityDescription: nil) != nil {
            return preferred
        }
        return "bolt.shield.fill"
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

    func formatTemperature(_ celsius: Double, valid: Bool = true, decimals: Int = 1) -> String {
        guard valid, celsius > -40 && celsius < 95 else { return settings.extra.usesFahrenheit ? "--°F" : "--°C" }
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
        if extra.menuBarShowsTemperature, snapshot.isTemperatureValid {
            parts.append(formatTemperature(snapshot.temperatureC, decimals: 0))
        }
        if extra.menuBarShowsPower, let watts = snapshot.systemPowerW { parts.append(String(format: "%.0fW", watts)) }
        if extra.menuBarShowsTime, let minutes = remainingMinutes { parts.append(Self.clock(minutes)) }
        return parts.joined(separator: " ")
    }

    var calibrationElapsedText: String? {
        guard let started = calibrationStartedAt, decision?.calibrationStage != .idle else { return nil }
        let mins = max(0, Int(Date().timeIntervalSince(started) / 60))
        return l.duration(mins)
    }

    var nextCalibrationDate: Date? {
        guard let last = settings.lastCalibrationDate else { return nil }
        return last.addingTimeInterval(Double(settings.effectivePolicy.calibrationIntervalDays) * 86_400)
    }

    /// Target percentage when actively discharging on AC (forced discharge, calibration, or drain-to-limit).
    private var activeDischargeTarget: Int? {
        guard snapshot.externalConnected else { return nil }
        if decision?.phase == .calibrating {
            switch decision?.calibrationStage {
            case .dischargingTo15: return 15
            case .dischargingToTarget: return settings.effectivePolicy.upperLimit
            default: return nil
            }
        }
        if decision?.phase == .discharging || isDrainingToLimit {
            return settings.effectivePolicy.upperLimit
        }
        if usesNativeLimit && nativePhase == .drainingToLimit {
            return nativeLimit?.effectiveLimit ?? 100
        }
        return nil
    }

    /// Time to the limit while charging, to target while discharging on AC, or to empty on battery.
    var remainingMinutes: Int? {
        if snapshot.externalConnected {
            if let target = activeDischargeTarget, snapshot.percentage > target {
                return powerAverage.estimatedMinutesToDischarge(snapshot: snapshot, targetPercent: target, minutes: 5)
            }
            return powerAverage.estimatedMinutesToReachLimit(snapshot: snapshot, targetLimit: currentLimit, minutes: 5)
                ?? snapshot.minutesToReach(currentLimit)
        }
        return snapshot.minutesToEmpty ?? powerAverage.estimatedMinutesToEmpty(snapshot: snapshot, minutes: 15)
    }

    var remainingText: String? {
        remainingMinutes.map { minutes in
            let dur = l.duration(minutes)
            if snapshot.externalConnected {
                if let target = activeDischargeTarget, snapshot.percentage > target {
                    return l.remainingToDischarge(target, dur)
                }
                return l.remainingToLimit(currentLimit, dur)
            }
            return l.remainingOnBattery(dur)
        }
    }

    private static func clock(_ minutes: Int) -> String { String(format: "%d:%02d", minutes / 60, minutes % 60) }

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
            case .onBattery: return l.phaseOnBattery
            case .charging:
                if let target = settings.topUp?.targetPercent { return l.phaseTopUpChargingTarget(target) }
                return l.phaseChargingTo(limit)
            case .chargingPastLimit: return l.phaseMacOSCalibrating
            case .full: return l.phaseFull
            case .holding: return l.phaseHolding(limit)
            case .drainingToLimit: return l.phaseDrainingTo(limit)
            case .waiting:
                return snapshot.percentage > limit ? l.phaseStandby0W : l.phaseWaiting
            }
        }
        guard let phase = decision?.phase else {
            return snapshot.externalConnected ? l.phaseMonitoring : l.phaseOnBattery
        }
        if isMacOSCalibrating { return l.phaseMacOSCalibrating }
        let policy = settings.effectivePolicy
        switch phase {
        case .onBattery: return l.phaseOnBattery
        case .charging: return l.phaseChargingTo(policy.upperLimit)
        case .holdingAtLimit:
            if isDrainingToLimit { return l.phaseDrainingTo(policy.upperLimit) }
            if isStandbyAboveLimit { return l.phaseStandby0W }
            return l.phaseHolding(policy.upperLimit)
        case .sailingResting: return l.phaseSailing(policy.sailingLower, policy.upperLimit)
        case .thermalPaused: return isColdPaused ? l.phaseColdPaused : l.phaseThermalPaused
        case .topUpCharging: return l.phaseTopUpChargingTarget(activeTopUpTarget ?? 100)
        case .topUpFull: return l.phaseTopUpFullTarget(activeTopUpTarget ?? 100)
        case .calibrating: return isCalibrationPaused ? l.phaseCalibratingPaused : l.phaseCalibrating
        case .paused: return l.phasePaused
        case .discharging: return l.phaseDischarging
        case .unsupported: return l.phaseUnsupported
        }
    }

    var isDrainingToLimit: Bool {
        capabilities?.chargeBackend == .macOSLimit && settings.extra.drainsToLimit != false
            && snapshot.percentage > settings.effectivePolicy.upperLimit
            && snapshot.chargeDirection == .outOfTheBattery
    }

    var isStandbyAboveLimit: Bool {
        capabilities?.chargeBackend == .macOSLimit
            && snapshot.externalConnected
            && snapshot.percentage > settings.effectivePolicy.upperLimit
            && (snapshot.chargeDirection == .idle || snapshot.chargeDirection == .unknown)
    }

    /// One line that explains a state the badge alone does not.
    var phaseDetail: String? {
        if usesNativeLimit {
            if nativePhase == .chargingPastLimit { return l.detailNativePastLimit }
            if nativePhase == .waiting, snapshot.percentage > (nativeLimit?.effectiveLimit ?? 100) {
                return l.detailStandbyAboveLimit
            }
            return nil
        }
        if isMacOSCalibrating {
            return l.detailMacOSCalibrating(l.afterMacOSCalTitle(settings.extra.afterMacOSCalibration))
        }
        let policy = settings.effectivePolicy
        switch decision?.phase {
        case .holdingAtLimit where isStandbyAboveLimit:
            return l.detailStandbyAboveLimit
        case .thermalPaused:
            if isColdPaused {
                return l.detailColdPaused(
                    formatTemperature(snapshot.temperatureC, valid: snapshot.isTemperatureValid),
                    formatTemperature(settings.extra.coldResumeC, decimals: 0)
                )
            }
            return l.detailThermalPaused(
                formatTemperature(snapshot.temperatureC, valid: snapshot.isTemperatureValid),
                formatTemperature(policy.thermalResumeC, decimals: 0)
            )
        case .sailingResting: return l.detailSailing(policy.sailingLower)
        case .paused: return l.detailPaused
        case .discharging: return l.detailDischarging
        case .topUpFull: return l.detailTopUpFull(settings.extra.topUpAutoCancelHours)
        case .calibrating:
            if isCalibrationPaused { return l.calPausedNote }
            let step = l.calStep(decision?.calibrationStage ?? .dischargingToTarget, upper: policy.upperLimit)
            return snapshot.externalConnected ? step : l.calStepWaiting(step)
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
        case .holdingAtLimit where isStandbyAboveLimit: return .secondary
        case .holdingAtLimit, .sailingResting, .topUpFull: return .green
        case .charging, .topUpCharging: return .orange
        case .thermalPaused: return isColdPaused ? .cyan : .red
        case .calibrating: return isCalibrationPaused ? .yellow : .purple
        case .onBattery, .discharging: return .blue
        case .paused: return .yellow
        case .unsupported: return .gray
        case nil: return .secondary
        }
    }

    var backendLabel: String {
        if usesNativeLimit { return l.backendNative }
        guard let caps = capabilities else { return l.backendDetecting }
        switch caps.chargeBackend {
        case .firmwareHysteresis: return "SMC Firmware (bfF0)"
        case .tahoeCHTE: return "SMC Tahoe (CHTE)"
        case .legacyCH0BC: return "SMC Legacy (CH0B)"
        case .macOSLimit: return "macOS + Helper"
        case .unsupported: return l.backendUnsupported
        }
    }

    /// True when this Mac can currently apply charge-limit changes (via macOS 27+ native limit or the Helper).
    var canControlCharging: Bool {
        usesNativeLimit || helperConnected
    }

    /// Neither macOS nor the SMC offers a way in, so installing the helper would not help.
    var hasNoChargeControl: Bool {
        !supportsNativeLimit && (capabilities?.chargeBackend ?? .unsupported) == .unsupported
    }
}

extension AutomationAction {
    var needsChargeControl: Bool {
        switch self {
        case .keepAwake, .allowSleep: return false
        default: return true
        }
    }

    var needsHelper: Bool {
        switch self {
        case .pauseCharging, .discharge, .calibrate, .lowPower, .highPower, .powerMode, .sailing:
            return true
        case .setLimit(let percent), .topUpTarget(let percent):
            return percent < 80
        default: return false
        }
    }
}
