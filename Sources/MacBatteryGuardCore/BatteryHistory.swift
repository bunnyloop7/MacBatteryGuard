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
        if snapshot.isTemperatureValid {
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

    /// Estimates minutes to charge up to `targetLimit` using smoothed charging wattage (with mild CV taper >80%).
    public func estimatedMinutesToReachLimit(
        snapshot: BatterySnapshot,
        targetLimit: Int,
        minutes: Int = 5,
        now: Date = Date()
    ) -> Int? {
        guard snapshot.externalConnected, snapshot.isCharging,
              snapshot.percentage < targetLimit,
              snapshot.maxCapacityMAh > 0, snapshot.voltageV > 0 else {
            return nil
        }
        let cutoff = now.addingTimeInterval(-Double(minutes) * 60)
        let recentCharge = points.reversed()
            .prefix { !$0.onBattery && $0.batteryPowerW > 0.8 }
            .filter { $0.date >= cutoff && $0.date <= now }
        let avgChargeW: Double
        if !recentCharge.isEmpty {
            avgChargeW = recentCharge.reduce(0.0) { $0 + $1.batteryPowerW } / Double(recentCharge.count)
        } else if snapshot.powerW > 0.8 {
            avgChargeW = snapshot.powerW
        } else {
            return snapshot.minutesToReach(targetLimit)
        }
        guard avgChargeW > 0.8 else { return snapshot.minutesToReach(targetLimit) }
        if targetLimit >= 100, let nativeFull = snapshot.minutesToFull {
            return nativeFull
        }
        let fullWh = (Double(snapshot.maxCapacityMAh) / 1000.0) * snapshot.voltageV
        let lowSpan = max(0, min(targetLimit, 80) - snapshot.percentage)
        let midSpan = max(0, min(targetLimit, 90) - max(snapshot.percentage, 80))
        let highSpan = max(0, targetLimit - max(snapshot.percentage, 90))
        let effectivePct = Double(lowSpan) + Double(midSpan) * 1.35 + Double(highSpan) * 1.75
        let neededWh = (effectivePct / 100.0) * fullWh
        let mins = Int((neededWh / avgChargeW * 60.0).rounded(.up))
        return (1..<6000).contains(mins) ? mins : snapshot.minutesToReach(targetLimit)
    }

    /// Estimates minutes to discharge down to `targetPercent` (for plugged-in discharge or calibration).
    public func estimatedMinutesToDischarge(
        snapshot: BatterySnapshot,
        targetPercent: Int,
        minutes: Int = 5,
        now: Date = Date()
    ) -> Int? {
        guard snapshot.percentage > targetPercent,
              snapshot.maxCapacityMAh > 0, snapshot.voltageV > 0 else {
            return nil
        }
        let cutoff = now.addingTimeInterval(-Double(minutes) * 60)
        let recentDrain = points.reversed()
            .prefix { $0.batteryPowerW < -0.5 }
            .filter { $0.date >= cutoff && $0.date <= now }
        let avgDrainW: Double
        if !recentDrain.isEmpty {
            avgDrainW = recentDrain.reduce(0.0) { $0 - $1.batteryPowerW } / Double(recentDrain.count)
        } else if snapshot.powerW < -0.5 {
            avgDrainW = -snapshot.powerW
        } else {
            return nil
        }
        guard avgDrainW > 0.5 else { return nil }
        let deltaWh = (Double(snapshot.percentage - targetPercent) / 100.0)
            * (Double(snapshot.maxCapacityMAh) / 1000.0) * snapshot.voltageV
        let mins = Int((deltaWh / avgDrainW * 60.0).rounded(.up))
        return (1..<6000).contains(mins) ? mins : nil
    }
}

/// Deterministic long-term battery health analysis derived from daily health records and live telemetry.
public struct BatteryHealthAnalysis: Sendable, Equatable {
    public let daysTracked: Int
    public let healthChangePerMonth: Double?
    public let healthLossPer100Cycles: Double?
    public let estimatedRemainingCyclesTo80: Int?
    public let bmsGaugeDriftPercent: Double?
    public let recommendsCalibrationForDrift: Bool
    public let maxChargePowerW: Double?
    public let maxDischargePowerW: Double?
    public let fullCapacityWh: Double?
    public let designCapacityWh: Double?

    public static let driftCalibrationThreshold = 3.0

    public static func analyze(history: BatteryHistory, current: BatterySnapshot) -> BatteryHealthAnalysis {
        let records = history.healthRecords.sorted { $0.date < $1.date }
        let daysTracked = records.count

        var changePerMonth: Double?
        if let first = records.first, let last = records.last {
            let spanDays = last.date.timeIntervalSince(first.date) / 86_400.0
            if spanDays >= 14.0 {
                let rawRate = (last.healthPercent - first.healthPercent) / (spanDays / 30.0)
                changePerMonth = (rawRate * 100.0).rounded() / 100.0
            }
        }

        var lossPer100: Double?
        if let first = records.first, let last = records.last, last.cycleCount - first.cycleCount >= 5 {
            let loss = first.healthPercent - last.healthPercent
            if loss > 0.05 {
                let per100 = (loss / Double(last.cycleCount - first.cycleCount)) * 100.0
                lossPer100 = (per100 * 10.0).rounded() / 10.0
            }
        } else if current.cycleCount >= 10 && current.healthPercent < 99.5 && current.healthPercent > 0 {
            let per100 = ((100.0 - current.healthPercent) / Double(current.cycleCount)) * 100.0
            lossPer100 = (per100 * 10.0).rounded() / 10.0
        }

        var remainingTo80: Int?
        if current.healthPercent > 80.0, let rate = lossPer100, rate >= 0.2 {
            let needed = Int(((current.healthPercent - 80.0) / rate * 100.0).rounded())
            if (1...5000).contains(needed) {
                remainingTo80 = needed
            }
        }

        let drift: Double? = current.rawHealthPercent.map { raw in
            ((raw - current.healthPercent) * 10.0).rounded() / 10.0
        }
        let recommendsDriftCal = drift.map { abs($0) >= Self.driftCalibrationThreshold } ?? false

        let nominalV = current.voltageV > 5.0 ? current.voltageV : 11.4
        let fullWh = current.maxCapacityMAh > 0
            ? ((Double(current.maxCapacityMAh) / 1000.0 * nominalV) * 10.0).rounded() / 10.0
            : nil
        let designWh = current.designCapacityMAh > 0
            ? ((Double(current.designCapacityMAh) / 1000.0 * nominalV) * 10.0).rounded() / 10.0
            : nil

        return BatteryHealthAnalysis(
            daysTracked: daysTracked,
            healthChangePerMonth: changePerMonth,
            healthLossPer100Cycles: lossPer100,
            estimatedRemainingCyclesTo80: remainingTo80,
            bmsGaugeDriftPercent: drift,
            recommendsCalibrationForDrift: recommendsDriftCal,
            maxChargePowerW: history.stats.maxChargePowerW,
            maxDischargePowerW: history.stats.maxDischargePowerW,
            fullCapacityWh: fullWh,
            designCapacityWh: designWh
        )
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
