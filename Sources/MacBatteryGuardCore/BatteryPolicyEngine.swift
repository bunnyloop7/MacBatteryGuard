import Foundation

public enum CalibrationStage: String, Codable, Sendable, Equatable {
    case idle
    case chargingTo100
    case dischargingTo15
    case rechargingTo100
    case dischargingToTarget
}

public enum GuardPhase: String, Codable, Sendable, Equatable {
    case onBattery
    case charging
    case holdingAtLimit
    case sailingResting
    case thermalPaused
    case topUpCharging
    case topUpFull
    case calibrating
    /// Held where it is because the user paused charging.
    case paused
    case discharging
    case unsupported

    /// Elsewhere the battery may drain on purpose, for example down to a lowered limit.
    public var wantsCharge: Bool { self == .charging || self == .topUpCharging }
}

public enum HardwareAction: Codable, Sendable, Equatable {
    case allowCharging
    case inhibitCharging
    case setFirmwareHysteresis(lower: Int, upper: Int)
    case disableFirmwareHysteresis
    case forceDischarge
    case noChange
}

public struct PolicyDecision: Codable, Sendable, Equatable {
    public let phase: GuardPhase
    public let action: HardwareAction
    public let magSafeLED: MagSafeLEDState
    public let reason: String
    public let calibrationStage: CalibrationStage
    public let topUpActive: Bool
    public let calibrationDue: Bool

    public init(
        phase: GuardPhase,
        action: HardwareAction,
        magSafeLED: MagSafeLEDState,
        reason: String,
        calibrationStage: CalibrationStage,
        topUpActive: Bool,
        calibrationDue: Bool
    ) {
        self.phase = phase
        self.action = action
        self.magSafeLED = magSafeLED
        self.reason = reason
        self.calibrationStage = calibrationStage
        self.topUpActive = topUpActive
        self.calibrationDue = calibrationDue
    }
}

public struct UnplugDebouncer: Sendable, Equatable {
    public let thresholdSeconds: TimeInterval
    private var unpluggedSince: Date?

    public init(thresholdSeconds: TimeInterval = 15) {
        self.thresholdSeconds = max(0, thresholdSeconds)
    }

    public var isPending: Bool { unpluggedSince != nil }

    public mutating func update(externalConnected: Bool, now: Date = Date()) -> Bool {
        if externalConnected {
            unpluggedSince = nil
            return false
        }
        if thresholdSeconds <= 0 {
            return true
        }
        let start = unpluggedSince ?? now
        unpluggedSince = start
        return now.timeIntervalSince(start) >= thresholdSeconds
    }

    public mutating func reset() {
        unpluggedSince = nil
    }
}

public struct BatteryPolicyEngine: Sendable {
    public private(set) var calibrationStage: CalibrationStage = .idle
    public private(set) var calibrationStartedAt: Date?
    public private(set) var isCalibrationPaused: Bool = false
    public private(set) var topUpActive: Bool = false
    public private(set) var topUpTarget: Int = 100
    public private(set) var topUpReachedFull: Bool = false
    public private(set) var topUpFullSince: Date?
    public private(set) var isThermalPaused: Bool = false
    public private(set) var isColdPaused: Bool = false
    public private(set) var isSailingResting: Bool = false
    public private(set) var isMacOSCalibrating: Bool = false
    public private(set) var calibrationStallWarning: Bool = false
    public private(set) var lastCalibrationCompletedDate: Date?
    public private(set) var frozenHoldLimit: Int?
    /// Charging stays off at or below this level until the user resumes or unplugs.
    public private(set) var holdTarget: Int?
    /// Cutting the adapter off looks the same as unplugging it, so remember who did it.
    private var isCuttingAdapter = false
    private var lastUpperLimit: Int?
    private var macOSCalibratingSince: Date?
    private var calibrationProgressStage: CalibrationStage = .idle
    private var calibrationProgressPct: Int?
    private var calibrationProgressAt: Date?
    private var unplugDebouncer: UnplugDebouncer

