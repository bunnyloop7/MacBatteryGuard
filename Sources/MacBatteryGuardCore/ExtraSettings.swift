import Foundation

public enum MenuBarStyle: String, Codable, Sendable, CaseIterable {
    case iconAndPercent
    case icon
    case percent
}

public enum AlertKind: String, Codable, Sendable, CaseIterable {
    case limitReached
    case lowBattery
    case hot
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

/// Settings added after the first version. Every field has a default, so files without it still load.
public struct ExtraSettings: Codable, Sendable, Equatable {
    public var menuBarStyle: MenuBarStyle = .iconAndPercent
    public var menuBarShowsPower = false
    public var menuBarShowsTime = false
    public var usesHardwarePercentage = false
    public var hiddenSections: Set<HomeSection> = []
    public var alerts: Set<AlertKind> = []
    public var schedule: [ScheduleRule] = []

    public var keepsAwakeUntilLimit = false
    public var locksWhenLidCloses = false
    public var mutesWhenDisplaySleeps = false

    // Carried out by the helper.
    public var led: LEDMode?
    public var lowPower: LowPowerRule = .unmanaged
    public var lowPowerLevel = 30
    /// Uses the battery down to the limit although the charger is attached. Unset keeps what each macOS does
    /// by itself: macOS 27 drains, earlier versions only stop charging.
    public var drainsToLimit: Bool?
    public var pausesChargingAsleep = false
    public var pausesChargingWithoutApp = false
    /// Set once the limit chosen before the helper was installed has been carried over to it.
    public var helperAdopted = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        // A value from a newer version falls back to the default instead of losing the whole file.
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? box.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        let base = ExtraSettings()
        menuBarStyle = read(.menuBarStyle, base.menuBarStyle)
        menuBarShowsPower = read(.menuBarShowsPower, base.menuBarShowsPower)
        menuBarShowsTime = read(.menuBarShowsTime, base.menuBarShowsTime)
        usesHardwarePercentage = read(.usesHardwarePercentage, base.usesHardwarePercentage)
        hiddenSections = read(.hiddenSections, base.hiddenSections)
        alerts = read(.alerts, base.alerts)
        schedule = read(.schedule, base.schedule)
        keepsAwakeUntilLimit = read(.keepsAwakeUntilLimit, base.keepsAwakeUntilLimit)
        locksWhenLidCloses = read(.locksWhenLidCloses, base.locksWhenLidCloses)
        mutesWhenDisplaySleeps = read(.mutesWhenDisplaySleeps, base.mutesWhenDisplaySleeps)
        led = read(.led, base.led)
        lowPower = read(.lowPower, base.lowPower)
        lowPowerLevel = min(90, max(10, read(.lowPowerLevel, base.lowPowerLevel)))
        drainsToLimit = read(.drainsToLimit, base.drainsToLimit)
        pausesChargingAsleep = read(.pausesChargingAsleep, base.pausesChargingAsleep)
        pausesChargingWithoutApp = read(.pausesChargingWithoutApp, base.pausesChargingWithoutApp)
        helperAdopted = read(.helperAdopted, base.helperAdopted)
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
}

/// Turns readings into alerts that fire once, when something starts being true.
public struct AlertTracker: Sendable {
    public static let lowLevel = 20
    public static let hotC = 40.0
    private var active: Set<AlertKind> = []
    private var isFirst = true

    public init() {}

    public mutating func update(snapshot: BatterySnapshot, limit: Int) -> [AlertKind] {
        guard snapshot.percentage > 0 else { return [] }
        var now: Set<AlertKind> = []
        // Falling a little below the limit and back is not news.
        let floor = active.contains(.limitReached) ? limit - 3 : limit
        if snapshot.externalConnected, snapshot.percentage >= floor { now.insert(.limitReached) }
        if !snapshot.externalConnected, snapshot.percentage <= Self.lowLevel { now.insert(.lowBattery) }
        if snapshot.temperatureC >= (active.contains(.hot) ? Self.hotC - 2 : Self.hotC) { now.insert(.hot) }
        let started = AlertKind.allCases.filter { now.contains($0) && !active.contains($0) }
        active = now
        // What was already true at launch is not news either.
        defer { isFirst = false }
        return isFirst ? [] : started
    }
}
