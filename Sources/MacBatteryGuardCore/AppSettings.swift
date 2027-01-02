import Foundation

public enum BatteryControlMode: String, Codable, Sendable, CaseIterable {
    case autoOptimal
    case manual
}

/// One-click recommended battery longevity presets tailored to plugging habits.
public enum LongevityPreset: String, Codable, Sendable, CaseIterable, Hashable {
    /// Desk / plugged-in most of the week (~1 unplug/week): 50–60% Sailing minimizes calendar aging.
    case desk60
    /// Daily / portable mix: 70–80% Sailing balances longevity with everyday mobility.
    case portable80
}

/// Sleep prevention the user switched on by hand.
public struct AwakeSession: Codable, Sendable, Equatable {
    /// Stable identifier for ownership checks (`awake stop --session <id>`). Optional for backward compatibility.
    public var id: String?
    /// nil keeps the Mac awake until the user stops it.
    public var until: Date?
    public var includesLid: Bool
    /// When true, also prevents display sleep (`caffeinate -d`) while the lid is open or on an external display.
    public var keepDisplayAwake: Bool?
    /// Experimental: when true together with `keepDisplayAwake`, keeps display assertion active with lid closed
    /// and attempts to dim the lone built-in panel to 0%.
    public var allowClosedLidDisplay: Bool?

    public static let hourRange = 1...12
    public static let maxMinutes = 12 * 60

    public init(
        id: String? = UUID().uuidString,
        until: Date? = nil,
        includesLid: Bool = true,
        keepDisplayAwake: Bool? = nil,
        allowClosedLidDisplay: Bool? = nil
    ) {
        self.id = id
        self.until = until
        self.includesLid = includesLid
        self.keepDisplayAwake = keepDisplayAwake
        self.allowClosedLidDisplay = allowClosedLidDisplay
    }

    public var effectiveID: String { id ?? "legacy" }
    public var keepsDisplayAwake: Bool { keepDisplayAwake ?? false }
    public var allowsClosedLidDisplay: Bool { allowClosedLidDisplay ?? false }

    public func isExpired(at now: Date) -> Bool {
        until.map { now >= $0 } ?? false
    }

    /// Creates or monotonically extends a shared manual session without shortening its deadline
    /// or downgrading existing display / closed-lid flags.
    /// `created` is true ONLY when a brand-new session was started (never when extending an existing one).
    public static func mergeEnsure(
        existing: AwakeSession?,
        requestedMinutes: Int?,
        requestedKeepDisplay: Bool? = nil,
        requestedClosedLidDisplay: Bool? = nil,
        now: Date = Date()
    ) -> (session: AwakeSession, created: Bool, changed: Bool) {
        let clampedMinutes = requestedMinutes.map { max(1, min(Self.maxMinutes, $0)) }
        let wantsClosedLidDisplay = requestedClosedLidDisplay == true
        let wantsDisplay = (requestedKeepDisplay == true) || wantsClosedLidDisplay

        guard var current = existing, !current.isExpired(at: now) else {
            let fresh = AwakeSession(
                id: UUID().uuidString,
                until: clampedMinutes.map { now.addingTimeInterval(Double($0) * 60) },
                includesLid: true,
                keepDisplayAwake: wantsDisplay ? true : nil,
                allowClosedLidDisplay: wantsClosedLidDisplay ? true : nil
            )
            return (fresh, true, true)
        }

        var changed = false
        if current.id == nil {
            current.id = UUID().uuidString
            changed = true
        }
        if !current.includesLid {
            current.includesLid = true
            changed = true
        }
        if let existingUntil = current.until {
            if let mins = clampedMinutes {
                let target = now.addingTimeInterval(Double(mins) * 60)
                if target > existingUntil {
                    current.until = target
                    changed = true
                }
            } else {
                current.until = nil
                changed = true
            }
        }
        if wantsDisplay && !current.keepsDisplayAwake {
            current.keepDisplayAwake = true
            changed = true
        }
        if wantsClosedLidDisplay && !current.allowsClosedLidDisplay {
            current.allowClosedLidDisplay = true
            current.keepDisplayAwake = true
            changed = true
        }
        return (current, false, changed)
    }

