import Darwin
import Foundation

public struct AgentAwakeStatus: Sendable, Equatable {
    /// Raw `CodingAgent` names that are running a prompt.
    public let workingAgents: [String]
    public let isPreventingSleep: Bool
    /// True while closing the lid does not put the Mac to sleep either.
    public let isHoldingLid: Bool
    /// True while display dimming/sleep is also prevented (`caffeinate -d`).
    public let isKeepingDisplayAwake: Bool

    public init(
        workingAgents: [String] = [],
        isPreventingSleep: Bool = false,
        isHoldingLid: Bool = false,
        isKeepingDisplayAwake: Bool = false
    ) {
        self.workingAgents = workingAgents
        self.isPreventingSleep = isPreventingSleep
        self.isHoldingLid = isHoldingLid
        self.isKeepingDisplayAwake = isKeepingDisplayAwake
    }
}

public enum ContentionScope: String, Codable, Sendable, Equatable {
    case chargeLimit
    case ledAndDischargeOnly
}

public struct ConflictToolFootprint: Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let paths: [String]
    public let appBundlePaths: [String]
    public let defaultScope: ContentionScope
    public let macOS27Scope: ContentionScope
    public let removalCommand: String

    public init(
        id: String,
        displayName: String,
        paths: [String],
        appBundlePaths: [String],
        defaultScope: ContentionScope,
        macOS27Scope: ContentionScope,
        removalCommand: String
    ) {
        self.id = id
        self.displayName = displayName
        self.paths = paths
        self.appBundlePaths = appBundlePaths
        self.defaultScope = defaultScope
        self.macOS27Scope = macOS27Scope
        self.removalCommand = removalCommand
    }
}

public struct InstalledConflict: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let detectedPaths: [String]
    public let scope: ContentionScope
    public let removalCommand: String
    public let isRunning: Bool

    public init(
        id: String,
        displayName: String,
        detectedPaths: [String],
        scope: ContentionScope,
        removalCommand: String,
        isRunning: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.detectedPaths = detectedPaths
        self.scope = scope
        self.removalCommand = removalCommand
        self.isRunning = isRunning
    }
}

public enum ConflictDetector {
    private static let knownConflictNames = [
        "AlDente",
        "OpenDente",
        "BatFi",
        "batt",
        "bclm",
        "Battery Toolkit",
        "Battery-Toolkit",
        "Energiza",
        "Energiza Pro",
        "Charge Limiter",
        "Sapphire"
    ]
    /// Found by their app folder only, because their process names are ordinary words.
    private static let knownConflictApps = ["battery"]

