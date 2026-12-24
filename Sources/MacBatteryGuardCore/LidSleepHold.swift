import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt

/// Keeps the Mac running with the lid closed, without administrator rights.
///
/// macOS keeps this switch until someone turns it off, even after the app is gone. So a small copy of the
/// app holds it, and turns it off when the app quits, crashes or stops it.
public enum LidSleepHold {
    private static let argument = "--hold-lid-awake"
    /// `kPMSetClamshellSleepState` in IOPMLibDefs.h, which Swift does not import.
    private static let setClamshellSleepState: UInt32 = 12

    @discardableResult
    public static func setLidSleepDisabled(_ disabled: Bool) -> Bool {
        let connection = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard connection != 0 else { return false }
        defer { IOServiceClose(connection) }
        var input: UInt64 = disabled ? 1 : 0
        var outputCount: UInt32 = 0
        return IOConnectCallScalarMethod(
            connection, setClamshellSleepState, &input, 1, nil, &outputCount
        ) == kIOReturnSuccess
    }

    static func startHolder() -> Process? {
        guard let executable = Bundle.main.executableURL else { return nil }
        let process = Process()
        process.executableURL = executable
        process.arguments = [argument, "\(getpid())"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return (try? process.run()) == nil ? nil : process
    }

    /// Call first thing in `main`. Does not return in the copy started by `startHolder`.
    public static func runHolderIfRequested(_ arguments: [String] = CommandLine.arguments) {
        guard arguments.count == 3, arguments[1] == argument, let parent = pid_t(arguments[2]) else { return }
        guard getppid() == parent, setLidSleepDisabled(true) else { exit(1) }
        let signals = [SIGTERM, SIGINT, SIGHUP].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { release() }
            source.resume()
            return source
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler {
            guard getppid() == parent else { release() }
            // macOS shares this switch and may clear it, for example when the charger is unplugged.
            setLidSleepDisabled(true)
        }
        timer.resume()
        withExtendedLifetime((signals, timer)) { dispatchMain() }
    }

    private static func release() -> Never {
        setLidSleepDisabled(false)
        exit(0)
    }
}

/// Decides when to sleep the built-in display while the lid is closed and clamshell sleep is disabled.
/// Condition-based with cooldown and retry cap so accidental wakes while closed are handled without looping.
public struct LidDisplayState: Sendable, Equatable {
    public static let cooldownSeconds: TimeInterval = 30
    public static let maxAttemptsPerClose = 3

    public private(set) var attemptsWhileClosed: Int = 0
    public private(set) var lastAttemptAt: Date?
    private var wasLidClosed: Bool

    public init(isLidClosed: Bool = false) {
        wasLidClosed = isLidClosed
    }

    public mutating func shouldLock(isLidClosed: Bool, isHoldingLid: Bool, isEnabled: Bool) -> Bool {
        defer { wasLidClosed = isLidClosed }
        return isLidClosed && !wasLidClosed && isHoldingLid && isEnabled
    }

    /// Resets the retry counter once the display actually enters sleep.
    public mutating func onDisplaySlept() {
        attemptsWhileClosed = 0
    }

    public mutating func shouldSleepDisplay(
        isLidClosed: Bool,
        isHoldingLid: Bool,
        hasExternalDisplay: Bool,
        isBuiltinDisplayAwake: Bool,
        now: Date = Date()
    ) -> Bool {
        guard isLidClosed else {
            attemptsWhileClosed = 0
            lastAttemptAt = nil
            return false
        }
        guard isHoldingLid, !hasExternalDisplay, isBuiltinDisplayAwake else {
            return false
        }
        guard attemptsWhileClosed < Self.maxAttemptsPerClose else {
            return false
        }
        if let last = lastAttemptAt, now.timeIntervalSince(last) < Self.cooldownSeconds {
            return false
        }
        attemptsWhileClosed += 1
        lastAttemptAt = now
        return true
    }
}
