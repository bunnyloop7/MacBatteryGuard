import Foundation

public struct CalibrationPersistedState: Codable, Sendable, Equatable {
    public var stage: CalibrationStage
    public var startedAt: Date
    public var isPaused: Bool
    public var snapshotMode: BatteryControlMode
    public var snapshotUpperLimit: Int

    public init(
        stage: CalibrationStage,
        startedAt: Date,
        isPaused: Bool,
        snapshotMode: BatteryControlMode,
        snapshotUpperLimit: Int
    ) {
        self.stage = stage
        self.startedAt = startedAt
        self.isPaused = isPaused
        self.snapshotMode = snapshotMode
        self.snapshotUpperLimit = snapshotUpperLimit
    }
}

public final class CalibrationStateStore: Sendable {
    public static let defaultPath = "/Library/Application Support/MacBatteryGuard/calibration-state.json"

    public let fileURL: URL

    public init(fileURL: URL = URL(fileURLWithPath: defaultPath)) {
        self.fileURL = fileURL
    }

    public func load() -> CalibrationPersistedState? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let state = try? decoder.decode(CalibrationPersistedState.self, from: data),
              state.stage != .idle else {
            return nil
        }
        return state
    }

    public func save(_ state: CalibrationPersistedState) throws {
        guard state.stage != .idle else {
            clear()
            return
        }
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try data.write(to: fileURL, options: .atomic)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

public struct SleepPowerCoordinator: Sendable, Equatable {
    public static let postWakeHoldSeconds: TimeInterval = 12

    public private(set) var isAsleep = false
    public private(set) var postWakeHoldUntil: Date?

    public init() {}

    public mutating func onWillSleep() {
        isAsleep = true
        postWakeHoldUntil = nil
    }

    public mutating func onHasPoweredOn(now: Date = Date()) {
        isAsleep = false
        postWakeHoldUntil = now.addingTimeInterval(Self.postWakeHoldSeconds)
    }

    public mutating func onUserIPCCommand() {
        postWakeHoldUntil = nil
    }

    public func shouldHoldChargingForSleep(pausesChargingAsleep: Bool, now: Date = Date()) -> Bool {
        guard pausesChargingAsleep else { return false }
        if isAsleep { return true }
        if let until = postWakeHoldUntil, now < until { return true }
        return false
    }

    public func shouldCancelIdleSleep(
        backend: ChargeControlBackend,
        calibrationStage: CalibrationStage,
        isCalibrationPaused: Bool,
        keepsAwakeUntilLimit: Bool,
        isCharging: Bool,
        percentage: Int,
        upperLimit: Int
    ) -> Bool {
        guard backend == .tahoeCHTE || backend == .legacyCH0BC else { return false }
        if calibrationStage != .idle && !isCalibrationPaused { return true }
        if keepsAwakeUntilLimit && isCharging && percentage < upperLimit { return true }
        return false
    }
}
