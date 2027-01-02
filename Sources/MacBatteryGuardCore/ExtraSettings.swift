import Foundation

public enum AppLanguage: String, Codable, Sendable, CaseIterable, Hashable {
    case english = "en"
    case korean = "ko"
    case japanese = "ja"
    case chinese = "zh"

    public var nativeName: String {
        switch self {
        case .english: return "English"
        case .korean: return "한국어"
        case .japanese: return "日本語"
        case .chinese: return "简体中文"
        }
    }

    public var locale: Locale {
        switch self {
        case .english: return Locale(identifier: "en_US")
        case .korean: return Locale(identifier: "ko_KR")
        case .japanese: return Locale(identifier: "ja_JP")
        case .chinese: return Locale(identifier: "zh_Hans_CN")
        }
    }
}

public enum MenuBarStyle: String, Codable, Sendable, CaseIterable {
    case iconAndPercent
    case icon
    case percent
}

public enum AlertKind: String, Codable, Sendable, CaseIterable {
    case limitReached
    case topUpComplete
    case lowBattery
    case hot
    case thermalPaused
    case chargeLimitDrift
    case calibrationDue
    case calibrationComplete
    case slowCharger
    case highEnergyApp
    case awakeEnded
    case schedule
}

public enum HomeSection: String, Codable, Sendable, CaseIterable {
    case powerFlow
    case history
    case energyApps
    case details
}

public enum LEDMode: String, Codable, Sendable, CaseIterable {
    /// Leaves the light to macOS.
    case system
    /// Green while holding, orange while charging, off while discharging.
    case status
    case off
}

/// When Low Power Mode should be on.
public enum LowPowerRule: String, Codable, Sendable, CaseIterable {
    /// The app never touches the power mode.
    case unmanaged
    case always
    case onBattery
    case onAdapter
    case belowLevel
}

/// What to do after macOS runs an automatic 100% calibration charge on its own.
public enum AfterMacOSCalibrationAction: String, Codable, Sendable, CaseIterable {
    /// Drain back down to the configured charge limit.
    case dischargeToLimit
    /// Hold at the current percentage without forcing discharge until unplugged.
    case holdWithoutDischarge
    /// Continue directly into the 15% discharge phase of full calibration.
    case continueCalibration
}

/// Settings added after the first version. Every field has a default, so files without it still load.
public struct ExtraSettings: Codable, Sendable, Equatable {
    public var language: AppLanguage = .english
    public var menuBarStyle: MenuBarStyle = .iconAndPercent
    public var menuBarShowsPower = false
    public var menuBarShowsTime = false
    public var menuBarShowsTemperature = false
    public var menuBarShowsLimit = false
    public var usesHardwarePercentage = false
    public var usesFahrenheit = false
    public var hiddenSections: Set<HomeSection> = []
    public var alerts: Set<AlertKind> = []
    public var lowBatteryAlertLevel = 20
    public var hotAlertC = 40.0
    public var schedule: [ScheduleRule] = []

    public var keepsAwakeUntilLimit = false
    public var keepsAwakeWhileDischarging = false
    public var allowsClamshellDischarge = false
    public var agentAwakeCoversLid = false
    public var locksWhenLidCloses = false
    public var mutesWhenDisplaySleeps = false
    /// Experimental: keeps display awake while lid is closed and attempts 0% built-in panel dimming. Default OFF.
    public var allowsClosedLidDisplayAwake = false

    // Energy monitoring & Hotkeys
    public var energyThreshold: EnergyThreshold = .medium
    public var energyIncludesBackground = false
    public var globalHotkeysEnabled = false

    // Carried out by the helper.
    public var led: LEDMode?
    public var lowPower: LowPowerRule = .unmanaged
    public var lowPowerLevel = 30
    public var highPower: HighPowerRule = .unmanaged
    /// Uses the battery down to the limit although the charger is attached. Unset keeps what each macOS does
    /// by itself: macOS 27 drains, earlier versions only stop charging.
    public var drainsToLimit: Bool?
    public var pausesChargingAsleep = false
    public var pausesChargingWithoutApp = false
    /// Hours after Top Up reaches 100% before automatically returning to normal limit (0 disables).
    public var topUpAutoCancelHours = 0
    public var afterMacOSCalibration: AfterMacOSCalibrationAction = .dischargeToLimit
    public var calibrationSnoozedUntil: Date?
    /// Set once the limit chosen before the helper was installed has been carried over to it.
    public var helperAdopted = false

    public var appThrottlingEnabled = false
    public var throttledAppBundleIDs: [String] = []

    public var contextProfiles: [ContextProfileRule] = []
    public var basePolicyBackup: BasePolicyBackup?