    /// Sustained time charging past an enforced macOS limit before classifying as macOS calibration.
    public static let macOSCalibrationConfirmSeconds: TimeInterval = 60
    /// Sustained time without expected battery % progress during active plugged-in calibration before warning.
    public static let calibrationStallSeconds: TimeInterval = 45 * 60

    public init(lastCalibrationDate: Date? = nil, unplugDebounceSeconds: TimeInterval = 15) {
        self.lastCalibrationCompletedDate = lastCalibrationDate
        self.unplugDebouncer = UnplugDebouncer(thresholdSeconds: unplugDebounceSeconds)
    }

    public static func snappedHoldLimit(for percentage: Int) -> Int {
        let clamped = max(Self.lowestLimit, min(100, percentage))
        return clamped >= 80 ? (clamped - clamped % 5) : clamped
    }

    /// Pauses charging at the current level, or discharges to a lower one first.
    public mutating func hold(at percent: Int) {
        resumeNormalCharging()
        holdTarget = percent
    }

    public mutating func resumeNormalCharging() {
        cancelTopUp()
        cancelCalibration()
        holdTarget = nil
        frozenHoldLimit = nil
        isMacOSCalibrating = false
        macOSCalibratingSince = nil
    }

    public mutating func startTopUp(target: Int = 100) {
        holdTarget = nil
        frozenHoldLimit = nil
        calibrationStage = .idle
        calibrationStartedAt = nil
        isCalibrationPaused = false
        isMacOSCalibrating = false
        macOSCalibratingSince = nil
        topUpActive = true
        topUpTarget = max(AutomationAction.topUpTargetRange.lowerBound, min(AutomationAction.topUpTargetRange.upperBound, target))
        topUpReachedFull = false
        topUpFullSince = nil
    }

    public mutating func cancelTopUp() {
        topUpActive = false
        topUpTarget = 100
        topUpReachedFull = false
        topUpFullSince = nil
        isMacOSCalibrating = false
        macOSCalibratingSince = nil
    }

    public mutating func startCalibration(at now: Date = Date()) {
        holdTarget = nil
        frozenHoldLimit = nil
        topUpActive = false
        topUpTarget = 100
        topUpReachedFull = false
        topUpFullSince = nil
        isMacOSCalibrating = false
        macOSCalibratingSince = nil
        calibrationStage = .chargingTo100
        calibrationStartedAt = now
        isCalibrationPaused = false
        resetCalibrationProgress()
    }

    public mutating func pauseCalibration() {
        guard calibrationStage != .idle else { return }
        isCalibrationPaused = true
        resetCalibrationProgress()
    }

    public mutating func resumeCalibration() {
        guard calibrationStage != .idle else { return }
        isCalibrationPaused = false
        frozenHoldLimit = nil
        resetCalibrationProgress()
    }

    public mutating func restoreCalibration(stage: CalibrationStage, startedAt: Date, isPaused: Bool) {
        guard stage != .idle else { return }
        holdTarget = nil
        frozenHoldLimit = nil
        topUpActive = false
        topUpTarget = 100
        topUpReachedFull = false
        topUpFullSince = nil
        isMacOSCalibrating = false
        macOSCalibratingSince = nil
        calibrationStage = stage
        calibrationStartedAt = startedAt
        isCalibrationPaused = isPaused
        resetCalibrationProgress()
    }

    public mutating func cancelCalibration() {
        calibrationStage = .idle
        calibrationStartedAt = nil
        isCalibrationPaused = false
        frozenHoldLimit = nil
        resetCalibrationProgress()
    }

    private mutating func resetCalibrationProgress() {
        calibrationProgressStage = .idle
        calibrationProgressPct = nil
        calibrationProgressAt = nil
        calibrationStallWarning = false
    }

