import CSMC
import Foundation
import IOKit

public typealias SMCKeyData = SMCKeyData_t
public typealias SMCKeyDataKeyInfo = SMCKeyData_keyInfo_t

// MARK: - Domain Types

public enum ChargeControlBackend: String, Codable, Sendable {
    /// macOS 27+ firmware-enforced hysteresis keys (bfF0 / bfD0 / bfE0)
    case firmwareHysteresis
    /// macOS Tahoe 4-byte charging inhibit key (CHTE)
    case tahoeCHTE
    /// Legacy Apple Silicon 1-byte charging inhibit keys (CH0B + CH0C)
    case legacyCH0BC
    /// macOS 27+: the charge limit built into macOS, set to any level by the root helper
    case macOSLimit
    /// No writable SMC charging keys detected
    case unsupported
}

public enum AdapterControlBackend: String, Codable, Sendable {
    /// macOS Tahoe adapter inhibit key (CHIE: 0x00 enable, 0x08 disable)
    case tahoeCHIE
    /// Legacy Apple Silicon adapter inhibit key (CH0I / CH0J: 0x00 enable, 0x01 disable)
    case legacyCH0I
    case legacyCH0J
    case unsupported
}

public enum MagSafeLEDState: UInt8, Codable, Sendable {
    case system = 0x00
    case off = 0x01
    case green = 0x03
    case orange = 0x04
}

public struct NotChargingReason: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public static let batteryFull = NotChargingReason(rawValue: 1 << 0)
    public static let noCharger = NotChargingReason(rawValue: 1 << 7)
    public static let inhibitedCH0C = NotChargingReason(rawValue: 1 << 14)
    public static let inhibitedCH0BOrCH0K = NotChargingReason(rawValue: 1 << 15)
    public static let systemChargeLimit = NotChargingReason(rawValue: 1 << 24)
    public static let adapterDisabledCH0I = NotChargingReason(rawValue: 1 << 54)
    public static let adapterDisabledCH0J = NotChargingReason(rawValue: 1 << 55)

    private static let holdMask: NotChargingReason = [
        .inhibitedCH0C,
        .inhibitedCH0BOrCH0K,
        .systemChargeLimit,
        .adapterDisabledCH0I,
        .adapterDisabledCH0J
    ]

    public var holdsChargeBack: Bool {
        !intersection(Self.holdMask).isEmpty
    }
}

public struct SMCKeyInfoSnapshot: Codable, Sendable, Equatable {
    public let key: String
    public let dataSize: UInt32
    public let dataType: String
    public let valueHex: String?

    public init(key: String, dataSize: UInt32, dataType: String, valueHex: String?) {
        self.key = key
        self.dataSize = dataSize
        self.dataType = dataType
        self.valueHex = valueHex
    }
}

public struct SMCCapabilities: Codable, Sendable, Equatable {
    public let chargeBackend: ChargeControlBackend
    public let adapterBackend: AdapterControlBackend
    public let supportsMagSafeLED: Bool
    public let probedKeys: [SMCKeyInfoSnapshot]

    public init(
        chargeBackend: ChargeControlBackend,
        adapterBackend: AdapterControlBackend,
        supportsMagSafeLED: Bool,
        probedKeys: [SMCKeyInfoSnapshot]
    ) {
        self.chargeBackend = chargeBackend
        self.adapterBackend = adapterBackend
        self.supportsMagSafeLED = supportsMagSafeLED
        self.probedKeys = probedKeys
    }

    /// With a limit below the charge, macOS runs the Mac from the battery even when plugged in.
    public var canDischarge: Bool { adapterBackend != .unsupported || chargeBackend == .macOSLimit }

    public var holdFloor: Int? {
        chargeBackend == .firmwareHysteresis ? SMCClient.firmwareInhibitWindow.upper : nil
    }

    public func holdTarget(for percent: Int) -> Int {
        max(holdFloor ?? BatteryPolicyEngine.lowestLimit, min(100, percent))
    }

    public func usingMacOSLimit() -> SMCCapabilities {
        SMCCapabilities(
            chargeBackend: .macOSLimit, adapterBackend: .unsupported,
            supportsMagSafeLED: supportsMagSafeLED, probedKeys: probedKeys
        )
    }
}