    /// Computes the next wall-clock occurrence of `hour:minute` strictly after `now` (today or tomorrow).
    public static func nextDate(hour: Int, minute: Int, after now: Date = Date(), calendar: Calendar = .current) -> Date {
        let clampedH = max(0, min(23, hour))
        let clampedM = max(0, min(59, minute))
        if let next = calendar.nextDate(
            after: now,
            matching: DateComponents(hour: clampedH, minute: clampedM, second: 0),
            matchingPolicy: .nextTime
        ) {
            return next
        }
        return now.addingTimeInterval(3600)
    }
}

/// Why the Mac is allowed to sleep although something asked to keep it awake.
public enum AwakeBlock: Sendable, Equatable {
    case overheated
    case lowBattery(Int)
    case unplugged
}

public struct AgentAwakeSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    /// Raw `CodingAgent` names.
    public var watchedProcesses: [String]
    public var graceSeconds: Int
    // Optional, so settings files from before these existed still load.
    public var session: AwakeSession?
    /// Hours picked for the next timed session.
    public var sessionHours: Int?
    /// Whether the next session also covers a closed lid.
    public var coversLid: Bool?
    /// Whether the next manual session also prevents display dimming (`caffeinate -d`).
    public var sessionKeepDisplayAwake: Bool?
    /// Battery level that lets the Mac sleep again. 0 turns it off.
    public var lowBatteryStop: Int?
    public var stopsOnBattery: Bool?
    /// When false, sleep prevention ignores both overheating and low-battery cutoffs. Defaults to true.
    public var safetyAutoStop: Bool?

    public static let defaultLowBatteryStop = 20
    public static let defaultWatchedProcesses = CodingAgent.allCases.map(\.rawValue)

    public init(
        enabled: Bool = true,
        watchedProcesses: [String] = defaultWatchedProcesses,
        graceSeconds: Int = 10
    ) {
        self.enabled = enabled
        self.watchedProcesses = watchedProcesses
        self.graceSeconds = graceSeconds
    }

    public var isSafetyAutoStopEnabled: Bool { safetyAutoStop ?? true }

    /// Checked before anything keeps the Mac awake, most of all in a closed bag.
    public func block(percentage: Int, onBattery: Bool, overheated: Bool, unplugConfirmed: Bool = true) -> AwakeBlock? {
        if isSafetyAutoStopEnabled {
            if overheated { return .overheated }
            if onBattery {
                let limit = lowBatteryStop ?? Self.defaultLowBatteryStop
                // 0% means the battery could not be read.
                if limit > 0, percentage > 0, percentage <= limit { return .lowBattery(limit) }
            }
        }
        return onBattery && unplugConfirmed && stopsOnBattery == true ? .unplugged : nil
    }
}

public struct EffectiveBatteryPolicy: Codable, Sendable, Equatable {
    public let upperLimit: Int
    public let sailingLower: Int
    public let sailingEnabled: Bool
    public let thermalGuardEnabled: Bool
    public let thermalPauseC: Double
    public let thermalResumeC: Double
    public let calibrationIntervalDays: Int
    public let autoCalibrationEnabled: Bool
    public let magSafeLEDSync: Bool
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var mode: BatteryControlMode

    // Manual custom settings (preserved even while Auto-Optimal is active)
    public var manualUpperLimit: Int
    public var manualSailingEnabled: Bool
    public var manualSailingLower: Int
    public var manualThermalGuardEnabled: Bool
    public var manualThermalPauseC: Double
    public var manualThermalResumeC: Double
    public var manualCalibrationIntervalDays: Int
    public var manualAutoCalibrationEnabled: Bool
    public var magSafeLEDSync: Bool

    public var lastCalibrationDate: Date?
    public var agentAwake: AgentAwakeSettings
    /// Top Up in progress on Macs that use the macOS charge limit.
    public var topUp: TopUpSession?
    /// The macOS charge limit the user chose, put back if something else changed it.
    public var preferredLimit: Int?
    public var extras: ExtraSettings?

    /// The newer settings with their defaults filled in.
    public var extra: ExtraSettings {
        get { extras ?? ExtraSettings() }
        set { extras = newValue }
    }

