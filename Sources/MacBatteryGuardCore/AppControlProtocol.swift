import Darwin
import Foundation

public enum AppControlConstants {
    public static let protocolVersion = 1
    public static let schemaVersion = 1
    public static let maxRequestBytes = 64 * 1024
    public static let maxSocketPathBytes = 103
    public static let exitCodeAppUnreachable: Int32 = 69

    /// Resolves `<pw_dir>/Library/Caches/com.bunnyloop7.mbg/app.sock` using `getpwuid` rather than `$HOME`
    /// so agent sandboxes with customized environment variables still reach the logged-in user's app socket.
    public static func defaultSocketPath() throws -> String {
        guard let pw = getpwuid(getuid()), let dirPtr = pw.pointee.pw_dir else {
            throw AppControlError.userHomeUnavailable
        }
        let home = String(cString: dirPtr)
        let path = "\(home)/Library/Caches/com.bunnyloop7.mbg/app.sock"
        guard path.utf8.count <= maxSocketPathBytes else {
            throw AppControlError.socketPathTooLong(path.utf8.count)
        }
        return path
    }

    /// Creates the parent directory with `0700` permissions and verifies via `lstat` that it is a real
    /// directory owned by the current effective UID (never a symlink or another user's folder).
    public static func prepareSecureParentDirectory(for socketPath: String) throws {
        let parent = (socketPath as NSString).deletingLastPathComponent
        guard !parent.isEmpty else { throw AppControlError.insecureSocketDirectory("Empty parent path") }
        let fm = FileManager.default
        if !fm.fileExists(atPath: parent) {
            try fm.createDirectory(
                atPath: parent,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: Int(0o700))]
            )
        }
        var st = stat()
        guard lstat(parent, &st) == 0 else {
            throw AppControlError.insecureSocketDirectory("lstat failed (errno \(errno))")
        }
        let fileType = st.st_mode & S_IFMT
        guard fileType == S_IFDIR else {
            throw AppControlError.insecureSocketDirectory("Parent path is not a real directory (symlink or non-dir)")
        }
        guard st.st_uid == geteuid() else {
            throw AppControlError.insecureSocketDirectory("Parent directory is not owned by current user")
        }
        if (st.st_mode & 0o077) != 0 {
            _ = chmod(parent, 0o700)
        }
    }

    public static func isPeerSameUser(_ fd: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return false }
        return uid == geteuid()
    }

    public static func setNoSigPipe(_ fd: Int32) {
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    public static func configureTimeouts(_ fd: Int32, seconds: Int = 3) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }
}

public enum AppControlError: Error, LocalizedError, Sendable, Equatable {
    case userHomeUnavailable
    case socketPathTooLong(Int)
    case insecureSocketDirectory(String)
    case liveServerExists
    case socketCreateFailed(Int32)
    case bindFailed(Int32)
    case listenFailed(Int32)
    case connectFailed(Int32)
    case peerUIDMismatch
    case writeFailed
    case readFailed
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .userHomeUnavailable:
            return "Could not resolve current user home directory via getpwuid."
        case .socketPathTooLong(let bytes):
            return "Unix socket path exceeds macOS limit (\(bytes) > \(AppControlConstants.maxSocketPathBytes) bytes)."
        case .insecureSocketDirectory(let detail):
            return "Socket parent directory failed security verification: \(detail)."
        case .liveServerExists:
            return "Another live MacBatteryGuard instance is already listening on the app socket."
        case .socketCreateFailed(let err):
            return "Failed to create Unix socket (errno \(err))."
        case .bindFailed(let err):
            return "Failed to bind app control socket (errno \(err))."
        case .listenFailed(let err):
            return "Failed to listen on app control socket (errno \(err))."
        case .connectFailed(let err):
            return "MacBatteryGuard app is not reachable (errno \(err))."
        case .peerUIDMismatch:
            return "Refused socket connection: peer UID does not match current user."
        case .writeFailed:
            return "Failed to write request to MacBatteryGuard app."
        case .readFailed:
            return "Failed to read response from MacBatteryGuard app."
        case .invalidResponse:
            return "Received malformed JSON response from MacBatteryGuard app."
        }
    }
}

