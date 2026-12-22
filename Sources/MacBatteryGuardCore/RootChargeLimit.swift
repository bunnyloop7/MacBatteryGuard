import Darwin
import Foundation

/// Sets the macOS charge limit to any level from 10% to 100%. Needs root below 80%, where the interface
/// for apps stops: there the setting is written where the system agent reads it, and the agent is told.
public final class RootChargeLimit: @unchecked Sendable {
    private static let domain = "com.apple.smartcharging.topoffprotection"
    private static let changed = "com.apple.smartcharging.defaultschanged"

    private let client = NativeChargeLimitClient()

    public init() {}

    public var isSupported: Bool { client.isSupported }

    public func read() throws -> NativeLimitState { try client.readState() }

    public func write(_ percent: Int) throws {
        guard (BatteryPolicyEngine.lowestLimit...100).contains(percent) else {
            throw NativeChargeLimitError.outOfRange(percent)
        }
        if NativeChargeLimitClient.supportedRange.contains(percent) {
            do {
                try client.setLimit(percent)
                return
            } catch where geteuid() == 0 {
                // Non-5% values (e.g. 83% while paused, hot, or resting in Sailing) can be refused by
                // PowerUISmartChargeClient, while root preferences accept any integer percentage.
            }
        }
        guard geteuid() == 0 else { throw NativeChargeLimitError.outOfRange(percent) }
        let domain = Self.domain as CFString
        CFPreferencesSetAppValue("mclLimitValue" as CFString, percent as CFNumber, domain)
        CFPreferencesSetAppValue("MCLFeatureState" as CFString, (percent >= 100 ? 0 : 1) as CFNumber, domain)
        guard CFPreferencesAppSynchronize(domain) else {
            throw NativeChargeLimitError.rejected("the setting could not be saved")
        }
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(Self.changed as CFString), nil, nil, true
        )
    }
}

/// Decides when to write the limit: once per change, again if something replaced it, and never in a loop.
public struct ChargeLimitKeeper: Sendable {
    private var lastWrite: (percent: Int, date: Date)?
    private var misses = 0
    /// Set when macOS ignored a limit below 80%. Tried again after an hour.
    private var refusedLowAt: Date?
    /// Set when macOS ignored a non-5% limit above 80%. Tried again after an hour.
    private var refusedFineAt: Date?

    private static let settleTime: TimeInterval = 4
    private static let maxMisses = 3

    public init() {}

    public var acceptsLowLimits: Bool { refusedLowAt == nil }
    /// True while something else keeps replacing the limit.
    public var isContested: Bool { misses >= Self.maxMisses }

    /// Returns the limit to write now, or nil when there is nothing to do.
    public mutating func next(desired: Int, current: NativeLimitState, now: Date = Date()) -> Int? {
        if let refused = refusedLowAt, now.timeIntervalSince(refused) > 3600 { refusedLowAt = nil }
        if let refused = refusedFineAt, now.timeIntervalSince(refused) > 3600 { refusedFineAt = nil }
        var target = refusedLowAt == nil ? desired : max(NativeChargeLimitClient.supportedRange.lowerBound, desired)
        if refusedFineAt != nil, target > NativeChargeLimitClient.supportedRange.lowerBound, target < 100, target % 5 != 0 {
            target = max(NativeChargeLimitClient.supportedRange.lowerBound, (target / 5) * 5)
        }
        if current.effectiveLimit == target {
            misses = 0
            lastWrite = nil
            return nil
        }
        if let write = lastWrite, write.percent == target {
            let waited = now.timeIntervalSince(write.date)
            if waited < Self.settleTime { return nil }
            misses += 1
            if misses >= Self.maxMisses {
                if target < NativeChargeLimitClient.supportedRange.lowerBound {
                    refusedLowAt = now
                    misses = 0
                    target = NativeChargeLimitClient.supportedRange.lowerBound
                    if current.effectiveLimit == target { return nil }
                } else if target < 100 && target % 5 != 0 {
                    // macOS refused a non-5% limit above 80%; remember and snap down to the nearest safe 5% step.
                    refusedFineAt = now
                    misses = 0
                    target = max(NativeChargeLimitClient.supportedRange.lowerBound, (target / 5) * 5)
                    if current.effectiveLimit == target { return nil }
                } else if waited < 60 {
                    // Not a fight worth having more than once a minute.
                    misses = Self.maxMisses
                    return nil
                }
            }
        }
        lastWrite = (target, now)
        return target
    }
}
