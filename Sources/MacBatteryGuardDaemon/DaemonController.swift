import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt
import MacBatteryGuardCore

let daemonVersion = "0.3.0"

final class DaemonController: @unchecked Sendable {
    private let lock = NSLock()
    private let smc = SMCClient()
    private let limit = RootChargeLimit()
    private let telemetry: BatteryTelemetryReader
    private let settingsStore: SettingsStore
    private let calibrationStore: CalibrationStateStore
    private let scheduleLedgerStore: ScheduleLedgerStore
    private let sleepAssertion = DaemonSleepAssertion()
    private let eventMonitor = BatteryEventMonitor(label: "com.bunnyloop7.macbatteryguardd.events")
    private var settings: AppSettings
    private var engine: BatteryPolicyEngine
    private var keeper = ChargeLimitKeeper()
    private var driftMonitor = ChargeHoldDriftMonitor()
    private var nudgeMonitor = ChargeResumeNudgeMonitor()
    private var sleepCoordinator = SleepPowerCoordinator()
    private var powerModeTracker = PowerModeOwnershipTracker()
    private var scheduleLedger: ScheduleExecutionLedger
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
    private var lastAppContact = Date()
    private var lastWakeAt: Date = .distantPast
    private var conflicts: (names: [String], date: Date) = ([], .distantPast)
    private var lastPersistedCal: (stage: CalibrationStage, paused: Bool)?
    private var calibrationSnapshot: (mode: BatteryControlMode, upperLimit: Int, sailingEnabled: Bool, sailingLower: Int)?
    private var settingsRevision = 0
    private let daemonEpoch = UUID().uuidString

    /// The app asks for the status every few seconds, so a silence this long means it is closed.
    private static let appSilence: TimeInterval = 120
    /// Grace period after system wake before the daemon treats the GUI app as closed for schedules.
    private static let postWakeScheduleGrace: TimeInterval = 30

    init() {
        self.telemetry = BatteryTelemetryReader(smc: smc)
        self.settingsStore = SettingsStore(fileURL: URL(fileURLWithPath: HelperConstants.daemonSettingsPath))
        self.calibrationStore = CalibrationStateStore()
        self.scheduleLedgerStore = ScheduleLedgerStore(fileURL: URL(fileURLWithPath: ScheduleLedgerStore.daemonDefaultPath))
        let loaded = settingsStore.load()
        self.settings = loaded
        self.scheduleLedger = scheduleLedgerStore.load()
        if self.scheduleLedger.lastCheckedAt == nil {
            self.scheduleLedger.lastCheckedAt = Date()
        }
        self.engine = BatteryPolicyEngine(lastCalibrationDate: loaded.lastCalibrationDate)
        self.powerCapabilities = PowerModeCapabilities.detect()
        self.lastPowerModeState = PowerModeState.current()
        self.capabilities = SMCCapabilities(
            chargeBackend: .unsupported, adapterBackend: .unsupported, supportsMagSafeLED: false, probedKeys: []
        )
        if let savedCal = calibrationStore.load() {
            let snapSailingEnabled = savedCal.snapshotSailingEnabled ?? settings.manualSailingEnabled
            let snapSailingLower = savedCal.snapshotSailingLower ?? settings.manualSailingLower
            calibrationSnapshot = (savedCal.snapshotMode, savedCal.snapshotUpperLimit, snapSailingEnabled, snapSailingLower)
            if settings.effectivePolicy.upperLimit >= 100 && savedCal.snapshotUpperLimit < 100 {
                settings.mode = savedCal.snapshotMode
                settings.manualUpperLimit = savedCal.snapshotUpperLimit
                settings.manualSailingEnabled = snapSailingEnabled
                settings.manualSailingLower = snapSailingLower
                settings.sanitize()
                try? settingsStore.save(settings)
            }
            engine.restoreCalibration(stage: savedCal.stage, startedAt: savedCal.startedAt, isPaused: true)
            let pausedState = CalibrationPersistedState(
                stage: savedCal.stage,
                startedAt: savedCal.startedAt,
                isPaused: true,
                snapshotMode: savedCal.snapshotMode,
                snapshotUpperLimit: savedCal.snapshotUpperLimit,
                snapshotSailingEnabled: snapSailingEnabled,
                snapshotSailingLower: snapSailingLower
            )
            try? calibrationStore.save(pausedState)
            lastPersistedCal = (savedCal.stage, true)
        }
        probeLocked()
    }