public enum AppControlCommand: Codable, Sendable, Equatable {
    case awakeStatus
    case awakeEnsure(minutes: Int?, keepDisplayAwake: Bool?, allowClosedLidDisplay: Bool?)
    case awakeStart(minutes: Int?, keepDisplayAwake: Bool?, allowClosedLidDisplay: Bool?)
    case awakeStop(sessionId: String?, force: Bool)
    case awakePreflight
    case awakeDisplay(keepDisplayAwake: Bool, allowClosedLidDisplay: Bool?)
}

public struct AwakeStatusPayload: Codable, Sendable, Equatable {
    public let active: Bool
    public let protected: Bool
    public let isHoldingLid: Bool
    public let isKeepingDisplayAwake: Bool
    public let allowsClosedLidDisplay: Bool
    public let lastDimStatus: DimStatus
    public let manualSessionActive: Bool
    public let sessionId: String?
    public let endsAt: Date?
    public let workingAgents: [String]
    public let customTriggersActive: Bool
    public let lidClosed: Bool
    public let hasExternalDisplay: Bool
    public let onACPower: Bool
    public let batteryPercentage: Int
    public let batteryTemperatureC: Double
    public let lowBatteryCutoff: Int
    public let safetyAutoStop: Bool
    public let stopOnUnplug: Bool
    public let safetyBlocker: String?
    public let conflicts: [String]
    public let appVersion: String

    public init(
        active: Bool,
        protected: Bool,
        isHoldingLid: Bool,
        isKeepingDisplayAwake: Bool,
        allowsClosedLidDisplay: Bool,
        lastDimStatus: DimStatus,
        manualSessionActive: Bool,
        sessionId: String?,
        endsAt: Date?,
        workingAgents: [String],
        customTriggersActive: Bool,
        lidClosed: Bool,
        hasExternalDisplay: Bool,
        onACPower: Bool,
        batteryPercentage: Int,
        batteryTemperatureC: Double,
        lowBatteryCutoff: Int,
        safetyAutoStop: Bool,
        stopOnUnplug: Bool,
        safetyBlocker: String?,
        conflicts: [String],
        appVersion: String
    ) {
        self.active = active
        self.protected = protected
        self.isHoldingLid = isHoldingLid
        self.isKeepingDisplayAwake = isKeepingDisplayAwake
        self.allowsClosedLidDisplay = allowsClosedLidDisplay
        self.lastDimStatus = lastDimStatus
        self.manualSessionActive = manualSessionActive
        self.sessionId = sessionId
        self.endsAt = endsAt
        self.workingAgents = workingAgents
        self.customTriggersActive = customTriggersActive
        self.lidClosed = lidClosed
        self.hasExternalDisplay = hasExternalDisplay
        self.onACPower = onACPower
        self.batteryPercentage = batteryPercentage
        self.batteryTemperatureC = batteryTemperatureC
        self.lowBatteryCutoff = lowBatteryCutoff
        self.safetyAutoStop = safetyAutoStop
        self.stopOnUnplug = stopOnUnplug
        self.safetyBlocker = safetyBlocker
        self.conflicts = conflicts
        self.appVersion = appVersion
    }
}

public struct AwakePreflightPayload: Codable, Sendable, Equatable {
    public let readyToCloseLid: Bool
    public let blockers: [String]
    public let nextSteps: [String]
    public let status: AwakeStatusPayload

    public init(readyToCloseLid: Bool, blockers: [String], nextSteps: [String], status: AwakeStatusPayload) {
        self.readyToCloseLid = readyToCloseLid
        self.blockers = blockers
        self.nextSteps = nextSteps
        self.status = status
    }

    public static func evaluate(status: AwakeStatusPayload) -> AwakePreflightPayload {
        var blockers: [String] = []
        var nextSteps: [String] = []

        if status.lidClosed {
            blockers.append("ALREADY_CLOSED")
            nextSteps.append("Lid is already closed; use `awake status --json` to monitor protection.")
        }
        if let safety = status.safetyBlocker {
            blockers.append(safety)
            switch safety {
            case "OVERHEATED":
                nextSteps.append("Wait for the MacBook to cool down before closing the lid.")
            case "LOW_BATTERY":
                nextSteps.append("Connect a charger or charge above \(status.lowBatteryCutoff)% before closing the lid.")
            case "UNPLUGGED":
                nextSteps.append("Connect a charger or turn off 'Stop on unplug' in the Awake tab.")
            default:
                nextSteps.append("Resolve safety cutoff (\(safety)) before closing the lid.")
            }
        }
        if !status.active {
            blockers.append("NOT_PROTECTED")
            nextSteps.append("Run `awake ensure 2h --json` (or start a session in MacBatteryGuard) before closing the lid.")
        } else if !status.isHoldingLid {
            blockers.append("LID_HOLD_INACTIVE")
            nextSteps.append("Enable closed-lid sleep prevention or run `awake ensure 2h --json` so IOKit lid-hold is active.")
        }
        if !status.conflicts.isEmpty {
            blockers.append("BATTERY_CONFLICT")
            nextSteps.append("Quit conflicting battery utilities (\(status.conflicts.joined(separator: ", "))) if charge control is needed.")
        }

        let ready = blockers.isEmpty && status.protected
        return AwakePreflightPayload(
            readyToCloseLid: ready,
            blockers: blockers,
            nextSteps: nextSteps,
            status: status
        )
    }
}