    public var awakeWatchedAppBundleIDs: [String] = []
    public var awakeCPUThresholdPercent = 0
    public var awakeCPUSustainSeconds = 30
    public var awakeOnActiveAudio = false
    public var awakeOnExternalDisplay = false

    public var highEnergyAlertWatts = 25.0

    public var coldGuardEnabled = false
    public var coldPauseC = 5.0
    public var coldResumeC = 8.0

    public init() {}

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        // A value from a newer version falls back to the default instead of losing the whole file.
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? box.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        let base = ExtraSettings()
        language = read(.language, base.language)
        menuBarStyle = read(.menuBarStyle, base.menuBarStyle)
        menuBarShowsPower = read(.menuBarShowsPower, base.menuBarShowsPower)
        menuBarShowsTime = read(.menuBarShowsTime, base.menuBarShowsTime)
        menuBarShowsTemperature = read(.menuBarShowsTemperature, base.menuBarShowsTemperature)
        menuBarShowsLimit = read(.menuBarShowsLimit, base.menuBarShowsLimit)
        usesHardwarePercentage = read(.usesHardwarePercentage, base.usesHardwarePercentage)
        usesFahrenheit = read(.usesFahrenheit, base.usesFahrenheit)
        if let rawSections = try? box.decodeIfPresent([String].self, forKey: .hiddenSections) {
            hiddenSections = Set(rawSections.compactMap(HomeSection.init(rawValue:)))
        } else {
            hiddenSections = read(.hiddenSections, base.hiddenSections)
        }
        if let rawAlerts = try? box.decodeIfPresent([String].self, forKey: .alerts) {
            alerts = Set(rawAlerts.compactMap(AlertKind.init(rawValue:)))
        } else {
            alerts = read(.alerts, base.alerts)
        }
        lowBatteryAlertLevel = min(50, max(5, read(.lowBatteryAlertLevel, base.lowBatteryAlertLevel)))
        hotAlertC = min(50.0, max(33.0, read(.hotAlertC, base.hotAlertC)))
        schedule = read(.schedule, base.schedule)
        keepsAwakeUntilLimit = read(.keepsAwakeUntilLimit, base.keepsAwakeUntilLimit)
        keepsAwakeWhileDischarging = read(.keepsAwakeWhileDischarging, base.keepsAwakeWhileDischarging)
        allowsClamshellDischarge = read(.allowsClamshellDischarge, base.allowsClamshellDischarge)
        agentAwakeCoversLid = read(.agentAwakeCoversLid, base.agentAwakeCoversLid)
        locksWhenLidCloses = read(.locksWhenLidCloses, base.locksWhenLidCloses)
        mutesWhenDisplaySleeps = read(.mutesWhenDisplaySleeps, base.mutesWhenDisplaySleeps)
        allowsClosedLidDisplayAwake = read(.allowsClosedLidDisplayAwake, base.allowsClosedLidDisplayAwake)
        energyThreshold = read(.energyThreshold, base.energyThreshold)
        energyIncludesBackground = read(.energyIncludesBackground, base.energyIncludesBackground)
        globalHotkeysEnabled = read(.globalHotkeysEnabled, base.globalHotkeysEnabled)
        led = read(.led, base.led)
        lowPower = read(.lowPower, base.lowPower)
        lowPowerLevel = min(90, max(10, read(.lowPowerLevel, base.lowPowerLevel)))
        highPower = read(.highPower, base.highPower)
        drainsToLimit = read(.drainsToLimit, base.drainsToLimit)
        pausesChargingAsleep = read(.pausesChargingAsleep, base.pausesChargingAsleep)
        pausesChargingWithoutApp = read(.pausesChargingWithoutApp, base.pausesChargingWithoutApp)
        topUpAutoCancelHours = min(24, max(0, read(.topUpAutoCancelHours, base.topUpAutoCancelHours)))
        afterMacOSCalibration = read(.afterMacOSCalibration, base.afterMacOSCalibration)
        calibrationSnoozedUntil = read(.calibrationSnoozedUntil, base.calibrationSnoozedUntil)
        helperAdopted = read(.helperAdopted, base.helperAdopted)
        appThrottlingEnabled = read(.appThrottlingEnabled, base.appThrottlingEnabled)
        throttledAppBundleIDs = read(.throttledAppBundleIDs, base.throttledAppBundleIDs)
        contextProfiles = read(.contextProfiles, base.contextProfiles)
        basePolicyBackup = read(.basePolicyBackup, base.basePolicyBackup)
        awakeWatchedAppBundleIDs = read(.awakeWatchedAppBundleIDs, base.awakeWatchedAppBundleIDs)
        let rawCPU = read(.awakeCPUThresholdPercent, base.awakeCPUThresholdPercent)
        awakeCPUThresholdPercent = rawCPU <= 0 ? 0 : min(80, max(20, rawCPU))
        awakeCPUSustainSeconds = min(300, max(5, read(.awakeCPUSustainSeconds, base.awakeCPUSustainSeconds)))
        awakeOnActiveAudio = read(.awakeOnActiveAudio, base.awakeOnActiveAudio)
        awakeOnExternalDisplay = read(.awakeOnExternalDisplay, base.awakeOnExternalDisplay)
        highEnergyAlertWatts = min(60.0, max(15.0, read(.highEnergyAlertWatts, base.highEnergyAlertWatts)))
        coldGuardEnabled = read(.coldGuardEnabled, base.coldGuardEnabled)
        coldPauseC = min(12.0, max(0.0, read(.coldPauseC, base.coldPauseC)))
        coldResumeC = min(18.0, max(coldPauseC + 1.0, read(.coldResumeC, base.coldResumeC)))
    }

    /// Whether Low Power Mode should be on now, or nil when the app leaves it alone.
    public func wantsLowPower(percentage: Int, onBattery: Bool) -> Bool? {
        switch lowPower {
        case .unmanaged: return nil
        case .always: return true
        case .onBattery: return onBattery
        case .onAdapter: return !onBattery
        case .belowLevel: return onBattery && percentage > 0 && percentage <= lowPowerLevel
        }
    }

    /// Whether High Power Mode should be on now, or nil when the app leaves it alone.
    public func wantsHighPower(onBattery: Bool) -> Bool? {
        switch highPower {
        case .unmanaged: return nil
        case .always: return true
        case .onAdapter: return !onBattery
        }
    }
}