    /// Scientific battery-longevity optimal preset:
    /// - 70%~80% sailing window eliminates high-voltage (>80%) stress & micro-cycles
    /// - Thermal pause >= 36°C (resume <= 33°C) avoids high-temp charging degradation
    /// - Monthly calibration reminder/schedule keeps battery percentage gauge accurate
    public static let autoOptimalPolicy = EffectiveBatteryPolicy(
        upperLimit: 80,
        sailingLower: 70,
        sailingEnabled: true,
        thermalGuardEnabled: true,
        thermalPauseC: 36.0,
        thermalResumeC: 33.0,
        calibrationIntervalDays: 30,
        autoCalibrationEnabled: false,
        magSafeLEDSync: true
    )

    public init(
        mode: BatteryControlMode = .autoOptimal,
        manualUpperLimit: Int = 80,
        manualSailingEnabled: Bool = true,
        manualSailingLower: Int = 70,
        manualThermalGuardEnabled: Bool = true,
        manualThermalPauseC: Double = 36.0,
        manualThermalResumeC: Double = 33.0,
        manualCalibrationIntervalDays: Int = 30,
        manualAutoCalibrationEnabled: Bool = false,
        magSafeLEDSync: Bool = true,
        lastCalibrationDate: Date? = nil,
        agentAwake: AgentAwakeSettings = AgentAwakeSettings()
    ) {
        self.mode = mode
        self.manualUpperLimit = manualUpperLimit
        self.manualSailingEnabled = manualSailingEnabled
        self.manualSailingLower = manualSailingLower
        self.manualThermalGuardEnabled = manualThermalGuardEnabled
        self.manualThermalPauseC = manualThermalPauseC
        self.manualThermalResumeC = manualThermalResumeC
        self.manualCalibrationIntervalDays = manualCalibrationIntervalDays
        self.manualAutoCalibrationEnabled = manualAutoCalibrationEnabled
        self.magSafeLEDSync = magSafeLEDSync
        self.lastCalibrationDate = lastCalibrationDate
        self.agentAwake = agentAwake
    }

    public var effectivePolicy: EffectiveBatteryPolicy {
        switch mode {
        case .autoOptimal:
            return EffectiveBatteryPolicy(
                upperLimit: Self.autoOptimalPolicy.upperLimit,
                sailingLower: Self.autoOptimalPolicy.sailingLower,
                sailingEnabled: Self.autoOptimalPolicy.sailingEnabled,
                thermalGuardEnabled: Self.autoOptimalPolicy.thermalGuardEnabled,
                thermalPauseC: Self.autoOptimalPolicy.thermalPauseC,
                thermalResumeC: Self.autoOptimalPolicy.thermalResumeC,
                calibrationIntervalDays: Self.autoOptimalPolicy.calibrationIntervalDays,
                autoCalibrationEnabled: manualAutoCalibrationEnabled,
                magSafeLEDSync: magSafeLEDSync
            )
        case .manual:
            let upper = max(50, min(100, manualUpperLimit))
            let lower = manualSailingEnabled
                ? max(40, min(upper - 2, manualSailingLower))
                : max(40, upper - 1)
            let pauseC = max(32.0, min(45.0, manualThermalPauseC))
            let resumeC = max(25.0, min(pauseC - 1.0, manualThermalResumeC))
            return EffectiveBatteryPolicy(
                upperLimit: upper,
                sailingLower: lower,
                sailingEnabled: manualSailingEnabled,
                thermalGuardEnabled: manualThermalGuardEnabled,
                thermalPauseC: pauseC,
                thermalResumeC: resumeC,
                calibrationIntervalDays: max(7, min(90, manualCalibrationIntervalDays)),
                autoCalibrationEnabled: manualAutoCalibrationEnabled,
                magSafeLEDSync: magSafeLEDSync
            )
        }
    }

    public func startsCalibration(isDue: Bool, now: Date = Date()) -> Bool {
        effectivePolicy.autoCalibrationEnabled && isDue && (extra.calibrationSnoozedUntil.map { now >= $0 } ?? true)
    }