    public mutating func evaluate(
        snapshot: BatterySnapshot,
        settings: AppSettings,
        capabilities: SMCCapabilities,
        observedMacOSLimit: Int? = nil,
        macOSFullChargeOverride: Bool = false,
        now: Date = Date()
    ) -> PolicyDecision {
        let decision = decide(
            snapshot: snapshot,
            settings: settings,
            capabilities: capabilities,
            observedMacOSLimit: observedMacOSLimit,
            macOSFullChargeOverride: macOSFullChargeOverride,
            now: now
        )
        updateFrozenHoldLimit(decision: decision, snapshot: snapshot, settings: settings, capabilities: capabilities)
        isCuttingAdapter = decision.action == .forceDischarge && capabilities.chargeBackend != .macOSLimit
        return decision
    }

    private mutating func updateFrozenHoldLimit(
        decision: PolicyDecision,
        snapshot: BatterySnapshot,
        settings: AppSettings,
        capabilities: SMCCapabilities
    ) {
        guard capabilities.chargeBackend == .macOSLimit else {
            frozenHoldLimit = nil
            return
        }
        let policy = settings.effectivePolicy
        let isAboveWithoutDrain = decision.phase == .holdingAtLimit
            && settings.extra.drainsToLimit == false
            && snapshot.percentage > policy.upperLimit
        let isPausedCal = decision.phase == .calibrating && isCalibrationPaused
        let shouldFreeze = decision.phase == .thermalPaused
            || decision.phase == .paused
            || decision.phase == .sailingResting
            || isAboveWithoutDrain
            || isPausedCal

        if shouldFreeze {
            if frozenHoldLimit == nil {
                let snapped = Self.snappedHoldLimit(for: snapshot.percentage)
                frozenHoldLimit = isAboveWithoutDrain ? max(policy.upperLimit, snapped) : snapped
            }
        } else if decision.phase != .onBattery {
            frozenHoldLimit = nil
        }
    }

    /// The macOS charge limit that carries out a decision, or nil to leave the limit alone.
    public func macOSLimit(for decision: PolicyDecision, percentage: Int, settings: AppSettings) -> Int? {
        let policy = settings.effectivePolicy
        let here = max(Self.lowestLimit, min(100, percentage))
        let snappedHere = Self.snappedHoldLimit(for: here)
        let resting = settings.extra.drainsToLimit == false
            ? (frozenHoldLimit ?? max(policy.upperLimit, snappedHere))
            : policy.upperLimit
        switch decision.phase {
        case .unsupported:
            return nil
        case .topUpCharging, .topUpFull:
            return topUpTarget
        case .calibrating:
            if isCalibrationPaused {
                return frozenHoldLimit ?? snappedHere
            }
            switch decision.calibrationStage {
            case .dischargingTo15: return 15
            case .dischargingToTarget: return policy.upperLimit
            case .idle, .chargingTo100, .rechargingTo100: return 100
            }
        case .discharging:
            return holdTarget ?? here
        case .thermalPaused, .paused, .sailingResting:
            return frozenHoldLimit ?? snappedHere
        case .onBattery:
            if calibrationStage != .idle || topUpActive { return nil }
            if isSailingResting && percentage < policy.upperLimit {
                return frozenHoldLimit ?? snappedHere
            }
            return settings.extra.drainsToLimit == false ? max(policy.upperLimit, snappedHere) : policy.upperLimit
        case .charging:
            return policy.upperLimit
        case .holdingAtLimit:
            return resting
        }
    }

    public static let lowestLimit = 10

