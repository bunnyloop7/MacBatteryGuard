import Darwin
import Foundation

public enum AppThrottleEligibility {
    public static let excludedBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.loginwindow",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.windowmanager",
        "com.apple.spotlight"
    ]

    public static let excludedPathPrefixes: [String] = [
        "/System/Library/",
        "/Library/Apple/",
        "/usr/"
    ]

    public static func isAgentOrBackgroundOnly(infoDictionary: [String: Any]?) -> Bool {
        guard let dict = infoDictionary else { return false }
        for key in ["LSUIElement", "LSBackgroundOnly"] {
            if let flag = dict[key] as? Bool, flag { return true }
            if let num = dict[key] as? NSNumber, num.boolValue { return true }
            if let str = dict[key] as? String {
                let lowered = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if lowered == "1" || lowered == "true" || lowered == "yes" { return true }
            }
        }
        return false
    }

    public static func isEligible(
        bundleID: String?,
        bundlePath: String?,
        isRegularApp: Bool,
        isAgentOrBackgroundOnly: Bool = false,
        ownBundleID: String? = nil
    ) -> Bool {
        guard isRegularApp, !isAgentOrBackgroundOnly, let rawID = bundleID else { return false }
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !id.isEmpty else { return false }
        if let own = ownBundleID?.lowercased(), id == own { return false }
        if excludedBundleIDs.contains(id) { return false }
        if let path = bundlePath, excludedPathPrefixes.contains(where: { path.hasPrefix($0) }) {
            return false
        }
        return true
    }
}

public struct ProcessIdentity: Codable, Sendable, Hashable {
    public let pid: pid_t
    public let startSec: UInt64
    public let startUsec: UInt64

    public init(pid: pid_t, startSec: UInt64, startUsec: UInt64) {
        self.pid = pid
        self.startSec = startSec
        self.startUsec = startUsec
    }
}

public struct ProcessRecord: Sendable, Equatable {
    public let identity: ProcessIdentity
    public let ppid: pid_t
    public let uid: uid_t
    public let coalitionID: UInt64?

    public init(identity: ProcessIdentity, ppid: pid_t, uid: uid_t, coalitionID: UInt64?) {
        self.identity = identity
        self.ppid = ppid
        self.uid = uid
        self.coalitionID = coalitionID
    }
}

public struct ThrottleLedgerEntry: Codable, Sendable, Equatable {
    public let identity: ProcessIdentity
    public let bundleID: String
    public let coalitionID: UInt64?

    public init(identity: ProcessIdentity, bundleID: String, coalitionID: UInt64?) {
        self.identity = identity
        self.bundleID = bundleID
        self.coalitionID = coalitionID
    }
}

public struct RunningAppSnapshot: Sendable, Equatable {
    public let pid: pid_t
    public let bundleID: String
    public let bundlePath: String?
    public let isRegularApp: Bool
    public let isAgentOrBackgroundOnly: Bool
    public let isActive: Bool
    public let isTerminating: Bool

    public init(
        pid: pid_t,
        bundleID: String,
        bundlePath: String?,
        isRegularApp: Bool,
        isAgentOrBackgroundOnly: Bool = false,
        isActive: Bool,
        isTerminating: Bool = false
    ) {
        self.pid = pid
        self.bundleID = bundleID
        self.bundlePath = bundlePath
        self.isRegularApp = isRegularApp
        self.isAgentOrBackgroundOnly = isAgentOrBackgroundOnly
        self.isActive = isActive
        self.isTerminating = isTerminating
    }
}

public struct ThrottlePlan: Sendable, Equatable {
    public let demote: [ThrottleLedgerEntry]
    public let restore: [ThrottleLedgerEntry]
    public let forget: [ThrottleLedgerEntry]

    public init(
        demote: [ThrottleLedgerEntry] = [],
        restore: [ThrottleLedgerEntry] = [],
        forget: [ThrottleLedgerEntry] = []
    ) {
        self.demote = demote
        self.restore = restore
        self.forget = forget
    }
}