    public static let knownFootprints: [ConflictToolFootprint] = [
        ConflictToolFootprint(
            id: "aldente",
            displayName: "AlDente",
            paths: [
                "/Library/LaunchDaemons/com.apphousekitchen.aldente-pro.helper.plist",
                "/Library/PrivilegedHelperTools/com.apphousekitchen.aldente-pro.helper",
                "/Library/LaunchDaemons/com.davidwernhart.Helper.plist",
                "/Library/PrivilegedHelperTools/com.davidwernhart.Helper"
            ],
            appBundlePaths: ["/Applications/AlDente.app", "~/Applications/AlDente.app"],
            defaultScope: .chargeLimit,
            macOS27Scope: .chargeLimit,
            removalCommand: "sudo launchctl bootout system/com.apphousekitchen.aldente-pro.helper; sudo launchctl bootout system/com.davidwernhart.Helper; sudo rm -f /Library/LaunchDaemons/com.apphousekitchen.aldente-pro.helper.plist /Library/PrivilegedHelperTools/com.apphousekitchen.aldente-pro.helper /Library/LaunchDaemons/com.davidwernhart.Helper.plist /Library/PrivilegedHelperTools/com.davidwernhart.Helper"
        ),
        ConflictToolFootprint(
            id: "opendente",
            displayName: "OpenDente",
            paths: [
                "/Library/LaunchDaemons/com.opendente.helper.plist",
                "/Library/PrivilegedHelperTools/com.opendente.helper"
            ],
            appBundlePaths: ["/Applications/OpenDente.app", "~/Applications/OpenDente.app"],
            defaultScope: .chargeLimit,
            macOS27Scope: .chargeLimit,
            removalCommand: "sudo launchctl bootout system/com.opendente.helper; sudo rm -f /Library/LaunchDaemons/com.opendente.helper.plist /Library/PrivilegedHelperTools/com.opendente.helper"
        ),
        ConflictToolFootprint(
            id: "batfi",
            displayName: "BatFi",
            paths: [
                "/Library/LaunchDaemons/software.micropixels.BatFi.Helper.plist",
                "/Library/PrivilegedHelperTools/software.micropixels.BatFi.Helper"
            ],
            appBundlePaths: ["/Applications/BatFi.app", "~/Applications/BatFi.app"],
            defaultScope: .chargeLimit,
            macOS27Scope: .chargeLimit,
            removalCommand: "sudo launchctl bootout system/software.micropixels.BatFi.Helper; sudo rm -f /Library/LaunchDaemons/software.micropixels.BatFi.Helper.plist /Library/PrivilegedHelperTools/software.micropixels.BatFi.Helper"
        ),
        ConflictToolFootprint(
            id: "batt",
            displayName: "batt",
            paths: [
                "/Library/LaunchDaemons/cc.chlc.batt.plist",
                "/opt/homebrew/bin/batt",
                "/usr/local/bin/batt"
            ],
            appBundlePaths: ["/Applications/batt.app"],
            defaultScope: .chargeLimit,
            macOS27Scope: .ledAndDischargeOnly,
            removalCommand: "sudo batt uninstall || (sudo launchctl bootout system/cc.chlc.batt && brew uninstall batt)"
        ),
        ConflictToolFootprint(
            id: "battery-toolkit",
            displayName: "Battery Toolkit",
            paths: [
                "/Library/LaunchDaemons/com.mhaeuser.batterytoolkitd.plist",
                "/Library/PrivilegedHelperTools/com.mhaeuser.batterytoolkitd"
            ],
            appBundlePaths: ["/Applications/Battery Toolkit.app", "~/Applications/Battery Toolkit.app"],
            defaultScope: .chargeLimit,
            macOS27Scope: .ledAndDischargeOnly,
            removalCommand: "sudo launchctl bootout system/com.mhaeuser.batterytoolkitd; sudo rm -f /Library/LaunchDaemons/com.mhaeuser.batterytoolkitd.plist /Library/PrivilegedHelperTools/com.mhaeuser.batterytoolkitd"
        ),
        ConflictToolFootprint(
            id: "energiza",
            displayName: "Energiza",
            paths: [
                "/Library/LaunchDaemons/com.appgineers.energiza.helper.plist",
                "/Library/PrivilegedHelperTools/com.appgineers.energiza.helper",
                "/Library/LaunchDaemons/com.appgineers.energiza-pro.helper.plist",
                "/Library/PrivilegedHelperTools/com.appgineers.energiza-pro.helper"
            ],
            appBundlePaths: [
                "/Applications/Energiza.app",
                "/Applications/Energiza Pro.app",
                "~/Applications/Energiza.app",
                "~/Applications/Energiza Pro.app"
            ],
            defaultScope: .chargeLimit,
            macOS27Scope: .chargeLimit,
            removalCommand: "sudo launchctl bootout system/com.appgineers.energiza.helper; sudo launchctl bootout system/com.appgineers.energiza-pro.helper; sudo rm -f /Library/LaunchDaemons/com.appgineers.energiza*.plist /Library/PrivilegedHelperTools/com.appgineers.energiza*"
        ),
        ConflictToolFootprint(
            id: "battery-cli",
            displayName: "battery",
            paths: [
                "~/Library/LaunchAgents/battery.plist",
                "/usr/local/bin/battery",
                "/opt/homebrew/bin/battery"
            ],
            appBundlePaths: ["/Applications/battery.app", "~/Applications/battery.app"],
            defaultScope: .chargeLimit,
            macOS27Scope: .ledAndDischargeOnly,
            removalCommand: "battery maintain stop; launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/battery.plist; rm -f ~/Library/LaunchAgents/battery.plist"
        ),
        ConflictToolFootprint(
            id: "bclm",
            displayName: "bclm",
            paths: [
                "/opt/homebrew/bin/bclm",
                "/usr/local/bin/bclm"
            ],
            appBundlePaths: [],
            defaultScope: .chargeLimit,
            macOS27Scope: .ledAndDischargeOnly,
            removalCommand: "sudo bclm unpersist; brew uninstall bclm"
        )
    ]