    private mutating func decide(
        snapshot: BatterySnapshot,
        settings: AppSettings,
        capabilities: SMCCapabilities,
        observedMacOSLimit: Int?,
        macOSFullChargeOverride: Bool,
        now: Date
    ) -> PolicyDecision {
        let policy = settings.effectivePolicy
        if let lastUpperLimit {
            if policy.upperLimit > lastUpperLimit { isSailingResting = false }
            if policy.upperLimit < lastUpperLimit && policy.upperLimit <= snapshot.percentage {
                frozenHoldLimit = nil
            }
            if policy.upperLimit != lastUpperLimit {
                isMacOSCalibrating = false
                macOSCalibratingSince = nil
            }
        }
        lastUpperLimit = policy.upperLimit
        let calibrationDue = isCalibrationDue(
            intervalDays: policy.calibrationIntervalDays,
            lastDate: lastCalibrationCompletedDate ?? settings.lastCalibrationDate,
            now: now
        )

        guard capabilities.chargeBackend != .unsupported else {
            return PolicyDecision(
                phase: .unsupported,
                action: .noChange,
                magSafeLED: .system,
                reason: "No writable SMC charging keys available on this Mac.",
                calibrationStage: .idle,
                topUpActive: false,
                calibrationDue: calibrationDue
            )
        }

        if !snapshot.externalConnected && !isCuttingAdapter {
            let confirmedUnplugged = unplugDebouncer.update(externalConnected: false, now: now)
            if confirmedUnplugged {
                holdTarget = nil
                frozenHoldLimit = nil
                isMacOSCalibrating = false
                macOSCalibratingSince = nil
                if topUpActive && topUpReachedFull {
                    cancelTopUp()
                }
            }
            if !policy.sailingEnabled || snapshot.percentage <= policy.sailingLower {
                isSailingResting = false
            } else if snapshot.percentage >= policy.upperLimit {
                isSailingResting = true
            }
            isThermalPaused = false
            isColdPaused = false
            resetCalibrationProgress()
            return PolicyDecision(
                phase: .onBattery,
                action: .noChange,
                magSafeLED: .system,
                reason: "Running on battery (\(snapshot.percentage)%).",
                calibrationStage: calibrationStage,
                topUpActive: topUpActive,
                calibrationDue: calibrationDue
            )
        }

        _ = unplugDebouncer.update(externalConnected: true, now: now)

        if policy.thermalGuardEnabled && snapshot.isTemperatureValid {
            let pauseThreshold = calibrationStage == .idle
                ? policy.thermalPauseC
                : policy.thermalPauseC + 4.0
            if !isThermalPaused && snapshot.temperatureC >= pauseThreshold {
                isThermalPaused = true
            } else if isThermalPaused && snapshot.temperatureC <= policy.thermalResumeC {
                isThermalPaused = false
            }
        } else {
            isThermalPaused = false
        }

        if settings.extra.coldGuardEnabled && snapshot.isTemperatureValid {
            if !isColdPaused && snapshot.temperatureC <= settings.extra.coldPauseC {
                isColdPaused = true
            } else if isColdPaused && snapshot.temperatureC >= settings.extra.coldResumeC {
                isColdPaused = false
            }
        } else {
            isColdPaused = false
        }

        if isThermalPaused || isColdPaused {
            let action: HardwareAction = capabilities.chargeBackend == .firmwareHysteresis
                ? .setFirmwareHysteresis(lower: 40, upper: min(max(45, snapshot.percentage - 1), 50))
                : .inhibitCharging
            let reason = isColdPaused
                ? String(format: "Cold guard active (%.1f°C ≤ %.1f°C). Charging paused until %.1f°C.",
                         snapshot.temperatureC, settings.extra.coldPauseC, settings.extra.coldResumeC)
                : String(format: "Thermal guard active (%.1f°C ≥ %.1f°C). Charging paused until %.1f°C.",
                         snapshot.temperatureC, policy.thermalPauseC, policy.thermalResumeC)
            return PolicyDecision(
                phase: .thermalPaused,
                action: action,
                magSafeLED: .green,
                reason: reason,
                calibrationStage: calibrationStage,
                topUpActive: topUpActive,
                calibrationDue: calibrationDue
            )
        }

        if calibrationStage != .idle {
            return evaluateCalibration(
                snapshot: snapshot,
                policy: policy,
                capabilities: capabilities,
                now: now,
                calibrationDue: calibrationDue
            )
        }

        if let holdTarget {
            let isAbove = snapshot.percentage > holdTarget
            let canDischarge = capabilities.canDischarge
            return PolicyDecision(
                phase: isAbove && canDischarge ? .discharging : .paused,
                action: isAbove && canDischarge ? .forceDischarge : .inhibitCharging,
                magSafeLED: isAbove && canDischarge ? .off : .green,
                reason: isAbove && canDischarge
                    ? "Discharging to \(holdTarget)% (now \(snapshot.percentage)%)."
                    : "Charging paused at \(snapshot.percentage)%.",
                calibrationStage: .idle,
                topUpActive: false,
                calibrationDue: calibrationDue
            )
        }

        if topUpActive {
            let reachedTarget = topUpReachedFull
                || snapshot.percentage >= topUpTarget
                || (topUpTarget >= 100 && snapshot.fullyCharged)
            if reachedTarget {
                topUpReachedFull = true
                if topUpFullSince == nil { topUpFullSince = now }
                let autoCancelHours = settings.extra.topUpAutoCancelHours
                if autoCancelHours > 0, let since = topUpFullSince,
                   now.timeIntervalSince(since) >= Double(autoCancelHours) * 3600.0 {
                    cancelTopUp()
                } else {
                    let holdAction: HardwareAction
                    if topUpTarget >= 100 {
                        holdAction = capabilities.chargeBackend == .firmwareHysteresis
                            ? .disableFirmwareHysteresis
                            : .allowCharging
                    } else if capabilities.chargeBackend == .firmwareHysteresis {
                        holdAction = .setFirmwareHysteresis(lower: max(40, topUpTarget - 2), upper: topUpTarget)
                    } else {
                        holdAction = .inhibitCharging
                    }
                    return PolicyDecision(
                        phase: .topUpFull,
                        action: holdAction,
                        magSafeLED: .green,
                        reason: "Top Up complete (\(topUpTarget)%). Will auto-reset when unplugged.",
                        calibrationStage: .idle,
                        topUpActive: true,
                        calibrationDue: calibrationDue
                    )
                }
            } else {
                let chargeAction: HardwareAction
                if capabilities.chargeBackend == .firmwareHysteresis && topUpTarget < 100 {
                    chargeAction = .setFirmwareHysteresis(lower: max(40, topUpTarget - 2), upper: topUpTarget)
                } else if capabilities.chargeBackend == .firmwareHysteresis {
                    chargeAction = .disableFirmwareHysteresis
                } else {
                    chargeAction = .allowCharging
                }
                return PolicyDecision(
                    phase: .topUpCharging,
                    action: chargeAction,
                    magSafeLED: .orange,
                    reason: "Top Up to \(topUpTarget)% in progress (\(snapshot.percentage)%).",
                    calibrationStage: .idle,
                    topUpActive: true,
                    calibrationDue: calibrationDue
                )
            }
        }

        let limitEnforcedBelowFull = observedMacOSLimit.map { $0 < 100 } ?? true
        if capabilities.chargeBackend == .macOSLimit && policy.upperLimit < 100 && limitEnforcedBelowFull {
            let activelyCharging = snapshot.isCharging || snapshot.chargeDirection == .intoTheBattery
            if macOSFullChargeOverride && activelyCharging {
                isMacOSCalibrating = true
                macOSCalibratingSince = macOSCalibratingSince ?? now
            } else if snapshot.isCharging && snapshot.percentage > policy.upperLimit + 1 {
                if macOSCalibratingSince == nil { macOSCalibratingSince = now }
                if let since = macOSCalibratingSince,
                   now.timeIntervalSince(since) >= Self.macOSCalibrationConfirmSeconds {
                    isMacOSCalibrating = true
                }
            } else {
                macOSCalibratingSince = nil
                if isMacOSCalibrating {
                    isMacOSCalibrating = false
                    if snapshot.percentage >= 99 || snapshot.fullyCharged {
                        switch settings.extra.afterMacOSCalibration {
                        case .dischargeToLimit:
                            lastCalibrationCompletedDate = now
                        case .holdWithoutDischarge:
                            lastCalibrationCompletedDate = now
                            holdTarget = snapshot.percentage
                            return PolicyDecision(
                                phase: .paused,
                                action: .inhibitCharging,
                                magSafeLED: .green,
                                reason: "Holding at \(snapshot.percentage)% after macOS calibration.",
                                calibrationStage: .idle,
                                topUpActive: false,
                                calibrationDue: false
                            )
                        case .continueCalibration:
                            if capabilities.canDischarge {
                                calibrationStage = .dischargingTo15
                                calibrationStartedAt = now
                                isCalibrationPaused = false
                                return evaluateCalibration(
                                    snapshot: snapshot,
                                    policy: policy,
                                    capabilities: capabilities,
                                    now: now,
                                    calibrationDue: calibrationDue
                                )
                            }
                            lastCalibrationCompletedDate = now
                        }
                    }
                }
            }
        } else {
            isMacOSCalibrating = false
            macOSCalibratingSince = nil
        }

        if policy.upperLimit >= 100 {
            isSailingResting = false
            return PolicyDecision(
                phase: snapshot.percentage >= 100 ? .holdingAtLimit : .charging,
                action: capabilities.chargeBackend == .firmwareHysteresis
                    ? .disableFirmwareHysteresis
                    : .allowCharging,
                magSafeLED: snapshot.percentage >= 100 ? .green : .orange,
                reason: "Charge limit set to 100% (normal charging).",
                calibrationStage: .idle,
                topUpActive: false,
                calibrationDue: calibrationDue
            )
        }

        if settings.extra.drainsToLimit == true, capabilities.chargeBackend != .macOSLimit,
           capabilities.canDischarge, snapshot.percentage > policy.upperLimit {
            return PolicyDecision(
                phase: .discharging,
                action: .forceDischarge,
                magSafeLED: .off,
                reason: "Discharging to the \(policy.upperLimit)% limit (now \(snapshot.percentage)%).",
                calibrationStage: .idle,
                topUpActive: false,
                calibrationDue: calibrationDue
            )
        }

        if capabilities.chargeBackend == .firmwareHysteresis {
            let lower = policy.sailingEnabled ? policy.sailingLower : max(40, policy.upperLimit - 1)
            let phase: GuardPhase
            if snapshot.percentage >= policy.upperLimit {
                isSailingResting = true
                phase = .holdingAtLimit
            } else if isSailingResting && snapshot.percentage > lower {
                phase = .sailingResting
            } else {
                isSailingResting = false
                phase = .charging
            }
            return PolicyDecision(
                phase: phase,
                action: .setFirmwareHysteresis(lower: lower, upper: policy.upperLimit),
                magSafeLED: phase == .charging ? .orange : .green,
                reason: "Firmware hysteresis active: \(lower)%–\(policy.upperLimit)% (now \(snapshot.percentage)%).",
                calibrationStage: .idle,
                topUpActive: false,
                calibrationDue: calibrationDue
            )
        }

        if snapshot.percentage >= policy.upperLimit {
            isSailingResting = true
            return PolicyDecision(
                phase: .holdingAtLimit,
                action: .inhibitCharging,
                magSafeLED: .green,
                reason: "Holding at \(policy.upperLimit)% limit (now \(snapshot.percentage)%, sailing floor \(policy.sailingLower)%).",
                calibrationStage: .idle,
                topUpActive: false,
                calibrationDue: calibrationDue
            )
        }

        if policy.sailingEnabled && isSailingResting && snapshot.percentage > policy.sailingLower {
            return PolicyDecision(
                phase: .sailingResting,
                action: .inhibitCharging,
                magSafeLED: .green,
                reason: "Sailing mode resting (\(snapshot.percentage)% > \(policy.sailingLower)% floor).",
                calibrationStage: .idle,
                topUpActive: false,
                calibrationDue: calibrationDue
            )
        }

        isSailingResting = false
        return PolicyDecision(
            phase: .charging,
            action: .allowCharging,
            magSafeLED: .orange,
            reason: "Charging toward \(policy.upperLimit)% target (now \(snapshot.percentage)%).",
            calibrationStage: .idle,
            topUpActive: false,
            calibrationDue: calibrationDue
        )
    }

