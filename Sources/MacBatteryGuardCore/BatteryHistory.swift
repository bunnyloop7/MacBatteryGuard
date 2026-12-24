import Foundation

public struct BatterySample: Codable, Sendable, Equatable, Identifiable {
    public let date: Date
    public let percentage: Int
    public let isCharging: Bool
    public let temperatureC: Double
    public let powerW: Double

    public var id: Date { date }
}

/// Daily snapshot of battery capacity and cycle wear for long-term health tracking.
public struct HealthRecord: Codable, Sendable, Equatable, Identifiable {
    public let day: String
    public let date: Date
    public let healthPercent: Double
    public let rawHealthPercent: Double?
    public let maxCapacityMAh: Int
    public let rawMaxCapacityMAh: Int?
    public let designCapacityMAh: Int
    public let cycleCount: Int

    public var id: String { day }
}

/// Cumulative thermal and power extremes observed while the app was running.
public struct LifetimeStats: Codable, Sendable, Equatable {
    public var firstRecordedDate: Date?
    public var minTemperatureC: Double?
    public var maxTemperatureC: Double?
    public var maxChargePowerW: Double?
    public var maxDischargePowerW: Double?

    public init() {}

    public mutating func observe(_ snapshot: BatterySnapshot, at now: Date) {
        if firstRecordedDate == nil { firstRecordedDate = now }
        if snapshot.temperatureC > 0 && snapshot.temperatureC < 95 {
            minTemperatureC = minTemperatureC.map { min($0, snapshot.temperatureC) } ?? snapshot.temperatureC
            maxTemperatureC = maxTemperatureC.map { max($0, snapshot.temperatureC) } ?? snapshot.temperatureC
        }
        if snapshot.powerW > 0.5 {
            maxChargePowerW = maxChargePowerW.map { max($0, snapshot.powerW) } ?? snapshot.powerW
        } else if snapshot.powerW < -0.5 {
            let drain = abs(snapshot.powerW)
            maxDischargePowerW = maxDischargePowerW.map { max($0, drain) } ?? drain
        }
    }
}

/// Rolling in-memory average for system & battery power over 5 / 15 / 30 minute windows.
public struct PowerRollingAverage: Sendable {
    public struct Point: Sendable, Equatable {
        public let date: Date
        public let systemPowerW: Double
        public let batteryPowerW: Double
        public let onBattery: Bool
    }

    private var points: [Point] = []
    public static let maxWindowSeconds: TimeInterval = 30 * 60

    public init() {}

    public mutating func record(_ snapshot: BatterySnapshot, now: Date = Date()) {
        guard let sys = snapshot.systemPowerW else { return }
        points.append(Point(date: now, systemPowerW: sys, batteryPowerW: snapshot.powerW,
                            onBattery: !snapshot.externalConnected))
        let cutoff = now.addingTimeInterval(-Self.maxWindowSeconds)
        points.removeAll { $0.date < cutoff || $0.date > now }
    }

    public func averageSystemPowerW(minutes: Int, now: Date = Date()) -> Double? {
        let cutoff = now.addingTimeInterval(-Double(minutes) * 60)
        let slice = points.filter { $0.date >= cutoff && $0.date <= now }
        guard !slice.isEmpty else { return nil }
        let avg = slice.reduce(0.0) { $0 + $1.systemPowerW } / Double(slice.count)
        return (avg * 10.0).rounded() / 10.0
    }

    public func averageBatteryPowerW(minutes: Int, now: Date = Date()) -> Double? {
        let cutoff = now.addingTimeInterval(-Double(minutes) * 60)
        let slice = points.filter { $0.date >= cutoff && $0.date <= now }
        guard !slice.isEmpty else { return nil }
        let avg = slice.reduce(0.0) { $0 + $1.batteryPowerW } / Double(slice.count)
        return (avg * 10.0).rounded() / 10.0
    }

    /// Estimates minutes remaining on battery from averaged discharge power.
    public func estimatedMinutesToEmpty(snapshot: BatterySnapshot, minutes: Int, now: Date = Date()) -> Int? {
        guard !snapshot.externalConnected, snapshot.percentage > 0, snapshot.maxCapacityMAh > 0, snapshot.voltageV > 0 else {
            return nil
        }
        // Readings from before the charger was removed say nothing about how fast the battery drains.
        let cutoff = now.addingTimeInterval(-Double(minutes) * 60)
        let drain = points.reversed().prefix { $0.onBattery }.filter { $0.date >= cutoff && $0.date <= now }
        guard !drain.isEmpty else { return nil }
        let average = drain.reduce(0.0) { $0 - $1.batteryPowerW } / Double(drain.count)
        guard average > 0.5 else { return nil }
        let remainingWh = (Double(snapshot.percentage) / 100.0) * (Double(snapshot.maxCapacityMAh) / 1000.0) * snapshot.voltageV
        let mins = Int((remainingWh / average * 60.0).rounded())
        return (1..<6000).contains(mins) ? mins : nil
    }
}

