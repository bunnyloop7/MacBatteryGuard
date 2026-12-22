import Foundation

public struct BatterySample: Codable, Sendable, Equatable, Identifiable {
    public let date: Date
    public let percentage: Int
    public let isCharging: Bool
    public let temperatureC: Double
    public let powerW: Double

    public var id: Date { date }
}

/// A week of readings, five minutes apart, kept in one small file.
public struct BatteryHistory: Codable, Sendable, Equatable {
    public private(set) var samples: [BatterySample] = []
    public private(set) var lastFullCharge: Date?

    public static let interval: TimeInterval = 5 * 60
    public static let keeps: TimeInterval = 7 * 86_400

    public init() {}

    /// Returns true when something was added and the file is worth saving.
    public mutating func record(_ snapshot: BatterySnapshot, now: Date = Date()) -> Bool {
        guard snapshot.percentage > 0 else { return false }
        if snapshot.percentage >= 100 { lastFullCharge = now }
        // A clock set back must not stop the recording.
        if let last = samples.last?.date, now >= last, now.timeIntervalSince(last) < Self.interval { return false }
        samples.append(BatterySample(
            date: now, percentage: snapshot.percentage, isCharging: snapshot.isCharging,
            temperatureC: snapshot.temperatureC, powerW: snapshot.powerW
        ))
        samples.removeAll { now.timeIntervalSince($0.date) > Self.keeps || $0.date > now }
        return true
    }

    public func recent(hours: Double, now: Date = Date()) -> [BatterySample] {
        samples.filter { now.timeIntervalSince($0.date) <= hours * 3600 }
    }

    // MARK: - File

    public static func load(from url: URL) -> BatteryHistory {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? Data(contentsOf: url)).flatMap { try? decoder.decode(BatteryHistory.self, from: $0) }
            ?? BatteryHistory()
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