    private mutating func evaluateCalibration(
        snapshot: BatterySnapshot,
        policy: EffectiveBatteryPolicy,
        capabilities: SMCCapabilities,
        now: Date,
        calibrationDue: Bool
    ) -> PolicyDecision {
        guard capabilities.canDischarge else {
            calibrationStage = .idle
            isCalibrationPaused = false
            return PolicyDecision(
                phase: .unsupported,
                action: .allowCharging,
                magSafeLED: .system,
                reason: "Calibration cancelled: adapter discharge SMC key not supported.",
                calibrationStage: .idle,
                topUpActive: false,
                calibrationDue: calibrationDue
            )
        }

        if isCalibrationPaused {
            resetCalibrationProgress()
            return PolicyDecision(
                phase: .calibrating,
                action: .inhibitCharging,
                magSafeLED: .green,
                reason: "Calibration paused at \(snapshot.percentage)% (\(calibrationStage.rawValue)).",
                calibrationStage: calibrationStage,
                topUpActive: false,
                calibrationDue: calibrationDue
            )
        }

        updateCalibrationProgress(stage: calibrationStage, percentage: snapshot.percentage, now: now)

        switch calibrationStage {
        case .idle:
            return PolicyDecision(
                phase: .charging,
                action: .allowCharging,
                magSafeLED: .orange,
                reason: "Calibration idle.",
                calibrationStage: .idle,
                topUpActive: false,
                calibrationDue: calibrationDue
            )

        case .chargingTo100:
            if snapshot.percentage >= 100 || snapshot.fullyCharged {
                calibrationStage = .dischargingTo15
                return PolicyDecision(
                    phase: .calibrating,
                    action: .forceDischarge,
                    magSafeLED: .off,
                    reason: "Calibration (2/4): Discharging to 15% on plugged-in power (\(snapshot.percentage)%).",
                    calibrationStage: .dischargingTo15,
                    topUpActive: false,
                    calibrationDue: calibrationDue
                )
            }
            return PolicyDecision(
                phase: .calibrating,
                action: capabilities.chargeBackend == .firmwareHysteresis
                    ? .disableFirmwareHysteresis
                    : .allowCharging,
                magSafeLED: .orange,
                reason: "Calibration (1/4): Charging to 100% (\(snapshot.percentage)%).",
                calibrationStage: .chargingTo100,
                topUpActive: false,
                calibrationDue: calibrationDue
            )

        case .dischargingTo15:
            if snapshot.percentage <= 15 {
                calibrationStage = .rechargingTo100
                return PolicyDecision(
                    phase: .calibrating,
                    action: capabilities.chargeBackend == .firmwareHysteresis
                        ? .disableFirmwareHysteresis
                        : .allowCharging,
                    magSafeLED: .orange,
                    reason: "Calibration (3/4): Recharging to 100% (\(snapshot.percentage)%).",
                    calibrationStage: .rechargingTo100,
                    topUpActive: false,
                    calibrationDue: calibrationDue
                )
            }
            return PolicyDecision(
                phase: .calibrating,
                action: .forceDischarge,
                magSafeLED: .off,
                reason: "Calibration (2/4): Discharging to 15% (\(snapshot.percentage)%).",
                calibrationStage: .dischargingTo15,
                topUpActive: false,
                calibrationDue: calibrationDue
            )

        case .rechargingTo100:
            if snapshot.percentage >= 100 || snapshot.fullyCharged {
                if policy.upperLimit < 100 {
                    calibrationStage = .dischargingToTarget
                    return PolicyDecision(
                        phase: .calibrating,
                        action: .forceDischarge,
                        magSafeLED: .off,
                        reason: "Calibration (4/4): Discharging back to \(policy.upperLimit)% (\(snapshot.percentage)%).",
                        calibrationStage: .dischargingToTarget,
                        topUpActive: false,
                        calibrationDue: calibrationDue
                    )
                } else {
                    calibrationStage = .idle
                    calibrationStartedAt = nil
                    isCalibrationPaused = false
                    resetCalibrationProgress()
                    lastCalibrationCompletedDate = now
                    return PolicyDecision(
                        phase: .holdingAtLimit,
                        action: .allowCharging,
                        magSafeLED: .green,
                        reason: "Calibration complete.",
                        calibrationStage: .idle,
                        topUpActive: false,
                        calibrationDue: false
                    )
                }
            }
            return PolicyDecision(
                phase: .calibrating,
                action: capabilities.chargeBackend == .firmwareHysteresis
                    ? .disableFirmwareHysteresis
                    : .allowCharging,
                magSafeLED: .orange,
                reason: "Calibration (3/4): Recharging to 100% (\(snapshot.percentage)%).",
                calibrationStage: .rechargingTo100,
                topUpActive: false,
                calibrationDue: calibrationDue
            )

        case .dischargingToTarget:
            if snapshot.percentage <= policy.upperLimit {
                calibrationStage = .idle
                calibrationStartedAt = nil
                isCalibrationPaused = false
                resetCalibrationProgress()
                lastCalibrationCompletedDate = now
                isSailingResting = true
                let holdAction: HardwareAction = capabilities.chargeBackend == .firmwareHysteresis
                    ? .setFirmwareHysteresis(lower: policy.sailingLower, upper: policy.upperLimit)
                    : .inhibitCharging
                return PolicyDecision(
                    phase: .holdingAtLimit,
                    action: holdAction,
                    magSafeLED: .green,
                    reason: "Calibration complete! Back to \(policy.upperLimit)% hold.",
                    calibrationStage: .idle,
                    topUpActive: false,
                    calibrationDue: false
                )
            }
            return PolicyDecision(
                phase: .calibrating,
                action: .forceDischarge,
                magSafeLED: .off,
                reason: "Calibration (4/4): Discharging to \(policy.upperLimit)% (\(snapshot.percentage)%).",
                calibrationStage: .dischargingToTarget,
                topUpActive: false,
                calibrationDue: calibrationDue
            )
        }
    }