public struct AppControlResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let protocolVersion: Int
    public let errorCode: String?
    public let message: String?
    public let sessionId: String?
    /// True ONLY when this call created a brand-new session (false when extending or reusing an existing session).
    public let created: Bool?
    public let changed: Bool?
    public let protected: Bool?
    public let nextSteps: [String]?
    public let status: AwakeStatusPayload?
    public let preflight: AwakePreflightPayload?

    public init(
        ok: Bool,
        protocolVersion: Int = AppControlConstants.protocolVersion,
        errorCode: String? = nil,
        message: String? = nil,
        sessionId: String? = nil,
        created: Bool? = nil,
        changed: Bool? = nil,
        protected: Bool? = nil,
        nextSteps: [String]? = nil,
        status: AwakeStatusPayload? = nil,
        preflight: AwakePreflightPayload? = nil
    ) {
        self.ok = ok
        self.protocolVersion = protocolVersion
        self.errorCode = errorCode
        self.message = message
        self.sessionId = sessionId
        self.created = created
        self.changed = changed
        self.protected = protected
        self.nextSteps = nextSteps
        self.status = status
        self.preflight = preflight
    }
}

public struct AwakeSchemaPayload: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let protocolVersion: Int
    public let cliPath: String
    public let commands: [String: String]
    public let durations: [String]
    public let exitCodes: [String: String]
    public let safetyNotes: [String]

    public static let current = AwakeSchemaPayload(
        schemaVersion: AppControlConstants.schemaVersion,
        protocolVersion: AppControlConstants.protocolVersion,
        cliPath: "/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd",
        commands: [
            "awake status [--json]": "Read-only snapshot of awake, lid-hold, display, dimming, and battery safety state.",
            "awake ensure <duration|forever> [--display] [--closed-lid-display] [--json]": "Create or monotonically extend a shared closed-lid session without shortening an existing timer or downgrading display flags. Returns `created` (true only if brand new) and `changed`; exits non-zero if safety-blocked or lid-hold fails.",
            "awake start <duration|forever> [--display] [--closed-lid-display] [--json]": "Start a fresh session; fails with SESSION_ALREADY_ACTIVE if a manual session is already active.",
            "awake stop [--session <id>] [--force] [--json]": "Stop the manual session. With --session <id>, refuses with SESSION_MISMATCH if owned by a different session.",
            "awake preflight [--json]": "Read-only pre-closure check. Require exit 0 and preflight.readyToCloseLid == true before closing the lid.",
            "awake display <on|off> [--closed-lid] [--json]": "Update display sleep prevention (and optional experimental closed-lid display dimming).",
            "awake schema": "Print this JSON contract without requiring the app to be running."
        ],
        durations: ["15m", "30m", "1h", "2h", "4h", "8h", "12h", "<1-720>m", "<1-12>h", "forever"],
        exitCodes: [
            "0": "Command succeeded (for preflight: readyToCloseLid is true; for ensure/start: protected is true).",
            "1": "Command rejected, safety-blocked, lid-hold inactive, session mismatch, or preflight not ready.",
            "64": "Invalid CLI arguments or duration format.",
            "69": "MacBatteryGuard.app is not running or its local control socket is unreachable."
        ],
        safetyNotes: [
            "Closed-lid sleep prevention uses unprivileged IOKit clamshell hold (no root Helper or pmset disablesleep required).",
            "Never call `pmset disablesleep` as a fallback if MacBatteryGuard is unreachable.",
            "Always confirm normal sleep before placing a MacBook in a closed bag.",
            "Closed-lid display awake + 0% dimming is experimental, default off, and may leave the desktop unlocked unless screen lock is enabled."
        ]
    )
}