    /// Detects other battery-charge-limiting apps or daemons that could conflict on SMC keys.
    public static func detectRunningConflicts(
        in paths: [String] = ProcessInspector.runningExecutablePaths()
    ) -> [String] {
        let targets = knownConflictNames.map { (name: $0, base: $0.lowercased()[...], app: "\($0.lowercased()).app"[...]) }
        var found = Set<String>()
        for path in paths where !path.hasPrefix("/System/") && !path.hasPrefix("/usr/libexec/") {
            let parts = path.lowercased().split(separator: "/")
            guard let base = parts.last else { continue }
            if base.hasSuffix("aldente-pro.helper") || base == "com.davidwernhart.helper" {
                found.insert("AlDente")
                continue
            }
            if base == "com.opendente.helper" {
                found.insert("OpenDente")
                continue
            }
            if base.hasPrefix("com.appgineers.energiza") && base.hasSuffix("helper") {
                found.insert("Energiza")
                continue
            }
            for target in targets where base == target.base || parts.contains(target.app) {
                found.insert(target.name)
            }
            for name in knownConflictApps where parts.contains("\(name).app") {
                found.insert(name)
            }
        }
        return found.sorted()
    }

    public static func detectInstalledFootprints(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        runningConflicts: [String] = [],
        usesMacOS27Limit: Bool = false,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        bundleExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [InstalledConflict] {
        let runningLower = Set(runningConflicts.map { $0.lowercased() })
        let homePath = home.path
        func expand(_ raw: String) -> String {
            raw.hasPrefix("~/") ? homePath + String(raw.dropFirst()) : raw
        }

        var results: [InstalledConflict] = []
        for tool in knownFootprints {
            var hits: [String] = []
            for p in tool.paths {
                let resolved = expand(p)
                if fileExists(resolved) { hits.append(resolved) }
            }
            for b in tool.appBundlePaths {
                let resolved = expand(b)
                if bundleExists(resolved) { hits.append(resolved) }
            }
            guard !hits.isEmpty else { continue }
            let nameLower = tool.displayName.lowercased()
            let isRunning = runningLower.contains(nameLower)
                || (tool.id == "energiza" && runningLower.contains("energiza pro"))
                || (tool.id == "battery-toolkit" && runningLower.contains("battery-toolkit"))
            results.append(InstalledConflict(
                id: tool.id,
                displayName: tool.displayName,
                detectedPaths: hits,
                scope: usesMacOS27Limit ? tool.macOS27Scope : tool.defaultScope,
                removalCommand: tool.removalCommand,
                isRunning: isRunning
            ))
        }
        return results
    }
}

public struct RunningProcess: Sendable, Equatable {
    public let pid: pid_t
    public let path: String

    public init(pid: pid_t, path: String) {
        self.pid = pid
        self.path = path
    }
}

public enum ProcessInspector {
    /// Returns every running process and its executable path via Darwin libproc.
    public static func runningProcesses() -> [RunningProcess] {
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return [] }
        let capacity = Int(estimatedCount) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        // Returns the number of PIDs, not bytes.
        let returnedCount = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        guard returnedCount > 0 else { return [] }
        let actualCount = min(Int(returnedCount), capacity)

        var processes: [RunningProcess] = []
        processes.reserveCapacity(actualCount)
        var pathBuffer = [CChar](repeating: 0, count: 4096)

        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 0 else { continue }
            let len = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            if len > 0 {
                let bytes = pathBuffer.prefix(Int(len)).map { UInt8(bitPattern: $0) }
                if let path = String(bytes: bytes, encoding: .utf8) {
                    processes.append(RunningProcess(pid: pid, path: path))
                }
            }
        }
        return processes
    }

    public static func runningExecutablePaths() -> [String] {
        runningProcesses().map(\.path)
    }

    /// When a process of the same user started.
    @Sendable public static func startTime(of pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
    }
}

