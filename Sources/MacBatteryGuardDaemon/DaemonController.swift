import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt
import MacBatteryGuardCore

let daemonVersion = "0.2.2"

final class DaemonController: @unchecked Sendable {
    private let lock = NSLock()
    private let smc = SMCClient()
    private let limit = RootChargeLimit()
    private let telemetry: BatteryTelemetryReader
    private let settingsStore: SettingsStore
    private var settings: AppSettings
    private var engine: BatteryPolicyEngine
    private var keeper = ChargeLimitKeeper()
    private var capabilities: SMCCapabilities
    private var lastSnapshot: BatterySnapshot?
    private var lastDecision: PolicyDecision?
    private var lastHardwareError: String?
    private var lastAppliedAction: HardwareAction?
    private var lastLED: MagSafeLEDState?
    private var lastPowerModeCheck: (wanted: [Bool?], date: Date)?
    private var lastPowerModeState: PowerModeState?
    private var lastPowerModeRead: Date = .distantPast
    private let powerCapabilities: PowerModeCapabilities
    /// Set when the app handed charging back to macOS, until it asks for something again.
    private var isSuspended = false
    private var isAsleep = false
    private var lastAppContact = Date()
    private var conflicts: (names: [String], date: Date) = ([], .distantPast)

    /// The app asks for the status every few seconds, so a silence this long means it is closed.
    private static let appSilence: TimeInterval = 120

    init() {
        self.telemetry = BatteryTelemetryReader(smc: smc)
        self.settingsStore = SettingsStore(fileURL: URL(fileURLWithPath: HelperConstants.daemonSettingsPath))
        let loaded = settingsStore.load()
        self.settings = loaded
        self.engine = BatteryPolicyEngine(lastCalibrationDate: loaded.lastCalibrationDate)
        self.powerCapabilities = PowerModeCapabilities.detect()
        self.lastPowerModeState = PowerModeState.current()
        self.capabilities = SMCCapabilities(
            chargeBackend: .unsupported, adapterBackend: .unsupported, supportsMagSafeLED: false, probedKeys: []
        )
        probeLocked()
    }

    private func probeLocked() {
        if let probed = try? smc.probeCapabilities() { capabilities = probed }
        if capabilities.chargeBackend == .unsupported, limit.isSupported {
            capabilities = capabilities.usingMacOSLimit()
        }
    }

    // MARK: - Policy Loop

    func tick() {
        lock.lock()
        defer { lock.unlock() }
        evaluateLocked()
    }

    private func evaluateLocked() {
        guard let snapshot = try? telemetry.readSnapshot() else { return }
        lastSnapshot = snapshot

        let previousCalibration = engine.lastCalibrationCompletedDate
        let observedLimit = capabilities.chargeBackend == .macOSLimit ? (try? limit.read())?.effectiveLimit : nil
        var decision = engine.evaluate(
            snapshot: snapshot, settings: settings, capabilities: capabilities, observedMacOSLimit: observedLimit
        )
        if settings.startsCalibration(isDue: decision.calibrationDue), !isSuspended,
           snapshot.externalConnected, decision.calibrationStage == .idle, !decision.topUpActive,
           engine.holdTarget == nil, capabilities.canDischarge {
            engine.startCalibration()
            decision = engine.evaluate(
                snapshot: snapshot, settings: settings, capabilities: capabilities, observedMacOSLimit: observedLimit
            )
        }
        lastDecision = decision

        if let completed = engine.lastCalibrationCompletedDate, completed != previousCalibration {
            settings.lastCalibrationDate = completed
            settings.extra.calibrationSnoozedUntil = nil
            try? settingsStore.save(settings)
        }

        guard geteuid() == 0, !isSuspended else { return }
        applyPowerModeLocked(snapshot)
        // Two apps correcting each other would switch charging on and off endlessly.
        guard conflictsLocked().isEmpty else { return }
        if capabilities.chargeBackend == .macOSLimit {
            applyMacOSLimitLocked(decision: decision, snapshot: snapshot)
        } else {
            applyHardwareActionLocked(decision: decision, snapshot: snapshot)
        }
        applyLEDLocked(decision)
    }

