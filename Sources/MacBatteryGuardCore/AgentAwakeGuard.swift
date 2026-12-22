import Darwin
import Foundation

public struct AgentAwakeStatus: Codable, Sendable, Equatable {
    public let enabled: Bool
    public let manualKeepAwake: Bool
    public let activeProcesses: [String]
    public let isPreventingSleep: Bool
    public let caffeinatePID: Int32?

    public init(
        enabled: Bool = true,
        manualKeepAwake: Bool = false,
        activeProcesses: [String] = [],
        isPreventingSleep: Bool = false,
        caffeinatePID: Int32? = nil
    ) {
        self.enabled = enabled
        self.manualKeepAwake = manualKeepAwake
        self.activeProcesses = activeProcesses
        self.isPreventingSleep = isPreventingSleep
        self.caffeinatePID = caffeinatePID
    }
}

public enum ConflictDetector {
    private static let knownConflictNames = [
        "AlDente",
        "BatFi",
        "batt",
        "Battery-Toolkit"
    ]

    /// Detects other battery-charge-limiting apps or daemons that could conflict on SMC keys.
    public static func detectRunningConflicts(
        in paths: [String] = ProcessInspector.runningExecutablePaths()
    ) -> [String] {
        let targets = knownConflictNames.map { (name: $0, base: $0.lowercased()[...], app: "\($0.lowercased()).app"[...]) }
        var found = Set<String>()
        for path in paths {
            let parts = path.lowercased().split(separator: "/")
            guard let base = parts.last else { continue }
            if base.hasSuffix("aldente-pro.helper") {
                found.insert("AlDente")
                continue
            }
            for target in targets where base == target.base || parts.contains(target.app) {
                found.insert(target.name)
            }
        }
        return found.sorted()
    }
}

public enum ProcessInspector {
    /// Returns executable paths of all running processes via Darwin libproc.
    public static func runningExecutablePaths() -> [String] {
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return [] }
        let capacity = Int(estimatedCount) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        // Returns the number of PIDs, not bytes.
        let returnedCount = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        guard returnedCount > 0 else { return [] }
        let actualCount = min(Int(returnedCount), capacity)

        var paths: [String] = []
        paths.reserveCapacity(actualCount)
        var pathBuffer = [CChar](repeating: 0, count: 4096)

        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 0 else { continue }
            let len = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            if len > 0 {
                let bytes = pathBuffer.prefix(Int(len)).map { UInt8(bitPattern: $0) }
                if let path = String(bytes: bytes, encoding: .utf8) {
                    paths.append(path)
                }
            }
        }
        return paths
    }

    /// Finds currently running CLI processes matching `watchedNames`,
    /// intentionally excluding GUI `.app` bundles under `/Applications/` so idle GUIs do not prevent sleep.
    public static func activeCLIProcesses(
        matching watchedNames: [String],
        in paths: [String]? = nil
    ) -> [String] {
        guard !watchedNames.isEmpty else { return [] }
        let normalizedTargets = Set(watchedNames.map { $0.lowercased() })
        var active = Set<String>()

        for path in paths ?? runningExecutablePaths() {
            let base = path.split(separator: "/").last?.lowercased() ?? ""
            let match: String
            if normalizedTargets.contains(base) {
                match = base
            } else if base == "antigravity-cli" && normalizedTargets.contains("agy") {
                match = "agy"
            } else if base.hasPrefix("codex") && normalizedTargets.contains("codex") {
                match = "codex"
            } else {
                continue
            }
            // Ignore desktop GUI apps sitting idle in /Applications
            if path.hasPrefix("/Applications/") || path.contains(".app/Contents/MacOS/") {
                continue
            }
            active.insert(match)
        }
        return active.sorted()
    }
}

/// Keeps the Mac's CPU and network awake (`caffeinate -ims`, allowing the display to turn off black)
/// ONLY while watched coding-agent CLIs are actively running (or manual keep-awake is toggled on).
public final class AgentAwakeGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var caffeinateProcess: Process?
    private var lastActivityTime: Date?
    private var lastStatus = AgentAwakeStatus()

    public init() {}

    deinit {
        stopCaffeinate()
    }

    @discardableResult
    public func tick(
        settings: AgentAwakeSettings,
        forceAwake: Bool = false,
        now: Date = Date(),
        runningPaths: [String]? = nil
    ) -> AgentAwakeStatus {
        lock.lock()
        defer { lock.unlock() }

        let active = settings.enabled
            ? ProcessInspector.activeCLIProcesses(matching: settings.watchedProcesses, in: runningPaths)
            : []

        let hasLiveDemand = forceAwake || settings.manualKeepAwake || !active.isEmpty
        if hasLiveDemand {
            lastActivityTime = now
            ensureCaffeinateRunningLocked()
        } else if let last = lastActivityTime {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= Double(max(0, settings.graceSeconds)) {
                stopCaffeinateLocked()
                lastActivityTime = nil
            }
        } else {
            stopCaffeinateLocked()
        }

        let runningPID: Int32? = (caffeinateProcess?.isRunning == true)
            ? caffeinateProcess?.processIdentifier
            : nil

        let status = AgentAwakeStatus(
            enabled: settings.enabled,
            manualKeepAwake: settings.manualKeepAwake,
            activeProcesses: active,
            isPreventingSleep: runningPID != nil,
            caffeinatePID: runningPID
        )
        lastStatus = status
        return status
    }

    public func currentStatus() -> AgentAwakeStatus {
        lock.lock()
        defer { lock.unlock() }
        return lastStatus
    }

    public func stopCaffeinate() {
        lock.lock()
        defer { lock.unlock() }
        stopCaffeinateLocked()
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
    }

    private func stopCaffeinateLocked() {
        if let proc = caffeinateProcess {
            if proc.isRunning {
                proc.terminate()
                proc.waitUntilExit()
            }
            caffeinateProcess = nil
        }
    }
}
