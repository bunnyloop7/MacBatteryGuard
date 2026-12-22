import Foundation

public enum BatteryControlMode: String, Codable, Sendable, CaseIterable {
    case autoOptimal
    case manual
}

public struct AgentAwakeSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var watchedProcesses: [String]
    public var graceSeconds: Int
    public var manualKeepAwake: Bool

    public static let defaultWatchedProcesses = [
        "codex",
        "claude",
        "agy",
        "opencode",
        "kiro-cli"
    ]

    public init(
        enabled: Bool = true,
        watchedProcesses: [String] = defaultWatchedProcesses,
        graceSeconds: Int = 10,
        manualKeepAwake: Bool = false
    ) {
        self.enabled = enabled
        self.watchedProcesses = watchedProcesses
        self.graceSeconds = graceSeconds
        self.manualKeepAwake = manualKeepAwake
    }
}

public struct EffectiveBatteryPolicy: Codable, Sendable, Equatable {
    public let upperLimit: Int
    public let sailingLower: Int
    public let sailingEnabled: Bool
    public let thermalGuardEnabled: Bool
    public let thermalPauseC: Double
    public let thermalResumeC: Double
    public let calibrationIntervalDays: Int
    public let autoCalibrationEnabled: Bool
    public let magSafeLEDSync: Bool
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var mode: BatteryControlMode

    // Manual custom settings (preserved even while Auto-Optimal is active)
    public var manualUpperLimit: Int
    public var manualSailingEnabled: Bool
    public var manualSailingLower: Int
    public var manualThermalGuardEnabled: Bool
    public var manualThermalPauseC: Double
    public var manualThermalResumeC: Double
    public var manualCalibrationIntervalDays: Int
    public var manualAutoCalibrationEnabled: Bool
    public var magSafeLEDSync: Bool

    public var lastCalibrationDate: Date?
    public var agentAwake: AgentAwakeSettings
    /// Top Up in progress on Macs that use the macOS charge limit.
    public var topUp: TopUpSession?
    /// The macOS charge limit the user chose, put back if something else changed it.
    public var preferredLimit: Int?

    /// Scientific battery-longevity optimal preset:
    /// - 70%~80% sailing window eliminates high-voltage (>80%) stress & micro-cycles
    /// - Thermal pause >= 36°C (resume <= 33°C) avoids high-temp charging degradation
    /// - Monthly calibration reminder/schedule keeps battery percentage gauge accurate
    public static let autoOptimalPolicy = EffectiveBatteryPolicy(
        upperLimit: 80,
        sailingLower: 70,
        sailingEnabled: true,
        thermalGuardEnabled: true,
        thermalPauseC: 36.0,
        thermalResumeC: 33.0,
        calibrationIntervalDays: 30,
        autoCalibrationEnabled: false,
        magSafeLEDSync: true
    )

    public init(
        mode: BatteryControlMode = .autoOptimal,
        manualUpperLimit: Int = 80,
        manualSailingEnabled: Bool = true,
        manualSailingLower: Int = 70,
        manualThermalGuardEnabled: Bool = true,
        manualThermalPauseC: Double = 36.0,
        manualThermalResumeC: Double = 33.0,
        manualCalibrationIntervalDays: Int = 30,
        manualAutoCalibrationEnabled: Bool = false,
        magSafeLEDSync: Bool = true,
        lastCalibrationDate: Date? = nil,
        agentAwake: AgentAwakeSettings = AgentAwakeSettings()
    ) {
        self.mode = mode
        self.manualUpperLimit = manualUpperLimit
        self.manualSailingEnabled = manualSailingEnabled
        self.manualSailingLower = manualSailingLower
        self.manualThermalGuardEnabled = manualThermalGuardEnabled
        self.manualThermalPauseC = manualThermalPauseC
        self.manualThermalResumeC = manualThermalResumeC
        self.manualCalibrationIntervalDays = manualCalibrationIntervalDays
        self.manualAutoCalibrationEnabled = manualAutoCalibrationEnabled
        self.magSafeLEDSync = magSafeLEDSync
        self.lastCalibrationDate = lastCalibrationDate
        self.agentAwake = agentAwake
    }

    public var effectivePolicy: EffectiveBatteryPolicy {
        switch mode {
        case .autoOptimal:
            return EffectiveBatteryPolicy(
                upperLimit: Self.autoOptimalPolicy.upperLimit,
                sailingLower: Self.autoOptimalPolicy.sailingLower,
                sailingEnabled: Self.autoOptimalPolicy.sailingEnabled,
                thermalGuardEnabled: Self.autoOptimalPolicy.thermalGuardEnabled,
                thermalPauseC: Self.autoOptimalPolicy.thermalPauseC,
                thermalResumeC: Self.autoOptimalPolicy.thermalResumeC,
                calibrationIntervalDays: Self.autoOptimalPolicy.calibrationIntervalDays,
                autoCalibrationEnabled: manualAutoCalibrationEnabled,
                magSafeLEDSync: magSafeLEDSync
            )
        case .manual:
            let upper = max(50, min(100, manualUpperLimit))
            let lower = manualSailingEnabled
                ? max(40, min(upper - 2, manualSailingLower))
                : max(40, upper - 1)
            let pauseC = max(32.0, min(45.0, manualThermalPauseC))
            let resumeC = max(25.0, min(pauseC - 1.0, manualThermalResumeC))
            return EffectiveBatteryPolicy(
                upperLimit: upper,
                sailingLower: lower,
                sailingEnabled: manualSailingEnabled,
                thermalGuardEnabled: manualThermalGuardEnabled,
                thermalPauseC: pauseC,
                thermalResumeC: resumeC,
                calibrationIntervalDays: max(7, min(90, manualCalibrationIntervalDays)),
                autoCalibrationEnabled: manualAutoCalibrationEnabled,
                magSafeLEDSync: magSafeLEDSync
            )
        }
    }

    public mutating func resetManualToOptimal() {
        manualUpperLimit = Self.autoOptimalPolicy.upperLimit
        manualSailingEnabled = Self.autoOptimalPolicy.sailingEnabled
        manualSailingLower = Self.autoOptimalPolicy.sailingLower
        manualThermalGuardEnabled = Self.autoOptimalPolicy.thermalGuardEnabled
        manualThermalPauseC = Self.autoOptimalPolicy.thermalPauseC
        manualThermalResumeC = Self.autoOptimalPolicy.thermalResumeC
        manualCalibrationIntervalDays = Self.autoOptimalPolicy.calibrationIntervalDays
        magSafeLEDSync = Self.autoOptimalPolicy.magSafeLEDSync
    }
}

public final class SettingsStore: Sendable {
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
                .appendingPathComponent("settings.json")
        }
    }

    public func load() -> AppSettings {
        guard let data = try? Data(contentsOf: fileURL) else {
            return AppSettings()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(AppSettings.self, from: data)) ?? AppSettings()
    }

    public func save(_ settings: AppSettings) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(settings)
        try data.write(to: fileURL, options: .atomic)
    }
}
