import Foundation

public enum PowerdChargePolicy {
    public static let defaultPlistPath = "/Library/Preferences/com.apple.powerd.charging.plist"

    public static func enforcedLimit(plistPath: String = defaultPlistPath) -> Int? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)) else { return nil }
        return enforcedLimit(plistData: data)
    }

    public static func enforcedLimit(plistData: Data) -> Int? {
        guard let raw = try? PropertyListSerialization.propertyList(
            from: plistData, options: [], format: nil
        ) as? [String: Any] else {
            return nil
        }

        if let policiesData = raw["policies"] as? Data {
            return extractLimit(fromArchiveData: policiesData)
        }
        if let policiesArray = raw["policies"] as? [Any] {
            var limits: [Int] = []
            for item in policiesArray {
                if let blob = item as? Data, let limit = extractLimit(fromArchiveData: blob) {
                    limits.append(limit)
                } else if let dict = item as? [String: Any], let limit = socLimit(in: dict) {
                    limits.append(limit)
                }
            }
            return limits.min()
        }
        if let objects = raw["$objects"] as? [Any] {
            return extractLimit(fromObjects: objects)
        }
        return socLimit(in: raw)
    }

    private static func extractLimit(fromArchiveData data: Data) -> Int? {
        guard let archived = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ) as? [String: Any] else {
            return nil
        }
        if let objects = archived["$objects"] as? [Any] {
            return extractLimit(fromObjects: objects)
        }
        return socLimit(in: archived)
    }

    private static func extractLimit(fromObjects objects: [Any]) -> Int? {
        var limits: [Int] = []
        for entry in objects {
            guard let dict = entry as? [String: Any] else { continue }
            if let limit = socLimit(in: dict) {
                limits.append(limit)
            }
        }
        return limits.min()
    }

    private static func socLimit(in dict: [String: Any]) -> Int? {
        for key in ["terminated", "Terminated"] {
            if let terminated = dict[key] as? Bool, terminated {
                return nil
            }
            if let terminatedNum = dict[key] as? NSNumber,
               CFGetTypeID(terminatedNum) != CFBooleanGetTypeID(),
               terminatedNum.intValue != 0 {
                return nil
            }
        }
        guard let raw = dict["soclimit"] else { return nil }
        if let num = raw as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
            let value = num.intValue
            return (1...100).contains(value) ? value : nil
        }
        if let value = raw as? Int, (1...100).contains(value) {
            return value
        }
        return nil
    }
}

public enum ChargeHoldDriftAction: Sendable, Equatable {
    case none
    case reapply
    case warnTheUser
}

public struct ChargeHoldDriftMonitor: Sendable {
    public static let reapplyAfterSeconds: TimeInterval = 60
    public static let reapplyIntervalSeconds: TimeInterval = 60
    public static let warnAfterSeconds: TimeInterval = 600

    private var driftingSince: Date?
    private var lastReapplyAt: Date?
    public private(set) var hasWarned = false

    public init() {}

    public mutating func reset() {
        driftingSince = nil
        lastReapplyAt = nil
        hasWarned = false
    }

    public mutating func update(
        externalConnected: Bool,
        isCharging: Bool,
        percentage: Int,
        limitInForce: Int,
        holdIsAttributed: Bool,
        isExempt: Bool,
        now: Date = Date()
    ) -> ChargeHoldDriftAction {
        guard externalConnected, !isExempt, limitInForce < 100 else {
            reset()
            return .none
        }

        let chargingPastOrAtLimit = isCharging && percentage >= limitInForce
        let unattributedAboveLimit = !isCharging && percentage > limitInForce && !holdIsAttributed
        guard chargingPastOrAtLimit || unattributedAboveLimit else {
            reset()
            return .none
        }

        let start = driftingSince ?? now
        driftingSince = start
        let elapsed = now.timeIntervalSince(start)

        if elapsed >= Self.warnAfterSeconds && !hasWarned {
            hasWarned = true
            lastReapplyAt = now
            return .warnTheUser
        }

        if elapsed >= Self.reapplyAfterSeconds {
            if lastReapplyAt == nil || now.timeIntervalSince(lastReapplyAt!) >= Self.reapplyIntervalSeconds {
                lastReapplyAt = now
                return .reapply
            }
        }
        return .none
    }
}

public enum ChargeResumeNudgeAction: Sendable, Equatable {
    case none
    case nudge(temporaryLimit: Int, restoreLimit: Int)
    case restore(limit: Int)
}

public struct ChargeResumeNudgeMonitor: Sendable {
    public static let stallSeconds: TimeInterval = 60
    public static let cooldownSeconds: TimeInterval = 180
    public static let maxNudgeDurationSeconds: TimeInterval = 35
    public static let nudgeDelta = 3

    private var stalledSince: Date?
    private var lastNudgeAt: Date?
    public private(set) var activeNudge: (temporaryLimit: Int, restoreLimit: Int, startedAt: Date)?

    public var isNudgeInFlight: Bool { activeNudge != nil }

    public init() {}

    public mutating func reset() {
        stalledSince = nil
        activeNudge = nil
    }

    public static func nudgeTarget(for limitInForce: Int) -> Int? {
        guard limitInForce < 100 else { return nil }
        if limitInForce >= 80 {
            let nextStep = min(100, ((limitInForce / 5) + 1) * 5)
            return nextStep > limitInForce ? nextStep : nil
        }
        let candidate = min(80, limitInForce + nudgeDelta)
        return candidate > limitInForce ? candidate : nil
    }

    public mutating func update(
        externalConnected: Bool,
        isCharging: Bool,
        chargeDirection: ChargeDirection,
        percentage: Int,
        limitInForce: Int,
        notChargingReason: NotChargingReason?,
        enforcedLimit: Int?,
        isIntentionalHold: Bool,
        now: Date = Date()
    ) -> ChargeResumeNudgeAction {
        if let active = activeNudge {
            if limitInForce != active.restoreLimit {
                activeNudge = nil
                stalledSince = nil
                return .none
            }
            let currentFlowing = isCharging || chargeDirection == .intoTheBattery
            let timedOut = now.timeIntervalSince(active.startedAt) >= Self.maxNudgeDurationSeconds
            if !externalConnected || currentFlowing || isIntentionalHold || timedOut {
                activeNudge = nil
                stalledSince = nil
                return .restore(limit: active.restoreLimit)
            }
            return .none
        }

        let waitingForRaise = enforcedLimit.map { $0 < limitInForce } ?? false
        let isStalled = externalConnected
            && !isCharging
            && chargeDirection != .intoTheBattery
            && percentage < limitInForce
            && limitInForce < 100
            && (notChargingReason?.contains(.systemChargeLimit) == true)
            && !isIntentionalHold
            && !waitingForRaise

        guard isStalled else {
            stalledSince = nil
            return .none
        }

        let start = stalledSince ?? now
        stalledSince = start
        guard now.timeIntervalSince(start) >= Self.stallSeconds else { return .none }
        if let last = lastNudgeAt, now.timeIntervalSince(last) < Self.cooldownSeconds {
            return .none
        }

        guard let tempLimit = Self.nudgeTarget(for: limitInForce) else { return .none }
        activeNudge = (temporaryLimit: tempLimit, restoreLimit: limitInForce, startedAt: now)
        lastNudgeAt = now
        stalledSince = nil
        return .nudge(temporaryLimit: tempLimit, restoreLimit: limitInForce)
    }
}