    /// Looking through every process is the most expensive step, so it runs a few times a minute.
    private func conflictsLocked() -> [String] {
        if Date().timeIntervalSince(conflicts.date) > 14 {
            conflicts = (ConflictDetector.detectRunningConflicts(), Date())
        }
        return conflicts.names
    }

    private func applyMacOSLimitLocked(decision: PolicyDecision, snapshot: BatterySnapshot) {
        guard var desired = engine.macOSLimit(
            for: decision, percentage: snapshot.percentage, settings: settings
        ) else { return }
        let extra = settings.extra
        let appIsClosed = Date().timeIntervalSince(lastAppContact) > Self.appSilence
        if (extra.pausesChargingAsleep && isAsleep) || (extra.pausesChargingWithoutApp && appIsClosed) {
            desired = min(desired, max(BatteryPolicyEngine.lowestLimit, snapshot.percentage))
        }
        do {
            let current = try limit.read()
            if let percent = keeper.next(desired: desired, current: current) { try limit.write(percent) }
            lastHardwareError = keeper.isContested ? "Something else keeps changing the charge limit." : nil
        } catch {
            lastHardwareError = error.localizedDescription
        }
    }

    private func applyHardwareActionLocked(decision: PolicyDecision, snapshot: BatterySnapshot) {
        let effectiveAction: HardwareAction
        if settings.extra.pausesChargingAsleep && isAsleep && snapshot.externalConnected {
            let current = max(50, min(100, snapshot.percentage))
            effectiveAction = capabilities.chargeBackend == .firmwareHysteresis
                ? .setFirmwareHysteresis(lower: max(40, min(current - 5, 95)), upper: current)
                : .inhibitCharging
        } else {
            effectiveAction = decision.action
        }
        do {
            switch effectiveAction {
            case .allowCharging:
                try? smc.setAdapterEnabled(true)
                try smc.setChargingEnabled(true)
            case .inhibitCharging:
                try? smc.setAdapterEnabled(true)
                try smc.setChargingEnabled(false)
            case .setFirmwareHysteresis(let lower, let upper):
                try? smc.setAdapterEnabled(true)
                // Writes only when the firmware holds something else.
                try smc.setFirmwareChargeLimit(lower: lower, upper: upper)
            case .disableFirmwareHysteresis:
                try? smc.setAdapterEnabled(true)
                try smc.disableFirmwareChargeLimit()
            case .forceDischarge:
                try smc.setAdapterEnabled(false)
            case .noChange:
                if lastAppliedAction == .forceDischarge { try smc.setAdapterEnabled(true) }
            }
            lastAppliedAction = effectiveAction
            lastHardwareError = nil
        } catch {
            lastHardwareError = error.localizedDescription
        }
    }

    private func applyLEDLocked(_ decision: PolicyDecision) {
        guard capabilities.supportsMagSafeLED else { return }
        let wanted: MagSafeLEDState
        switch settings.ledMode(for: capabilities.chargeBackend) {
        case .system: wanted = .system
        case .status: wanted = decision.magSafeLED
        case .off: wanted = .off
        }
        // Once handed back, macOS sets the light itself, so a different value is not a mistake.
        if wanted == .system ? (lastLED ?? .system) != .system : smc.readMagSafeLED() != wanted.rawValue {
            try? smc.setMagSafeLED(wanted)
        }
        lastLED = wanted
    }

