import Darwin
import Foundation

public struct AgentAwakeStatus: Sendable, Equatable {
    /// Raw `CodingAgent` names that are running a prompt.
    public let workingAgents: [String]
    public let isPreventingSleep: Bool
    /// True while closing the lid does not put the Mac to sleep either.
    public let isHoldingLid: Bool

    public init(workingAgents: [String] = [], isPreventingSleep: Bool = false, isHoldingLid: Bool = false) {
        self.workingAgents = workingAgents
        self.isPreventingSleep = isPreventingSleep
        self.isHoldingLid = isHoldingLid
    }
}

public enum ConflictDetector {
    private static let knownConflictNames = [
        "AlDente",
        "BatFi",
        "batt",
        "Battery Toolkit",
        "Battery-Toolkit",
        "Energiza",
        "Energiza Pro",
        "Charge Limiter",
        "Sapphire"
    ]
    /// Found by their app folder only, because their process names are ordinary words.
    private static let knownConflictApps = ["battery"]

    /// Detects other battery-charge-limiting apps or daemons that could conflict on SMC keys.
    public static func detectRunningConflicts(
        in paths: [String] = ProcessInspector.runningExecutablePaths()
    ) -> [String] {
        let targets = knownConflictNames.map { (name: $0, base: $0.lowercased()[...], app: "\($0.lowercased()).app"[...]) }
        var found = Set<String>()
        // The programs of macOS itself are most of the list and never one of these.
        for path in paths where !path.hasPrefix("/System/") && !path.hasPrefix("/usr/libexec/") {
            let parts = path.lowercased().split(separator: "/")
            guard let base = parts.last else { continue }
            if base.hasSuffix("aldente-pro.helper") {
                found.insert("AlDente")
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
        now: Date = Date()
    ) -> AgentAwakeStatus {
        lock.lock()
        defer { lock.unlock() }

        let session = settings.session.flatMap { $0.isExpired(at: now) ? nil : $0 }
        if forceAwake || session != nil || !workingAgents.isEmpty {
            lastActivityTime = now
            ensureCaffeinateRunningLocked()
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

        return AgentAwakeStatus(
            workingAgents: workingAgents,
            isPreventingSleep: caffeinateProcess?.isRunning == true,
            isHoldingLid: lidProcess?.isRunning == true
        )
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        stopCaffeinateLocked()
        stopLidHoldLocked()
    }

    private func ensureCaffeinateRunningLocked() {
        if let proc = caffeinateProcess, proc.isRunning {
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        // -i (prevent idle system sleep), -m (prevent disk sleep), -s (prevent system sleep on AC).
        // Deliberately omits -d so the screen can still turn off black.
        // -w ends caffeinate with this app, even after a crash.
        proc.arguments = ["-ims", "-w", "\(getpid())"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            caffeinateProcess = proc
        } catch {
            caffeinateProcess = nil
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
