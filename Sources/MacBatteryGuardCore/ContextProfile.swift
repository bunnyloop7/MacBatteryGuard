import Foundation

public struct TimeWindow: Codable, Sendable, Equatable, Hashable {
    public var startHour: Int
    public var startMinute: Int
    public var endHour: Int
    public var endMinute: Int
    public var weekdays: Set<Int>

    public init(
        startHour: Int,
        startMinute: Int = 0,
        endHour: Int,
        endMinute: Int = 0,
        weekdays: Set<Int> = Set(1...7)
    ) {
        self.startHour = startHour
        self.startMinute = startMinute
        self.endHour = endHour
        self.endMinute = endMinute
        self.weekdays = weekdays
    }

    public func matches(_ date: Date, calendar: Calendar = .current) -> Bool {
        let comps = calendar.dateComponents([.hour, .minute, .weekday], from: date)
        guard let hour = comps.hour, let minute = comps.minute, let weekday = comps.weekday else {
            return false
        }
        let nowMins = hour * 60 + minute
        let startMins = max(0, min(23, startHour)) * 60 + max(0, min(59, startMinute))
        let endMins = max(0, min(23, endHour)) * 60 + max(0, min(59, endMinute))

        let matchesDay: (Int) -> Bool = { day in
            weekdays.isEmpty || weekdays.contains(day)
        }

        if startMins == endMins {
            return matchesDay(weekday)
        }
        if startMins < endMins {
            return nowMins >= startMins && nowMins < endMins && matchesDay(weekday)
        }
        if nowMins >= startMins {
            return matchesDay(weekday)
        }
        if nowMins < endMins {
            let prevDay = weekday == 1 ? 7 : weekday - 1
            return matchesDay(prevDay)
        }
        return false
    }

    public mutating func sanitize() {
        startHour = max(0, min(23, startHour))
        startMinute = max(0, min(59, startMinute))
        endHour = max(0, min(23, endHour))
        endMinute = max(0, min(59, endMinute))
        weekdays = weekdays.filter { (1...7).contains($0) }
    }
}

public struct ContextProfileRule: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var isOn: Bool
    public var requiresExternalDisplay: Bool?
    public var minAdapterWatts: Int?
    public var maxAdapterWatts: Int?
    public var timeWindow: TimeWindow?
    public var networkFingerprint: String?
    public var networkLabel: String?
    public var upperLimit: Int
    public var sailingLower: Int?
    public var powerMode: PowerModeLevel?

    public init(
        id: UUID = UUID(),
        name: String,
        isOn: Bool = true,
        requiresExternalDisplay: Bool? = nil,
        minAdapterWatts: Int? = nil,
        maxAdapterWatts: Int? = nil,
        timeWindow: TimeWindow? = nil,
        networkFingerprint: String? = nil,
        networkLabel: String? = nil,
        upperLimit: Int = 80,
        sailingLower: Int? = nil,
        powerMode: PowerModeLevel? = nil
    ) {
        self.id = id
        self.name = name
        self.isOn = isOn
        self.requiresExternalDisplay = requiresExternalDisplay
        self.minAdapterWatts = minAdapterWatts
        self.maxAdapterWatts = maxAdapterWatts
        self.timeWindow = timeWindow
        self.networkFingerprint = networkFingerprint
        self.networkLabel = networkLabel
        self.upperLimit = upperLimit
        self.sailingLower = sailingLower
        self.powerMode = powerMode
    }

    public var hasAnyCondition: Bool {
        requiresExternalDisplay != nil
            || minAdapterWatts != nil
            || maxAdapterWatts != nil
            || timeWindow != nil
            || networkFingerprint != nil
    }

    public mutating func sanitize() {
        upperLimit = max(50, min(100, upperLimit))
        if let lower = sailingLower {
            sailingLower = max(40, min(max(40, upperLimit - 2), lower))
        }
        if let minW = minAdapterWatts {
            minAdapterWatts = max(0, min(500, minW))
        }
        if let maxW = maxAdapterWatts {
            maxAdapterWatts = max(0, min(500, maxW))
        }
        if let minW = minAdapterWatts, let maxW = maxAdapterWatts, minW > maxW {
            maxAdapterWatts = minW
        }
        if let fp = networkFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines), !fp.isEmpty {
            networkFingerprint = fp
        } else {
            networkFingerprint = nil
            networkLabel = nil
        }
        if let label = networkLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            networkLabel = label
        } else {
            networkLabel = nil
        }
        timeWindow?.sanitize()
    }
}

public struct EvaluationContext: Sendable, Equatable {
    public let hasExternalDisplay: Bool
    public let externalConnected: Bool
    public let adapterWatts: Int
    public let networkFingerprint: String?
    public let date: Date

    public init(
        hasExternalDisplay: Bool,
        externalConnected: Bool,
        adapterWatts: Int,
        networkFingerprint: String? = nil,
        date: Date = Date()
    ) {
        self.hasExternalDisplay = hasExternalDisplay
        self.externalConnected = externalConnected
        self.adapterWatts = adapterWatts
        self.networkFingerprint = networkFingerprint
        self.date = date
    }
}

public enum ContextProfileEngine {
    public static func matchingRule(
        in rules: [ContextProfileRule],
        context: EvaluationContext,
        calendar: Calendar = .current
    ) -> ContextProfileRule? {
        for rule in rules {
            guard rule.isOn && rule.hasAnyCondition else { continue }
            if let reqDisplay = rule.requiresExternalDisplay, context.hasExternalDisplay != reqDisplay {
                continue
            }
            if let minW = rule.minAdapterWatts {
                guard context.externalConnected && context.adapterWatts >= minW else { continue }
            }
            if let maxW = rule.maxAdapterWatts {
                guard context.externalConnected && context.adapterWatts <= maxW else { continue }
            }
            if let reqNet = rule.networkFingerprint {
                guard context.networkFingerprint == reqNet else { continue }
            }
            if let window = rule.timeWindow, !window.matches(context.date, calendar: calendar) {
                continue
            }
            return rule
        }
        return nil
    }
}

public struct BasePolicyBackup: Codable, Sendable, Equatable {
    public var mode: BatteryControlMode
    public var manualUpperLimit: Int
    public var manualSailingEnabled: Bool
    public var manualSailingLower: Int
    public var preferredLimit: Int?
    public var lowPower: LowPowerRule
    public var highPower: HighPowerRule
    public var activeRuleID: UUID
    public var appliedPowerMode: Bool

    public init(
        mode: BatteryControlMode,
        manualUpperLimit: Int,
        manualSailingEnabled: Bool,
        manualSailingLower: Int,
        preferredLimit: Int?,
        lowPower: LowPowerRule,
        highPower: HighPowerRule,
        activeRuleID: UUID,
        appliedPowerMode: Bool = false
    ) {
        self.mode = mode
        self.manualUpperLimit = manualUpperLimit
        self.manualSailingEnabled = manualSailingEnabled
        self.manualSailingLower = manualSailingLower
        self.preferredLimit = preferredLimit
        self.lowPower = lowPower
        self.highPower = highPower
        self.activeRuleID = activeRuleID
        self.appliedPowerMode = appliedPowerMode
    }
}