    func startEventMonitoring(on queue: DispatchQueue) {
        eventMonitor.start { [weak self] in
            queue.async { [weak self] in
                self?.tick()
            }
        }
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
        let now = Date()

        let previousCalibration = engine.lastCalibrationCompletedDate
        let observedLimit = capabilities.chargeBackend == .macOSLimit ? (try? limit.read())?.effectiveLimit : nil
        let fullChargeOverride = capabilities.chargeBackend == .macOSLimit
            ? PowerdChargePolicy.isFullChargeOverrideActive()
            : false
        runHeadlessSchedulesLocked(snapshot: snapshot, now: now)
        var decision = engine.evaluate(
            snapshot: snapshot,
            settings: settings,
            capabilities: capabilities,
            observedMacOSLimit: observedLimit,
            macOSFullChargeOverride: fullChargeOverride,
            now: now
        )
        if settings.startsCalibration(isDue: decision.calibrationDue, now: now), !isSuspended,
           snapshot.externalConnected, decision.calibrationStage == .idle, !decision.topUpActive,
           engine.holdTarget == nil, capabilities.canDischarge {
            engine.startCalibration(at: now)
            decision = engine.evaluate(
                snapshot: snapshot,
                settings: settings,
                capabilities: capabilities,
                observedMacOSLimit: observedLimit,
                macOSFullChargeOverride: fullChargeOverride,
                now: now
            )
        }
        lastDecision = decision
        syncCalibrationPersistenceLocked()
        syncDaemonSleepAssertionLocked(decision: decision, snapshot: snapshot)

        if let completed = engine.lastCalibrationCompletedDate, completed != previousCalibration {
            settings.lastCalibrationDate = completed
            settings.extra.calibrationSnoozedUntil = nil
            try? settingsStore.save(settings)
        }

        guard geteuid() == 0, !isSuspended else {
            sleepAssertion.release()
            return
        }
        applyPowerModeLocked(snapshot, now: now)
        guard conflictsLocked().isEmpty else { return }
        if capabilities.chargeBackend == .macOSLimit {
            applyMacOSLimitLocked(decision: decision, snapshot: snapshot, now: now)
        } else {
            applyHardwareActionLocked(decision: decision, snapshot: snapshot, now: now)
        }
        applyLEDLocked(decision)
    }

    private func syncDaemonSleepAssertionLocked(decision: PolicyDecision, snapshot: BatterySnapshot) {
        guard geteuid() == 0, !isSuspended else {
            sleepAssertion.release()
            return
        }
        let policy = settings.effectivePolicy
        let isOverheated = ProcessInfo.processInfo.thermalState == .critical
            || (snapshot.isTemperatureValid && snapshot.temperatureC >= policy.thermalPauseC + 6.0)
        let activeUpper = engine.topUpActive ? engine.topUpTarget : policy.upperLimit
        let shouldHold = sleepCoordinator.wantsDaemonIdleSleepAssertion(
            calibrationStage: engine.calibrationStage,
            isCalibrationPaused: engine.isCalibrationPaused,
            decisionPhase: decision.phase,
            keepsAwakeUntilLimit: settings.extra.keepsAwakeUntilLimit,
            keepsAwakeWhileDischarging: settings.extra.keepsAwakeWhileDischarging,
            isCharging: snapshot.isCharging,
            percentage: snapshot.percentage,
            upperLimit: activeUpper,
            externalConnected: snapshot.externalConnected,
            isOverheated: isOverheated
        )
        sleepAssertion.setActive(shouldHold)
    }

