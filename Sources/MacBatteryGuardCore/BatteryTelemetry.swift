import Foundation
import IOKit

public enum ChargeDirection: String, Codable, Sendable, Equatable {
    case intoTheBattery
    case outOfTheBattery
    case idle
    case unknown

    public static let deadbandW: Double = 1.0

    public static func detect(powerW: Double?, isCharging: Bool) -> ChargeDirection {
        if let watts = powerW, watts.isFinite {
            if watts > deadbandW { return .intoTheBattery }
            if watts < -deadbandW { return .outOfTheBattery }
            return isCharging ? .intoTheBattery : .idle
        }
        return isCharging ? .intoTheBattery : .unknown
    }
}

public struct AdapterInfo: Codable, Sendable, Equatable {
    public let name: String
    public let volts: Double
    public let amps: Double
    public let firmware: String?
    public let manufacturer: String?
    public let hwVersion: String?

    public init(
        name: String,
        volts: Double,
        amps: Double,
        firmware: String?,
        manufacturer: String? = nil,
        hwVersion: String? = nil
    ) {
        self.name = name
        self.volts = volts
        self.amps = amps
        self.firmware = firmware
        self.manufacturer = manufacturer
        self.hwVersion = hwVersion
    }
}

public struct BatterySnapshot: Codable, Sendable, Equatable {
    public let percentage: Int
    public let isCharging: Bool
    public let externalConnected: Bool
    public let fullyCharged: Bool
    public let temperatureC: Double
    public let voltageV: Double
    public let amperageA: Double
    public let powerW: Double
    public let adapterWatts: Int
    public let cycleCount: Int
    public let healthPercent: Double
    public let designCapacityMAh: Int
    public let maxCapacityMAh: Int
    public let timestamp: Date
    /// Power coming in from the charger right now, not its rating.
    public let adapterPowerW: Double?
    /// Charge as the battery itself counts it, before macOS rounds and adjusts it.
    public let hardwarePercentage: Double?
    public let minutesToEmpty: Int?
    public let minutesToFull: Int?
    public let adapter: AdapterInfo?
    /// Raw full charge capacity reported by the BMS before macOS smoothing.
    public let rawMaxCapacityMAh: Int?
    /// Rated cycle count for this battery model (commonly 1000 on MacBooks).
    public let designCycleCount: Int?
    /// Direct live system load from PowerTelemetryData, used as fallback when SMC PDTR is unavailable.
    public let systemLoadW: Double?
    /// Hardware lifetime peak battery temperature (°C) reported by the battery pack, if available.
    public let lifetimeMaxTempC: Double?
    /// Hardware lifetime minimum pack voltage (V), if available.
    public let lifetimeMinVoltageV: Double?
    /// Hardware lifetime maximum pack voltage (V), if available.
    public let lifetimeMaxVoltageV: Double?
    public let smcBatteryPowerW: Double?
    public let notChargingReason: UInt64?
    /// Explicit sensor validity flag so real <=0°C readings are distinguished from unreadable sensors.
    public let temperatureValid: Bool?

