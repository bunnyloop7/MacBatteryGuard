import Darwin
import Foundation

/// The charge limit that macOS stores and enforces itself (System Settings → Battery).
public struct NativeLimitState: Sendable, Equatable {
    public let target: Int
    public let isEnforced: Bool

    public init(target: Int, isEnforced: Bool) {
        self.target = target
        self.isEnforced = isEnforced
    }

    public var effectiveLimit: Int { isEnforced ? target : 100 }

    public enum Check: Sendable, Equatable {
        case keep
        /// No choice is saved yet: take over the limit that is already set.
        case adopt(Int)
        /// Something replaced the user's choice.
        case restore(Int)
    }

    /// Compares the current limit with the user's choice, when the app starts and when the Mac wakes.
    public func check(preferred: Int?) -> Check {
        guard let preferred else { return isEnforced ? .adopt(target) : .keep }
        return effectiveLimit == preferred ? .keep : .restore(preferred)
    }
}

public enum NativeChargeLimitError: Error, LocalizedError, Sendable {
    case unsupported
    case outOfRange(Int)
    case rejected(String)

    public var errorDescription: String? {
        switch self {
        case .unsupported:
            return "The macOS charge limit is not available on this Mac."
        case .outOfRange(let value):
            return "macOS accepts charge limits from 80% to 100% (got \(value)%)."
        case .rejected(let detail):
            return "macOS rejected the charge limit request: \(detail)"
        }
    }
}