    private func applyPowerModeLocked(_ snapshot: BatterySnapshot) {
        let now = Date()
        let extra = settings.extra
        let hasRules = extra.lowPower != .unmanaged || (powerCapabilities.supportsHighPower && extra.highPower != .unmanaged)
        guard hasRules else {
            lastPowerModeCheck = nil
            if now.timeIntervalSince(lastPowerModeRead) >= 60 {
                lastPowerModeState = PowerModeState.current()
                lastPowerModeRead = now
            }
            return
        }
        let wanted: [Bool?] = [
            extra.wantsLowPower(percentage: snapshot.percentage, onBattery: true),
            extra.wantsLowPower(percentage: snapshot.percentage, onBattery: false),
            powerCapabilities.supportsHighPower ? extra.wantsHighPower(onBattery: true) : nil,
            powerCapabilities.supportsHighPower ? extra.wantsHighPower(onBattery: false) : nil
        ]
        if let last = lastPowerModeCheck, last.wanted == wanted {
            if now.timeIntervalSince(lastPowerModeRead) >= 60 {
                lastPowerModeState = PowerModeState.current()
                lastPowerModeRead = now
            }
            return
        }
        lastPowerModeCheck = (wanted, now)
        let current = PowerModeState.current()
        let changes = current?.changes(
            for: extra, percentage: snapshot.percentage, supportsHighPower: powerCapabilities.supportsHighPower
        ) ?? []
        for change in changes {
            PowerModeState.run(change)
        }
        lastPowerModeState = changes.isEmpty ? current : PowerModeState.current()
        lastPowerModeRead = now
    }

    // MARK: - Commands

    func handle(_ command: HelperCommand) -> HelperResponse {
        lock.lock()
        defer { lock.unlock() }
        lastAppContact = Date()
        let wasCalibrating = engine.calibrationStage != .idle

        switch command {
        case .probe:
            probeLocked()
            return HelperResponse(ok: true, capabilities: capabilities)
        case .status:
            return HelperResponse(ok: true, status: buildStatusLocked())
        case .applySettings(var updated):
            updated.sanitize()
            // The helper finishes calibrations while the app is closed, so its date can be newer.
            updated.lastCalibrationDate = [updated.lastCalibrationDate, settings.lastCalibrationDate]
                .compactMap { $0 }.max()
            updated.extra.calibrationSnoozedUntil = [
                updated.extra.calibrationSnoozedUntil, settings.extra.calibrationSnoozedUntil
            ].compactMap { $0 }.max()
            settings = updated
            lastPowerModeCheck = nil
            try? settingsStore.save(updated)
        case .startTopUp:
            engine.startTopUp()
        case .cancelTopUp:
            engine.cancelTopUp()
        case .startCalibration:
            engine.startCalibration()
        case .cancelCalibration:
            engine.cancelCalibration()
        case .hold(let percent):
            engine.hold(at: capabilities.holdTarget(for: percent))
        case .resumeCharging:
            engine.resumeNormalCharging()
        case .setLowPower(let on):
            settings.extra.lowPower = .unmanaged
            if on { settings.extra.highPower = .unmanaged }
            try? settingsStore.save(settings)
            guard geteuid() == 0, PowerModeState.run(["-a", "lowpowermode", on ? "1" : "0"]) != nil else {
                return HelperResponse(ok: false, message: "Low Power Mode could not be changed.")
            }
            lastPowerModeState = PowerModeState.current()
            lastPowerModeRead = Date()
        case .setPowerMode(let level):
            settings.extra.lowPower = .unmanaged
            settings.extra.highPower = .unmanaged
            try? settingsStore.save(settings)
            guard geteuid() == 0, PowerModeState.apply(level) else {
                return HelperResponse(ok: false, message: "Power Mode could not be changed.")
            }
            lastPowerModeState = PowerModeState.current()
            lastPowerModeRead = Date()
        case .restoreDefault:
            engine.resumeNormalCharging()
            restoreLocked()
            isSuspended = true
            return HelperResponse(ok: true, status: buildStatusLocked())
        }
        if wasCalibrating, engine.calibrationStage == .idle,
           settings.startsCalibration(isDue: lastDecision?.calibrationDue == true) {
            settings.snoozeCalibration()
            try? settingsStore.save(settings)
        }
        isSuspended = false
        evaluateLocked()
        return HelperResponse(ok: true, status: buildStatusLocked())
    }