    public init(
        percentage: Int,
        isCharging: Bool,
        externalConnected: Bool,
        fullyCharged: Bool,
        temperatureC: Double,
        voltageV: Double,
        amperageA: Double,
        powerW: Double,
        adapterWatts: Int,
        cycleCount: Int,
        healthPercent: Double,
        designCapacityMAh: Int,
        maxCapacityMAh: Int,
        timestamp: Date = Date(),
        adapterPowerW: Double? = nil,
        hardwarePercentage: Double? = nil,
        minutesToEmpty: Int? = nil,
        minutesToFull: Int? = nil,
        adapter: AdapterInfo? = nil,
        rawMaxCapacityMAh: Int? = nil,
        designCycleCount: Int? = nil,
        systemLoadW: Double? = nil,
        lifetimeMaxTempC: Double? = nil,
        lifetimeMinVoltageV: Double? = nil,
        lifetimeMaxVoltageV: Double? = nil,
        smcBatteryPowerW: Double? = nil,
        notChargingReason: UInt64? = nil,
        temperatureValid: Bool? = nil
    ) {
        self.percentage = percentage
        self.isCharging = isCharging
        self.externalConnected = externalConnected
        self.fullyCharged = fullyCharged
        self.temperatureC = temperatureC
        self.voltageV = voltageV
        self.amperageA = amperageA
        self.powerW = powerW
        self.adapterWatts = adapterWatts
        self.cycleCount = cycleCount
        self.healthPercent = healthPercent
        self.designCapacityMAh = designCapacityMAh
        self.maxCapacityMAh = maxCapacityMAh
        self.timestamp = timestamp
        self.adapterPowerW = adapterPowerW
        self.hardwarePercentage = hardwarePercentage
        self.minutesToEmpty = minutesToEmpty
        self.minutesToFull = minutesToFull
        self.adapter = adapter
        self.rawMaxCapacityMAh = rawMaxCapacityMAh
        self.designCycleCount = designCycleCount
        self.systemLoadW = systemLoadW
        self.lifetimeMaxTempC = lifetimeMaxTempC
        self.lifetimeMinVoltageV = lifetimeMinVoltageV
        self.lifetimeMaxVoltageV = lifetimeMaxVoltageV
        self.smcBatteryPowerW = smcBatteryPowerW
        self.notChargingReason = notChargingReason
        self.temperatureValid = temperatureValid
    }

    public var isTemperatureValid: Bool {
        if let temperatureValid { return temperatureValid }
        return temperatureC > -40.0 && temperatureC < 95.0 && temperatureC != 0.0
    }

    public var parsedNotChargingReason: NotChargingReason? {
        notChargingReason.map(NotChargingReason.init(rawValue:))
    }

    public var chargeDirection: ChargeDirection {
        let effectivePowerW: Double
        if let smcW = smcBatteryPowerW, abs(smcW) >= 0.05 {
            effectivePowerW = smcW
        } else {
            effectivePowerW = powerW
        }
        return ChargeDirection.detect(powerW: effectivePowerW, isCharging: isCharging)
    }

    /// Raw BMS capacity relative to design capacity (helps spot gauge calibration drift).
    public var rawHealthPercent: Double? {
        guard let rawMaxCapacityMAh, rawMaxCapacityMAh > 0, designCapacityMAh > 0 else { return nil }
        return (min(100.0, Double(rawMaxCapacityMAh) / Double(designCapacityMAh) * 100.0) * 10.0).rounded() / 10.0
    }

    /// What the Mac itself uses: the charger's power minus what goes into the battery, or plus what it gives.
    public var systemPowerW: Double? {
        guard externalConnected else {
            let fromBattery = max(0, -powerW)
            return fromBattery > 0.05 ? fromBattery : (systemLoadW ?? fromBattery)
        }
        return adapterPowerW.map { max(0, $0 - powerW) } ?? systemLoadW
    }

    /// Minutes until charging stops at `limit`. macOS only knows the time to a full battery.
    public func minutesToReach(_ limit: Int) -> Int? {
        guard isCharging, percentage < limit, maxCapacityMAh > 0, amperageA > 0 else { return nil }
        if limit >= 100, let minutesToFull { return minutesToFull }
        let missing = Double(limit - percentage) / 100 * Double(maxCapacityMAh)
        return Int((missing / (amperageA * 1000) * 60).rounded(.up))
    }
}

public enum TelemetryError: Error, LocalizedError, Sendable {
    case serviceNotFound
    case propertiesUnavailable

    public var errorDescription: String? {
        switch self {
        case .serviceNotFound:
            return "AppleSmartBattery service not found."
        case .propertiesUnavailable:
            return "Unable to read AppleSmartBattery properties."
        }
    }
}

public struct BatteryTelemetryReader: Sendable {
    private let smc: SMCClient?

    public init(smc: SMCClient? = nil) {
        self.smc = smc
    }