    private func runHeadlessSchedulesLocked(snapshot: BatterySnapshot, now: Date) {
        guard geteuid() == 0, !isSuspended else { return }
        let appIsClosed = now.timeIntervalSince(lastAppContact) > Self.appSilence
        guard appIsClosed else {
            scheduleLedger.lastCheckedAt = now
            return
        }
        guard now.timeIntervalSince(lastWakeAt) >= Self.postWakeScheduleGrace else {
            // Preserve `lastCheckedAt` across the post-wake grace window so a schedule missed during
            // sleep still fires once the grace expires if the GUI app truly stays closed.
            return
        }
        let since = scheduleLedger.lastCheckedAt ?? now.addingTimeInterval(-ScheduleRule.grace)
        scheduleLedger.lastCheckedAt = now
        var ledgerChanged = false
        for rule in settings.extra.schedule where rule.isOn && rule.action.isDaemonExecutable {
            guard let fireDate = rule.dueFireDate(since: since, now: now) else { continue }
            let key = ScheduleExecutionLedger.key(ruleID: rule.id, scheduledAt: fireDate)
            if rule.weekdays.isEmpty && scheduleLedger.hasAnyExecution(for: rule.id) { continue }
            guard !scheduleLedger.contains(key) else { continue }
            if executeScheduledActionLocked(rule.action, snapshot: snapshot) {
                scheduleLedger.record(key: key, at: now)
                ledgerChanged = true
            }
        }
        if ledgerChanged {
            try? scheduleLedgerStore.save(scheduleLedger)
        }
    }

    @discardableResult
    private func executeScheduledActionLocked(_ action: AutomationAction, snapshot: BatterySnapshot) -> Bool {
        switch action {
        case .setLimit(let percent):
            guard engine.calibrationStage == .idle else { return false }
            let clamped = max(50, min(100, percent))
            engine.resumeNormalCharging()
            settings.mode = .manual
            settings.manualUpperLimit = clamped
            settings.manualSailingLower = min(settings.manualSailingLower, max(40, clamped - 5))
            settings.sanitize()
            settingsRevision += 1
            try? settingsStore.save(settings)
            return true
        case .autoOptimal:
            guard engine.calibrationStage == .idle else { return false }
            engine.resumeNormalCharging()
            settings.mode = .autoOptimal
            settings.sanitize()
            settingsRevision += 1
            try? settingsStore.save(settings)
            return true
        case .topUp:
            engine.startTopUp(target: 100)
            return true
        case .topUpTarget(let percent):
            engine.startTopUp(target: percent)
            return true
        case .normalCharging:
            engine.resumeNormalCharging()
            return true
        case .pauseCharging:
            engine.hold(at: capabilities.holdTarget(for: snapshot.percentage))
            return true
        case .discharge(let percent):
            engine.hold(at: capabilities.holdTarget(for: percent))
            return true
        case .calibrate:
            guard engine.calibrationStage == .idle, capabilities.canDischarge else { return false }
            engine.startCalibration()
            return true
        case .lowPower(let on):
            let ok = PowerModeState.run(["-a", "lowpowermode", on ? "1" : "0"]) != nil
            if ok {
                powerModeTracker.clearAll()
                settings.extra.lowPower = .unmanaged
                if on { settings.extra.highPower = .unmanaged }
                settingsRevision += 1
                try? settingsStore.save(settings)
                lastPowerModeState = PowerModeState.current()
                lastPowerModeRead = Date()
            }
            return ok
        case .highPower(let on):
            guard powerCapabilities.supportsHighPower else { return false }
            let ok = PowerModeState.apply(on ? .highPower : .automatic)
            if ok {
                powerModeTracker.clearAll()
                settings.extra.lowPower = .unmanaged
                settings.extra.highPower = .unmanaged
                settingsRevision += 1
                try? settingsStore.save(settings)
                lastPowerModeState = PowerModeState.current()
                lastPowerModeRead = Date()
            }
            return ok
        case .powerMode(let level):
            if level == .highPower && !powerCapabilities.supportsHighPower { return false }
            let ok = PowerModeState.apply(level)
            if ok {
                powerModeTracker.clearAll()
                settings.extra.lowPower = .unmanaged
                settings.extra.highPower = .unmanaged
                settingsRevision += 1
                try? settingsStore.save(settings)
                lastPowerModeState = PowerModeState.current()
                lastPowerModeRead = Date()
            }
            return ok
        case .sailing(let on):
            settings.mode = .manual
            settings.manualSailingEnabled = on
            settings.sanitize()
            settingsRevision += 1
            try? settingsStore.save(settings)
            return true
        case .keepAwake, .allowSleep:
            return false
        }
    }

