import Foundation
import IOKit.pwr_mgt

public struct CalibrationPersistedState: Codable, Sendable, Equatable {
    public var stage: CalibrationStage
    public var startedAt: Date
    public var isPaused: Bool
    public var snapshotMode: BatteryControlMode
    public var snapshotUpperLimit: Int
    public var snapshotSailingEnabled: Bool?
    public var snapshotSailingLower: Int?

    public init(
        stage: CalibrationStage,
        startedAt: Date,
        isPaused: Bool,
        snapshotMode: BatteryControlMode,
        snapshotUpperLimit: Int,
        snapshotSailingEnabled: Bool? = nil,
        snapshotSailingLower: Int? = nil
    ) {
        self.stage = stage
        self.startedAt = startedAt
        self.isPaused = isPaused
        self.snapshotMode = snapshotMode
        self.snapshotUpperLimit = snapshotUpperLimit
        self.snapshotSailingEnabled = snapshotSailingEnabled
        self.snapshotSailingLower = snapshotSailingLower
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

    /// True when the background daemon should hold an `IOPMAssertion` preventing idle system sleep
    /// (open-lid / plugged-in protection even when the menu bar GUI is closed).
    public func wantsDaemonIdleSleepAssertion(
        calibrationStage: CalibrationStage,
        isCalibrationPaused: Bool,
        decisionPhase: GuardPhase,
        keepsAwakeUntilLimit: Bool,
        keepsAwakeWhileDischarging: Bool,
        isCharging: Bool,
        percentage: Int,
        upperLimit: Int,
        externalConnected: Bool,
        isOverheated: Bool
    ) -> Bool {
        guard externalConnected, !isOverheated else { return false }
        if calibrationStage != .idle && !isCalibrationPaused { return true }
        if keepsAwakeWhileDischarging && decisionPhase == .discharging { return true }
        if keepsAwakeUntilLimit && isCharging && percentage < upperLimit { return true }
        return false
    }
}

/// Manages a single `PreventUserIdleSystemSleep` IOKit power assertion owned by the helper daemon.
public final class DaemonSleepAssertion: @unchecked Sendable {
    private let lock = NSLock()
    private var assertionID: IOPMAssertionID = 0
    private var isHeld = false

    public init() {}

    deinit {
        release()
    }

    public var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isHeld
    }

    public func setActive(_ active: Bool, reason: String = "MacBatteryGuard active charging/calibration protection") {
        lock.lock()
        defer { lock.unlock() }
        if active {
            guard !isHeld else { return }
            var id: IOPMAssertionID = 0
            let kr = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason as CFString,
                &id
            )
            if kr == kIOReturnSuccess {
                assertionID = id
                isHeld = true
            }
        } else {
            releaseLocked()
        }
    }

    public func release() {
        lock.lock()
        defer { lock.unlock() }
        releaseLocked()
    }

    private func releaseLocked() {
        guard isHeld else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isHeld = false
    }
}