public enum SMCError: Error, LocalizedError, Sendable {
    case serviceNotFound
    case openFailed(kern_return_t)
    case callFailed(key: String, kernReturn: kern_return_t)
    case smcResultError(key: String, code: UInt8)
    case invalidKeyLength(String)
    case unsupportedCapability(String)
    case unexpectedDataSize(key: String, expected: Int, actual: Int)

    public var errorDescription: String? {
        switch self {
        case .serviceNotFound:
            return "AppleSMC IOKit service not found."
        case .openFailed(let kr):
            return String(format: "Failed to open AppleSMC service (0x%08x).", kr)
        case .callFailed(let key, let kr):
            return String(format: "SMC call failed for key '%@' (0x%08x).", key, kr)
        case .smcResultError(let key, let code):
            return String(format: "SMC returned error 0x%02x for key '%@'.", code, key)
        case .invalidKeyLength(let key):
            return "SMC key must be exactly 4 ASCII characters: '\(key)'."
        case .unsupportedCapability(let detail):
            return "Unsupported SMC capability: \(detail)"
        case .unexpectedDataSize(let key, let expected, let actual):
            return "SMC key '\(key)' returned \(actual) bytes, expected \(expected)."
        }
    }
}

public protocol SMCControlling: Sendable {
    func probeCapabilities() throws -> SMCCapabilities
    func setChargingEnabled(_ enabled: Bool) throws
    func setFirmwareChargeLimit(lower: Int, upper: Int) throws
    func disableFirmwareChargeLimit() throws
    func setAdapterEnabled(_ enabled: Bool) throws
    func setMagSafeLED(_ state: MagSafeLEDState) throws
    func restoreDefaultCharging() throws
}

// MARK: - AppleSMC Client

public final class SMCClient: SMCControlling, @unchecked Sendable {
    private static let kSMCHandleYPCEvent: UInt32 = 2
    private static let kSMCCmdReadBytes: UInt8 = 5
    private static let kSMCCmdWriteBytes: UInt8 = 6
    private static let kSMCCmdReadKeyInfo: UInt8 = 9

    public static let knownBatteryKeys: [String] = [
        "bfF0", "bfD0", "bfE0",
        "CHTE", "CH0B", "CH0C",
        "CHIE", "CH0I", "CH0J",
        "CHNC", "PSTR", "SBAP",
        "ACLC", "AC-W", "BUIC",
        "B0AC", "B0AV", "PPBR",
        "TB0T", "TB1T", "TB2T"
    ]

    public static let firmwareInhibitWindow = (lower: 45, upper: 50)

    private let lock = NSLock()
    private var connection: io_connect_t = 0
    private var cachedCapabilities: SMCCapabilities?

    public init() {}

    deinit {
        close()
    }

    public func open() throws {
        lock.lock()
        defer { lock.unlock() }
        try openLocked()
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if connection != 0 {
            IOServiceClose(connection)
            connection = 0
        }
    }

    private func openLocked() throws {
        if connection != 0 { return }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else {
            throw SMCError.serviceNotFound
        }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == kIOReturnSuccess else {
            throw SMCError.openFailed(kr)
        }
        self.connection = conn
    }

    public static func fourCC(_ key: String) throws -> UInt32 {
        let utf8 = Array(key.utf8)
        guard utf8.count == 4 else {
            throw SMCError.invalidKeyLength(key)
        }
        return (UInt32(utf8[0]) << 24)
            | (UInt32(utf8[1]) << 16)
            | (UInt32(utf8[2]) << 8)
            | UInt32(utf8[3])
    }