/// A week of five-minute readings, plus long-term daily health snapshots and lifetime stats.
public struct BatteryHistory: Codable, Sendable, Equatable {
    public private(set) var samples: [BatterySample] = []
    public private(set) var lastFullCharge: Date?
    public private(set) var healthRecords: [HealthRecord] = []
    public private(set) var stats: LifetimeStats = LifetimeStats()

    public static let interval: TimeInterval = 5 * 60
    public static let keeps: TimeInterval = 7 * 86_400
    public static let maxHealthDays = 365 * 3

    public init() {}

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        samples = (try? box.decodeIfPresent([BatterySample].self, forKey: .samples)) ?? []
        lastFullCharge = try? box.decodeIfPresent(Date.self, forKey: .lastFullCharge)
        healthRecords = (try? box.decodeIfPresent([HealthRecord].self, forKey: .healthRecords)) ?? []
        stats = (try? box.decodeIfPresent(LifetimeStats.self, forKey: .stats)) ?? LifetimeStats()
    }

    /// Returns true when something was added and the file is worth saving.
    public mutating func record(_ snapshot: BatterySnapshot, now: Date = Date()) -> Bool {
        guard snapshot.percentage > 0 else { return false }
        var changed = false
        if snapshot.percentage >= 100 {
            let shouldMark = lastFullCharge.map { now.timeIntervalSince($0) >= Self.interval } ?? true
            lastFullCharge = now
            if shouldMark { changed = true }
        }
        let previousStats = stats
        stats.observe(snapshot, at: now)
        if stats != previousStats { changed = true }

        if snapshot.designCapacityMAh > 0 && snapshot.maxCapacityMAh > 0 {
            let day = Self.dayKey(for: now)
            let record = HealthRecord(
                day: day,
                date: now,
                healthPercent: snapshot.healthPercent,
                rawHealthPercent: snapshot.rawHealthPercent,
                maxCapacityMAh: snapshot.maxCapacityMAh,
                rawMaxCapacityMAh: snapshot.rawMaxCapacityMAh,
                designCapacityMAh: snapshot.designCapacityMAh,
                cycleCount: snapshot.cycleCount
            )
            if let last = healthRecords.last, last.day == day {
                if last.healthPercent != record.healthPercent
                    || last.cycleCount != record.cycleCount
                    || last.maxCapacityMAh != record.maxCapacityMAh
                    || last.rawMaxCapacityMAh != record.rawMaxCapacityMAh {
                    healthRecords[healthRecords.count - 1] = record
                    changed = true
                }
            } else if healthRecords.contains(where: { $0.day == day }) {
                if let idx = healthRecords.firstIndex(where: { $0.day == day }) {
                    healthRecords[idx] = record
                    changed = true
                }
            } else {
                healthRecords.append(record)
                if healthRecords.count > Self.maxHealthDays {
                    healthRecords.removeFirst(healthRecords.count - Self.maxHealthDays)
                }
                changed = true
            }
        }

        // A clock set back must not stop the recording.
        if let last = samples.last?.date, now >= last, now.timeIntervalSince(last) < Self.interval {
            return changed
        }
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

    /// Exports 7-day telemetry samples and daily health records into a clean CSV report.
    public func exportCSV() -> String {
        let iso = ISO8601DateFormatter()
        var lines = ["section,timestamp,percentage,is_charging,temperature_c,power_w,health_percent,raw_health_percent,max_mah,raw_max_mah,design_mah,cycle_count"]
        for s in samples {
            lines.append(String(
                format: "telemetry,%@,%d,%@,%.1f,%.1f,,,,,,",
                iso.string(from: s.date), s.percentage, s.isCharging ? "true" : "false", s.temperatureC, s.powerW
            ))
        }
        for h in healthRecords {
            let rawHealth = h.rawHealthPercent.map { String(format: "%.1f", $0) } ?? ""
            let rawMax = h.rawMaxCapacityMAh.map(String.init) ?? ""
            lines.append(
                "health,\(h.day),,,,,\(String(format: "%.1f", h.healthPercent)),\(rawHealth),\(h.maxCapacityMAh),\(rawMax),\(h.designCapacityMAh),\(h.cycleCount)"
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func dayKey(for date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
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