/// Client for communicating with the running `MacBatteryGuard.app` user-level control socket.
public final class AppControlIPCClient: Sendable {
    public let socketPath: String?

    public init(socketPath: String? = nil) {
        self.socketPath = socketPath
    }

    public func resolvedSocketPath() throws -> String {
        if let socketPath {
            guard socketPath.utf8.count <= AppControlConstants.maxSocketPathBytes else {
                throw AppControlError.socketPathTooLong(socketPath.utf8.count)
            }
            return socketPath
        }
        return try AppControlConstants.defaultSocketPath()
    }

    public func send(_ command: AppControlCommand) throws -> AppControlResponse {
        let path = try resolvedSocketPath()
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw AppControlError.socketCreateFailed(errno)
        }
        defer { Darwin.close(fd) }

        AppControlConstants.setNoSigPipe(fd)
        // Client timeout (6s) intentionally exceeds server pre-execution deadline (2.5s) + execution margin.
        AppControlConstants.configureTimeouts(fd, seconds: 6)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            for (i, b) in pathBytes.enumerated() { dest[i] = b }
            dest[pathBytes.count] = 0
        }

        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else {
            throw AppControlError.connectFailed(errno)
        }
        guard AppControlConstants.isPeerSameUser(fd) else {
            throw AppControlError.peerUIDMismatch
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var payload = try encoder.encode(command)
        payload.append(0x0A)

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
        guard sent else { throw AppControlError.writeFailed }
        Darwin.shutdown(fd, SHUT_WR)

        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while received.count < AppControlConstants.maxRequestBytes * 4 {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n > 0 {
                received.append(contentsOf: buffer.prefix(n))
            } else if n == 0 {
                break
            } else {
                throw AppControlError.readFailed
            }
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let response = try? decoder.decode(AppControlResponse.self, from: received) else {
            throw AppControlError.invalidResponse
        }
        return response
    }
}

/// Non-blocking user-level Unix socket server embedded inside `MacBatteryGuard.app` (and unit-tested in SelfTest).
/// Socket I/O runs strictly on background queues; command execution is delegated asynchronously so MainActor
/// never blocks on network/socket I/O.
public final class AppControlSocketServer: @unchecked Sendable {
    public typealias CommandHandler = @Sendable (
        AppControlCommand,
        Date,
        @escaping @Sendable (AppControlResponse) -> Void
    ) -> Void

    public let socketPath: String
    private let lock = NSLock()
    private var serverFD: Int32 = -1
    private var ownedInode: ino_t?
    private var isStopped = true
    private let acceptQueue = DispatchQueue(label: "com.bunnyloop7.mbg.appcontrol.accept", qos: .utility)
    private let ioQueue = DispatchQueue(label: "com.bunnyloop7.mbg.appcontrol.io", qos: .userInitiated, attributes: .concurrent)

    public init(socketPath: String? = nil) throws {
        if let socketPath {
            guard socketPath.utf8.count <= AppControlConstants.maxSocketPathBytes else {
                throw AppControlError.socketPathTooLong(socketPath.utf8.count)
            }
            self.socketPath = socketPath
        } else {
            self.socketPath = try AppControlConstants.defaultSocketPath()
        }
    }

    deinit {
        stop()
    }

    /// Checks whether an existing socket file has a live listener before unlinking.
    /// Only removes a stale socket when `connect()` returns `ECONNREFUSED`.
    private static func removeStaleSocketIfSafe(at path: String) throws {
        var st = stat()
        guard lstat(path, &st) == 0 else {
            return // Does not exist
        }
        let fileType = st.st_mode & S_IFMT
        guard fileType == S_IFSOCK else {
            throw AppControlError.insecureSocketDirectory("Existing path at socket location is not a Unix socket")
        }
        guard st.st_uid == geteuid() else {
            throw AppControlError.insecureSocketDirectory("Existing socket is not owned by current user")
        }
        let probeFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard probeFD >= 0 else { throw AppControlError.socketCreateFailed(errno) }
        defer { Darwin.close(probeFD) }
        AppControlConstants.setNoSigPipe(probeFD)
        AppControlConstants.configureTimeouts(probeFD, seconds: 1)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            for (i, b) in bytes.enumerated() { dest[i] = b }
            dest[bytes.count] = 0
        }
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(probeFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if rc == 0 {
            throw AppControlError.liveServerExists
        }
        let err = errno
        if err == ECONNREFUSED || err == ENOENT {
            _ = unlink(path)
        } else {
            throw AppControlError.bindFailed(err)
        }
    }