    public static func decodeFourCC(_ code: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xff),
            UInt8((code >> 16) & 0xff),
            UInt8((code >> 8) & 0xff),
            UInt8(code & 0xff)
        ]
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .controlCharacters) ?? ""
    }

    private func callSMCLocked(input: SMCKeyData, keyName: String) throws -> SMCKeyData {
        try openLocked()
        var inputStruct = input
        var outputStruct = SMCKeyData()
        let structSize = MemoryLayout<SMCKeyData>.size
        var outputSize = structSize

        let kr = IOConnectCallStructMethod(
            connection,
            Self.kSMCHandleYPCEvent,
            &inputStruct,
            structSize,
            &outputStruct,
            &outputSize
        )
        guard kr == kIOReturnSuccess else {
            throw SMCError.callFailed(key: keyName, kernReturn: kr)
        }
        guard outputStruct.result == 0 else {
            throw SMCError.smcResultError(key: keyName, code: outputStruct.result)
        }
        return outputStruct
    }

    public func readKeyInfo(_ key: String) throws -> SMCKeyDataKeyInfo {
        lock.lock()
        defer { lock.unlock() }
        var input = SMCKeyData()
        input.key = try Self.fourCC(key)
        input.data8 = Self.kSMCCmdReadKeyInfo
        let out = try callSMCLocked(input: input, keyName: key)
        return out.keyInfo
    }

    public func readBytes(_ key: String) throws -> (info: SMCKeyDataKeyInfo, bytes: [UInt8]) {
        lock.lock()
        defer { lock.unlock() }
        let code = try Self.fourCC(key)

        var infoReq = SMCKeyData()
        infoReq.key = code
        infoReq.data8 = Self.kSMCCmdReadKeyInfo
        let infoOut = try callSMCLocked(input: infoReq, keyName: key)
        let size = Int(infoOut.keyInfo.dataSize)
        guard size > 0 && size <= 32 else {
            return (infoOut.keyInfo, [])
        }

        var readReq = SMCKeyData()
        readReq.key = code
        readReq.keyInfo.dataSize = infoOut.keyInfo.dataSize
        readReq.data8 = Self.kSMCCmdReadBytes
        let readOut = try callSMCLocked(input: readReq, keyName: key)

        let raw = withUnsafeBytes(of: readOut.bytes) { Array($0.prefix(size)) }
        return (infoOut.keyInfo, raw)
    }

    public func writeBytes(_ key: String, bytes: [UInt8]) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !bytes.isEmpty && bytes.count <= 32 else {
            throw SMCError.unexpectedDataSize(key: key, expected: 1, actual: bytes.count)
        }
        let code = try Self.fourCC(key)
        var req = SMCKeyData()
        req.key = code
        req.keyInfo.dataSize = UInt32(bytes.count)
        req.data8 = Self.kSMCCmdWriteBytes

        withUnsafeMutableBytes(of: &req.bytes) { dest in
            for (index, byte) in bytes.enumerated() {
                dest[index] = byte
            }
        }
        _ = try callSMCLocked(input: req, keyName: key)
    }

    public func probeCapabilities() throws -> SMCCapabilities {
        var snapshots: [SMCKeyInfoSnapshot] = []
        var available = Set<String>()
        let notPrivileged = kern_return_t(bitPattern: 0xe00002c1)

        for key in Self.knownBatteryKeys {
            do {
                let (info, bytes) = try readBytes(key)
                if info.dataSize > 0 {
                    available.insert(key)
                    let hex = bytes.map { String(format: "%02x", $0) }.joined()
                    snapshots.append(
                        SMCKeyInfoSnapshot(
                            key: key,
                            dataSize: info.dataSize,
                            dataType: Self.decodeFourCC(info.dataType),
                            valueHex: hex
                        )
                    )
                }
            } catch SMCError.callFailed(_, let kr) where kr == notPrivileged {
                // Key exists but macOS refuses access (e.g. bfF0/bfD0/bfE0 on macOS 27+),
                // so it must not count as usable.
                snapshots.append(
                    SMCKeyInfoSnapshot(
                        key: key,
                        dataSize: 0,
                        dataType: "restricted",
                        valueHex: nil
                    )
                )
            } catch {
                continue
            }
        }

        let chargeBackend: ChargeControlBackend
        if available.contains("bfF0") && available.contains("bfD0") && available.contains("bfE0") {
            chargeBackend = .firmwareHysteresis
        } else if available.contains("CHTE") {
            chargeBackend = .tahoeCHTE
        } else if available.contains("CH0B") && available.contains("CH0C") {
            chargeBackend = .legacyCH0BC
        } else {
            chargeBackend = .unsupported
        }

        let adapterBackend: AdapterControlBackend
        if available.contains("CHIE") {
            adapterBackend = .tahoeCHIE
        } else if available.contains("CH0I") {
            adapterBackend = .legacyCH0I
        } else if available.contains("CH0J") {
            adapterBackend = .legacyCH0J
        } else {
            adapterBackend = .unsupported
        }

        let caps = SMCCapabilities(
            chargeBackend: chargeBackend,
            adapterBackend: adapterBackend,
            supportsMagSafeLED: available.contains("ACLC"),
            probedKeys: snapshots
        )
        lock.lock()
        self.cachedCapabilities = caps
        lock.unlock()
        return caps
    }

    private func capabilities() throws -> SMCCapabilities {
        lock.lock()
        let existing = cachedCapabilities
        lock.unlock()
        if let existing { return existing }
        return try probeCapabilities()
    }

    public func setChargingEnabled(_ enabled: Bool) throws {
        let caps = try capabilities()
        switch caps.chargeBackend {
        case .legacyCH0BC:
            let byte: UInt8 = enabled ? 0x00 : 0x02
            try writeBytes("CH0B", bytes: [byte])
            try writeBytes("CH0C", bytes: [byte])
        case .tahoeCHTE:
            let payload: [UInt8] = enabled ? [0x00, 0x00, 0x00, 0x00] : [0x01, 0x00, 0x00, 0x00]
            try writeBytes("CHTE", bytes: payload)
        case .firmwareHysteresis:
            if enabled {
                try disableFirmwareChargeLimit()
            } else {
                // Use firmware hysteresis with minimal window below current charge via setFirmwareChargeLimit
                try writeBytes("bfF0", bytes: [0x00])
                try writeBytes("bfD0", bytes: Self.uint32LE(UInt32(Self.firmwareInhibitWindow.upper)))
                try writeBytes("bfE0", bytes: Self.uint32LE(UInt32(Self.firmwareInhibitWindow.lower)))
                try writeBytes("bfF0", bytes: [0x02])
            }
        case .macOSLimit, .unsupported:
            throw SMCError.unsupportedCapability("No supported charging control SMC keys found.")
        }
    }

    public func setFirmwareChargeLimit(lower: Int, upper: Int) throws {
        try setFirmwareChargeLimit(lower: lower, upper: upper, force: false)
    }

    public func setFirmwareChargeLimit(lower: Int, upper: Int, force: Bool) throws {
        let caps = try capabilities()
        guard caps.chargeBackend == .firmwareHysteresis else {
            throw SMCError.unsupportedCapability("Firmware hysteresis keys (bfF0/bfD0/bfE0) not available.")
        }
        let clampedUpper = max(50, min(100, upper))
        let clampedLower = max(40, min(clampedUpper - 1, lower))

        if !force, let current = readFirmwareChargeLimit(),
           current.active && current.lower == clampedLower && current.upper == clampedUpper {
            return
        }

        // Firmware requires: deactivate -> write upper -> write lower -> activate
        try writeBytes("bfF0", bytes: [0x00])
        try writeBytes("bfD0", bytes: Self.uint32LE(UInt32(clampedUpper)))
        try writeBytes("bfE0", bytes: Self.uint32LE(UInt32(clampedLower)))
        try writeBytes("bfF0", bytes: [0x02])
    }

    public func disableFirmwareChargeLimit() throws {
        let caps = try capabilities()
        guard caps.chargeBackend == .firmwareHysteresis else { return }
        try writeBytes("bfF0", bytes: [0x00])
    }

    public func setAdapterEnabled(_ enabled: Bool) throws {
        let caps = try capabilities()
        switch caps.adapterBackend {
        case .tahoeCHIE:
            try writeBytes("CHIE", bytes: [enabled ? 0x00 : 0x08])
        case .legacyCH0I:
            try writeBytes("CH0I", bytes: [enabled ? 0x00 : 0x01])
        case .legacyCH0J:
            try writeBytes("CH0J", bytes: [enabled ? 0x00 : 0x01])
        case .unsupported:
            throw SMCError.unsupportedCapability("No supported adapter control SMC keys found.")
        }
    }

    public func setMagSafeLED(_ state: MagSafeLEDState) throws {
        let caps = try capabilities()
        guard caps.supportsMagSafeLED else { return }
        try writeBytes("ACLC", bytes: [state.rawValue])
    }

    public func restoreDefaultCharging() throws {
        let caps = try capabilities()
        if caps.adapterBackend != .unsupported {
            try? setAdapterEnabled(true)
        }
        switch caps.chargeBackend {
        case .firmwareHysteresis:
            try? disableFirmwareChargeLimit()
        case .tahoeCHTE, .legacyCH0BC:
            try? setChargingEnabled(true)
        case .macOSLimit, .unsupported:
            break
        }
        if caps.supportsMagSafeLED {
            try? setMagSafeLED(.system)
        }
    }

    public func readMagSafeLED() -> UInt8? {
        (try? readBytes("ACLC"))?.bytes.first
    }

    public func readBatteryTemperatureC() -> Double? {
        var readings: [Double] = []
        for key in ["TB0T", "TB1T", "TB2T"] {
            guard let (info, bytes) = try? readBytes(key), !bytes.isEmpty else { continue }
            let typeStr = Self.decodeFourCC(info.dataType).trimmingCharacters(in: .whitespaces)
            let temp: Double?
            if typeStr == "flt" && bytes.count == 4 {
                let bits = UInt32(bytes[0])
                    | (UInt32(bytes[1]) << 8)
                    | (UInt32(bytes[2]) << 16)
                    | (UInt32(bytes[3]) << 24)
                temp = Double(Float(bitPattern: bits))
            } else if typeStr == "sp78" && bytes.count == 2 {
                let signed = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
                temp = Double(signed) / 256.0
            } else {
                temp = nil
            }
            if let temp, temp > -40.0 && temp < 95.0 {
                readings.append(temp)
            }
        }
        guard !readings.isEmpty else { return nil }
        let avg = readings.reduce(0, +) / Double(readings.count)
        return (avg * 10.0).rounded() / 10.0
    }

    public func readFloat(_ key: String) -> Double? {
        guard let (info, bytes) = try? readBytes(key), bytes.count == 4,
              Self.decodeFourCC(info.dataType).trimmingCharacters(in: .whitespaces) == "flt" else { return nil }
        let value = Double(Float(bitPattern: Self.decodeUInt32LE(bytes)))
        return value.isFinite ? value : nil
    }

    public func readSystemPowerW() -> Double? {
        guard let value = readFloat("PSTR"), value >= 0.0, value <= 500.0 else { return nil }
        return (value * 10.0).rounded() / 10.0
    }

    public static func normalizeBatteryPowerW(rawSBAP value: Double) -> Double? {
        guard value.isFinite, abs(value) <= 500.0 else { return nil }
        let normalized = -value
        let rounded = (normalized * 10.0).rounded() / 10.0
        return abs(rounded) < 0.05 ? 0.0 : rounded
    }

    public func readBatteryPowerW() -> Double? {
        guard let value = readFloat("SBAP") else { return nil }
        return Self.normalizeBatteryPowerW(rawSBAP: value)
    }

    public func readNotChargingReason() -> NotChargingReason? {
        guard let (_, bytes) = try? readBytes("CHNC"),
              let raw = Self.decodeUInt64LE(bytes) else { return nil }
        return NotChargingReason(rawValue: raw)
    }

    public static func decodeUInt64LE(_ bytes: [UInt8]) -> UInt64? {
        guard bytes.count == 8 else { return nil }
        var result: UInt64 = 0
        for (index, byte) in bytes.enumerated() {
            result |= UInt64(byte) << UInt64(index * 8)
        }
        return result
    }

    /// Live battery current, positive while charging. IORegistry refreshes its copy only about once a minute.
    public func readBatteryCurrentMA() -> Int? {
        guard let (info, bytes) = try? readBytes("B0AC"), bytes.count == 2,
              Self.decodeFourCC(info.dataType).trimmingCharacters(in: .whitespaces) == "si16"
        else { return nil }
        return Int(Int16(bitPattern: UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)))
    }

    public func readFirmwareChargeLimit() -> (active: Bool, lower: Int, upper: Int)? {
        guard let (_, actBytes) = try? readBytes("bfF0"), actBytes.count == 1,
              let (_, upBytes) = try? readBytes("bfD0"), upBytes.count == 4,
              let (_, loBytes) = try? readBytes("bfE0"), loBytes.count == 4
        else { return nil }
        let upper = Int(Self.decodeUInt32LE(upBytes))
        let lower = Int(Self.decodeUInt32LE(loBytes))
        return (active: actBytes[0] == 0x02, lower: lower, upper: upper)
    }

    private static func uint32LE(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 24) & 0xff)
        ]
    }

    private static func decodeUInt32LE(_ bytes: [UInt8]) -> UInt32 {
        UInt32(bytes[0])
            | (UInt32(bytes[1]) << 8)
            | (UInt32(bytes[2]) << 16)
            | (UInt32(bytes[3]) << 24)
    }
}
