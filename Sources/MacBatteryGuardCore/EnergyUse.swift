import Foundation

public enum EnergyThreshold: String, Codable, Sendable, CaseIterable {
    case low
    case medium
    case high

    public var minimumImpact: Double {
        switch self {
        case .low: return 5.0
        case .medium: return 15.0
        case .high: return 30.0
        }
    }
}

/// Energy use per app, taken from the system's `top`, which needs no administrator rights.
public struct EnergyUse: Sendable, Equatable, Identifiable {
    /// The app's folder, or the program's path when it is not part of an app.
    public let path: String
    public let name: String
    public let impact: Double

    public var id: String { path }
    public var isAppBundle: Bool { path.hasSuffix(".app") }

    /// Below this an app does not noticeably shorten battery life.
    public static let significant = 15.0

    public static func current() -> [EnergyUse] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        // The first sample has no power figures yet, so take two.
        process.arguments = ["-l", "2", "-s", "1", "-n", "60", "-o", "power", "-stats", "pid,power"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return summarize(output, processes: ProcessInspector.runningProcesses())
    }

    /// Adds the helpers of an app to the app itself.
    public static func summarize(_ output: String, processes: [RunningProcess]) -> [EnergyUse] {
        let paths = Dictionary(processes.map { ($0.pid, $0.path) }, uniquingKeysWith: { first, _ in first })
        var totals: [String: Double] = [:]
        for line in (output.components(separatedBy: "PID").last ?? "").split(separator: "\n") {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count == 2, let pid = pid_t(fields[0]), let power = Double(fields[1]), power > 0,
                  let path = paths[pid] else { continue }
            let app = path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
            totals[app ?? path, default: 0] += power
        }
        return totals.map { path, power in
            let file = (path as NSString).lastPathComponent
            return EnergyUse(
                path: path, name: file.hasSuffix(".app") ? String(file.dropLast(4)) : file,
                impact: (power * 10).rounded() / 10
            )
        }
        .sorted { ($0.impact, $1.path) > ($1.impact, $0.path) }
    }
}

/// Detects sustained high battery discharge on battery power so an on-demand `EnergyUse` lookup runs
/// only when a real runaway drain persists (zero idle polling overhead).
public struct HighEnergyDrainMonitor: Sendable, Equatable {
    public static let defaultSustainSeconds: TimeInterval = 180
    public static let defaultCooldownSeconds: TimeInterval = 1800
    public static let hysteresisRatio: Double = 0.85

    public let sustainSeconds: TimeInterval
    public let cooldownSeconds: TimeInterval
    private var highSince: Date?
    private var lastAlertAt: Date?

    public init(
        sustainSeconds: TimeInterval = defaultSustainSeconds,
        cooldownSeconds: TimeInterval = defaultCooldownSeconds
    ) {
        self.sustainSeconds = max(10, sustainSeconds)
        self.cooldownSeconds = max(60, cooldownSeconds)
    }

    public mutating func reset() {
        highSince = nil
    }

    /// Returns true once per cooldown window when running strictly on battery (not force-discharging)
    /// and discharge wattage stays at or above `thresholdWatts` for `sustainSeconds`.
    public mutating func update(
        snapshot: BatterySnapshot,
        thresholdWatts: Double,
        isForceDischarging: Bool,
        now: Date = Date()
    ) -> Bool {
        guard !snapshot.externalConnected, !isForceDischarging, thresholdWatts > 0 else {
            highSince = nil
            return false
        }
        let drainW = max(0.0, -snapshot.powerW)
        if let start = highSince {
            if drainW < thresholdWatts * Self.hysteresisRatio {
                highSince = nil
                return false
            }
            guard now.timeIntervalSince(start) >= sustainSeconds else { return false }
            if let last = lastAlertAt, now.timeIntervalSince(last) < cooldownSeconds {
                return false
            }
            lastAlertAt = now
            highSince = nil
            return true
        }
        if drainW >= thresholdWatts {
            highSince = now
        }
        return false
    }
}
