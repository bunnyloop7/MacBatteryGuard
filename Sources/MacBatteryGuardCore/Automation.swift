import Foundation

/// Something the app can do on a schedule, from a link, or from Shortcuts.
public enum AutomationAction: Codable, Sendable, Hashable {
    case setLimit(Int)
    case autoOptimal
    case topUp
    case topUpTarget(Int)
    case normalCharging
    case pauseCharging
    case discharge(Int)
    case calibrate
    case lowPower(Bool)
    case highPower(Bool)
    case powerMode(PowerModeLevel)
    case sailing(Bool)
    /// nil hours keep the Mac awake until told otherwise.
    case keepAwake(hours: Int?)
    case allowSleep

    public static let limitRange = 50...100
    public static let topUpTargetRange = 55...100
    public static let dischargeRange = 20...95

    /// Reads `macbatteryguard://limit/85` and the like. Anything unknown or out of range is refused.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == "macbatteryguard", let name = url.host?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count <= 1 else { return nil }
        let argument = parts.first?.lowercased()
        let number = argument.flatMap { Int($0) }
        switch (name, argument) {
        case ("limit", _):
            guard let number, Self.limitRange.contains(number) else { return nil }
            self = .setLimit(number)
        case ("auto", nil): self = .autoOptimal
        case ("discharge", _):
            guard let number, Self.dischargeRange.contains(number) else { return nil }
            self = .discharge(number)
        case ("awake", nil), ("awake", "on"): self = .keepAwake(hours: nil)
        case ("awake", "off"): self = .allowSleep
        case ("awake", _):
            guard let number, AwakeSession.hourRange.contains(number) else { return nil }
            self = .keepAwake(hours: number)
        case ("topup", nil): self = .topUp
        case ("topup", _):
            guard let number, Self.topUpTargetRange.contains(number) else { return nil }
            self = .topUpTarget(number)
        case ("pause", nil): self = .pauseCharging
        case ("normal", nil): self = .normalCharging
        case ("calibrate", nil): self = .calibrate
        case ("lowpower", "on"): self = .lowPower(true)
        case ("lowpower", "off"): self = .lowPower(false)
        case ("highpower", "on"): self = .highPower(true)
        case ("highpower", "off"): self = .highPower(false)
        case ("powermode", "auto"): self = .powerMode(.automatic)
        case ("powermode", "low"): self = .powerMode(.lowPower)
        case ("powermode", "high"): self = .powerMode(.highPower)
        case ("sailing", "on"): self = .sailing(true)
        case ("sailing", "off"): self = .sailing(false)
        default: return nil
        }
    }
}

public struct ScheduleRule: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var isOn: Bool
    public var action: AutomationAction
    public var hour: Int
    public var minute: Int
    /// Calendar weekdays (1 = Sunday). Empty runs once, at the next time the clock shows it.
    public var weekdays: Set<Int>

    /// How late a rule may still run, when the Mac slept at its time.
    public static let grace: TimeInterval = 30 * 60

    public init(
        id: UUID = UUID(), isOn: Bool = true, action: AutomationAction,
        hour: Int, minute: Int, weekdays: Set<Int> = Set(1...7)
    ) {
        self.id = id
        self.isOn = isOn
        self.action = action
        self.hour = hour
        self.minute = minute
        self.weekdays = weekdays
    }

    public func nextRun(after date: Date, calendar: Calendar = .current) -> Date? {
        guard isOn else { return nil }
        let days: [Int?] = weekdays.isEmpty ? [nil] : weekdays.map { $0 }
        return days.compactMap { day in
            calendar.nextDate(
                after: date, matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: day),
                matchingPolicy: .nextTime
            )
        }.min()
    }

    /// True when the rule's time came between two checks and is not too long ago.
    public func isDue(since last: Date, now: Date, calendar: Calendar = .current) -> Bool {
        let start = max(last, now.addingTimeInterval(-Self.grace))
        return nextRun(after: start, calendar: calendar).map { $0 <= now } ?? false
    }
}