/// Keeps the Mac's CPU and network awake (`caffeinate -ims`, allowing the display to turn off black)
/// while a coding agent works or the user asked for it, and with the lid closed when asked for that too.
public final class AgentAwakeGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var caffeinateProcess: Process?
    private var caffeinateKeepsDisplay = false
    private var lidProcess: Process?
    /// Keeps macOS from slowing down this app's timer, which ends the session and watches the battery.
    private var activity: NSObjectProtocol?
    private var lastActivityTime: Date?

    public init() {}

    deinit {
        stop()
    }

    /// `workingAgents` must already be empty when sleep prevention is blocked.
    @discardableResult
    public func tick(
        settings: AgentAwakeSettings,
        workingAgents: [String],
        forceAwake: Bool = false,
        holdLid: Bool = false,
        keepDisplayAwake: Bool = false,
        allowClosedLidDisplay: Bool = false,
        isLidClosedWithoutExternalDisplay: Bool = false,
        now: Date = Date()
    ) -> AgentAwakeStatus {
        lock.lock()
        defer { lock.unlock() }

        let session = settings.session.flatMap { $0.isExpired(at: now) ? nil : $0 }
        let permitsClosedLidDisplay = allowClosedLidDisplay || (session?.allowsClosedLidDisplay == true)
        let wantsDisplay = (keepDisplayAwake || session?.keepsDisplayAwake == true)
            && (!isLidClosedWithoutExternalDisplay || permitsClosedLidDisplay)
        if forceAwake || session != nil || !workingAgents.isEmpty {
            lastActivityTime = now
            ensureCaffeinateRunningLocked(keepDisplay: wantsDisplay)
        } else if let last = lastActivityTime {
            if now.timeIntervalSince(last) >= Double(max(0, settings.graceSeconds)) {
                stopCaffeinateLocked()
                lastActivityTime = nil
            }
        } else {
            stopCaffeinateLocked()
        }

        if session?.includesLid == true || holdLid {
            if lidProcess?.isRunning != true { lidProcess = LidSleepHold.startHolder() }
        } else {
            stopLidHoldLocked()
        }

        let running = caffeinateProcess?.isRunning == true
        return AgentAwakeStatus(
            workingAgents: workingAgents,
            isPreventingSleep: running,
            isHoldingLid: lidProcess?.isRunning == true,
            isKeepingDisplayAwake: running && caffeinateKeepsDisplay
        )
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        stopCaffeinateLocked()
        stopLidHoldLocked()
    }

    private func ensureCaffeinateRunningLocked(keepDisplay: Bool) {
        if let proc = caffeinateProcess, proc.isRunning {
            if caffeinateKeepsDisplay == keepDisplay {
                return
            }
            proc.terminate()
            proc.waitUntilExit()
            caffeinateProcess = nil
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        // -i (prevent idle system sleep), -m (prevent disk sleep), -s (prevent system sleep on AC).
        // Includes -d only when explicitly requested and not running with lid closed without an external display.
        // -w ends caffeinate with this app, even after a crash.
        proc.arguments = [keepDisplay ? "-dims" : "-ims", "-w", "\(getpid())"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            caffeinateProcess = proc
            caffeinateKeepsDisplay = keepDisplay
        } catch {
            caffeinateProcess = nil
            caffeinateKeepsDisplay = false
        }
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Preventing sleep"
            )
        }
    }

    private func stopCaffeinateLocked() {
        if let proc = caffeinateProcess {
            if proc.isRunning {
                proc.terminate()
                proc.waitUntilExit()
            }
            caffeinateProcess = nil
        }
        caffeinateKeepsDisplay = false
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    private func stopLidHoldLocked() {
        guard let proc = lidProcess else { return }
        if proc.isRunning {
            proc.terminate()
            proc.waitUntilExit()
        }
        lidProcess = nil
        // Covers a holder that was killed before it could clean up.
        LidSleepHold.setLidSleepDisabled(false)
    }
}
