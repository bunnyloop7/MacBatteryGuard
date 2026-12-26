import Darwin
import Foundation

public enum HelperConstants {
    public static let socketPath = "/var/run/macbatteryguard.sock"
    public static let daemonSettingsPath = "/Library/Application Support/MacBatteryGuard/settings.json"
    public static let launchDaemonLabel = "com.bunnyloop7.macbatteryguardd"
    /// Raised whenever app and helper would misunderstand each other, so the app can ask for a reinstall.
    public static let protocolVersion = 4
}

public enum HelperCommand: Codable, Sendable {
    case status
    case probe
    case applySettings(AppSettings)
    case startTopUp
    case startTopUpTarget(Int)
    case cancelTopUp
    case startCalibration
    case pauseCalibration
    case resumeCalibration
    case cancelCalibration
    /// Keeps the battery at this level or lower until `resumeCharging` or unplugging.
    case hold(Int)
    case resumeCharging
    case setLimit(Int)
    case setAutoOptimal
    case setLowPower(Bool)
    case setPowerMode(PowerModeLevel)
    case restoreDefault
}

public struct DaemonStatusPayload: Codable, Sendable {
    public let daemonVersion: String
    public let isRunningAsRoot: Bool
    public let snapshot: BatterySnapshot
    public let capabilities: SMCCapabilities
    public let decision: PolicyDecision
    public let settings: AppSettings
    public let conflicts: [String]
    public let lastHardwareError: String?
    public let protocolVersion: Int
    /// False once macOS refused a limit below 80%.
    public let acceptsLowLimits: Bool
    public let powerMode: PowerModeState?
    public let powerCapabilities: PowerModeCapabilities?
    public let calibrationStartedAt: Date?
    public let isMacOSCalibrating: Bool
    public let topUpTarget: Int?
    public let isCalibrationPaused: Bool
    public let chargeHoldDriftWarning: Bool
    public let settingsRevision: Int
    public let daemonEpoch: String
    public let executedScheduleKeys: [String]
    public let calibrationStallWarning: Bool
    public let isColdPaused: Bool

    public init(
        daemonVersion: String,
        isRunningAsRoot: Bool,
        snapshot: BatterySnapshot,
        capabilities: SMCCapabilities,
        decision: PolicyDecision,
        settings: AppSettings,
        conflicts: [String],
        lastHardwareError: String?,
        acceptsLowLimits: Bool = true,
        powerMode: PowerModeState? = nil,
        powerCapabilities: PowerModeCapabilities? = nil,
        calibrationStartedAt: Date? = nil,
        isMacOSCalibrating: Bool = false,
        topUpTarget: Int? = nil,
        isCalibrationPaused: Bool = false,
        chargeHoldDriftWarning: Bool = false,
        settingsRevision: Int = 0,
        daemonEpoch: String = "",
        executedScheduleKeys: [String] = [],
        calibrationStallWarning: Bool = false,
        isColdPaused: Bool = false
    ) {
        self.daemonVersion = daemonVersion
        self.isRunningAsRoot = isRunningAsRoot
        self.snapshot = snapshot
        self.capabilities = capabilities
        self.decision = decision
        self.settings = settings
        self.conflicts = conflicts
        self.lastHardwareError = lastHardwareError
        self.protocolVersion = HelperConstants.protocolVersion
        self.acceptsLowLimits = acceptsLowLimits
        self.powerMode = powerMode
        self.powerCapabilities = powerCapabilities
        self.calibrationStartedAt = calibrationStartedAt
        self.isMacOSCalibrating = isMacOSCalibrating
        self.topUpTarget = topUpTarget
        self.isCalibrationPaused = isCalibrationPaused
        self.chargeHoldDriftWarning = chargeHoldDriftWarning
        self.settingsRevision = settingsRevision
        self.daemonEpoch = daemonEpoch
        self.executedScheduleKeys = executedScheduleKeys
        self.calibrationStallWarning = calibrationStallWarning
        self.isColdPaused = isColdPaused
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        daemonVersion = try box.decode(String.self, forKey: .daemonVersion)
        isRunningAsRoot = try box.decode(Bool.self, forKey: .isRunningAsRoot)
        snapshot = try box.decode(BatterySnapshot.self, forKey: .snapshot)
        capabilities = try box.decode(SMCCapabilities.self, forKey: .capabilities)
        decision = try box.decode(PolicyDecision.self, forKey: .decision)
        settings = try box.decode(AppSettings.self, forKey: .settings)
        conflicts = (try? box.decodeIfPresent([String].self, forKey: .conflicts)) ?? []
        lastHardwareError = try? box.decodeIfPresent(String.self, forKey: .lastHardwareError)
        protocolVersion = (try? box.decodeIfPresent(Int.self, forKey: .protocolVersion)) ?? HelperConstants.protocolVersion
        acceptsLowLimits = (try? box.decodeIfPresent(Bool.self, forKey: .acceptsLowLimits)) ?? true
        powerMode = try? box.decodeIfPresent(PowerModeState.self, forKey: .powerMode)
        powerCapabilities = try? box.decodeIfPresent(PowerModeCapabilities.self, forKey: .powerCapabilities)
        calibrationStartedAt = try? box.decodeIfPresent(Date.self, forKey: .calibrationStartedAt)
        isMacOSCalibrating = (try? box.decodeIfPresent(Bool.self, forKey: .isMacOSCalibrating)) ?? false
        topUpTarget = try? box.decodeIfPresent(Int.self, forKey: .topUpTarget)
        isCalibrationPaused = (try? box.decodeIfPresent(Bool.self, forKey: .isCalibrationPaused)) ?? false
        chargeHoldDriftWarning = (try? box.decodeIfPresent(Bool.self, forKey: .chargeHoldDriftWarning)) ?? false
        settingsRevision = (try? box.decodeIfPresent(Int.self, forKey: .settingsRevision)) ?? 0
        daemonEpoch = (try? box.decodeIfPresent(String.self, forKey: .daemonEpoch)) ?? ""
        executedScheduleKeys = (try? box.decodeIfPresent([String].self, forKey: .executedScheduleKeys)) ?? []
        calibrationStallWarning = (try? box.decodeIfPresent(Bool.self, forKey: .calibrationStallWarning)) ?? false
        isColdPaused = (try? box.decodeIfPresent(Bool.self, forKey: .isColdPaused)) ?? false
    }
}