    public func start(handler: @escaping CommandHandler) throws {
        try AppControlConstants.prepareSecureParentDirectory(for: socketPath)
        try Self.removeStaleSocketIfSafe(at: socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AppControlError.socketCreateFailed(errno) }
        AppControlConstants.setNoSigPipe(fd)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            for (i, b) in bytes.enumerated() { dest[i] = b }
            dest[bytes.count] = 0
        }

        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let err = errno
            Darwin.close(fd)
            throw AppControlError.bindFailed(err)
        }
        guard chmod(socketPath, 0o600) == 0, Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            _ = unlink(socketPath)
            throw AppControlError.listenFailed(err)
        }

        var st = stat()
        let inode: ino_t? = (lstat(socketPath, &st) == 0) ? st.st_ino : nil

        lock.lock()
        serverFD = fd
        ownedInode = inode
        isStopped = false
        lock.unlock()

        acceptQueue.async { [weak self] in
            self?.acceptLoop(listenFD: fd, handler: handler)
        }
    }

    public func stop() {
        lock.lock()
        if isStopped {
            lock.unlock()
            return
        }
        isStopped = true
        let fd = serverFD
        let inode = ownedInode
        serverFD = -1
        ownedInode = nil
        lock.unlock()

        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
        // Only unlink if the socket file on disk still matches the inode we bound.
        if let inode {
            var st = stat()
            if lstat(socketPath, &st) == 0, st.st_ino == inode {
                _ = unlink(socketPath)
            }
        }
    }

    private func acceptLoop(listenFD: Int32, handler: @escaping CommandHandler) {
        while true {
            lock.lock()
            let stopped = isStopped
            lock.unlock()
            if stopped { break }

            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                let err = errno
                if err == EINTR { continue }
                lock.lock()
                let nowStopped = isStopped
                lock.unlock()
                if nowStopped || err == EBADF || err == EINVAL { break }
                usleep(50_000)
                continue
            }
            ioQueue.async { [weak self] in
                self?.handleClient(clientFD, handler: handler)
            }
        }
    }

    private func handleClient(_ clientFD: Int32, handler: @escaping CommandHandler) {
        AppControlConstants.setNoSigPipe(clientFD)
        AppControlConstants.configureTimeouts(clientFD, seconds: 3)

        guard AppControlConstants.isPeerSameUser(clientFD) else {
            Darwin.close(clientFD)
            return
        }

        let deadline = Date().addingTimeInterval(2.5)
        var request = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var oversized = false
        while true {
            let n = Darwin.read(clientFD, &buffer, buffer.count)
            if n > 0 {
                request.append(contentsOf: buffer.prefix(n))
                if request.count > AppControlConstants.maxRequestBytes {
                    oversized = true
                    break
                }
                if request.last == 0x0A {
                    break
                }
            } else if n == 0 {
                break
            } else {
                Darwin.close(clientFD)
                return
            }
        }

        if oversized {
            Self.writeResponseAndClose(
                clientFD,
                AppControlResponse(
                    ok: false,
                    errorCode: "PAYLOAD_TOO_LARGE",
                    message: "Request exceeded \(AppControlConstants.maxRequestBytes) bytes."
                )
            )
            return
        }

        guard !request.isEmpty else {
            Darwin.close(clientFD)
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let command = try? decoder.decode(AppControlCommand.self, from: request) else {
            Self.writeResponseAndClose(
                clientFD,
                AppControlResponse(ok: false, errorCode: "INVALID_JSON", message: "Invalid command JSON.")
            )
            return
        }

        let writeQueue = ioQueue
        handler(command, deadline) { response in
            writeQueue.async {
                Self.writeResponseAndClose(clientFD, response)
            }
        }
    }

    private static func writeResponseAndClose(_ fd: Int32, _ response: AppControlResponse) {
        defer { Darwin.close(fd) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(response) else { return }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < data.count {
                let n = Darwin.write(fd, base.advanced(by: sent), data.count - sent)
                if n <= 0 { return }
                sent += n
            }
        }
    }
}
