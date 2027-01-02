import AppKit
import Combine
import Foundation
import MacBatteryGuardCore
import Network
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppViewModel: ObservableObject {
    @Published var settings: AppSettings
    @Published var snapshot: BatterySnapshot
    @Published var capabilities: SMCCapabilities?
    @Published var decision: PolicyDecision?
    @Published var awakeStatus: AgentAwakeStatus = AgentAwakeStatus()
    /// Why sleep prevention is paused, or why the last session ended.
    @Published private(set) var awakeNotice: String?
    @Published var conflicts: [String] = []
    @Published var helperConnected: Bool = false
    @Published var helperRunningAsRoot: Bool = false
    /// An installed helper from another version of the app, which must be installed again.
    @Published private(set) var helperOutdated = false
    @Published private(set) var acceptsLowLimits = true
    @Published private(set) var history: BatteryHistory
    @Published private(set) var powerMode: PowerModeState?
    @Published private(set) var powerCapabilities: PowerModeCapabilities
    @Published private(set) var calibrationStartedAt: Date?
    @Published private(set) var isMacOSCalibrating = false
    @Published private(set) var isCalibrationPaused = false
    @Published private(set) var topUpTarget: Int?
    @Published private(set) var chargeHoldDriftWarning = false
    @Published private(set) var calibrationStallWarning = false
    @Published private(set) var isColdPaused = false
    @Published private(set) var activelyThrottledBundleIDs: Set<String> = []
    @Published private(set) var activeContextProfile: ContextProfileRule?
    @Published private(set) var overriddenContextRuleID: UUID?
    @Published private(set) var currentNetwork: NetworkFingerprintInfo?
    @Published private(set) var currentCPUUsagePercent: Double?
    @Published private(set) var activeAwakeWatchedApps: [String] = []
    @Published private(set) var isCPUAwakeActive = false
    @Published private(set) var isAudioAwakeActive = false
    @Published private(set) var isDisplayAwakeTriggerActive = false
    @Published private(set) var installedConflicts: [InstalledConflict] = []
    @Published private(set) var copiedConflictID: String?
    @Published private(set) var updateCheckState: UpdateCheckState = .idle
    @Published private(set) var copiedSkillInstall = false
    @Published private(set) var copiedBrewUpgrade = false
    private var appControlServer: AppControlSocketServer?
    struct StatusBanner: Equatable {
        enum Action: Equatable {
            case revealFile(URL)
            case undoPreset
        }
        let message: String
        let action: Action?
    }

    @Published private(set) var powerAverage = PowerRollingAverage()
    @Published private(set) var hotkeyWarning: String?
    @Published private(set) var helperActionInProgress: HelperScript?
    @Published private(set) var needsNotificationSettings = false
    @Published private(set) var statusBanner: StatusBanner?
    @Published var lastError: String?
    /// True while the battery drains although it should be charging.
    @Published private(set) var isSlowCharger = false
    @Published var launchAtLogin: Bool = false

    private var settingsBeforePreset: AppSettings?
    private var nativeLimitBeforePreset: Int?

    /// macOS 27+ keeps a charge limit itself, which the app can change without the helper.
    let supportsNativeLimit: Bool
    /// True while the app sets that limit itself. An installed helper takes over with more control.
    var usesNativeLimit: Bool { supportsNativeLimit && capabilities?.chargeBackend != .macOSLimit }
    @Published private(set) var nativeLimit: NativeLimitState?
    @Published private(set) var isApplyingLimit: Bool = false
    @Published private(set) var limitNotice: String?
    private let nativeClient = NativeChargeLimitClient()
    let nativeLimitOptions: [Int]
    /// Changes around every write, so a refresh that started before it is not mistaken for the result.
    private var nativeEpoch = 0
    private var lastNativeWrite: (limit: Int, date: Date)?
    /// Set at launch and on wake, cleared once the limit was compared with the user's choice.
    private var limitCheckPending = true

    private let settingsStore = SettingsStore()
    private let smc = SMCClient()
    private let telemetry: BatteryTelemetryReader
    private let ipc = HelperIPCClient()
    private let awakeGuard = AgentAwakeGuard()
    private let agentMonitor = AgentActivityMonitor()
    private let appThrottleController = AppThrottleController()
    private let cpuSampler = HostCPUSampler()
    private var cpuAwakeTrigger = CPUAwakeTrigger()
    private var highEnergyDrainMonitor = HighEnergyDrainMonitor()
    private var isSamplingHighEnergyAlert = false
    private let batteryEvents = BatteryEventMonitor(label: "com.bunnyloop7.MacBatteryGuard.app.events")
    private let networkReader = NetworkContextReader()
    private let pathMonitor = NWPathMonitor()
    private let networkQueue = DispatchQueue(label: "com.bunnyloop7.MacBatteryGuard.network", qos: .utility)
    private let scheduleLedgerStore = ScheduleLedgerStore()
    private var scheduleLedger: ScheduleExecutionLedger
    private let launchedAt = Date()
    private var hasSyncedHelperLedgerOnce = false
    private static let coldStartHelperSyncGrace: TimeInterval = 15
    private var unplugDebouncer = UnplugDebouncer(thresholdSeconds: 15)
    private var isConfirmedUnplugged = false
    private var lastSeenDaemonRevision: Int?
    private var lastSeenDaemonEpoch: String?
    private var lastFootprintCheck: Date = .distantPast
    private var isApplyingContextProfile = false
    /// Kept until the next session, so the user can see why the last one ended.
    private var sessionNotice: String?
    private var timer: Timer?
    let menuBarItem = MenuBarItem()
    private var menuBarUpdates: AnyCancellable?
    private let localCapabilities: SMCCapabilities?
    private let historyURL: URL
    private var alertTracker = AlertTracker()
    private let notifier = Notifier()
    private let systemHooks = SystemHooks()
    private let hotkeys = GlobalHotkeyManager()
    private var lastLocalPowerModeRead: Date = .distantPast
    private var historyDirty = false
    private var lastHistorySave: Date = .distantPast
    private var lastScheduleLedgerSave: Date = .distantPast
    private var helperError: String?
    /// Not `lastCalibrationDate`, which also changes when automatic calibration is switched on.
    private var finishedCalibration: Date?
    private var slowCharger = SlowChargerDetector()
    /// Sent one after another. The helper answers in parallel, so an older limit could arrive last.
    private var helperCommands: [HelperCommand] = []
    private var isSendingHelperCommands = false
    /// Defers cold-start URL actions until the first helper status probe finishes.
    private var hasCompletedInitialRefresh = false
    private var pendingColdStartActions: [AutomationAction] = []

    init() {
        self.telemetry = BatteryTelemetryReader(smc: smc)
        let loaded = settingsStore.load()
        self.settings = loaded
        self.powerCapabilities = PowerModeCapabilities.detect()
        self.powerMode = PowerModeState.current()
        self.snapshot = (try? telemetry.readSnapshot()) ?? BatterySnapshot(
            percentage: 0, isCharging: false, externalConnected: false, fullyCharged: false,
            temperatureC: 0, voltageV: 0, amperageA: 0, powerW: 0, adapterWatts: 0,
            cycleCount: 0, healthPercent: 100, designCapacityMAh: 0, maxCapacityMAh: 0
        )
        let caps = try? smc.probeCapabilities()
        self.capabilities = caps
        self.localCapabilities = caps
        let native = nativeClient.isSupported && (caps?.chargeBackend ?? .unsupported) == .unsupported
        self.supportsNativeLimit = native
        self.nativeLimitOptions = native ? nativeClient.availableLimits() : []
        self.historyURL = settingsStore.fileURL.deletingLastPathComponent().appendingPathComponent("history.json")
        self.history = BatteryHistory.load(from: historyURL)
        self.scheduleLedger = scheduleLedgerStore.load()
        if self.scheduleLedger.lastCheckedAt == nil {
            self.scheduleLedger.lastCheckedAt = Date()
        }
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.prepareForTermination() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLimitAfterWake() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluateContextProfiles() }
        }
        appThrottleController.start { [weak self] in
            self?.reconcileAppThrottling()
        }
        systemHooks.start { [weak self] in
            guard let self else {
                return SystemHooks.State(
                    isHoldingLid: false,
                    locksWhenLidCloses: false,
                    mutesWhenDisplaySleeps: false,
                    allowsClosedLidDisplayAwake: false
                )
            }
            let wantsClosedDisplay = self.awakeStatus.isKeepingDisplayAwake
                && (self.settings.agentAwake.session?.allowsClosedLidDisplay == true
                    || self.settings.extra.allowsClosedLidDisplayAwake)
            return SystemHooks.State(
                isHoldingLid: self.awakeStatus.isHoldingLid,
                locksWhenLidCloses: self.settings.extra.locksWhenLidCloses,
                mutesWhenDisplaySleeps: self.settings.extra.mutesWhenDisplaySleeps,
                allowsClosedLidDisplayAwake: wantsClosedDisplay
            )
        }
        syncHotkeys()
        // Runs after the change that announced itself.
        menuBarUpdates = objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.menuBarItem.show(MenuBarItem.Content(
                    symbol: self.settings.extra.menuBarStyle == .percent ? nil : self.menuBarSymbol,
                    awakeSymbol: self.menuBarAwakeSymbol,
                    text: self.menuBarText
                ))
            }
        }
        LinkReceiver.onOpen = { [weak self] url in self?.open(url) }
        startAppControlServer()
        batteryEvents.start { [weak self] in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        startNetworkMonitoring()
        refresh()
        startPolling()
    }

    private func startNetworkMonitoring() {
        let reader = networkReader
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            let info = reader.currentFingerprint()
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.currentNetwork != info {
                    self.currentNetwork = info
                    self.evaluateContextProfiles()
                }
            }
        }
        pathMonitor.start(queue: networkQueue)
        networkQueue.async { [weak self] in
            let info = reader.currentFingerprint()
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.currentNetwork != info {
                    self.currentNetwork = info
                    self.evaluateContextProfiles()
                }
            }
        }
    }

    func refreshNetworkFingerprint() {
        let reader = networkReader
        networkQueue.async { [weak self] in
            let info = reader.currentFingerprint()
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.currentNetwork != info {
                    self.currentNetwork = info
                    self.evaluateContextProfiles()
                }
            }
        }
    }

    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    // MARK: - Refresh

    private enum HelperReply: Sendable {
        case absent
        case outdated
        case connected(DaemonStatusPayload)
    }

    private struct Reading: Sendable {
        let snapshot: BatterySnapshot?
        let limit: NativeLimitState?
        let conflicts: [String]
        let workingAgents: [String]
        let helper: HelperReply
        let localPowerMode: PowerModeState?
        let cpuUsagePercent: Double?
        let installedConflicts: [InstalledConflict]?
    }

    func refresh() {
        let epoch = nativeEpoch
        let client = nativeClient
        let hasNativeLimit = supportsNativeLimit
        let reader = telemetry
        let monitor = agentMonitor
        let sampler = cpuSampler
        let awake = settings.agentAwake
        let ipcClient = ipc
        let now = Date()
        let shouldReadLocalPower = !helperConnected && now.timeIntervalSince(lastLocalPowerModeRead) >= 60
        if shouldReadLocalPower { lastLocalPowerModeRead = now }
        let shouldScanFootprints = now.timeIntervalSince(lastFootprintCheck) >= 60
        if shouldScanFootprints { lastFootprintCheck = now }
        let isMacOS27 = supportsNativeLimit || capabilities?.chargeBackend == .macOSLimit
        Task.detached(priority: .utility) { [weak self] in
            let processes = ProcessInspector.runningProcesses()
            let helper = Self.askHelper(ipcClient)
            var snapshot: BatterySnapshot?
            if case .connected(let status) = helper { snapshot = status.snapshot }
            let runningConflicts = ConflictDetector.detectRunningConflicts(in: processes.map(\.path))
            let footprints = shouldScanFootprints
                ? ConflictDetector.detectInstalledFootprints(
                    runningConflicts: runningConflicts,
                    usesMacOS27Limit: isMacOS27
                )
                : nil
            let reading = Reading(
                snapshot: snapshot ?? (try? reader.readSnapshot()),
                limit: hasNativeLimit ? try? client.readState() : nil,
                conflicts: runningConflicts,
                workingAgents: awake.enabled
                    ? monitor.workingAgents(among: awake.watchedProcesses, processes: processes) : [],
                helper: helper,
                localPowerMode: shouldReadLocalPower ? PowerModeState.current() : nil,
                cpuUsagePercent: sampler.sampleUsagePercent(),
                installedConflicts: footprints
            )
            await self?.apply(reading, epoch: epoch)
        }
    }

    nonisolated private static func askHelper(_ client: HelperIPCClient) -> HelperReply {
        guard FileManager.default.fileExists(atPath: client.socketPath) else { return .absent }
        do {
            guard let status = try client.send(.status).status,
                  status.protocolVersion == HelperConstants.protocolVersion else { return .outdated }
            return .connected(status)
        } catch HelperIPCError.invalidResponse {
            return .outdated
        } catch {
            return .absent
        }
    }

    private func apply(_ reading: Reading, epoch: Int) {
        // Every assignment below redraws the menu, so publish only what changed.
        if conflicts != reading.conflicts {
            if reading.conflicts.isEmpty { lastError = nil }
            conflicts = reading.conflicts
            lastFootprintCheck = .distantPast
        }
        if let footprints = reading.installedConflicts, installedConflicts != footprints {
            installedConflicts = footprints
        }
        if let cpu = reading.cpuUsagePercent {
            currentCPUUsagePercent = cpu
        }
        if let snapshot = reading.snapshot { self.snapshot = snapshot }
        isConfirmedUnplugged = unplugDebouncer.update(externalConnected: snapshot.externalConnected)

        switch reading.helper {
        case .connected(let status):
            helperOutdated = false
            applyHelperStatus(status, fromAppWrite: false)
        case .absent, .outdated:
            if case .outdated = reading.helper { helperOutdated = true } else { helperOutdated = false }
            if helperConnected {
                helperConnected = false
                helperRunningAsRoot = false
                decision = nil
                calibrationStartedAt = nil
                isMacOSCalibrating = false
                isCalibrationPaused = false
                topUpTarget = nil
                chargeHoldDriftWarning = false
                calibrationStallWarning = false
                isColdPaused = false
                lastSeenDaemonRevision = nil
                lastSeenDaemonEpoch = nil
                capabilities = localCapabilities
                limitCheckPending = true
            }
            if let local = reading.localPowerMode, powerMode != local { powerMode = local }
        }

        updateAwake(workingAgents: settings.agentAwake.enabled ? reading.workingAgents : [])
        if usesNativeLimit { applyNativeLimit(reading.limit, epoch: epoch) }
        evaluateContextProfiles()
        reconcileAppThrottling()

        let wantsCharge = usesNativeLimit ? nativePhase == .waiting : decision?.phase.wantsCharge == true
        let isSlow = slowCharger.update(snapshot: snapshot, wantsCharge: wantsCharge && conflicts.isEmpty)
        if isSlowCharger != isSlow { isSlowCharger = isSlow }
        powerAverage.record(snapshot)
        if history.record(snapshot) { historyDirty = true }
        if historyDirty, Date().timeIntervalSince(lastHistorySave) >= 60 {
            try? history.save(to: historyURL)
            historyDirty = false
            lastHistorySave = Date()
        }
        let extra = settings.extra
        let alerts = alertTracker.update(
            snapshot: snapshot,
            limit: currentLimit,
            decision: decision,
            lowLevel: extra.lowBatteryAlertLevel,
            hotC: extra.hotAlertC,
            isSlowCharger: isSlowCharger,
            isTopUpFull: usesNativeLimit && settings.topUp?.reachedFull == true,
            chargeHoldDriftWarning: chargeHoldDriftWarning,
            calibrationCompletedDate: finishedCalibration,
            calibrationSnoozed: isCalibrationSnoozed
        )
        let announcesTopUp = alerts.contains(.topUpComplete) && extra.alerts.contains(.topUpComplete)
        for alert in alerts where !(announcesTopUp && alert == .limitReached) { notify(alert) }
        checkHighEnergyDrainAlert()
        if !hasCompletedInitialRefresh {
            hasCompletedInitialRefresh = true
            let queued = pendingColdStartActions
            pendingColdStartActions.removeAll()
            for action in queued { perform(action) }
        }
        runSchedule()
    }

    private var isForceDischargingNow: Bool {
        decision?.action == .forceDischarge
            || decision?.phase == .discharging
            || (decision?.phase == .calibrating
                && (decision?.calibrationStage == .dischargingTo15 || decision?.calibrationStage == .dischargingToTarget))
    }

    private func checkHighEnergyDrainAlert() {
        guard settings.extra.alerts.contains(.highEnergyApp) else {
            highEnergyDrainMonitor.reset()
            return
        }
        guard !isSamplingHighEnergyAlert else { return }
        let triggered = highEnergyDrainMonitor.update(
            snapshot: snapshot,
            thresholdWatts: settings.extra.highEnergyAlertWatts,
            isForceDischarging: isForceDischargingNow
        )
        guard triggered else { return }
        isSamplingHighEnergyAlert = true
        let drainW = abs(snapshot.powerW)
        let ownPath = Bundle.main.bundlePath
        Task.detached(priority: .utility) { [weak self] in
            let uses = EnergyUse.current().filter { $0.path != ownPath && $0.impact >= EnergyUse.significant }
            let top = uses.first
            await self?.finishHighEnergyAlertSample(top: top, drainWatts: drainW)
        }
    }

    private func finishHighEnergyAlertSample(top: EnergyUse?, drainWatts: Double) {
        isSamplingHighEnergyAlert = false
        guard !snapshot.externalConnected, !isForceDischargingNow else { return }
        let detail: String
        if let top {
            detail = l.highEnergyAppBody(name: top.name, impact: top.impact, watts: drainWatts)
        } else {
            detail = l.highEnergyGenericBody(watts: drainWatts)
        }
        notify(.highEnergyApp, detail: detail)
    }

    var healthAnalysis: BatteryHealthAnalysis {
        BatteryHealthAnalysis.analyze(history: history, current: snapshot)
    }

    private func applyHelperStatus(_ status: DaemonStatusPayload, fromAppWrite: Bool = false) {
        let isNew = !helperConnected
        helperConnected = true
        helperRunningAsRoot = status.isRunningAsRoot
        if capabilities != status.capabilities { capabilities = status.capabilities }
        if decision != status.decision { decision = status.decision }
        if acceptsLowLimits != status.acceptsLowLimits { acceptsLowLimits = status.acceptsLowLimits }
        if let pm = status.powerMode, powerMode != pm { powerMode = pm }
        if let caps = status.powerCapabilities, powerCapabilities != caps { powerCapabilities = caps }
        if calibrationStartedAt != status.calibrationStartedAt { calibrationStartedAt = status.calibrationStartedAt }
        if isMacOSCalibrating != status.isMacOSCalibrating { isMacOSCalibrating = status.isMacOSCalibrating }
        if isCalibrationPaused != status.isCalibrationPaused { isCalibrationPaused = status.isCalibrationPaused }
        if topUpTarget != status.topUpTarget { topUpTarget = status.topUpTarget }
        if chargeHoldDriftWarning != status.chargeHoldDriftWarning {
            chargeHoldDriftWarning = status.chargeHoldDriftWarning
        }
        if calibrationStallWarning != status.calibrationStallWarning {
            calibrationStallWarning = status.calibrationStallWarning
        }
        if isColdPaused != status.isColdPaused {
            isColdPaused = status.isColdPaused
        }
        hasSyncedHelperLedgerOnce = true
        if !status.executedScheduleKeys.isEmpty {
            let merged = scheduleLedger.merge(keys: status.executedScheduleKeys)
            if merged {
                try? scheduleLedgerStore.save(scheduleLedger)
                lastScheduleLedgerSave = Date()
            }
            var disabledAnyOneTime = false
            for idx in settings.extra.schedule.indices {
                let rule = settings.extra.schedule[idx]
                if rule.isOn && rule.weekdays.isEmpty && scheduleLedger.hasAnyExecution(for: rule.id) {
                    settings.extra.schedule[idx].isOn = false
                    disabledAnyOneTime = true
                }
            }
            if disabledAnyOneTime {
                try? settingsStore.save(settings)
            }
        }
        if helperError != status.lastHardwareError {
            helperError = status.lastHardwareError
            lastError = status.lastHardwareError
        }
        let calibrated = status.settings.lastCalibrationDate
        if let calibrated, calibrated > settings.lastCalibrationDate ?? .distantPast {
            saveSettings {
                $0.lastCalibrationDate = calibrated
                $0.extra.calibrationSnoozedUntil = nil
            }
            if !isNew { finishedCalibration = calibrated }
        }
        if let snoozed = status.settings.extra.calibrationSnoozedUntil,
           snoozed > settings.extra.calibrationSnoozedUntil ?? .distantPast {
            saveSettings { $0.extra.calibrationSnoozedUntil = snoozed }
        }

        if isNew {
            lastSeenDaemonEpoch = status.daemonEpoch
            lastSeenDaemonRevision = status.settingsRevision
            saveSettings {
                if supportsNativeLimit, !$0.extra.helperAdopted, let chosen = $0.preferredLimit, chosen != 80 {
                    $0.mode = .manual
                    $0.manualUpperLimit = chosen
                }
                $0.extra.helperAdopted = true
                $0.topUp = nil
            }
            persistAndSyncSettings()
            return
        }

        if fromAppWrite {
            lastSeenDaemonEpoch = status.daemonEpoch
            lastSeenDaemonRevision = max(lastSeenDaemonRevision ?? 0, status.settingsRevision)
            return
        }

        let epochChanged = !status.daemonEpoch.isEmpty
            && lastSeenDaemonEpoch != nil
            && lastSeenDaemonEpoch != status.daemonEpoch
        if epochChanged {
            lastSeenDaemonEpoch = status.daemonEpoch
            lastSeenDaemonRevision = status.settingsRevision
            if !isSendingHelperCommands && status.settingsRevision > 0 {
                let remote = status.settings
                saveSettings {
                    $0.mode = remote.mode
                    $0.manualUpperLimit = remote.manualUpperLimit
                    $0.manualSailingEnabled = remote.manualSailingEnabled
                    $0.manualSailingLower = remote.manualSailingLower
                    $0.extra.lowPower = remote.extra.lowPower
                    $0.extra.highPower = remote.extra.highPower
                }
            }
            return
        }

        if !isSendingHelperCommands,
           let seen = lastSeenDaemonRevision,
           status.settingsRevision > seen {
            lastSeenDaemonRevision = status.settingsRevision
            let remote = status.settings
            saveSettings {
                $0.mode = remote.mode
                $0.manualUpperLimit = remote.manualUpperLimit
                $0.manualSailingEnabled = remote.manualSailingEnabled
                $0.manualSailingLower = remote.manualSailingLower
                $0.extra.lowPower = remote.extra.lowPower
                $0.extra.highPower = remote.extra.highPower
            }
        } else if lastSeenDaemonRevision == nil {
            lastSeenDaemonEpoch = status.daemonEpoch
            lastSeenDaemonRevision = status.settingsRevision
        }
    }

    var isCalibrationSnoozed: Bool {
        settings.extra.calibrationSnoozedUntil.map { Date() < $0 } ?? false
    }

    var isCalibrationDueBannerVisible: Bool {
        helperConnected && capabilities?.canDischarge == true
            && decision?.calibrationDue == true && decision?.calibrationStage == .idle
            && !isCalibrationSnoozed
    }

    func snoozeCalibration(days: Int = 7) {
        settings.snoozeCalibration(days: days)
        persistAndSyncSettings()
    }

    var activeTopUpTarget: Int? {
        if usesNativeLimit { return settings.topUp?.targetPercent }
        return decision?.topUpActive == true ? (topUpTarget ?? 100) : nil
    }

    /// Where charging stops at the moment.
    var currentLimit: Int {
        if let target = activeTopUpTarget { return target }
        if usesNativeLimit { return nativeLimit?.effectiveLimit ?? 100 }
        return settings.effectivePolicy.upperLimit
    }

    func persistAndSyncSettings(clearsUndo: Bool = true) {
        if clearsUndo { clearPresetUndo() }
        if supportsNativeLimit, helperConnected {
            // What the app goes back to when the helper is removed.
            settings.preferredLimit = max(80, settings.effectivePolicy.upperLimit)
        }
        try? settingsStore.save(settings)
        syncHotkeys()
        updateAwake(workingAgents: settings.agentAwake.enabled ? awakeStatus.workingAgents : [])
        sendHelperCommand(.applySettings(settings))
    }

    private func clearPresetUndo() {
        settingsBeforePreset = nil
        nativeLimitBeforePreset = nil
        if statusBanner?.action == .undoPreset { statusBanner = nil }
    }

    private var hardwareHoldsLimitAsleep: Bool {
        usesNativeLimit
            || capabilities?.chargeBackend == .macOSLimit
            || capabilities?.chargeBackend == .firmwareHysteresis
    }

    // MARK: - Sleep Prevention

    /// nil hours keep the Mac awake until the user stops it.
    func startAwakeSession(hours: Int?) {
        startAwakeSession(minutes: hours.map { $0 * 60 })
    }

    /// nil minutes keep the Mac awake until the user stops it.
    func startAwakeSession(minutes: Int?, keepDisplayAwake: Bool? = nil, allowClosedLidDisplay: Bool? = nil) {
        sessionNotice = nil
        let keepDisplay = keepDisplayAwake ?? (settings.agentAwake.sessionKeepDisplayAwake ?? false)
        let closedLidDisp = allowClosedLidDisplay ?? (keepDisplay && settings.extra.allowsClosedLidDisplayAwake)
        settings.agentAwake.session = AwakeSession(
            id: UUID().uuidString,
            until: minutes.map { Date().addingTimeInterval(Double(max(1, $0)) * 60) },
            includesLid: true,
            keepDisplayAwake: (keepDisplay || closedLidDisp) ? true : nil,
            allowClosedLidDisplay: closedLidDisp ? true : nil
        )
        persistAndSyncSettings()
    }

    func startAwakeSession(untilHour: Int, minute: Int, keepDisplayAwake: Bool? = nil) {
        sessionNotice = nil
        let keepDisplay = keepDisplayAwake ?? (settings.agentAwake.sessionKeepDisplayAwake ?? false)
        let closedLidDisp = keepDisplay && settings.extra.allowsClosedLidDisplayAwake
        let target = AwakeSession.nextDate(hour: untilHour, minute: minute)
        settings.agentAwake.session = AwakeSession(
            id: UUID().uuidString,
            until: target,
            includesLid: true,
            keepDisplayAwake: (keepDisplay || closedLidDisp) ? true : nil,
            allowClosedLidDisplay: closedLidDisp ? true : nil
        )
        persistAndSyncSettings()
    }

    func stopAwakeSession() {
        sessionNotice = nil
        settings.agentAwake.session = nil
        persistAndSyncSettings()
        systemHooks.restoreBuiltinBrightnessIfNeeded()
    }

    // MARK: - User-Level App Control IPC (Awake CLI without Root Helper)

    var appVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.3.1"
    }

    private func startAppControlServer() {
        do {
            let server = try AppControlSocketServer()
            try server.start { [weak self] command, deadline, reply in
                Task { @MainActor [weak self] in
                    guard let self else {
                        reply(AppControlResponse(
                            ok: false,
                            errorCode: "APP_SHUTTING_DOWN",
                            message: "MacBatteryGuard is terminating."
                        ))
                        return
                    }
                    if Date() > deadline {
                        reply(AppControlResponse(
                            ok: false,
                            errorCode: "TIMED_OUT",
                            message: "Request expired before execution; run `awake status --json` to verify state."
                        ))
                        return
                    }
                    reply(self.handleAppControlCommand(command))
                }
            }
            appControlServer = server
        } catch {
            fputs("MacBatteryGuard: app control socket unavailable: \(error.localizedDescription)\n", stderr)
        }
    }

    private func currentSafetyBlockerCode() -> String? {
        let block = settings.agentAwake.block(
            percentage: snapshot.percentage,
            onBattery: !snapshot.externalConnected,
            overheated: ProcessInfo.processInfo.thermalState == .critical,
            unplugConfirmed: isConfirmedUnplugged
        )
        switch block {
        case .overheated: return "OVERHEATED"
        case .lowBattery: return "LOW_BATTERY"
        case .unplugged: return "UNPLUGGED"
        case nil: return nil
        }
    }

    private func currentAwakeStatusPayload(now: Date = Date()) -> AwakeStatusPayload {
        let activeSession = settings.agentAwake.session.flatMap { $0.isExpired(at: now) ? nil : $0 }
        let topology = SystemHooks.displayTopology
        let blocker = currentSafetyBlockerCode()
        let customActive = !activeAwakeWatchedApps.isEmpty
            || isCPUAwakeActive
            || isAudioAwakeActive
            || isDisplayAwakeTriggerActive
        let permitsClosedDisplay = (activeSession?.allowsClosedLidDisplay == true)
            || settings.extra.allowsClosedLidDisplayAwake
        let isProtected = awakeStatus.isPreventingSleep && awakeStatus.isHoldingLid && blocker == nil
        return AwakeStatusPayload(
            active: awakeStatus.isPreventingSleep,
            protected: isProtected,
            isHoldingLid: awakeStatus.isHoldingLid,
            isKeepingDisplayAwake: awakeStatus.isKeepingDisplayAwake,
            allowsClosedLidDisplay: awakeStatus.isKeepingDisplayAwake && permitsClosedDisplay,
            lastDimStatus: systemHooks.lastDimStatus,
            manualSessionActive: activeSession != nil,
            sessionId: activeSession?.effectiveID,
            endsAt: activeSession?.until,
            workingAgents: awakeStatus.workingAgents,
            customTriggersActive: customActive,
            lidClosed: SystemHooks.isLidClosed,
            hasExternalDisplay: topology.hasExternal,
            onACPower: snapshot.externalConnected,
            batteryPercentage: snapshot.percentage,
            batteryTemperatureC: snapshot.temperatureC,
            lowBatteryCutoff: settings.agentAwake.lowBatteryStop ?? AgentAwakeSettings.defaultLowBatteryStop,
            safetyAutoStop: settings.agentAwake.isSafetyAutoStopEnabled,
            stopOnUnplug: settings.agentAwake.stopsOnBattery ?? false,
            safetyBlocker: blocker,
            conflicts: conflicts,
            appVersion: appVersionString
        )
    }

    private func handleAppControlCommand(_ command: AppControlCommand) -> AppControlResponse {
        let now = Date()
        switch command {
        case .awakeStatus:
            let payload = currentAwakeStatusPayload(now: now)
            return AppControlResponse(
                ok: true,
                sessionId: payload.sessionId,
                protected: payload.protected,
                status: payload
            )

        case .awakePreflight:
            let payload = currentAwakeStatusPayload(now: now)
            let preflight = AwakePreflightPayload.evaluate(status: payload)
            return AppControlResponse(
                ok: preflight.readyToCloseLid,
                errorCode: preflight.readyToCloseLid ? nil : "NOT_READY",
                message: preflight.readyToCloseLid ? nil : "MacBook is not ready for closed-lid operation.",
                sessionId: payload.sessionId,
                protected: payload.protected,
                nextSteps: preflight.nextSteps.isEmpty ? nil : preflight.nextSteps,
                status: payload,
                preflight: preflight
            )

        case .awakeEnsure(let minutes, let keepDisplay, let allowClosed):
            if let blocker = currentSafetyBlockerCode() {
                let payload = currentAwakeStatusPayload(now: now)
                return AppControlResponse(
                    ok: false,
                    errorCode: "BLOCKED_BY_SAFETY",
                    message: "Cannot enable awake protection while safety blocker '\(blocker)' is active.",
                    sessionId: payload.sessionId,
                    created: false,
                    changed: false,
                    protected: false,
                    nextSteps: AwakePreflightPayload.evaluate(status: payload).nextSteps,
                    status: payload
                )
            }
            let (merged, created, changed) = AwakeSession.mergeEnsure(
                existing: settings.agentAwake.session,
                requestedMinutes: minutes,
                requestedKeepDisplay: keepDisplay,
                requestedClosedLidDisplay: allowClosed,
                now: now
            )
            sessionNotice = nil
            settings.agentAwake.session = merged
            persistAndSyncSettings()
            let updated = currentAwakeStatusPayload(now: Date())
            if !updated.protected {
                return AppControlResponse(
                    ok: false,
                    errorCode: updated.safetyBlocker != nil ? "BLOCKED_BY_SAFETY" : "LID_HOLD_FAILED",
                    message: "Awake session was saved, but closed-lid protection is not active.",
                    sessionId: updated.sessionId,
                    created: created,
                    changed: changed,
                    protected: false,
                    nextSteps: AwakePreflightPayload.evaluate(status: updated).nextSteps,
                    status: updated
                )
            }
            return AppControlResponse(
                ok: true,
                sessionId: updated.sessionId,
                created: created,
                changed: changed,
                protected: true,
                status: updated
            )

        case .awakeStart(let minutes, let keepDisplay, let allowClosed):
            if let existing = settings.agentAwake.session, !existing.isExpired(at: now) {
                let payload = currentAwakeStatusPayload(now: now)
                return AppControlResponse(
                    ok: false,
                    errorCode: "SESSION_ALREADY_ACTIVE",
                    message: "A manual awake session is already active. Use `awake ensure` to extend or reuse it.",
                    sessionId: existing.effectiveID,
                    created: false,
                    changed: false,
                    protected: payload.protected,
                    nextSteps: ["Use `awake ensure <duration> --json` to extend the shared session without replacing it."],
                    status: payload
                )
            }
            if let blocker = currentSafetyBlockerCode() {
                let payload = currentAwakeStatusPayload(now: now)
                return AppControlResponse(
                    ok: false,
                    errorCode: "BLOCKED_BY_SAFETY",
                    message: "Cannot start awake session while safety blocker '\(blocker)' is active.",
                    created: false,
                    changed: false,
                    protected: false,
                    nextSteps: AwakePreflightPayload.evaluate(status: payload).nextSteps,
                    status: payload
                )
            }
            startAwakeSession(
                minutes: minutes,
                keepDisplayAwake: (keepDisplay == true) || (allowClosed == true),
                allowClosedLidDisplay: allowClosed == true
            )
            let updated = currentAwakeStatusPayload(now: Date())
            if !updated.protected {
                return AppControlResponse(
                    ok: false,
                    errorCode: updated.safetyBlocker != nil ? "BLOCKED_BY_SAFETY" : "LID_HOLD_FAILED",
                    message: "Failed to activate closed-lid protection.",
                    sessionId: updated.sessionId,
                    created: true,
                    changed: true,
                    protected: false,
                    nextSteps: AwakePreflightPayload.evaluate(status: updated).nextSteps,
                    status: updated
                )
            }
            return AppControlResponse(
                ok: true,
                sessionId: updated.sessionId,
                created: true,
                changed: true,
                protected: true,
                status: updated
            )

        case .awakeStop(let requestedSessionId, let force):
            guard let existing = settings.agentAwake.session, !existing.isExpired(at: now) else {
                let payload = currentAwakeStatusPayload(now: now)
                return AppControlResponse(
                    ok: true,
                    message: "No active manual session.",
                    changed: false,
                    protected: payload.protected,
                    status: payload
                )
            }
            if let reqID = requestedSessionId, !force, reqID != existing.effectiveID {
                let payload = currentAwakeStatusPayload(now: now)
                return AppControlResponse(
                    ok: false,
                    errorCode: "SESSION_MISMATCH",
                    message: "Active session ID does not match '\(reqID)'. Refusing to stop another session.",
                    sessionId: existing.effectiveID,
                    changed: false,
                    protected: payload.protected,
                    nextSteps: ["Leave the shared session running, or ask the user before passing --force."],
                    status: payload
                )
            }
            let stoppedID = existing.effectiveID
            stopAwakeSession()
            let updated = currentAwakeStatusPayload(now: Date())
            return AppControlResponse(
                ok: true,
                sessionId: stoppedID,
                changed: true,
                protected: updated.protected,
                status: updated
            )

        case .awakeDisplay(let keepDisplay, let allowClosed):
            settings.agentAwake.sessionKeepDisplayAwake = keepDisplay
            if let allowClosed {
                settings.extra.allowsClosedLidDisplayAwake = keepDisplay && allowClosed
            } else if !keepDisplay {
                settings.extra.allowsClosedLidDisplayAwake = false
            }
            if var active = settings.agentAwake.session, !active.isExpired(at: now) {
                active.keepDisplayAwake = keepDisplay ? true : nil
                if !keepDisplay {
                    active.allowClosedLidDisplay = nil
                } else if let allowClosed {
                    active.allowClosedLidDisplay = allowClosed ? true : nil
                }
                settings.agentAwake.session = active
            }
            persistAndSyncSettings()
            if !keepDisplay || allowClosed == false {
                systemHooks.restoreBuiltinBrightnessIfNeeded()
            }
            let updated = currentAwakeStatusPayload(now: Date())
            return AppControlResponse(
                ok: true,
                sessionId: updated.sessionId,
                changed: true,
                protected: updated.protected,
                status: updated
            )
        }
    }

    // MARK: - Manual Update Check & Bundled Skill Helper

    func checkForUpdates() {
        guard updateCheckState != .checking else { return }
        updateCheckState = .checking
        let current = appVersionString
        Task { [weak self] in
            let result = await ManualUpdateChecker.check(currentVersion: current)
            self?.updateCheckState = result
        }
    }

    static let skillInstallCommand =
        "npx skills add /Applications/MacBatteryGuard.app/Contents/Resources/Skills/macbatteryguard --skill macbatteryguard -g -a '*'"
    static let brewUpgradeCommand = "brew upgrade --cask macbatteryguard"

    func copySkillInstallCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.skillInstallCommand, forType: .string)
        copiedSkillInstall = true
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            copiedSkillInstall = false
        }
    }

    func copyBrewUpgradeCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.brewUpgradeCommand, forType: .string)
        copiedBrewUpgrade = true
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            copiedBrewUpgrade = false
        }
    }

    func setSafetyAutoStop(_ enabled: Bool) {
        settings.agentAwake.safetyAutoStop = enabled
        persistAndSyncSettings()
    }

    func isLongevityPresetActive(_ preset: LongevityPreset) -> Bool {
        guard canControlCharging else { return false }
        if isTopUpActive { return false }
        if let phase = decision?.phase, phase == .paused || phase == .discharging || phase == .calibrating {
            return false
        }
        return settings.isLongevityPresetActive(
            preset,
            usesNativeLimit: usesNativeLimit,
            nativeEffectiveLimit: nativeLimit?.effectiveLimit,
            hardwareHoldsLimitAsleep: hardwareHoldsLimitAsleep,
            helperConnected: helperConnected
        )
    }

    func applyLongevityPreset(_ preset: LongevityPreset) {
        if !canControlCharging || (preset == .desk60 && usesNativeLimit) {
            askForHelper()
            return
        }
        guard decision?.calibrationStage ?? .idle == .idle else { return }
        noteManualPolicyChange()
        lastError = nil
        settingsBeforePreset = settings
        nativeLimitBeforePreset = nativeLimit?.effectiveLimit
        settings.applyLongevityPreset(preset, hardwareHoldsLimitAsleep: hardwareHoldsLimitAsleep)
        notifier.requestPermission { [weak self] allowed in
            self?.needsNotificationSettings = !allowed
        }
        if usesNativeLimit {
            try? settingsStore.save(settings)
            syncHotkeys()
            updateAwake(workingAgents: settings.agentAwake.enabled ? awakeStatus.workingAgents : [])
            if settings.topUp != nil || nativeLimit?.effectiveLimit != 80 {
                writeNativeLimit(80, topUp: nil)
            }
        } else {
            let hadOverride = isTopUpActive || decision?.phase == .paused || decision?.phase == .discharging
            persistAndSyncSettings(clearsUndo: false)
            if hadOverride {
                sendHelperCommand(.resumeCharging)
            }
        }
        showStatusBanner(
            l.presetAppliedBanner(preset, usesNative: usesNativeLimit),
            action: .undoPreset,
            duration: 8.0
        )
    }

    func undoLongevityPreset() {
        guard let previous = settingsBeforePreset else { return }
        let prevLimit = nativeLimitBeforePreset
        clearPresetUndo()
        settings = previous
        if usesNativeLimit {
            try? settingsStore.save(settings)
            syncHotkeys()
            updateAwake(workingAgents: settings.agentAwake.enabled ? awakeStatus.workingAgents : [])
            if let prevLimit, prevLimit != nativeLimit?.effectiveLimit || settings.topUp != nil {
                writeNativeLimit(prevLimit, topUp: settings.topUp)
            }
        } else {
            persistAndSyncSettings(clearsUndo: false)
        }
        showStatusBanner(l.presetUndone)
    }

    private static let knownConflictBundlePrefixes = [
        "com.apphousekitchen.aldente",
        "com.opendente",
        "software.micropixels.batfi",
        "com.appgineers.energiza",
        "com.mhaeuser.battery-toolkit"
    ]

    var residualConflicts: [InstalledConflict] {
        installedConflicts.filter { !$0.isRunning }
    }

    func copyConflictRemovalCommand(_ conflict: InstalledConflict) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(conflict.removalCommand, forType: .string)
        copiedConflictID = conflict.id
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if copiedConflictID == conflict.id { copiedConflictID = nil }
        }
    }

    func terminateConflictApps() {
        let ownBundleID = Bundle.main.bundleIdentifier?.lowercased()
        let targets = Set(conflicts.map { $0.lowercased() })
        var requested: [NSRunningApplication] = []
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular || app.activationPolicy == .accessory {
            let bundleID = app.bundleIdentifier?.lowercased() ?? ""
            if let ownBundleID, bundleID == ownBundleID { continue }
            let name = app.localizedName?.lowercased() ?? ""
            let bundleName = app.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() ?? ""
            let matchesName = targets.contains(name) || targets.contains(bundleName)
            let matchesID = Self.knownConflictBundlePrefixes.contains { bundleID.hasPrefix($0) }
            if matchesName || matchesID {
                if app.terminate() { requested.append(app) }
            }
        }
        guard !requested.isEmpty else {
            lastError = l.conflictOnlyHelper
            return
        }
        showStatusBanner(l.conflictQuitSent(requested.count))
        Task {
            for _ in 0..<10 {
                if requested.allSatisfy(\.isTerminated) { break }
                try? await Task.sleep(for: .milliseconds(150))
            }
            self.refresh()
        }
    }

    private func updateAwake(workingAgents: [String]) {
        let block = settings.agentAwake.block(
            percentage: snapshot.percentage,
            onBattery: !snapshot.externalConnected,
            overheated: ProcessInfo.processInfo.thermalState == .critical,
            unplugConfirmed: isConfirmedUnplugged
        )
        if let session = settings.agentAwake.session, block != nil || session.isExpired(at: Date()) {
            saveSettings { $0.agentAwake.session = nil }
            let time = l.formatTime(Date())
            let reason = l.awakeEndedReason(block)
            sessionNotice = "\(time) \(reason)"
            notify(.awakeEnded, detail: reason)
            systemHooks.restoreBuiltinBrightnessIfNeeded()
        }
        let watchedIDs = Set(settings.extra.awakeWatchedAppBundleIDs.map { $0.lowercased() })
        let matchedApps: [String]
        if watchedIDs.isEmpty {
            matchedApps = []
        } else {
            var names: [String] = []
            for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
                guard let id = app.bundleIdentifier?.lowercased(), watchedIDs.contains(id) else { continue }
                names.append(app.localizedName ?? id)
            }
            matchedApps = Array(Set(names)).sorted()
        }
        if activeAwakeWatchedApps != matchedApps { activeAwakeWatchedApps = matchedApps }

        let cpuActive = cpuAwakeTrigger.update(
            usagePercent: currentCPUUsagePercent,
            thresholdPercent: settings.extra.awakeCPUThresholdPercent,
            sustainSeconds: settings.extra.awakeCPUSustainSeconds
        )
        if isCPUAwakeActive != cpuActive { isCPUAwakeActive = cpuActive }

        let audioActive = settings.extra.awakeOnActiveAudio && !AppThrottleController.audioActivePIDs().isEmpty
        if isAudioAwakeActive != audioActive { isAudioAwakeActive = audioActive }

        let topology = SystemHooks.displayTopology
        let displayTriggerActive = settings.extra.awakeOnExternalDisplay && topology.hasExternal
        if isDisplayAwakeTriggerActive != displayTriggerActive { isDisplayAwakeTriggerActive = displayTriggerActive }

        let customAwakeActive = !matchedApps.isEmpty || cpuActive || audioActive || displayTriggerActive
        let paused = (workingAgents.isEmpty && !customAwakeActive) ? nil : block.map { l.agentPausedReason($0) }
        let notice = paused ?? sessionNotice
        if awakeNotice != notice { awakeNotice = notice }
        let isCalibrating = decision?.phase == .calibrating && !isCalibrationPaused
        let isDischarging = decision?.phase == .discharging
        let isFilling = settings.extra.keepsAwakeUntilLimit && snapshot.isCharging && snapshot.percentage < currentLimit
        let keepAwakeForDischarge = settings.extra.keepsAwakeWhileDischarging && (isCalibrating || isDischarging)
        let safeForWake = block != .overheated
        let holdLidForDischarge = keepAwakeForDischarge && settings.extra.allowsClamshellDischarge && block == nil
        let holdLidForAgents = (!workingAgents.isEmpty || customAwakeActive) && settings.extra.agentAwakeCoversLid && block == nil
        let lidClosedNoExt = SystemHooks.isLidClosed && !topology.hasExternal
        let allowClosedDisplay = (settings.agentAwake.session?.allowsClosedLidDisplay == true)
            || settings.extra.allowsClosedLidDisplayAwake
        let status = awakeGuard.tick(
            settings: settings.agentAwake,
            workingAgents: block == nil ? workingAgents : [],
            forceAwake: (isCalibrating && safeForWake) || ((keepAwakeForDischarge || isFilling || customAwakeActive) && block == nil),
            holdLid: holdLidForDischarge || holdLidForAgents,
            keepDisplayAwake: settings.agentAwake.session?.keepsDisplayAwake == true,
            allowClosedLidDisplay: allowClosedDisplay && block == nil,
            isLidClosedWithoutExternalDisplay: lidClosedNoExt
        )
        if awakeStatus != status { awakeStatus = status }
        if !status.isKeepingDisplayAwake || !allowClosedDisplay || block != nil {
            systemHooks.restoreBuiltinBrightnessIfNeeded()
        }
        systemHooks.checkLidState()
    }

    func setMode(_ mode: BatteryControlMode) {
        guard helperConnected else { return askForHelper() }
        noteManualPolicyChange()
        settings.mode = mode
        persistAndSyncSettings()
    }

    func resetManualToOptimal() {
        guard helperConnected else { return askForHelper() }
        noteManualPolicyChange()
        settings.resetManualToOptimal()
        settings.mode = .autoOptimal
        persistAndSyncSettings()
    }

    // MARK: - Charging

    func setLimit(_ percent: Int) {
        noteManualPolicyChange()
        if usesNativeLimit {
            guard NativeChargeLimitClient.supportedRange.contains(percent) else { return askForHelper() }
            setNativeLimit(percent)
        } else if helperConnected {
            settings.mode = .manual
            settings.manualUpperLimit = percent
            settings.manualSailingLower = min(settings.manualSailingLower, max(40, percent - 5))
            persistAndSyncSettings()
        } else {
            askForHelper()
        }
    }

    var isTopUpActive: Bool { usesNativeLimit ? settings.topUp != nil : decision?.topUpActive == true }

    func pauseCharging() { hold(at: snapshot.percentage) }

    func discharge(to percent: Int) {
        guard snapshot.percentage > percent else { return }
        hold(at: percent)
    }

    private func hold(at percent: Int) {
        guard helperConnected else { return askForHelper() }
        if let floor = capabilities?.holdFloor, percent < floor {
            lastError = l.errHoldTooLow(floor)
            return
        }
        clearPresetUndo()
        sendHelperCommand(.hold(percent))
    }

    func resumeCharging() {
        if usesNativeLimit {
            if settings.topUp != nil { toggleTopUp() }
        } else if helperConnected {
            sendHelperCommand(.resumeCharging)
        } else {
            askForHelper()
        }
    }

    private func askForHelper() {
        lastError = l.errNeedsHelper
    }

    func toggleTopUp() {
        if isTopUpActive {
            clearPresetUndo()
            if usesNativeLimit {
                if let session = settings.topUp {
                    writeNativeLimit(session.restoreLimit, topUp: nil)
                }
                return
            }
            guard helperConnected else { return askForHelper() }
            sendHelperCommand(.cancelTopUp)
            return
        }
        startTopUp(target: 100)
    }

    func startTopUp(target: Int) {
        let minTarget = usesNativeLimit
            ? NativeChargeLimitClient.supportedRange.lowerBound
            : AutomationAction.topUpTargetRange.lowerBound
        let clamped = max(minTarget, min(100, target))
        clearPresetUndo()
        if usesNativeLimit {
            guard limitOptions.contains(clamped) else { return askForHelper() }
            let restore = settings.topUp?.restoreLimit ?? (nativeLimit?.effectiveLimit ?? 80)
            guard restore < clamped else { return }
            writeNativeLimit(clamped, topUp: TopUpSession(restoreLimit: restore, targetPercent: clamped))
            return
        }
        guard helperConnected else { return askForHelper() }
        sendHelperCommand(clamped == 100 ? .startTopUp : .startTopUpTarget(clamped))
    }

    func chargeToCurrentLimitNow() {
        guard helperConnected else { return askForHelper() }
        let upper = settings.effectivePolicy.upperLimit
        guard AutomationAction.topUpTargetRange.contains(upper), snapshot.percentage < upper else { return }
        startTopUp(target: upper)
    }

    func toggleCalibration() {
        guard helperConnected else { return askForHelper() }
        clearPresetUndo()
        if decision?.calibrationStage != .idle && decision != nil {
            sendHelperCommand(.cancelCalibration)
        } else {
            sendHelperCommand(.startCalibration)
        }
    }

    func toggleCalibrationPause() {
        guard helperConnected, decision?.calibrationStage != .idle else { return }
        sendHelperCommand(isCalibrationPaused ? .resumeCalibration : .pauseCalibration)
    }

    func setAutoCalibration(_ on: Bool) {
        settings.manualAutoCalibrationEnabled = on
        // Counts from now, or the first one would never come.
        if on, settings.lastCalibrationDate == nil { settings.lastCalibrationDate = Date() }
        persistAndSyncSettings()
    }

    // MARK: - Automation

    func open(_ url: URL) {
        guard let action = AutomationAction(url: url) else {
            lastError = l.errUnknownURL(String(url.absoluteString.prefix(80)))
            return
        }
        if !hasCompletedInitialRefresh, !helperConnected, FileManager.default.fileExists(atPath: ipc.socketPath) {
            pendingColdStartActions.append(action)
            return
        }
        perform(action)
    }

    func perform(_ action: AutomationAction) {
        lastError = nil
        switch action {
        case .setLimit(let percent): setLimit(percent)
        case .autoOptimal:
            if usesNativeLimit {
                setLimit(80)
            } else {
                setMode(.autoOptimal)
            }
        case .topUp: if !isTopUpActive { startTopUp(target: 100) }
        case .topUpTarget(let percent): startTopUp(target: percent)
        case .normalCharging: resumeCharging()
        case .pauseCharging: pauseCharging()
        case .discharge(let percent): discharge(to: percent)
        case .calibrate: if decision?.calibrationStage ?? .idle == .idle { toggleCalibration() }
        case .lowPower(let on): switchPowerMode(.lowPower, on)
        case .highPower(let on): switchPowerMode(.highPower, on)
        case .powerMode(let level):
            setPowerMode(level)
        case .sailing(let on):
            guard helperConnected else { return askForHelper() }
            settings.mode = .manual
            settings.manualSailingEnabled = on
            persistAndSyncSettings()
        case .keepAwake(let hours): startAwakeSession(hours: hours)
        case .allowSleep: stopAwakeSession()
        }
    }

    private func switchPowerMode(_ level: PowerModeLevel, _ on: Bool) {
        // Turning one mode off must not end the other. Read now, because the shown mode can be a minute old.
        if !on, let mode = PowerModeState.current(), ![mode.battery, mode.adapter].contains(level.rawValue) { return }
        setPowerMode(on ? level : .automatic)
    }

    func setPowerMode(_ level: PowerModeLevel) {
        guard helperConnected else { return askForHelper() }
        if level == .highPower && !powerCapabilities.supportsHighPower {
            lastError = l.errNoHighPower
            return
        }
        settings.extra.lowPower = .unmanaged
        settings.extra.highPower = .unmanaged
        persistAndSyncSettings()
        sendHelperCommand(.setPowerMode(level))
    }

    func applyQuickProfile(upper: Int, sailingLower: Int) {
        noteManualPolicyChange()
        if usesNativeLimit {
            setLimit(upper)
            return
        }
        guard helperConnected else { return askForHelper() }
        settings.mode = .manual
        settings.manualUpperLimit = upper
        settings.manualSailingEnabled = upper < 100
        settings.manualSailingLower = min(sailingLower, max(40, upper - 5))
        persistAndSyncSettings()
    }

    // MARK: - Background App Throttling & App/CPU Awake

    func isAppRegisteredForThrottling(_ bundleID: String) -> Bool {
        let lowered = bundleID.lowercased()
        return settings.extra.throttledAppBundleIDs.contains { $0.lowercased() == lowered }
    }

    func toggleAppThrottling(bundleID: String) {
        let lowered = bundleID.lowercased()
        if settings.extra.throttledAppBundleIDs.contains(where: { $0.lowercased() == lowered }) {
            settings.extra.throttledAppBundleIDs.removeAll { $0.lowercased() == lowered }
        } else {
            settings.extra.throttledAppBundleIDs.append(bundleID)
            settings.extra.appThrottlingEnabled = true
        }
        settings.sanitize()
        persistAndSyncSettings()
        reconcileAppThrottling()
    }

    func removeThrottledApp(_ bundleID: String) {
        let lowered = bundleID.lowercased()
        settings.extra.throttledAppBundleIDs.removeAll { $0.lowercased() == lowered }
        persistAndSyncSettings()
        reconcileAppThrottling()
    }

    func terminateEnergyApp(_ app: NSRunningApplication) {
        if let bundleID = app.bundleIdentifier {
            appThrottleController.restoreBeforeQuit(bundleID: bundleID)
            let active = appThrottleController.activelyThrottledBundleIDs
            if activelyThrottledBundleIDs != active {
                activelyThrottledBundleIDs = active
            }
        }
        app.terminate()
    }

    func reconcileAppThrottling() {
        let isForceDischarging = decision?.action == .forceDischarge
            || decision?.phase == .discharging
            || (decision?.phase == .calibrating
                && (decision?.calibrationStage == .dischargingTo15 || decision?.calibrationStage == .dischargingToTarget))
        let isOnBattery = !snapshot.externalConnected && !isForceDischarging
        appThrottleController.reconcile(
            enabled: settings.extra.appThrottlingEnabled,
            isOnBattery: isOnBattery,
            throttledBundleIDs: settings.extra.throttledAppBundleIDs
        )
        let active = appThrottleController.activelyThrottledBundleIDs
        if activelyThrottledBundleIDs != active {
            activelyThrottledBundleIDs = active
        }
    }

    func addAwakeWatchedApp(_ bundleID: String) {
        let lowered = bundleID.lowercased()
        guard !settings.extra.awakeWatchedAppBundleIDs.contains(where: { $0.lowercased() == lowered }) else { return }
        settings.extra.awakeWatchedAppBundleIDs.append(bundleID)
        settings.sanitize()
        persistAndSyncSettings()
    }

    func removeAwakeWatchedApp(_ bundleID: String) {
        let lowered = bundleID.lowercased()
        settings.extra.awakeWatchedAppBundleIDs.removeAll { $0.lowercased() == lowered }
        persistAndSyncSettings()
    }

    // MARK: - Context Profiles

    private func noteManualPolicyChange() {
        guard !isApplyingContextProfile else { return }
        if let active = activeContextProfile {
            overriddenContextRuleID = active.id
            activeContextProfile = nil
        }
        if settings.extra.basePolicyBackup != nil {
            settings.extra.basePolicyBackup = nil
        }
    }

    func reapplyContextProfile() {
        overriddenContextRuleID = nil
        evaluateContextProfiles()
    }

    func evaluateContextProfiles() {
        let rules = settings.extra.contextProfiles
        guard !rules.isEmpty || settings.extra.basePolicyBackup != nil else {
            if activeContextProfile != nil { activeContextProfile = nil }
            return
        }
        guard canControlCharging, !isTopUpActive, (decision?.calibrationStage ?? .idle) == .idle else {
            return
        }
        let ctx = EvaluationContext(
            hasExternalDisplay: SystemHooks.displayTopology.hasExternal,
            externalConnected: snapshot.externalConnected,
            adapterWatts: snapshot.adapterWatts,
            networkFingerprint: currentNetwork?.fingerprint,
            date: Date()
        )
        let matched = ContextProfileEngine.matchingRule(in: rules, context: ctx)
        if matched?.id != overriddenContextRuleID {
            overriddenContextRuleID = nil
        }

        if let matched, overriddenContextRuleID != matched.id {
            if usesNativeLimit && matched.upperLimit < 80 {
                return
            }
            if activeContextProfile != matched { activeContextProfile = matched }
            isApplyingContextProfile = true
            defer { isApplyingContextProfile = false }

            if settings.extra.basePolicyBackup == nil {
                settings.extra.basePolicyBackup = BasePolicyBackup(
                    mode: settings.mode,
                    manualUpperLimit: settings.manualUpperLimit,
                    manualSailingEnabled: settings.manualSailingEnabled,
                    manualSailingLower: settings.manualSailingLower,
                    preferredLimit: usesNativeLimit ? (nativeLimit?.effectiveLimit ?? settings.preferredLimit) : settings.preferredLimit,
                    lowPower: settings.extra.lowPower,
                    highPower: settings.extra.highPower,
                    activeRuleID: matched.id,
                    appliedPowerMode: matched.powerMode != nil
                )
            } else if settings.extra.basePolicyBackup?.activeRuleID != matched.id {
                settings.extra.basePolicyBackup?.activeRuleID = matched.id
                if matched.powerMode != nil {
                    settings.extra.basePolicyBackup?.appliedPowerMode = true
                }
            }

            if usesNativeLimit {
                let target = max(80, min(100, matched.upperLimit))
                if nativeLimit?.effectiveLimit != target && !isApplyingLimit {
                    writeNativeLimit(target, topUp: nil)
                }
                try? settingsStore.save(settings)
            } else if helperConnected {
                let desiredUpper = max(50, min(100, matched.upperLimit))
                let desiredSailingEnabled = matched.sailingLower != nil ? (desiredUpper < 100) : settings.manualSailingEnabled
                let desiredSailingLower = matched.sailingLower.map { max(40, min(desiredUpper - 2, $0)) }
                    ?? min(settings.manualSailingLower, max(40, desiredUpper - 5))
                var changed = false
                if settings.mode != .manual { settings.mode = .manual; changed = true }
                if settings.manualUpperLimit != desiredUpper { settings.manualUpperLimit = desiredUpper; changed = true }
                if settings.manualSailingEnabled != desiredSailingEnabled { settings.manualSailingEnabled = desiredSailingEnabled; changed = true }
                if settings.manualSailingLower != desiredSailingLower { settings.manualSailingLower = desiredSailingLower; changed = true }
                let wantsPowerMode = matched.powerMode.flatMap { pm in
                    (pm != .highPower || powerCapabilities.supportsHighPower) ? pm : nil
                }
                if wantsPowerMode != nil {
                    if settings.extra.lowPower != .unmanaged { settings.extra.lowPower = .unmanaged; changed = true }
                    if settings.extra.highPower != .unmanaged { settings.extra.highPower = .unmanaged; changed = true }
                }
                if changed { persistAndSyncSettings(clearsUndo: false) }
                if let pm = wantsPowerMode, activePowerMode != pm {
                    sendHelperCommand(.setPowerMode(pm))
                }
            }
            return
        }

        if matched == nil {
            if activeContextProfile != nil { activeContextProfile = nil }
            guard let backup = settings.extra.basePolicyBackup else { return }
            isApplyingContextProfile = true
            defer { isApplyingContextProfile = false }
            settings.extra.basePolicyBackup = nil
            settings.mode = backup.mode
            settings.manualUpperLimit = backup.manualUpperLimit
            settings.manualSailingEnabled = backup.manualSailingEnabled
            settings.manualSailingLower = backup.manualSailingLower
            settings.extra.lowPower = backup.lowPower
            settings.extra.highPower = backup.highPower
            if usesNativeLimit {
                try? settingsStore.save(settings)
                if let prev = backup.preferredLimit, prev != nativeLimit?.effectiveLimit, !isApplyingLimit {
                    writeNativeLimit(prev, topUp: nil)
                }
            } else if helperConnected {
                persistAndSyncSettings(clearsUndo: false)
                if backup.appliedPowerMode && backup.lowPower == .unmanaged && backup.highPower == .unmanaged {
                    sendHelperCommand(.setPowerMode(.automatic))
                }
            }
        }
    }

    private func syncHotkeys() {
        let failed = hotkeys.configure(enabled: settings.extra.globalHotkeysEnabled) { [weak self] shortcut in
            guard let self else { return }
            switch shortcut {
            case .toggleTopUp:
                self.toggleTopUp()
            case .togglePause:
                let phase = self.decision?.phase
                if phase == .paused || phase == .discharging { self.resumeCharging() } else { self.pauseCharging() }
            case .toggleAwake:
                if self.settings.agentAwake.session != nil {
                    self.stopAwakeSession()
                } else {
                    self.startAwakeSession(hours: self.settings.agentAwake.sessionHours ?? 1)
                }
            case .toggleLowPower:
                let isLow = self.activePowerMode == .lowPower
                self.setPowerMode(isLow ? .automatic : .lowPower)
            }
        }
        hotkeyWarning = failed.isEmpty
            ? nil
            : l.errHotkeyConflict(failed.map { l.hotkeyLabel($0) }.joined(separator: ", "))
    }

    // MARK: - Export / Import

    func exportHistoryCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MacBatteryGuard-history.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try history.exportCSV().write(to: url, atomically: true, encoding: .utf8)
            showStatusBanner(l.savedCSVBanner, action: .revealFile(url), duration: 6.0)
        } catch {
            lastError = l.errExportCSV(error.localizedDescription)
        }
    }

    func exportSettingsJSON() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MacBatteryGuard-settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(settings)
            try data.write(to: url, options: .atomic)
            showStatusBanner(l.savedJSONBanner, action: .revealFile(url), duration: 6.0)
        } catch {
            lastError = l.errExportJSON(error.localizedDescription)
        }
    }

    func importSettingsJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var loaded = try decoder.decode(AppSettings.self, from: data)
            loaded.sanitize()
            loaded.extra.helperAdopted = settings.extra.helperAdopted
            // What is running now stays, or a Top Up would never go back to its limit.
            loaded.agentAwake.session = settings.agentAwake.session
            loaded.topUp = settings.topUp
            loaded.lastCalibrationDate = [loaded.lastCalibrationDate, settings.lastCalibrationDate].compactMap { $0 }.max()
            settings = loaded
            limitCheckPending = true
            persistAndSyncSettings()
            showStatusBanner(l.importedJSONBanner)
        } catch {
            lastError = l.errImportJSON(error.localizedDescription)
        }
    }

    private func showStatusBanner(_ message: String, action: StatusBanner.Action? = nil, duration: Double = 3.5) {
        let banner = StatusBanner(message: message, action: action)
        statusBanner = banner
        Task {
            try? await Task.sleep(for: .seconds(duration))
            if statusBanner == banner { statusBanner = nil }
        }
    }

    private func runSchedule() {
        let now = Date()
        let since = scheduleLedger.lastCheckedAt ?? now.addingTimeInterval(-ScheduleRule.grace)
        let awaitingHelperSync = !hasSyncedHelperLedgerOnce
            && FileManager.default.fileExists(atPath: ipc.socketPath)
            && now.timeIntervalSince(launchedAt) < Self.coldStartHelperSyncGrace
        let eval = scheduleLedger.evaluateAppDueRules(
            rules: settings.extra.schedule,
            since: since,
            now: now,
            awaitingHelperLedgerSync: awaitingHelperSync
        )
        if !eval.deferredDaemonRules {
            scheduleLedger.lastCheckedAt = now
        }
        if !eval.oneTimeRuleIDsToDisable.isEmpty {
            let disableSet = Set(eval.oneTimeRuleIDsToDisable)
            saveSettings { settings in
                for index in settings.extra.schedule.indices where disableSet.contains(settings.extra.schedule[index].id) {
                    settings.extra.schedule[index].isOn = false
                }
            }
        }
        guard !eval.toExecute.isEmpty else {
            if !eval.deferredDaemonRules && now.timeIntervalSince(lastScheduleLedgerSave) >= 60 {
                try? scheduleLedgerStore.save(scheduleLedger)
                lastScheduleLedgerSave = now
            }
            return
        }
        for item in eval.toExecute {
            let rule = item.rule
            if (rule.action.needsHelper && !helperConnected)
                || (rule.action.needsChargeControl && !canControlCharging) {
                continue
            }
            scheduleLedger.record(key: item.key, at: now)
            perform(rule.action)
            notify(.schedule, detail: l.actionTitle(rule.action))
        }
        try? scheduleLedgerStore.save(scheduleLedger)
        lastScheduleLedgerSave = now
    }

    // MARK: - Alerts

    func setAlert(_ kind: AlertKind, _ on: Bool) {
        if on {
            settings.extra.alerts.insert(kind)
            notifier.requestPermission { [weak self] allowed in
                guard let self else { return }
                self.needsNotificationSettings = !allowed
                if !allowed {
                    self.lastError = self.l.errNotifDenied
                }
            }
        } else {
            settings.extra.alerts.remove(kind)
        }
        persistAndSyncSettings()
    }

    private func notify(_ kind: AlertKind, detail: String? = nil) {
        guard settings.extra.alerts.contains(kind) else { return }
        let tempStr = formatTemperature(snapshot.temperatureC, decimals: kind == .hot ? 0 : 1)
        let title = (kind == .thermalPaused && isColdPaused) ? l.coldGuardAlertTitle : l.alertTitle(kind)
        let text = (kind == .thermalPaused && isColdPaused)
            ? l.coldGuardAlertBody(tempStr)
            : l.notificationBody(
                kind,
                percentage: snapshot.percentage,
                tempStr: tempStr,
                calDays: settings.effectivePolicy.calibrationIntervalDays,
                upperLimit: settings.effectivePolicy.upperLimit,
                detail: detail
            )
        notifier.send(title: title, body: text)
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            lastError = l.errLaunchAtLogin
            launchAtLogin = false
        }
    }

    enum HelperScript: String {
        case install = "install-helper.sh"
        case uninstall = "uninstall-helper.sh"
    }

    @Published private(set) var copiedScript: HelperScript?

    func runHelperScript(_ script: HelperScript) {
        guard helperActionInProgress == nil else { return }
        guard let url = HelperScriptRunner.bundledScriptURL(named: script.rawValue) else {
            lastError = l.errHelperBundleOnly
            return
        }
        helperActionInProgress = script
        lastError = nil
        let loc = l
        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = HelperScriptRunner.runElevated(scriptURL: url, l: loc)
            await self?.finishHelperScript(script, outcome: outcome)
        }
    }

    private func finishHelperScript(_ script: HelperScript, outcome: HelperScriptRunner.Outcome) {
        helperActionInProgress = nil
        switch outcome {
        case .succeeded:
            showStatusBanner(script == .install ? l.helperInstalledBanner : l.helperRemovedBanner)
            refresh()
        case .cancelled:
            break
        case .failed(let detail):
            lastError = l.errHelperScript(isInstall: script == .install, detail: detail)
        }
    }

    func copyHelperCommand(_ script: HelperScript) {
        let path = HelperScriptRunner.bundledScriptURL(named: script.rawValue)?.path ?? "scripts/\(script.rawValue)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("sudo bash \"\(path)\"", forType: .string)
        copiedScript = script
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if copiedScript == script { copiedScript = nil }
        }
    }

    func quitSafely() {
        // With a macOS limit the helper keeps working, so the limit holds while the app is closed.
        if !supportsNativeLimit {
            _ = try? ipc.send(.restoreDefault)
        }
        NSApplication.shared.terminate(nil)
    }

    /// Runs for every normal exit (quit button, logout, shutdown). The limit itself stays with macOS;
    /// only an unfinished Top Up is undone, because nothing would restore it while the app is closed.
    /// An awake session ends here too. After a crash it is still saved and continues at the next launch.
    private func prepareForTermination() {
        appControlServer?.stop()
        appControlServer = nil
        batteryEvents.stop()
        pathMonitor.cancel()
        appThrottleController.prepareForTermination()
        hotkeys.unregisterAll()
        systemHooks.stop()
        awakeGuard.stop()
        scheduleLedger.lastCheckedAt = Date()
        try? scheduleLedgerStore.save(scheduleLedger)
        if historyDirty {
            try? history.save(to: historyURL)
            historyDirty = false
        }
        saveSettings { $0.agentAwake.session = nil }
        guard usesNativeLimit, let session = settings.topUp, conflicts.isEmpty else { return }
        if (try? nativeClient.setLimit(session.restoreLimit)) != nil {
            saveTopUp(nil)
        }
    }

    // MARK: - macOS Charge Limit

    func setNativeLimit(_ percent: Int) {
        clearPresetUndo()
        writeNativeLimit(percent, topUp: nil)
    }

    private func checkLimitAfterWake() {
        limitCheckPending = true
        nativeEpoch += 1 // Ignore a refresh that read the limit before the Mac slept.
        refresh()
    }

    private func applyNativeLimit(_ limit: NativeLimitState?, epoch: Int) {
        guard epoch == nativeEpoch, !isApplyingLimit else { return }
        let wasReadable = nativeLimit != nil
        if nativeLimit != limit { nativeLimit = limit }
        guard let limit else {
            lastError = l.errReadNativeLimit
            return
        }
        if !wasReadable { lastError = nil }

        if let write = lastNativeWrite {
            if limit.effectiveLimit != write.limit {
                lastError = l.errNativeOverwritten(write.limit, limit.effectiveLimit)
                lastNativeWrite = nil
            } else if Date().timeIntervalSince(write.date) > 10 {
                lastNativeWrite = nil
            }
        }

        if let session = settings.topUp {
            switch session.next(
                snapshot: snapshot,
                limit: limit,
                autoCancelHours: settings.extra.topUpAutoCancelHours,
                unplugConfirmed: isConfirmedUnplugged
            ) {
            case .keep(let updated):
                if updated != session { saveTopUp(updated) }
            case .restore(let previous):
                writeNativeLimit(previous, topUp: nil)
            case .superseded:
                saveTopUp(nil)
            }
        }

        // Waits while another battery app runs, then checks once. It never fights over the limit.
        guard limitCheckPending, conflicts.isEmpty, !isApplyingLimit else { return }
        limitCheckPending = false
        guard settings.topUp == nil else { return }
        switch limit.check(preferred: settings.preferredLimit) {
        case .keep:
            break
        case .adopt(let current):
            saveSettings { $0.preferredLimit = current }
        case .restore(let preferred):
            writeNativeLimit(preferred, topUp: nil, replacing: limit.effectiveLimit)
        }
    }

    private func writeNativeLimit(_ percent: Int, topUp: TopUpSession?, replacing changed: Int? = nil) {
        guard !isApplyingLimit else { return }
        guard conflicts.isEmpty else {
            lastError = l.errConflictBlocked(conflicts.joined(separator: ", "))
            return
        }
        isApplyingLimit = true
        nativeEpoch += 1
        lastError = nil
        limitNotice = nil
        let previousTopUp = settings.topUp
        // Saved before the write, so a crash in between cannot lose the limit to go back to.
        if topUp != nil { saveTopUp(topUp) }

        let client = nativeClient
        Task.detached(priority: .userInitiated) { [weak self] in
            // Only a refused write is a failure; an unreadable state is retried by the next refresh.
            let result = Result {
                try client.setLimit(percent)
                return try? client.readState()
            }
            await self?.finishNativeWrite(
                percent, result: result, topUp: topUp, previousTopUp: previousTopUp, replacing: changed
            )
        }
    }

    private func finishNativeWrite(
        _ percent: Int, result: Result<NativeLimitState?, Error>,
        topUp: TopUpSession?, previousTopUp: TopUpSession?, replacing changed: Int?
    ) {
        isApplyingLimit = false
        nativeEpoch += 1
        switch result {
        case .success(let state):
            nativeLimit = state
            lastNativeWrite = (percent, Date())
            saveSettings {
                $0.topUp = topUp
                if topUp == nil { $0.preferredLimit = percent }
            }
            if let changed {
                let time = l.formatTime(Date())
                limitNotice = l.limitRestoredNotice(time, changed, percent)
            }
        case .failure(let error):
            lastError = l.errWriteNativeLimit(error.localizedDescription)
            saveTopUp(previousTopUp)
        }
    }

    private func saveTopUp(_ session: TopUpSession?) {
        saveSettings { $0.topUp = session }
    }

    private func saveSettings(_ change: (inout AppSettings) -> Void) {
        var updated = settings
        change(&updated)
        guard updated != settings else { return }
        settings = updated
        try? settingsStore.save(updated)
    }

    private func sendHelperCommand(_ command: HelperCommand) {
        guard helperConnected else { return }
        // Only the newest settings matter, for example while a slider is dragged.
        if case .applySettings = command, case .applySettings = helperCommands.last { helperCommands.removeLast() }
        helperCommands.append(command)
        guard !isSendingHelperCommands else { return }
        isSendingHelperCommands = true
        let ipcClient = ipc
        Task {
            while !helperCommands.isEmpty {
                let next = helperCommands.removeFirst()
                finishHelperCommand(await Task.detached(priority: .userInitiated) { try? ipcClient.send(next) }.value)
            }
            isSendingHelperCommands = false
        }
    }

    private func finishHelperCommand(_ response: HelperResponse?) {
        guard let response, response.ok, let status = response.status else {
            lastError = response?.message ?? l.errHelperNoResponse
            return
        }
        lastError = status.lastHardwareError
        if helperConnected { applyHelperStatus(status, fromAppWrite: true) }
    }
}
