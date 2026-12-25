import Foundation

public enum PowerModeLevel: Int, Codable, Sendable, CaseIterable, Hashable {
    case automatic = 0
    case lowPower = 1
    case highPower = 2
}

/// When High Power Mode should be on (supported MacBook Pro models only).
public enum HighPowerRule: String, Codable, Sendable, CaseIterable {
    case unmanaged
    case onAdapter
    case always
}

public struct PowerModeCapabilities: Codable, Sendable, Equatable {
    public let supportsLowPower: Bool
    public let supportsHighPower: Bool

    public init(supportsLowPower: Bool, supportsHighPower: Bool) {
        self.supportsLowPower = supportsLowPower
        self.supportsHighPower = supportsHighPower
    }

    public init(capOutput: String) {
        let tokens = Set(capOutput.lowercased().split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init))
        self.supportsLowPower = tokens.contains("lowpowermode")
        self.supportsHighPower = tokens.contains("highpowermode")
    }

    public static func detect() -> PowerModeCapabilities {
        guard let output = PowerModeState.run(["-g", "cap"]) else {
            return PowerModeCapabilities(supportsLowPower: true, supportsHighPower: false)
        }
        return PowerModeCapabilities(capOutput: output)
    }
}

/// Power Mode (Automatic / Low Power / High Power) through the system's `pmset`. Changing it needs root.
public struct PowerModeState: Codable, Sendable, Equatable {
    /// 0 automatic, 1 low power, 2 high power.
    public var battery: Int
    public var adapter: Int

    public init(battery: Int, adapter: Int) {
        self.battery = battery
        self.adapter = adapter
    }

    public func activeLevel(externalConnected: Bool) -> PowerModeLevel {
        PowerModeLevel(rawValue: externalConnected ? adapter : battery) ?? .automatic
    }

    /// Reads the output of `pmset -g custom`.
    public init?(_ output: String) {
        var modes: [String: Int] = [:]
        var source = ""
        for line in output.split(separator: "\n") {
            if line.hasSuffix(":") { source = String(line.dropLast()) }
            let fields = line.split(separator: " ")
            if fields.count == 2, ["powermode", "lowpowermode"].contains(fields[0]), let mode = Int(fields[1]) {
                // Prefer `powermode` if both keys appear under the same source.
                if fields[0] == "powermode" || modes[source] == nil {
                    modes[source] = mode
                }
            }
        }
        guard let battery = modes["Battery Power"], let adapter = modes["AC Power"] else { return nil }
        self.init(battery: battery, adapter: adapter)
    }

    public static func current() -> PowerModeState? {
        run(["-g", "custom"]).flatMap { PowerModeState($0) }
    }

    /// The `pmset` calls that make Low Power and High Power rules true.
    public func changes(for settings: ExtraSettings, percentage: Int) -> [[String]] {
        changes(for: settings, percentage: percentage, supportsHighPower: false)
    }

    public func changes(for settings: ExtraSettings, percentage: Int, supportsHighPower: Bool) -> [[String]] {
        func change(flag: String, current: Int, low: Bool?, high: Bool?) -> [String]? {
            if low == true {
                return current == PowerModeLevel.lowPower.rawValue ? nil : [flag, "lowpowermode", "1"]
            }
            if supportsHighPower, high == true {
                return current == PowerModeLevel.highPower.rawValue ? nil : [flag, "powermode", "2"]
            }
            if low == false, current == PowerModeLevel.lowPower.rawValue {
                return [flag, "lowpowermode", "0"]
            }
            if supportsHighPower, high == false, current == PowerModeLevel.highPower.rawValue {
                return [flag, "powermode", "0"]
            }
            return nil
        }

        let lowOnBattery = settings.wantsLowPower(percentage: percentage, onBattery: true)
        let lowOnAdapter = settings.lowPower == .belowLevel
            ? nil
            : settings.wantsLowPower(percentage: percentage, onBattery: false)
        let highOnBattery = supportsHighPower ? settings.wantsHighPower(onBattery: true) : nil
        let highOnAdapter = supportsHighPower ? settings.wantsHighPower(onBattery: false) : nil

        return [
            change(flag: "-b", current: battery, low: lowOnBattery, high: highOnBattery),
            change(flag: "-c", current: adapter, low: lowOnAdapter, high: highOnAdapter)
        ].compactMap { $0 }
    }

    @discardableResult
    public static func apply(_ level: PowerModeLevel) -> Bool {
        switch level {
        case .lowPower:
            return run(["-a", "lowpowermode", "1"]) != nil
        case .highPower:
            if run(["-a", "powermode", "2"]) != nil { return true }
            return run(["-c", "powermode", "2"]) != nil
        case .automatic:
            if run(["-a", "powermode", "0"]) != nil { return true }
            return run(["-a", "lowpowermode", "0"]) != nil
        }
    }

    @discardableResult
    public static func run(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}

public struct PowerModeOwnershipTracker: Sendable, Equatable {
    public private(set) var previousBattery: Int?
    public private(set) var writtenBattery: Int?
    public private(set) var previousAdapter: Int?
    public private(set) var writtenAdapter: Int?

    public init() {}

    public var hasTrackedChanges: Bool {
        writtenBattery != nil || writtenAdapter != nil
    }

    public mutating func recordChanges(_ changes: [[String]], previous: PowerModeState) {
        for args in changes where args.count == 3 {
            guard let value = Int(args[2]) else { continue }
            if args[0] == "-b" {
                if previousBattery == nil { previousBattery = previous.battery }
                writtenBattery = value
            } else if args[0] == "-c" {
                if previousAdapter == nil { previousAdapter = previous.adapter }
                writtenAdapter = value
            }
        }
    }

    public mutating func clearAll() {
        previousBattery = nil
        writtenBattery = nil
        previousAdapter = nil
        writtenAdapter = nil
    }

    public mutating func restoreCommands(
        current: PowerModeState,
        restoreBattery: Bool = true,
        restoreAdapter: Bool = true
    ) -> [[String]] {
        var commands: [[String]] = []
        if restoreBattery, let prev = previousBattery, let written = writtenBattery {
            if current.battery == written && prev != written {
                commands.append(Self.pmsetCommand(flag: "-b", value: prev, written: written))
            }
            previousBattery = nil
            writtenBattery = nil
        }
        if restoreAdapter, let prev = previousAdapter, let written = writtenAdapter {
            if current.adapter == written && prev != written {
                commands.append(Self.pmsetCommand(flag: "-c", value: prev, written: written))
            }
            previousAdapter = nil
            writtenAdapter = nil
        }
        return commands
    }

    private static func pmsetCommand(flag: String, value: Int, written: Int) -> [String] {
        switch value {
        case PowerModeLevel.lowPower.rawValue:
            return [flag, "lowpowermode", "1"]
        case PowerModeLevel.highPower.rawValue:
            return [flag, "powermode", "2"]
        default:
            return written == PowerModeLevel.highPower.rawValue
                ? [flag, "powermode", "0"]
                : [flag, "lowpowermode", "0"]
        }
    }
}