@objc private protocol SmartChargeMessages {
    @objc(isMCLSupported) func isLimitSupported() -> Bool
    @objc(getMCLLimitWithError:) func limit(_ error: AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt8
    @objc(isMCLCurrentlyEnabled:) func limitState(_ error: AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt64
    @objc(availableChargeLimitsWithError:) func availableLimits(_ error: AutoreleasingUnsafeMutablePointer<NSError?>?) -> NSArray?
    @objc(setMCLLimit:error:) func setLimit(_ value: UInt8, error: AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
}

/// Reads and changes the macOS charge limit. Needs neither root nor the helper daemon.
/// Calls are synchronous IPC to a system agent, so keep them off the main thread where possible.
public final class NativeChargeLimitClient: @unchecked Sendable {
    public static let supportedRange = 80...100

    /// This is a private interface: it is used only while every method still has the signature below.
    private static let expectedSignatures = [
        "initWithClientName:": "@24@0:8@16",
        "isMCLSupported": "B16@0:8",
        "getMCLLimitWithError:": "C24@0:8^@16",
        "isMCLCurrentlyEnabled:": "Q24@0:8^@16",
        "availableChargeLimitsWithError:": "@24@0:8^@16",
        "setMCLLimit:error:": "B28@0:8C16^@20"
    ]

    private let lock = NSLock()
    private let client: SmartChargeMessages?
    public let isSupported: Bool

    public init() {
        client = Self.makeClient()
        isSupported = client?.isLimitSupported() ?? false
    }

    private static func makeClient() -> SmartChargeMessages? {
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW) != nil,
              let cls = NSClassFromString("PowerUISmartChargeClient") else { return nil }
        for (name, signature) in expectedSignatures {
            guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
                  let encoding = method_getTypeEncoding(method),
                  String(cString: encoding) == signature else { return nil }
        }
        let instance = (cls as AnyObject).perform(NSSelectorFromString("alloc"))?
            .takeUnretainedValue()
            .perform(NSSelectorFromString("initWithClientName:"), with: "MacBatteryGuard")?
            .takeRetainedValue()
        return instance.map { unsafeBitCast($0, to: SmartChargeMessages.self) }
    }

    /// Runs one request at a time and turns the Objective-C error into a Swift one.
    private func request<T>(
        _ body: (SmartChargeMessages, AutoreleasingUnsafeMutablePointer<NSError?>) -> T
    ) throws -> T {
        guard isSupported, let client else { throw NativeChargeLimitError.unsupported }
        lock.lock()
        defer { lock.unlock() }
        var error: NSError?
        let value = body(client, &error)
        if let error { throw NativeChargeLimitError.rejected(error.localizedDescription) }
        return value
    }

    public func readState() throws -> NativeLimitState {
        let target = try request { $0.limit($1) }
        let state = try request { $0.limitState($1) }
        return NativeLimitState(target: Int(target), isEnforced: state == 1)
    }

    public func availableLimits() -> [Int] {
        let limits = (try? request { $0.availableLimits($1) as? [Int] }) ?? nil
        return limits.flatMap { $0.isEmpty ? nil : $0 } ?? [80, 85, 90, 95, 100]
    }

    /// Success means macOS accepted the value. Another battery app can still overwrite it moments later.
    public func setLimit(_ percent: Int) throws {
        guard Self.supportedRange.contains(percent) else { throw NativeChargeLimitError.outOfRange(percent) }
        guard try request({ $0.setLimit(UInt8(percent), error: $1) }) else {
            throw NativeChargeLimitError.rejected("no reason given")
        }
    }
}

// MARK: - Top Up

/// A temporary charge to a target level (default 100%). Saved with settings so the previous limit survives an app restart.
public struct TopUpSession: Codable, Sendable, Equatable {
    public let restoreLimit: Int
    public var targetPercent: Int
    public var reachedFull: Bool
    public var fullSince: Date?

    public init(
        restoreLimit: Int,
        targetPercent: Int = 100,
        reachedFull: Bool = false,
        fullSince: Date? = nil
    ) {
        self.restoreLimit = restoreLimit
        self.targetPercent = max(55, min(100, targetPercent))
        self.reachedFull = reachedFull
        self.fullSince = fullSince
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        restoreLimit = try box.decode(Int.self, forKey: .restoreLimit)
        targetPercent = max(55, min(100, (try? box.decodeIfPresent(Int.self, forKey: .targetPercent)) ?? 100))
        reachedFull = (try? box.decodeIfPresent(Bool.self, forKey: .reachedFull)) ?? false
        fullSince = try? box.decodeIfPresent(Date.self, forKey: .fullSince)
    }

    public enum Step: Sendable, Equatable {
        case keep(TopUpSession)
        case restore(Int)
        /// The limit was changed elsewhere (System Settings or another app), so leave it alone.
        case superseded
    }

    public func next(
        snapshot: BatterySnapshot,
        limit: NativeLimitState,
        autoCancelHours: Int = 0,
        unplugConfirmed: Bool = true,
        now: Date = Date()
    ) -> Step {
        let effectiveTarget = max(55, min(100, targetPercent))
        guard limit.effectiveLimit == effectiveTarget else { return .superseded }
        var session = self
        let reachedNow = snapshot.percentage >= effectiveTarget || (effectiveTarget >= 100 && snapshot.fullyCharged)
        session.reachedFull = reachedFull || reachedNow
        if session.reachedFull && !snapshot.externalConnected && unplugConfirmed { return .restore(restoreLimit) }
        if session.reachedFull && autoCancelHours > 0 {
            if session.fullSince == nil { session.fullSince = now }
            if let since = session.fullSince, now.timeIntervalSince(since) >= Double(autoCancelHours) * 3600.0 {
                return .restore(restoreLimit)
            }
        }
        return .keep(session)
    }
}

// MARK: - Display State

public enum NativeChargePhase: Sendable, Equatable {
    case onBattery
    case charging
    /// macOS sometimes charges past the limit by itself, to measure the battery.
    case chargingPastLimit
    case full
    case holding
    case drainingToLimit
    case waiting

    public init(snapshot: BatterySnapshot, limit: Int) {
        if !snapshot.externalConnected {
            self = .onBattery
            return
        }
        let direction = snapshot.chargeDirection
        if direction == .intoTheBattery {
            self = snapshot.percentage > limit + 1 ? .chargingPastLimit : .charging
        } else if snapshot.percentage >= 100 || snapshot.fullyCharged {
            self = .full
        } else if snapshot.percentage > limit {
            switch direction {
            case .outOfTheBattery:
                self = .drainingToLimit
            case .intoTheBattery:
                self = .chargingPastLimit
            case .idle, .unknown:
                self = .waiting
            }
        } else if snapshot.percentage == limit {
            self = .holding
        } else {
            self = .waiting
        }
    }
}
