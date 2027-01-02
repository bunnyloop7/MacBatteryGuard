import Foundation

/// Result of attempting to dim or restore the built-in panel during an experimental closed-lid display-awake session.
public enum DimStatus: String, Codable, Sendable, Equatable {
    case idle
    case confirmed
    case unverified
    case unavailable
    case skippedExternalDisplay
    case restored
}

/// Persisted before dimming to 0% so brightness can still be recovered after a crash, force quit, or reboot.
public struct DimRecoveryRecord: Codable, Sendable, Equatable {
    public let displayUUID: String
    public let originalBrightness: Float
    public let dimmedAt: Date

    public init(displayUUID: String, originalBrightness: Float, dimmedAt: Date = Date()) {
        self.displayUUID = displayUUID
        self.originalBrightness = originalBrightness
        self.dimmedAt = dimmedAt
    }
}

public protocol DisplayBrightnessDriver: Sendable {
    func getBrightness(displayID: UInt32) -> Float?
    func setBrightness(displayID: UInt32, value: Float) -> Bool
    func displayUUID(displayID: UInt32) -> String?
}

public final class DimRecoveryStore: Sendable {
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
                .appendingPathComponent("dim-recovery.json")
        }
    }

    public func load() -> DimRecoveryRecord? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DimRecoveryRecord.self, from: data)
    }

    public func save(_ record: DimRecoveryRecord) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(record)
        try data.write(to: fileURL, options: .atomic)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// Coordinates safe 0% built-in display dimming with crash/reboot recovery.
/// - Saves original brightness + display UUID to disk before dimming (never overwrites with near-zero).
/// - Restores on lid open, session stop, safety cutoff, app termination, and startup ONLY if brightness is
///   still near zero, preserving manual user brightness adjustments.
public struct ClosedLidDimCoordinator: Sendable {
    public static let nearZeroThreshold: Float = 0.05
    public static let minSaveThreshold: Float = 0.02

    public let driver: any DisplayBrightnessDriver
    public let store: DimRecoveryStore
    public private(set) var lastStatus: DimStatus = .idle

    public init(driver: any DisplayBrightnessDriver, store: DimRecoveryStore = DimRecoveryStore()) {
        self.driver = driver
        self.store = store
    }

    @discardableResult
    public mutating func dimBuiltinIfNeeded(
        displayID: UInt32,
        hasExternalDisplay: Bool,
        now: Date = Date()
    ) -> DimStatus {
        guard !hasExternalDisplay else {
            lastStatus = .skippedExternalDisplay
            return lastStatus
        }
        guard let current = driver.getBrightness(displayID: displayID) else {
            lastStatus = .unavailable
            return lastStatus
        }
        let uuid = driver.displayUUID(displayID: displayID) ?? "builtin-\(displayID)"
        // Only record original brightness when no prior record exists and the panel is not already near zero.
        if store.load() == nil, current > Self.minSaveThreshold {
            let clamped = min(1.0, max(Self.minSaveThreshold, current))
            try? store.save(DimRecoveryRecord(displayUUID: uuid, originalBrightness: clamped, dimmedAt: now))
        }
        guard driver.setBrightness(displayID: displayID, value: 0.0) else {
            lastStatus = .unavailable
            return lastStatus
        }
        if let readback = driver.getBrightness(displayID: displayID), readback <= Self.nearZeroThreshold {
            lastStatus = .confirmed
        } else {
            lastStatus = .unverified
        }
        return lastStatus
    }

    /// Restores previously saved brightness if and only if the display still matches and remains near zero.
    /// Returns true when brightness was actively restored.
    @discardableResult
    public mutating func restoreIfNeeded(displayID: UInt32) -> Bool {
        guard let record = store.load() else { return false }
        if let liveUUID = driver.displayUUID(displayID: displayID),
           !liveUUID.isEmpty,
           liveUUID != record.displayUUID {
            return false
        }
        if let current = driver.getBrightness(displayID: displayID), current > Self.nearZeroThreshold {
            // User already raised brightness manually; preserve their choice and drop the pending recovery marker.
            store.clear()
            return false
        }
        let restored = driver.setBrightness(displayID: displayID, value: min(1.0, max(0.05, record.originalBrightness)))
        if restored {
            store.clear()
            lastStatus = .restored
        }
        return restored
    }

    public mutating func resetStatus() {
        lastStatus = .idle
    }
}
