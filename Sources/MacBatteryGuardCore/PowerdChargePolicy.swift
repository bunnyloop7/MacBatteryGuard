import Darwin
import Foundation
import notify

public enum PowerdLimitReading: Sendable, Equatable {
    case enforced(Int)
    case noneActive
    case unknown

    public var limit: Int? {
        if case .enforced(let value) = self { return value }
        return nil
    }
}

public enum PowerdChargePolicy {
    public static let defaultPlistPath = "/Library/Preferences/com.apple.powerd.charging.plist"
    public static let fullChargeOverrideNotification = "com.apple.system.powersources.chargingtofulloverride"

    private final class PmsetCache: @unchecked Sendable {
        static let shared = PmsetCache()
        private let lock = NSLock()
        private var cached: (bootUUID: String?, plistMtime: TimeInterval?, checkedAt: Date, reading: PowerdLimitReading)?
        private let minTTL: TimeInterval = 30

        func get(
            bootUUID: String?,
            plistMtime: TimeInterval?,
            now: Date = Date(),
            fetch: () -> PowerdLimitReading
        ) -> PowerdLimitReading {
            lock.lock()
            if let entry = cached,
               entry.bootUUID == bootUUID,
               entry.plistMtime == plistMtime,
               now.timeIntervalSince(entry.checkedAt) < minTTL {
                lock.unlock()
                return entry.reading
            }
            lock.unlock()

            let fresh = fetch()
            lock.lock()
            cached = (bootUUID: bootUUID, plistMtime: plistMtime, checkedAt: now, reading: fresh)
            lock.unlock()
            return fresh
        }

        func invalidate() {
            lock.lock()
            cached = nil
            lock.unlock()
        }
    }

    public static func currentBootSessionUUID() -> String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1, size <= 256 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else {
            return nil
        }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let uuid = String(bytes: bytes, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return uuid?.isEmpty == true ? nil : uuid
    }

    public static func isFullChargeOverrideActive() -> Bool {
        var token: Int32 = 0
        guard notify_register_check(fullChargeOverrideNotification, &token) == NOTIFY_STATUS_OK else {
            return false
        }
        defer { notify_cancel(token) }
        var state: UInt64 = 0
        guard notify_get_state(token, &state) == NOTIFY_STATUS_OK else {
            return false
        }
        return state != 0
    }

    public static func invalidateCache() {
        PmsetCache.shared.invalidate()
    }

    public static func enforcedLimit(plistPath: String = defaultPlistPath) -> Int? {
        readEnforcedLimit(plistPath: plistPath, allowPmsetFallback: plistPath == defaultPlistPath).limit
    }

    public static func readEnforcedLimit(
        plistPath: String = defaultPlistPath,
        allowPmsetFallback: Bool = true
    ) -> PowerdLimitReading {
        let bootUUID = currentBootSessionUUID()
        var plistMtime: TimeInterval?
        if let attrs = try? FileManager.default.attributesOfItem(atPath: plistPath),
           let mod = attrs[.modificationDate] as? Date {
            plistMtime = mod.timeIntervalSince1970
        }

        if let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)) {
            let plistReading = readPlist(plistData: data, currentBootSessionUUID: bootUUID)
            if plistReading != .unknown {
                return plistReading
            }
        }

        guard allowPmsetFallback else { return .unknown }
        return PmsetCache.shared.get(bootUUID: bootUUID, plistMtime: plistMtime) {
            livePmsetReading()
        }
    }

    public static func livePmsetReading() -> PowerdLimitReading {
        guard let output = runPmsetBattLimit() else { return .unknown }
        return parsePmsetBattLimit(output)
    }

    private static func runPmsetBattLimit() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "battlimit"]
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public static func parsePmsetBattLimit(_ output: String) -> PowerdLimitReading {
        guard output.utf8.count <= 64 * 1024 else { return .unknown }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "No battery level limits set" {
            return .noneActive
        }
        guard trimmed.hasPrefix("Battery level limits:") else { return .unknown }
        let body = trimmed.dropFirst("Battery level limits:".count).trimmingCharacters(in: .whitespacesAndNewlines)
        guard body.hasPrefix("("), body.hasSuffix(")") else { return .unknown }
        let inner = String(body.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        if inner.isEmpty { return .noneActive }

        var limits: [Int] = []
        var sawRow = false
        var cursor = inner.startIndex
        while let open = inner[cursor...].firstIndex(of: "{") {
            guard let close = inner[open...].firstIndex(of: "}") else { return .unknown }
            sawRow = true
            let block = String(inner[inner.index(after: open)..<close])
            var fields: [String: String] = [:]
            for part in block.split(separator: ";") {
                let line = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty { continue }
                guard let eq = line.firstIndex(of: "=") else { return .unknown }
                let key = line[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
                var val = line[line.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if val.hasPrefix("\""), val.hasSuffix("\""), val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                }
                guard !key.isEmpty, !val.isEmpty, fields[key] == nil else { return .unknown }
                fields[key] = val
            }
            guard let termStr = fields["Terminated"], let terminated = Int(termStr), (0...1).contains(terminated),
                  let socStr = fields["chargeSocLimitSoc"], let soc = Int(socStr), (1...100).contains(soc),
                  let reason = fields["chargeSocLimitReason"], !reason.isEmpty else {
                return .unknown
            }
            if reason == "manualChargeLimit" && terminated == 0 {
                limits.append(soc)
            }
            cursor = inner.index(after: close)
        }
        guard sawRow else { return .unknown }
        return limits.min().map(PowerdLimitReading.enforced) ?? .noneActive
    }

    public static func enforcedLimit(plistData: Data, currentBootSessionUUID: String? = nil) -> Int? {
        readPlist(plistData: plistData, currentBootSessionUUID: currentBootSessionUUID).limit
    }

    public static func readPlist(plistData: Data, currentBootSessionUUID: String? = nil) -> PowerdLimitReading {
        guard let raw = try? PropertyListSerialization.propertyList(
            from: plistData, options: [], format: nil
        ) as? [String: Any] else {
            return .unknown
        }

        if let storedBoot = raw["bootSessionUUID"] {
            guard let storedBootStr = storedBoot as? String, !storedBootStr.isEmpty else {
                return .unknown
            }
            if let expectedBoot = currentBootSessionUUID, storedBootStr != expectedBoot {
                return .unknown
            }
        }

        if let policiesData = raw["policies"] as? Data {
            return extractLimitReading(fromArchiveData: policiesData)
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
            return limits.min().map(PowerdLimitReading.enforced) ?? .noneActive
        }
        if let objects = raw["$objects"] as? [Any] {
            return extractLimit(fromObjects: objects).map(PowerdLimitReading.enforced) ?? .noneActive
        }
        if let limit = socLimit(in: raw) {
            return .enforced(limit)
        }
        return raw["soclimit"] != nil ? .noneActive : .unknown
    }

    private static func extractLimitReading(fromArchiveData data: Data) -> PowerdLimitReading {
        guard let archived = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ) as? [String: Any] else {
            return .unknown
        }
        if let objects = archived["$objects"] as? [Any] {
            return extractLimit(fromObjects: objects).map(PowerdLimitReading.enforced) ?? .noneActive
        }
        if let limit = socLimit(in: archived) {
            return .enforced(limit)
        }
        return archived["soclimit"] != nil ? .noneActive : .unknown
    }

    private static func extractLimit(fromArchiveData data: Data) -> Int? {
        extractLimitReading(fromArchiveData: data).limit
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