    public mutating func snoozeCalibration(days: Int = 7, now: Date = Date()) {
        extra.calibrationSnoozedUntil = now.addingTimeInterval(Double(days) * 86_400)
    }

    /// macOS 27 already shows its own limit on the light, so the app changes it there only when asked to.
    public func ledMode(for backend: ChargeControlBackend) -> LEDMode {
        extra.led ?? (magSafeLEDSync && backend != .macOSLimit ? .status : .system)
    }

    public mutating func resetManualToOptimal() {
        manualUpperLimit = Self.autoOptimalPolicy.upperLimit
        manualSailingEnabled = Self.autoOptimalPolicy.sailingEnabled
        manualSailingLower = Self.autoOptimalPolicy.sailingLower
        manualThermalGuardEnabled = Self.autoOptimalPolicy.thermalGuardEnabled
        manualThermalPauseC = Self.autoOptimalPolicy.thermalPauseC
        manualThermalResumeC = Self.autoOptimalPolicy.thermalResumeC
        manualCalibrationIntervalDays = Self.autoOptimalPolicy.calibrationIntervalDays
        magSafeLEDSync = Self.autoOptimalPolicy.magSafeLEDSync
    }

    /// Core protection alerts turned on by the one-click maximum-longevity preset.
    public static let recommendedAlerts: Set<AlertKind> = [
        .hot, .thermalPaused, .lowBattery, .calibrationDue, .slowCharger
    ]

    /// Applies a one-click longevity preset tuned for desk/plugged-in (60%) or daily/portable (80%) usage.
    /// Automatic calibration is the user's own choice next to a preset, so it stays as it is.
    /// - Parameter hardwareHoldsLimitAsleep: True when macOS 27 native limit or firmware hysteresis enforces
    ///   the 80% cap during sleep without daemon polling. Desk 60% always pauses charging while asleep so
    ///   neither <80% macOS limits nor legacy SMC backends can overshoot overnight.
    public mutating func applyLongevityPreset(
        _ preset: LongevityPreset,
        hardwareHoldsLimitAsleep: Bool = true,
        now: Date = Date()
    ) {
        resetManualToOptimal()
        if lastCalibrationDate == nil { lastCalibrationDate = now }
        agentAwake.safetyAutoStop = true
        agentAwake.lowBatteryStop = AgentAwakeSettings.defaultLowBatteryStop

        switch preset {
        case .desk60:
            mode = .manual
            manualUpperLimit = 60
            manualSailingEnabled = true
            manualSailingLower = 50
            manualCalibrationIntervalDays = 60
            // Safe macOS 27 native fallback (80-100%) only if Helper is removed; Helper enforces 60%.
            preferredLimit = 80
        case .portable80:
            mode = .autoOptimal
            manualUpperLimit = 80
            manualSailingEnabled = true
            manualSailingLower = 70
            manualCalibrationIntervalDays = 30
            preferredLimit = 80
        }

        var ex = extra
        ex.drainsToLimit = true
        ex.pausesChargingAsleep = (preset == .desk60) || !hardwareHoldsLimitAsleep
        ex.topUpAutoCancelHours = 4
        ex.afterMacOSCalibration = .dischargeToLimit
        ex.keepsAwakeWhileDischarging = false
        ex.allowsClamshellDischarge = false
        ex.lowPower = .belowLevel
        ex.lowPowerLevel = 20
        ex.highPower = .unmanaged
        ex.lowBatteryAlertLevel = 20
        ex.hotAlertC = 40.0
        ex.alerts.formUnion(Self.recommendedAlerts)
        extras = ex
    }