public struct HelperResponse: Codable, Sendable {
    public let ok: Bool
    public let message: String?
    public let status: DaemonStatusPayload?
    public let capabilities: SMCCapabilities?

    public init(
        ok: Bool,
        message: String? = nil,
        status: DaemonStatusPayload? = nil,
        capabilities: SMCCapabilities? = nil
    ) {
        self.ok = ok
        self.message = message
        self.status = status
        self.capabilities = capabilities
    }
}

public enum HelperIPCError: Error, LocalizedError, Sendable {
    case socketCreateFailed(Int32)
    case connectFailed(Int32)
    case writeFailed
    case readFailed
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .socketCreateFailed(let err):
            return "Failed to create Unix socket (errno \(err))."
        case .connectFailed(let err):
            return "Helper daemon not reachable at \(HelperConstants.socketPath) (errno \(err))."
        case .writeFailed:
            return "Failed to send command to helper daemon."
        case .readFailed:
            return "Failed to read response from helper daemon."
        case .invalidResponse:
            return "Received malformed JSON response from helper daemon."
        }
    }
}

public final class HelperIPCClient: Sendable {
    public let socketPath: String

    public init(socketPath: String = HelperConstants.socketPath) {
        self.socketPath = socketPath
    }

    public func send(_ command: HelperCommand) throws -> HelperResponse {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw HelperIPCError.socketCreateFailed(errno)
        }
        defer { Darwin.close(fd) }

        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        guard pathBytes.count <= maxLen else {
            throw HelperIPCError.connectFailed(ENAMETOOLONG)
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            for (i, b) in pathBytes.enumerated() {
                dest[i] = b
            }
            dest[pathBytes.count] = 0
        }

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else {
            throw HelperIPCError.connectFailed(errno)
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var payload = try encoder.encode(command)
        payload.append(0x0A) // newline delimiter

        let sent = payload.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var total = 0
            while total < payload.count {
                let n = Darwin.write(fd, base.advanced(by: total), payload.count - total)
                if n <= 0 { return false }
                total += n
            }
            return true
        }
        guard sent else {
            throw HelperIPCError.writeFailed
        }
        Darwin.shutdown(fd, SHUT_WR)

        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n > 0 {
                received.append(contentsOf: buffer.prefix(n))
            } else if n == 0 {
                break
            } else {
                throw HelperIPCError.readFailed
            }
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let response = try? decoder.decode(HelperResponse.self, from: received) else {
            throw HelperIPCError.invalidResponse
        }
        return response
    }
}