/// Tells a charger that is too weak from the moments after plugging in and from short peaks.
public struct SlowChargerDetector: Sendable {
    public static let confirmSeconds: TimeInterval = 60
    private var since: Date?

    public init() {}

    /// `wantsCharge` is true while the battery should be filling up.
    public mutating func update(snapshot: BatterySnapshot, wantsCharge: Bool, now: Date = Date()) -> Bool {
        guard wantsCharge, snapshot.externalConnected, snapshot.powerW < -1.5 else {
            since = nil
            return false
        }
        let start = since ?? now
        since = start
        return now.timeIntervalSince(start) >= Self.confirmSeconds
    }
}

/// Turns readings into alerts that fire once, when something starts being true.
public struct AlertTracker: Sendable {
    public static let lowLevel = 20
    public static let hotC = 40.0
    private var active: Set<AlertKind> = []
    private var isFirst = true
    private var lastCalibrationDate: Date?

    public init() {}

    public mutating func update(snapshot: BatterySnapshot, limit: Int) -> [AlertKind] {
        update(
            snapshot: snapshot,
            limit: limit,
            decision: nil,
            lowLevel: Self.lowLevel,
            hotC: Self.hotC,
            isSlowCharger: false,
            calibrationCompletedDate: nil,
            calibrationSnoozed: false
        )
    }

    public mutating func update(
        snapshot: BatterySnapshot,
        limit: Int,
        decision: PolicyDecision?,
        lowLevel: Int,
        hotC: Double,
        isSlowCharger: Bool,
        isTopUpFull: Bool = false,
        chargeHoldDriftWarning: Bool = false,
        calibrationCompletedDate: Date?,
        calibrationSnoozed: Bool
    ) -> [AlertKind] {
        guard snapshot.percentage > 0 else { return [] }
        var now: Set<AlertKind> = []
        // Falling a little below the limit and back is not news.
        let floor = active.contains(.limitReached) ? limit - 3 : limit
        if snapshot.externalConnected, snapshot.percentage >= floor { now.insert(.limitReached) }
        if !snapshot.externalConnected, snapshot.percentage <= lowLevel { now.insert(.lowBattery) }
        if snapshot.temperatureC >= (active.contains(.hot) ? hotC - 2 : hotC) { now.insert(.hot) }
        if decision?.phase == .thermalPaused { now.insert(.thermalPaused) }
        if chargeHoldDriftWarning { now.insert(.chargeLimitDrift) }
        if isTopUpFull || decision?.phase == .topUpFull { now.insert(.topUpComplete) }
        if decision?.calibrationDue == true && !calibrationSnoozed { now.insert(.calibrationDue) }
        if isSlowCharger { now.insert(.slowCharger) }

        var started = AlertKind.allCases.filter { now.contains($0) && !active.contains($0) }
        if let completed = calibrationCompletedDate {
            if !isFirst && completed != lastCalibrationDate {
                started.append(.calibrationComplete)
            }
            lastCalibrationDate = completed
        }
        active = now
        // What was already true at launch is not news either.
        defer { isFirst = false }
        return isFirst ? [] : started
    }
}