    private func syncCalibrationPersistenceLocked() {
        let stage = engine.calibrationStage
        let paused = engine.isCalibrationPaused
        if stage == .idle {
            if let snap = calibrationSnapshot,
               settings.effectivePolicy.upperLimit >= 100 && snap.upperLimit < 100 {
                settings.mode = snap.mode
                settings.manualUpperLimit = snap.upperLimit
                settings.manualSailingEnabled = snap.sailingEnabled
                settings.manualSailingLower = snap.sailingLower
                settings.sanitize()
                settingsRevision += 1
                try? settingsStore.save(settings)
            }
            calibrationSnapshot = nil
            if lastPersistedCal != nil {
                calibrationStore.clear()
                lastPersistedCal = nil
            }
            return
        }
        if calibrationSnapshot == nil {
            calibrationSnapshot = (
                settings.mode,
                settings.effectivePolicy.upperLimit,
                settings.manualSailingEnabled,
                settings.manualSailingLower
            )
        }
        if lastPersistedCal?.stage == stage && lastPersistedCal?.paused == paused {
            return
        }
        let snap = calibrationSnapshot ?? (
            settings.mode,
            settings.effectivePolicy.upperLimit,
            settings.manualSailingEnabled,
            settings.manualSailingLower
        )
        let state = CalibrationPersistedState(
            stage: stage,
            startedAt: engine.calibrationStartedAt ?? Date(),
            isPaused: paused,
            snapshotMode: snap.mode,
            snapshotUpperLimit: snap.upperLimit,
            snapshotSailingEnabled: snap.sailingEnabled,
            snapshotSailingLower: snap.sailingLower
        )
        try? calibrationStore.save(state)
        lastPersistedCal = (stage, paused)
    }

    /// Looking through every process is the most expensive step, so it runs a few times a minute.
    private func conflictsLocked() -> [String] {
        if Date().timeIntervalSince(conflicts.date) > 14 {
            conflicts = (ConflictDetector.detectRunningConflicts(), Date())
        }
        return conflicts.names
    }

    private func applyMacOSLimitLocked(decision: PolicyDecision, snapshot: BatterySnapshot, now: Date) {
        guard var desired = engine.macOSLimit(
            for: decision, percentage: snapshot.percentage, settings: settings
        ) else {
            driftMonitor.reset()
            nudgeMonitor.reset()
            return
        }
        let extra = settings.extra
        let appIsClosed = now.timeIntervalSince(lastAppContact) > Self.appSilence
        let sleepHold = sleepCoordinator.shouldHoldChargingForSleep(pausesChargingAsleep: extra.pausesChargingAsleep, now: now)
        let appClosedHold = extra.pausesChargingWithoutApp && appIsClosed
        if sleepHold || appClosedHold {
            desired = min(desired, BatteryPolicyEngine.snappedHoldLimit(for: snapshot.percentage))
        }

        let enforcedLimit = PowerdChargePolicy.enforcedLimit()
        let isIntentionalHold = decision.phase == .thermalPaused
            || decision.phase == .paused
            || decision.phase == .sailingResting
            || decision.phase == .discharging
            || decision.phase == .calibrating
            || decision.phase == .topUpFull
            || decision.phase == .unsupported
            || sleepHold
            || appClosedHold

        do {
            let nudgeAction = nudgeMonitor.update(
                externalConnected: snapshot.externalConnected,
                isCharging: snapshot.isCharging,
                chargeDirection: snapshot.chargeDirection,
                percentage: snapshot.percentage,
                limitInForce: desired,
                notChargingReason: snapshot.parsedNotChargingReason,
                enforcedLimit: enforcedLimit,
                isIntentionalHold: isIntentionalHold,
                now: now
            )
            switch nudgeAction {
            case .nudge(let tempLimit, _):
                try limit.write(tempLimit)
                PowerdChargePolicy.invalidateCache()
                keeper.resetPendingWrite()
            case .restore(let restoreLimit):
                try limit.write(restoreLimit)
                PowerdChargePolicy.invalidateCache()
                keeper.resetPendingWrite()
            case .none:
                break
            }

            if !nudgeMonitor.isNudgeInFlight {
                let current = try limit.read()
                if let percent = keeper.next(
                    desired: desired,
                    current: current,
                    externalConnected: snapshot.externalConnected,
                    enforcedLimit: enforcedLimit,
                    now: now
                ) {
                    try limit.write(percent)
                    PowerdChargePolicy.invalidateCache()
                }
            }

            let holdIsAttributed: Bool
            if let reason = snapshot.parsedNotChargingReason {
                holdIsAttributed = reason.holdsChargeBack
            } else if let enforcedLimit {
                holdIsAttributed = enforcedLimit <= desired
            } else {
                holdIsAttributed = true
            }
            let driftExempt = decision.phase == .calibrating
                || decision.topUpActive
                || decision.phase == .discharging
                || snapshot.chargeDirection == .outOfTheBattery
                || engine.isMacOSCalibrating
                || nudgeMonitor.isNudgeInFlight
                || decision.phase == .unsupported
            let driftAction = driftMonitor.update(
                externalConnected: snapshot.externalConnected,
                isCharging: snapshot.isCharging,
                percentage: snapshot.percentage,
                limitInForce: desired,
                holdIsAttributed: holdIsAttributed,
                isExempt: driftExempt,
                now: now
            )
            if driftAction == .reapply || driftAction == .warnTheUser {
                try limit.write(desired)
                keeper.resetPendingWrite()
            }

            lastHardwareError = keeper.isContested ? "Something else keeps changing the charge limit." : nil
        } catch {
            lastHardwareError = error.localizedDescription
        }
    }