    private mutating func updateCalibrationProgress(stage: CalibrationStage, percentage: Int, now: Date) {
        guard stage != .idle else {
            resetCalibrationProgress()
            return
        }
        if calibrationProgressStage != stage {
            calibrationProgressStage = stage
            calibrationProgressPct = percentage
            calibrationProgressAt = now
            calibrationStallWarning = false
            return
        }
        guard let lastPct = calibrationProgressPct, let lastAt = calibrationProgressAt else {
            calibrationProgressPct = percentage
            calibrationProgressAt = now
            calibrationStallWarning = false
            return
        }
        let madeProgress: Bool
        switch stage {
        case .chargingTo100, .rechargingTo100:
            madeProgress = percentage > lastPct
        case .dischargingTo15, .dischargingToTarget:
            madeProgress = percentage < lastPct
        case .idle:
            madeProgress = true
        }
        if madeProgress {
            calibrationProgressPct = percentage
            calibrationProgressAt = now
            calibrationStallWarning = false
        } else if now.timeIntervalSince(lastAt) >= Self.calibrationStallSeconds {
            calibrationStallWarning = true
        }
    }

    private func isCalibrationDue(intervalDays: Int, lastDate: Date?, now: Date) -> Bool {
        guard let lastDate else { return false }
        let elapsed = now.timeIntervalSince(lastDate)
        return elapsed >= Double(intervalDays) * 86_400.0
    }
}