public enum AppThrottlePolicy {
    public static let deactivationGraceSeconds: TimeInterval = 5.0

    public static func plan(
        enabled: Bool,
        isOnBattery: Bool,
        throttledBundleIDs: [String],
        runningApps: [RunningAppSnapshot],
        processes: [ProcessRecord],
        audioActivePIDs: Set<pid_t>,
        ledger: [ThrottleLedgerEntry],
        deactivatedAt: [String: Date] = [:],
        quittingBundleIDs: Set<String> = [],
        ownBundleID: String? = nil,
        ownPID: pid_t? = nil,
        now: Date = Date()
    ) -> ThrottlePlan {
        let byPID = Dictionary(processes.map { ($0.identity.pid, $0) }, uniquingKeysWith: { first, _ in first })
        if let ownPID, byPID[ownPID] == nil {
            return ThrottlePlan()
        }
        let liveIdentities = Set(processes.map(\.identity))

        var childrenByPPID: [pid_t: [ProcessRecord]] = [:]
        var recordsByCoalition: [UInt64: [ProcessRecord]] = [:]
        for proc in processes {
            childrenByPPID[proc.ppid, default: []].append(proc)
            if let cid = proc.coalitionID, cid != 0 {
                recordsByCoalition[cid, default: []].append(proc)
            }
        }

        func collectDescendants(rootPID: pid_t, uid: uid_t?) -> [ProcessRecord] {
            var result: [ProcessRecord] = []
            var visited = Set<pid_t>()
            var queue: [pid_t] = [rootPID]
            while !queue.isEmpty {
                let current = queue.removeFirst()
                guard visited.insert(current).inserted else { continue }
                if let rec = byPID[current], uid == nil || rec.uid == uid {
                    result.append(rec)
                }
                for child in childrenByPPID[current] ?? [] where uid == nil || child.uid == uid {
                    queue.append(child.identity.pid)
                }
            }
            return result
        }

        let targetIDs = Set(throttledBundleIDs.map { $0.lowercased() })
        let quittingLower = Set(quittingBundleIDs.map { $0.lowercased() })
        let ownUID = ownPID.flatMap { byPID[$0]?.uid }

        var desired: [ProcessIdentity: ThrottleLedgerEntry] = [:]

        if enabled && isOnBattery && !targetIDs.isEmpty {
            var protectedCoalitions = Set<UInt64>()
            var nonTargetRegularCoalitions = Set<UInt64>()
            if let ownPID, let ownCid = byPID[ownPID]?.coalitionID, ownCid != 0 {
                protectedCoalitions.insert(ownCid)
            }
            for audioPID in audioActivePIDs {
                if let cid = byPID[audioPID]?.coalitionID, cid != 0 {
                    protectedCoalitions.insert(cid)
                }
            }
            for app in runningApps {
                let lowered = app.bundleID.lowercased()
                let withinGrace = deactivatedAt[lowered].map { now.timeIntervalSince($0) < deactivationGraceSeconds } ?? false
                let isQuitting = app.isTerminating || quittingLower.contains(lowered)
                if let cid = byPID[app.pid]?.coalitionID, cid != 0 {
                    if app.isActive || withinGrace || isQuitting {
                        protectedCoalitions.insert(cid)
                    }
                    if app.isRegularApp && !targetIDs.contains(lowered) {
                        nonTargetRegularCoalitions.insert(cid)
                    }
                }
            }

            for app in runningApps {
                let lowered = app.bundleID.lowercased()
                guard targetIDs.contains(lowered) else { continue }
                guard AppThrottleEligibility.isEligible(
                    bundleID: app.bundleID,
                    bundlePath: app.bundlePath,
                    isRegularApp: app.isRegularApp,
                    isAgentOrBackgroundOnly: app.isAgentOrBackgroundOnly,
                    ownBundleID: ownBundleID
                ) else { continue }
                guard !app.isActive, !app.isTerminating, !quittingLower.contains(lowered) else { continue }
                if let deact = deactivatedAt[lowered], now.timeIntervalSince(deact) < deactivationGraceSeconds {
                    continue
                }
                guard let rootProc = byPID[app.pid] else { continue }

                let members: [ProcessRecord]
                let narrowedToDescendants: Bool
                if let cid = rootProc.coalitionID, cid != 0 {
                    if protectedCoalitions.contains(cid) { continue }
                    if nonTargetRegularCoalitions.contains(cid) {
                        narrowedToDescendants = true
                        members = collectDescendants(rootPID: app.pid, uid: rootProc.uid)
                    } else {
                        narrowedToDescendants = false
                        var memberMap: [ProcessIdentity: ProcessRecord] = [:]
                        for proc in recordsByCoalition[cid] ?? [] where proc.uid == rootProc.uid {
                            memberMap[proc.identity] = proc
                        }
                        for proc in collectDescendants(rootPID: app.pid, uid: rootProc.uid) {
                            memberMap[proc.identity] = proc
                        }
                        members = Array(memberMap.values)
                    }
                } else {
                    narrowedToDescendants = true
                    members = collectDescendants(rootPID: app.pid, uid: rootProc.uid)
                }

                if members.contains(where: { audioActivePIDs.contains($0.identity.pid) || $0.identity.pid == ownPID }) {
                    continue
                }

                for proc in members {
                    desired[proc.identity] = ThrottleLedgerEntry(
                        identity: proc.identity,
                        bundleID: app.bundleID,
                        coalitionID: narrowedToDescendants ? nil : proc.coalitionID
                    )
                }
            }
        }

        let ledgerIdentities = Set(ledger.map(\.identity))
        var restoreMap: [ProcessIdentity: ThrottleLedgerEntry] = [:]
        var forget: [ThrottleLedgerEntry] = []
        var releasedEntries: [ThrottleLedgerEntry] = []

        for entry in ledger {
            if !liveIdentities.contains(entry.identity) {
                forget.append(entry)
                releasedEntries.append(entry)
            } else if desired[entry.identity] == nil {
                restoreMap[entry.identity] = entry
                releasedEntries.append(entry)
            }
        }

        for released in releasedEntries {
            if let cid = released.coalitionID, cid != 0 {
                for proc in recordsByCoalition[cid] ?? [] {
                    guard proc.identity.pid != ownPID,
                          ownUID == nil || proc.uid == ownUID,
                          desired[proc.identity] == nil else { continue }
                    if restoreMap[proc.identity] == nil {
                        restoreMap[proc.identity] = ThrottleLedgerEntry(
                            identity: proc.identity,
                            bundleID: released.bundleID,
                            coalitionID: proc.coalitionID
                        )
                    }
                }
            }
            if liveIdentities.contains(released.identity) {
                for proc in collectDescendants(rootPID: released.identity.pid, uid: ownUID) {
                    guard proc.identity.pid != ownPID, desired[proc.identity] == nil else { continue }
                    if restoreMap[proc.identity] == nil {
                        restoreMap[proc.identity] = ThrottleLedgerEntry(
                            identity: proc.identity,
                            bundleID: released.bundleID,
                            coalitionID: proc.coalitionID
                        )
                    }
                }
            }
        }

        let demote = desired.values
            .filter { !ledgerIdentities.contains($0.identity) }
            .sorted { ($0.bundleID, $0.identity.pid) < ($1.bundleID, $1.identity.pid) }

        return ThrottlePlan(
            demote: demote,
            restore: restoreMap.values.sorted { ($0.bundleID, $0.identity.pid) < ($1.bundleID, $1.identity.pid) },
            forget: forget.sorted { ($0.bundleID, $0.identity.pid) < ($1.bundleID, $1.identity.pid) }
        )
    }
}

public final class ThrottleLedgerStore: Sendable {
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
                .appendingPathComponent("throttle-ledger.json")
        }
    }

    public func load() -> [ThrottleLedgerEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([ThrottleLedgerEntry].self, from: data)) ?? []
    }

    public func save(_ entries: [ThrottleLedgerEntry]) throws {
        if entries.isEmpty {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(entries)
        try data.write(to: fileURL, options: .atomic)
    }
}