    private func applyHardwareActionLocked(decision: PolicyDecision, snapshot: BatterySnapshot, now: Date) {
        let sleepHold = sleepCoordinator.shouldHoldChargingForSleep(
            pausesChargingAsleep: settings.extra.pausesChargingAsleep, now: now
        )
        let effectiveAction: HardwareAction
        if sleepHold && snapshot.externalConnected {
            let current = max(50, min(100, snapshot.percentage))
            effectiveAction = capabilities.chargeBackend == .firmwareHysteresis
                ? .setFirmwareHysteresis(lower: max(40, min(current - 5, 95)), upper: current)
                : .inhibitCharging
        } else {
            effectiveAction = decision.action
        }

        let limitInForce: Int
        if let hold = engine.holdTarget {
            limitInForce = hold
        } else if decision.topUpActive {
            limitInForce = engine.topUpTarget
        } else {
            limitInForce = settings.effectivePolicy.upperLimit
        }
        let holdIsAttributed = snapshot.parsedNotChargingReason?.holdsChargeBack ?? true
        let driftExempt = decision.phase == .calibrating
            || decision.topUpActive
            || decision.phase == .discharging
            || decision.phase == .unsupported
        let driftAction = driftMonitor.update(
            externalConnected: snapshot.externalConnected,
            isCharging: snapshot.isCharging,
            percentage: snapshot.percentage,
            limitInForce: limitInForce,
            holdIsAttributed: holdIsAttributed,
            isExempt: driftExempt,
            now: now
        )

        do {
            let forceReapply = driftAction == .reapply || driftAction == .warnTheUser
            try executeHardwareActionLocked(effectiveAction, forceFirmwareWrite: forceReapply)
            lastAppliedAction = effectiveAction
            lastHardwareError = nil
        } catch {
            lastHardwareError = error.localizedDescription
        }
    }