    /// True when the given one-click longevity preset is currently active.
    public func isLongevityPresetActive(
        _ preset: LongevityPreset,
        usesNativeLimit: Bool,
        nativeEffectiveLimit: Int?,
        hardwareHoldsLimitAsleep: Bool = true,
        helperConnected: Bool
    ) -> Bool {
        let ex = extra
        let common = ex.topUpAutoCancelHours == 4
            && agentAwake.isSafetyAutoStopEnabled
            && (agentAwake.lowBatteryStop ?? AgentAwakeSettings.defaultLowBatteryStop) == 20
        if usesNativeLimit {
            return preset == .portable80 && common && nativeEffectiveLimit == 80
        }
        guard helperConnected else { return false }
        let expectedPauseAsleep = (preset == .desk60) || !hardwareHoldsLimitAsleep
        let sharedHelper = common
            && ex.drainsToLimit != false
            && ex.pausesChargingAsleep == expectedPauseAsleep
            && ex.afterMacOSCalibration == .dischargeToLimit
            && ex.lowPower == .belowLevel
            && ex.lowPowerLevel == 20
            && ex.highPower == .unmanaged
        guard sharedHelper else { return false }
        switch preset {
        case .desk60:
            return mode == .manual
                && manualUpperLimit == 60
                && manualSailingEnabled
                && manualSailingLower == 50
                && manualThermalGuardEnabled
                && manualThermalPauseC == 36.0
                && manualThermalResumeC == 33.0
                && manualCalibrationIntervalDays == 60
        case .portable80:
            return mode == .autoOptimal
        }
    }

    /// Clamps imported or IPC-delivered settings into safe bounds before persisting or applying.
    public mutating func sanitize() {
        manualUpperLimit = max(50, min(100, manualUpperLimit))
        manualSailingLower = max(40, min(max(40, manualUpperLimit - 2), manualSailingLower))
        manualThermalPauseC = max(32.0, min(45.0, manualThermalPauseC))
        manualThermalResumeC = max(25.0, min(manualThermalPauseC - 1.0, manualThermalResumeC))
        manualCalibrationIntervalDays = max(7, min(90, manualCalibrationIntervalDays))
        if let limit = preferredLimit {
            preferredLimit = max(80, min(100, limit))
        }
        agentAwake.graceSeconds = max(0, min(300, agentAwake.graceSeconds))
        if let stop = agentAwake.lowBatteryStop {
            agentAwake.lowBatteryStop = stop == 0 ? 0 : max(5, min(80, stop))
        }
        if let hours = agentAwake.sessionHours {
            agentAwake.sessionHours = max(AwakeSession.hourRange.lowerBound, min(AwakeSession.hourRange.upperBound, hours))
        }
        var ex = extra
        ex.lowPowerLevel = max(10, min(90, ex.lowPowerLevel))
        ex.lowBatteryAlertLevel = max(5, min(50, ex.lowBatteryAlertLevel))
        ex.hotAlertC = max(33.0, min(50.0, ex.hotAlertC))
        ex.topUpAutoCancelHours = max(0, min(24, ex.topUpAutoCancelHours))
        ex.throttledAppBundleIDs = Self.dedupeBundleIDs(ex.throttledAppBundleIDs)
        ex.awakeWatchedAppBundleIDs = Self.dedupeBundleIDs(ex.awakeWatchedAppBundleIDs)
        ex.awakeCPUThresholdPercent = ex.awakeCPUThresholdPercent <= 0 ? 0 : max(20, min(80, ex.awakeCPUThresholdPercent))
        ex.awakeCPUSustainSeconds = max(5, min(300, ex.awakeCPUSustainSeconds))
        ex.highEnergyAlertWatts = max(15.0, min(60.0, ex.highEnergyAlertWatts))
        ex.coldPauseC = max(0.0, min(12.0, ex.coldPauseC))
        ex.coldResumeC = max(ex.coldPauseC + 1.0, min(18.0, ex.coldResumeC))
        ex.contextProfiles = ex.contextProfiles.map { rule in
            var copy = rule
            copy.sanitize()
            return copy
        }
        extras = ex
    }

    private static func dedupeBundleIDs(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for entry in raw {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}

public final class SettingsStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first!
            self.fileURL = appSupport
                .appendingPathComponent("MacBatteryGuard", isDirectory: true)
                .appendingPathComponent("settings.json")
        }
    }

    public func load() -> AppSettings {
        guard let data = try? Data(contentsOf: fileURL) else {
            return AppSettings()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(AppSettings.self, from: data)) ?? AppSettings()
    }

    public func save(_ settings: AppSettings) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(settings)
        try data.write(to: fileURL, options: .atomic)
    }
}
