import Foundation

/// Low Power Mode through the system's `pmset`. Changing it needs root.
public struct PowerModeState: Sendable, Equatable {
    /// 0 automatic, 1 low power, 2 high power.
    public var battery: Int
    public var adapter: Int

    public init(battery: Int, adapter: Int) {
        self.battery = battery
        self.adapter = adapter
    }

    /// Reads the output of `pmset -g custom`.
    public init?(_ output: String) {
        var modes: [String: Int] = [:]
        var source = ""
        for line in output.split(separator: "\n") {
            if line.hasSuffix(":") { source = String(line.dropLast()) }
            let fields = line.split(separator: " ")
            if fields.count == 2, ["powermode", "lowpowermode"].contains(fields[0]), let mode = Int(fields[1]) {
                modes[source] = mode
            }
        }
        guard let battery = modes["Battery Power"], let adapter = modes["AC Power"] else { return nil }
        self.init(battery: battery, adapter: adapter)
    }

    public static func current() -> PowerModeState? {
        run(["-g", "custom"]).flatMap { PowerModeState($0) }
    }

    /// The `pmset` calls that make a rule true. Leaves High Power Mode alone unless low power is wanted.
    public func changes(for settings: ExtraSettings, percentage: Int) -> [[String]] {
        func change(_ flag: String, _ mode: Int, low: Bool?) -> [String]? {
            guard let low, low != (mode == 1) else { return nil }
            return [flag, "lowpowermode", low ? "1" : "0"]
        }
        let onAdapter = settings.lowPower == .belowLevel
            ? nil
            : settings.wantsLowPower(percentage: percentage, onBattery: false)
        return [
            change("-b", battery, low: settings.wantsLowPower(percentage: percentage, onBattery: true)),
            change("-c", adapter, low: onAdapter)
        ].compactMap { $0 }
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
