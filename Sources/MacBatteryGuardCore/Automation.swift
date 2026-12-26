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

    /// True for actions that can be executed directly by the background helper daemon when the GUI is closed.
    public var isDaemonExecutable: Bool {
        switch self {
        case .keepAwake, .allowSleep: return false
        default: return true
        }
    }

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

    /// Returns the scheduled fire date when the rule's time came between two checks and is not too long ago.
    public func dueFireDate(since last: Date, now: Date, calendar: Calendar = .current) -> Date? {
        let start = max(last, now.addingTimeInterval(-Self.grace))
        guard let fire = nextRun(after: start, calendar: calendar), fire <= now else { return nil }
        return fire
    }

    /// True when the rule's time came between two checks and is not too long ago.
    public func isDue(since last: Date, now: Date, calendar: Calendar = .current) -> Bool {
        dueFireDate(since: last, now: now, calendar: calendar) != nil
    }
}

/// Idempotent execution ledger keyed by `(ruleID, scheduledMinute)` so the menu bar app and
/// background helper daemon never execute the same scheduled occurrence twice.
public struct ScheduleExecutionLedger: Codable, Sendable, Equatable {
    public static let retentionSeconds: TimeInterval = 48 * 3600

    public var lastCheckedAt: Date?
    public var entries: [String: Date]

    public init(lastCheckedAt: Date? = nil, entries: [String: Date] = [:]) {
        self.lastCheckedAt = lastCheckedAt
        self.entries = entries
    }

    public static func key(ruleID: UUID, scheduledAt: Date) -> String {
        let minuteEpoch = Int(floor(scheduledAt.timeIntervalSince1970 / 60.0))
        return "\(ruleID.uuidString)@\(minuteEpoch)"
    }

    public func contains(_ key: String) -> Bool {
        entries[key] != nil
    }

    public func hasExecuted(ruleID: UUID, scheduledAt: Date) -> Bool {
        contains(Self.key(ruleID: ruleID, scheduledAt: scheduledAt))
    }

    public func hasAnyExecution(for ruleID: UUID) -> Bool {
        let prefix = "\(ruleID.uuidString)@"
        return entries.keys.contains { $0.hasPrefix(prefix) }
    }

    public mutating func record(key: String, at now: Date = Date()) {
        entries[key] = now
        prune(now: now)
    }

    public mutating func record(ruleID: UUID, scheduledAt: Date, at now: Date = Date()) {
        record(key: Self.key(ruleID: ruleID, scheduledAt: scheduledAt), at: now)
    }

    public mutating func merge(keys: [String], at now: Date = Date()) -> Bool {
        var changed = false
        for key in keys where entries[key] == nil {
            entries[key] = now
            changed = true
        }
        if changed { prune(now: now) }
        return changed
    }

    public mutating func prune(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Self.retentionSeconds)
        entries = entries.filter { $0.value >= cutoff }
    }

    public func activeKeys(now: Date = Date()) -> [String] {
        let cutoff = now.addingTimeInterval(-Self.retentionSeconds)
        return entries.filter { $0.value >= cutoff }.keys.sorted()
    }

    public struct DueEvaluation: Sendable, Equatable {
        public let toExecute: [(rule: ScheduleRule, fireDate: Date, key: String)]
        public let oneTimeRuleIDsToDisable: [UUID]
        public let deferredDaemonRules: Bool

        public static func == (lhs: DueEvaluation, rhs: DueEvaluation) -> Bool {
            lhs.toExecute.map(\.key) == rhs.toExecute.map(\.key)
                && lhs.oneTimeRuleIDsToDisable == rhs.oneTimeRuleIDsToDisable
                && lhs.deferredDaemonRules == rhs.deferredDaemonRules
        }
    }

    /// Evaluates due schedule rules for the GUI app with strict daemon-handoff deduplication.
    /// When `awaitingHelperLedgerSync` is true (helper socket exists on cold start and initial
    /// daemon status has not yet been merged), daemon-executable rules are deferred instead of
    /// firing before `executedScheduleKeys` arrive.
    public func evaluateAppDueRules(
        rules: [ScheduleRule],
        since: Date,
        now: Date,
        awaitingHelperLedgerSync: Bool,
        calendar: Calendar = .current
    ) -> DueEvaluation {
        var toExecute: [(rule: ScheduleRule, fireDate: Date, key: String)] = []
        var disableIDs: [UUID] = []
        var deferred = false

        for rule in rules where rule.isOn {
            if rule.weekdays.isEmpty && hasAnyExecution(for: rule.id) {
                disableIDs.append(rule.id)
                continue
            }
            guard let fire = rule.dueFireDate(since: since, now: now, calendar: calendar) else { continue }
            let key = Self.key(ruleID: rule.id, scheduledAt: fire)
            if contains(key) { continue }
            if awaitingHelperLedgerSync && rule.action.isDaemonExecutable {
                deferred = true
                continue
            }
            toExecute.append((rule: rule, fireDate: fire, key: key))
            if rule.weekdays.isEmpty {
                disableIDs.append(rule.id)
            }
        }
        return DueEvaluation(
            toExecute: toExecute,
            oneTimeRuleIDsToDisable: disableIDs,
            deferredDaemonRules: deferred
        )
    }
}

public final class ScheduleLedgerStore: Sendable {
    public static let daemonDefaultPath = "/Library/Application Support/MacBatteryGuard/daemon-schedule-ledger.json"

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
                .appendingPathComponent("schedule-ledger.json")
        }
    }

    public func load() -> ScheduleExecutionLedger {
        guard let data = try? Data(contentsOf: fileURL) else {
            return ScheduleExecutionLedger()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ScheduleExecutionLedger.self, from: data)) ?? ScheduleExecutionLedger()
    }

    public func save(_ ledger: ScheduleExecutionLedger) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(ledger)
        try data.write(to: fileURL, options: .atomic)
    }
}