    public func readSnapshot() throws -> BatterySnapshot {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )
        guard service != 0 else {
            throw TelemetryError.serviceNotFound
        }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0)
        guard kr == kIOReturnSuccess, let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
            throw TelemetryError.propertiesUnavailable
        }

        let percentage = dict["CurrentCapacity"] as? Int ?? 0
        let externalConnected = dict["ExternalConnected"] as? Bool ?? false
        let liveMA = smc?.readBatteryCurrentMA()
        // Ignore a few mA of sensor noise while the battery is idle.
        let isCharging = liveMA.map { externalConnected && $0 > 50 } ?? (dict["IsCharging"] as? Bool ?? false)
        let fullyCharged = dict["FullyCharged"] as? Bool ?? false
        let cycleCount = dict["CycleCount"] as? Int ?? 0

        let rawTemp = dict["Temperature"] as? Int ?? 0
        let temperatureC: Double
        let temperatureValid: Bool
        if rawTemp > 20_000 {
            temperatureC = (Double(rawTemp) / 100.0) - 273.15
            temperatureValid = temperatureC > -40.0 && temperatureC < 95.0
        } else if rawTemp > 10_000 {
            temperatureC = (Double(rawTemp) / 10.0) - 273.15
            temperatureValid = temperatureC > -40.0 && temperatureC < 95.0
        } else if rawTemp > 0 {
            temperatureC = Double(rawTemp) / 100.0
            temperatureValid = temperatureC > -40.0 && temperatureC < 95.0
        } else if let smcTemp = (smc ?? SMCClient()).readBatteryTemperatureC() {
            temperatureC = smcTemp
            temperatureValid = smcTemp > -40.0 && smcTemp < 95.0
        } else {
            temperatureC = 0.0
            temperatureValid = false
        }

        let voltageMV = dict["Voltage"] as? Int ?? 0
        let voltageV = Double(voltageMV) / 1000.0

        let rawAmp = liveMA ?? (dict["InstantAmperage"] as? Int) ?? (dict["Amperage"] as? Int) ?? 0
        let amperageA = Double(rawAmp) / 1000.0
        let powerW = voltageV * amperageA

        let adapterDetails = dict["AdapterDetails"] as? [String: Any]
        let adapterWatts = adapterDetails?["Watts"] as? Int ?? 0

        let batteryData = dict["BatteryData"] as? [String: Any]
        let designCap = (batteryData?["DesignCapacity"] as? Int) ?? (dict["DesignCapacity"] as? Int) ?? 0
        let nominalCap = (batteryData?["NominalChargeCapacity"] as? Int)
            ?? (dict["NominalChargeCapacity"] as? Int)
            ?? (dict["AppleRawMaxCapacity"] as? Int)
            ?? 0

        let healthPercent: Double
        if designCap > 0 && nominalCap > 0 {
            healthPercent = min(100.0, (Double(nominalCap) / Double(designCap)) * 100.0)
        } else {
            healthPercent = Double(dict["MaxCapacity"] as? Int ?? 100)
        }

        // macOS reports 65535 while it has no estimate.
        func minutes(_ key: String) -> Int? { (dict[key] as? Int).flatMap { (1..<6000).contains($0) ? $0 : nil } }
        let rawCurrent = batteryData?["AppleRawCurrentCapacity"] as? Int ?? dict["AppleRawCurrentCapacity"] as? Int
        let rawMax = batteryData?["AppleRawMaxCapacity"] as? Int ?? dict["AppleRawMaxCapacity"] as? Int
        var hardwarePercentage: Double?
        if let rawCurrent, let rawMax, rawMax > 0 {
            hardwarePercentage = (min(100, Double(rawCurrent) / Double(rawMax) * 100) * 10).rounded() / 10
        }
        var adapter: AdapterInfo?
        if externalConnected, let adapterDetails {
            let name = adapterDetails["Name"] as? String ?? adapterDetails["Description"] as? String ?? ""
            let manufacturer = (adapterDetails["Manufacturer"] as? String)?.trimmingCharacters(in: .whitespaces)
            let hwVersion = (adapterDetails["HwVersion"] as? String)?.trimmingCharacters(in: .whitespaces)
            adapter = AdapterInfo(
                name: name.trimmingCharacters(in: .whitespaces),
                volts: Double(adapterDetails["AdapterVoltage"] as? Int ?? 0) / 1000,
                amps: Double(adapterDetails["Current"] as? Int ?? 0) / 1000,
                firmware: adapterDetails["FwVersion"] as? String,
                manufacturer: manufacturer?.isEmpty == true ? nil : manufacturer,
                hwVersion: hwVersion?.isEmpty == true ? nil : hwVersion
            )
        }

        let powerTelemetry = dict["PowerTelemetryData"] as? [String: Any]
        func wattsFromMilliwatts(_ key: String) -> Double? {
            guard let mw = powerTelemetry?[key] as? Int, (0...500_000).contains(mw) else { return nil }
            return (Double(mw) / 100.0).rounded() / 10.0
        }
        let smcAdapterPowerW = externalConnected
            ? smc?.readFloat("PDTR").map { (max(0, $0) * 10).rounded() / 10 }
            : nil
        let adapterPowerW = externalConnected ? (smcAdapterPowerW ?? wattsFromMilliwatts("SystemPowerIn")) : nil
        let smcSystemPowerW = smc?.readSystemPowerW()
        let smcBatteryPowerW = smc?.readBatteryPowerW()
        let notChargingReason = smc?.readNotChargingReason()?.rawValue
        let systemLoadW = smcSystemPowerW ?? wattsFromMilliwatts("SystemLoad")
        let designCycleCount = (dict["DesignCycleCount9C"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        let lifetime = Self.readPackLifetime(fallbackBatteryData: batteryData)

        return BatterySnapshot(
            percentage: percentage,
            isCharging: isCharging,
            externalConnected: externalConnected,
            fullyCharged: fullyCharged,
            temperatureC: (temperatureC * 10.0).rounded() / 10.0,
            voltageV: (voltageV * 100.0).rounded() / 100.0,
            amperageA: (amperageA * 100.0).rounded() / 100.0,
            powerW: (powerW * 10.0).rounded() / 10.0,
            adapterWatts: adapterWatts,
            cycleCount: cycleCount,
            healthPercent: (healthPercent * 10.0).rounded() / 10.0,
            designCapacityMAh: designCap,
            maxCapacityMAh: nominalCap,
            adapterPowerW: adapterPowerW,
            hardwarePercentage: hardwarePercentage,
            minutesToEmpty: externalConnected ? nil : minutes("AvgTimeToEmpty"),
            minutesToFull: isCharging ? minutes("AvgTimeToFull") : nil,
            adapter: adapter,
            rawMaxCapacityMAh: rawMax.flatMap { $0 > 0 ? $0 : nil },
            designCycleCount: designCycleCount,
            systemLoadW: systemLoadW,
            lifetimeMaxTempC: lifetime.maxTempC,
            lifetimeMinVoltageV: lifetime.minVoltageV,
            lifetimeMaxVoltageV: lifetime.maxVoltageV,
            smcBatteryPowerW: smcBatteryPowerW,
            notChargingReason: notChargingReason,
            temperatureValid: temperatureValid
        )
    }

    private static func readPackLifetime(
        fallbackBatteryData: [String: Any]?
    ) -> (maxTempC: Double?, minVoltageV: Double?, maxVoltageV: Double?) {
        var lifetimeDict = fallbackBatteryData?["LifetimeData"] as? [String: Any]
        if lifetimeDict == nil {
            let pack = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBatteryPack"))
            if pack != 0 {
                defer { IOObjectRelease(pack) }
                var propsRef: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(pack, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                   let packDict = propsRef?.takeRetainedValue() as? [String: Any],
                   let packBattery = packDict["BatteryData"] as? [String: Any] {
                    lifetimeDict = packBattery["LifetimeData"] as? [String: Any]
                }
            }
        }
        guard let lifetimeDict else { return (nil, nil, nil) }
        let maxTempC = (lifetimeDict["MaximumTemperature"] as? Int)
            .flatMap { (10...95).contains($0) ? Double($0) : nil }
        let minV = (lifetimeDict["MinimumPackVoltage"] as? Int)
            .flatMap { (5000...20000).contains($0) ? (Double($0) / 10.0).rounded() / 100.0 : nil }
        let maxV = (lifetimeDict["MaximumPackVoltage"] as? Int)
            .flatMap { (5000...25000).contains($0) ? (Double($0) / 10.0).rounded() / 100.0 : nil }
        return (maxTempC, minV, maxV)
    }
}