    private func restoreLocked() {
        guard geteuid() == 0 else { return }
        try? smc.restoreDefaultCharging()
        lastLED = nil
        lastAppliedAction = nil
    }

    /// Runs when the service stops. The macOS limit stays at the user's choice, because macOS keeps it alone,
    /// but never at a passing value such as a pause or a calibration.
    func stop() {
        lock.lock()
        defer { lock.unlock() }
        restoreLocked()
        if geteuid() == 0, capabilities.chargeBackend == .macOSLimit, !isSuspended {
            try? limit.write(settings.effectivePolicy.upperLimit)
        }
    }

    func release() {
        lock.lock()
        defer { lock.unlock() }
        restoreLocked()
        if geteuid() == 0, capabilities.chargeBackend == .macOSLimit {
            // System Settings only presents 5% steps from 80% to 100%.
            let upper = max(NativeChargeLimitClient.supportedRange.lowerBound, settings.effectivePolicy.upperLimit)
            let snapped = min(100, max(NativeChargeLimitClient.supportedRange.lowerBound, (upper / 5) * 5))
            try? limit.write(snapped)
        }
    }

    private func buildStatusLocked() -> DaemonStatusPayload {
        let snapshot = (try? telemetry.readSnapshot()) ?? lastSnapshot ?? BatterySnapshot(
            percentage: 0, isCharging: false, externalConnected: false, fullyCharged: false,
            temperatureC: 0, voltageV: 0, amperageA: 0, powerW: 0, adapterWatts: 0,
            cycleCount: 0, healthPercent: 100, designCapacityMAh: 0, maxCapacityMAh: 0
        )
        let decision = lastDecision ?? engine.evaluate(
            snapshot: snapshot, settings: settings, capabilities: capabilities
        )
        return DaemonStatusPayload(
            daemonVersion: daemonVersion,
            isRunningAsRoot: geteuid() == 0,
            snapshot: snapshot,
            capabilities: capabilities,
            decision: decision,
            settings: settings,
            conflicts: conflictsLocked(),
            lastHardwareError: lastHardwareError,
            acceptsLowLimits: keeper.acceptsLowLimits,
            powerMode: lastPowerModeState,
            powerCapabilities: powerCapabilities,
            calibrationStartedAt: engine.calibrationStartedAt,
            isMacOSCalibrating: engine.isMacOSCalibrating
        )
    }

    // MARK: - Sleep

    private var powerPort: IONotificationPortRef?
    private var powerNotifier: io_object_t = 0
    private var powerConnection: io_connect_t = 0

    func watchSleep(on queue: DispatchQueue) {
        powerConnection = IORegisterForSystemPower(
            Unmanaged.passUnretained(self).toOpaque(), &powerPort,
            { context, _, message, argument in
                guard let context else { return }
                Unmanaged<DaemonController>.fromOpaque(context).takeUnretainedValue()
                    .powerChanged(message, argument: Int(bitPattern: argument))
            }, &powerNotifier
        )
        if let powerPort { IONotificationPortSetDispatchQueue(powerPort, queue) }
    }

    private func powerChanged(_ message: UInt32, argument: Int) {
        // Values of kIOMessageCanSystemSleep, ...SystemWillSleep and ...SystemHasPoweredOn, which Swift lacks.
        switch message {
        case 0xe000_0280:
            lock.lock()
            isAsleep = true
            if settings.extra.pausesChargingAsleep { evaluateLocked() }
            lock.unlock()
            IOAllowPowerChange(powerConnection, argument)
        case 0xe000_0270:
            IOAllowPowerChange(powerConnection, argument)
        case 0xe000_0300:
            lock.lock()
            isAsleep = false
            lastPowerModeCheck = nil
            evaluateLocked()
            lock.unlock()
        default:
            break
        }
    }
}