    private func executeHardwareActionLocked(_ effectiveAction: HardwareAction, forceFirmwareWrite: Bool = false) throws {
        switch effectiveAction {
        case .allowCharging:
            try? smc.setAdapterEnabled(true)
            try smc.setChargingEnabled(true)
        case .inhibitCharging:
            try? smc.setAdapterEnabled(true)
            try smc.setChargingEnabled(false)
        case .setFirmwareHysteresis(let lower, let upper):
            try? smc.setAdapterEnabled(true)
            try smc.setFirmwareChargeLimit(lower: lower, upper: upper, force: forceFirmwareWrite)
        case .disableFirmwareHysteresis:
            try? smc.setAdapterEnabled(true)
            try smc.disableFirmwareChargeLimit()
        case .forceDischarge:
            try smc.setAdapterEnabled(false)
        case .noChange:
            if lastAppliedAction == .forceDischarge { try smc.setAdapterEnabled(true) }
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
        if wanted == .system ? (lastLED ?? .system) != .system : smc.readMagSafeLED() != wanted.rawValue {
            try? smc.setMagSafeLED(wanted)
        }
        lastLED = wanted
    }

    private func applyPowerModeLocked(_ snapshot: BatterySnapshot, now: Date) {
        let extra = settings.extra
        let batteryManaged = extra.lowPower != .unmanaged
            || (powerCapabilities.supportsHighPower && extra.highPower == .always)
        let adapterManaged = (extra.lowPower != .unmanaged && extra.lowPower != .belowLevel)
            || (powerCapabilities.supportsHighPower && extra.highPower != .unmanaged)

        if (!batteryManaged && powerModeTracker.writtenBattery != nil)
            || (!adapterManaged && powerModeTracker.writtenAdapter != nil) {
            if let current = PowerModeState.current() {
                let restoreCmds = powerModeTracker.restoreCommands(
                    current: current,
                    restoreBattery: !batteryManaged,
                    restoreAdapter: !adapterManaged
                )
                for cmd in restoreCmds {
                    PowerModeState.run(cmd)
                }
                if !restoreCmds.isEmpty {
                    lastPowerModeState = PowerModeState.current()
                    lastPowerModeRead = now
                }
            }
        }

        let hasRules = batteryManaged || adapterManaged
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
        guard let current = PowerModeState.current() else {
            lastPowerModeRead = now
            return
        }
        let changes = current.changes(
            for: extra, percentage: snapshot.percentage, supportsHighPower: powerCapabilities.supportsHighPower
        )
        if !changes.isEmpty {
            powerModeTracker.recordChanges(changes, previous: current)
            for change in changes {
                PowerModeState.run(change)
            }
        }
        lastPowerModeState = changes.isEmpty ? current : PowerModeState.current()
        lastPowerModeRead = now
    }

    private func restoreTrackedPowerModesLocked() {
        guard geteuid() == 0, powerModeTracker.hasTrackedChanges, let current = PowerModeState.current() else { return }
        let cmds = powerModeTracker.restoreCommands(current: current, restoreBattery: true, restoreAdapter: true)
        for cmd in cmds {
            PowerModeState.run(cmd)
        }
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
            sleepCoordinator.onUserIPCCommand()
            updated.sanitize()
            updated.lastCalibrationDate = [updated.lastCalibrationDate, settings.lastCalibrationDate]
                .compactMap { $0 }.max()
            updated.extra.calibrationSnoozedUntil = [
                updated.extra.calibrationSnoozedUntil, settings.extra.calibrationSnoozedUntil
            ].compactMap { $0 }.max()
            settings = updated
            settingsRevision += 1
            lastPowerModeCheck = nil
            try? settingsStore.save(updated)
        case .startTopUp:
            sleepCoordinator.onUserIPCCommand()
            engine.startTopUp(target: 100)
        case .startTopUpTarget(let percent):
            sleepCoordinator.onUserIPCCommand()
            engine.startTopUp(target: percent)
        case .cancelTopUp:
            sleepCoordinator.onUserIPCCommand()
            engine.cancelTopUp()
        case .startCalibration:
            sleepCoordinator.onUserIPCCommand()
            engine.startCalibration()
        case .pauseCalibration:
            sleepCoordinator.onUserIPCCommand()
            engine.pauseCalibration()
        case .resumeCalibration:
            sleepCoordinator.onUserIPCCommand()
            engine.resumeCalibration()
        case .cancelCalibration:
            sleepCoordinator.onUserIPCCommand()
            engine.cancelCalibration()
        case .hold(let percent):
            sleepCoordinator.onUserIPCCommand()
            engine.hold(at: capabilities.holdTarget(for: percent))
        case .resumeCharging:
            sleepCoordinator.onUserIPCCommand()
            engine.resumeNormalCharging()
        case .setLimit(let percent):
            sleepCoordinator.onUserIPCCommand()
            guard engine.calibrationStage == .idle else {
                return HelperResponse(ok: false, message: "Cannot change charge limit during calibration.")
            }
            let clamped = max(50, min(100, percent))
            engine.resumeNormalCharging()
            settings.mode = .manual
            settings.manualUpperLimit = clamped
            settings.manualSailingLower = min(settings.manualSailingLower, max(40, clamped - 5))
            settings.sanitize()
            settingsRevision += 1
            try? settingsStore.save(settings)
        case .setAutoOptimal:
            sleepCoordinator.onUserIPCCommand()
            guard engine.calibrationStage == .idle else {
                return HelperResponse(ok: false, message: "Cannot switch mode during calibration.")
            }
            engine.resumeNormalCharging()
            settings.mode = .autoOptimal
            settings.sanitize()
            settingsRevision += 1
            try? settingsStore.save(settings)
        case .setLowPower(let on):
            sleepCoordinator.onUserIPCCommand()
            guard geteuid() == 0, PowerModeState.run(["-a", "lowpowermode", on ? "1" : "0"]) != nil else {
                return HelperResponse(ok: false, message: "Low Power Mode could not be changed.")
            }
            powerModeTracker.clearAll()
            settings.extra.lowPower = .unmanaged
            if on { settings.extra.highPower = .unmanaged }
            settingsRevision += 1
            try? settingsStore.save(settings)
            lastPowerModeState = PowerModeState.current()
            lastPowerModeRead = Date()
        case .setPowerMode(let level):
            sleepCoordinator.onUserIPCCommand()
            guard geteuid() == 0, PowerModeState.apply(level) else {
                return HelperResponse(ok: false, message: "Power Mode could not be changed.")
            }
            powerModeTracker.clearAll()
            settings.extra.lowPower = .unmanaged
            settings.extra.highPower = .unmanaged
            settingsRevision += 1
            try? settingsStore.save(settings)
            lastPowerModeState = PowerModeState.current()
            lastPowerModeRead = Date()
        case .restoreDefault:
            sleepCoordinator.onUserIPCCommand()
            engine.resumeNormalCharging()
            syncCalibrationPersistenceLocked()
            sleepAssertion.release()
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
        eventMonitor.stop()
        lock.lock()
        defer { lock.unlock() }
        sleepAssertion.release()
        restoreTrackedPowerModesLocked()
        restoreLocked()
        if geteuid() == 0, capabilities.chargeBackend == .macOSLimit, !isSuspended {
            try? limit.write(settings.effectivePolicy.upperLimit)
        }
    }

    func release() {
        eventMonitor.stop()
        lock.lock()
        defer { lock.unlock() }
        sleepAssertion.release()
        restoreTrackedPowerModesLocked()
        calibrationStore.clear()
        restoreLocked()
        if geteuid() == 0, capabilities.chargeBackend == .macOSLimit {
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
            isMacOSCalibrating: engine.isMacOSCalibrating,
            topUpTarget: engine.topUpActive ? engine.topUpTarget : nil,
            isCalibrationPaused: engine.isCalibrationPaused,
            chargeHoldDriftWarning: driftMonitor.hasWarned,
            settingsRevision: settingsRevision,
            daemonEpoch: daemonEpoch,
            executedScheduleKeys: scheduleLedger.activeKeys(),
            calibrationStallWarning: engine.calibrationStallWarning,
            isColdPaused: engine.isColdPaused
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
        switch message {
        case 0xe000_0280:
            lock.lock()
            sleepCoordinator.onWillSleep()
            if settings.extra.pausesChargingAsleep { evaluateLocked() }
            lock.unlock()
            IOAllowPowerChange(powerConnection, argument)
        case 0xe000_0270:
            lock.lock()
            let snap = lastSnapshot
            let cancelIdleSleep = sleepCoordinator.shouldCancelIdleSleep(
                backend: capabilities.chargeBackend,
                calibrationStage: engine.calibrationStage,
                isCalibrationPaused: engine.isCalibrationPaused,
                keepsAwakeUntilLimit: settings.extra.keepsAwakeUntilLimit,
                isCharging: snap?.isCharging ?? false,
                percentage: snap?.percentage ?? 100,
                upperLimit: engine.topUpActive ? engine.topUpTarget : settings.effectivePolicy.upperLimit
            )
            lock.unlock()
            if cancelIdleSleep {
                IOCancelPowerChange(powerConnection, argument)
            } else {
                IOAllowPowerChange(powerConnection, argument)
            }
        case 0xe000_0300:
            lock.lock()
            lastWakeAt = Date()
            sleepCoordinator.onHasPoweredOn()
            PowerdChargePolicy.invalidateCache()
            lastPowerModeCheck = nil
            evaluateLocked()
            lock.unlock()
        default:
            break
        }
    }
}
