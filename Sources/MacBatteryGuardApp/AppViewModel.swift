import AppKit
import Combine
import Foundation
import MacBatteryGuardCore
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
    /// Kept until the next session, so the user can see why the last one ended.
    private var sessionNotice: String?
    private var previewEngine = BatteryPolicyEngine()
    private var timer: Timer?
    let menuBarItem = MenuBarItem()
    private var menuBarUpdates: AnyCancellable?
    private let localCapabilities: SMCCapabilities?
    private let historyURL: URL
    private var alertTracker = AlertTracker()
    private let notifier = Notifier()
    private let systemHooks = SystemHooks()
    private let hotkeys = GlobalHotkeyManager()
    private var lastScheduleCheck = Date()
    private var lastLocalPowerModeRead: Date = .distantPast
    private var historyDirty = false
    private var lastHistorySave: Date = .distantPast
    private var helperError: String?
    /// Not `lastCalibrationDate`, which also changes when automatic calibration is switched on.
    private var finishedCalibration: Date?
    private var slowCharger = SlowChargerDetector()
    /// Sent one after another. The helper answers in parallel, so an older limit could arrive last.
    private var helperCommands: [HelperCommand] = []
    private var isSendingHelperCommands = false

    init() {
        self.telemetry = BatteryTelemetryReader(smc: smc)
        let loaded = settingsStore.load()
        self.settings = loaded
        self.previewEngine = BatteryPolicyEngine(lastCalibrationDate: loaded.lastCalibrationDate)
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
        systemHooks.start { [weak self] in
            guard let self else { return (false, false) }
            return (self.settings.extra.locksWhenLidCloses && self.awakeStatus.isHoldingLid,
                    self.settings.extra.mutesWhenDisplaySleeps)
        }
        syncHotkeys()
        // Runs after the change that announced itself.
        menuBarUpdates = objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.menuBarItem.show(MenuBarItem.Content(
                    symbol: self.settings.extra.menuBarStyle == .percent ? nil : self.menuBarSymbol,
                    text: self.menuBarText
                ))
            }
        }
        LinkReceiver.onOpen = { [weak self] url in self?.open(url) }
        refresh()
        startPolling()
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
    }

    func refresh() {
        let epoch = nativeEpoch
        let client = nativeClient
        let hasNativeLimit = supportsNativeLimit
        let reader = telemetry
        let monitor = agentMonitor
        let awake = settings.agentAwake
        let ipcClient = ipc
        let shouldReadLocalPower = !helperConnected && Date().timeIntervalSince(lastLocalPowerModeRead) >= 60
        if shouldReadLocalPower { lastLocalPowerModeRead = Date() }
        Task.detached(priority: .utility) { [weak self] in
            let processes = ProcessInspector.runningProcesses()
            let helper = Self.askHelper(ipcClient)
            var snapshot: BatterySnapshot?
            if case .connected(let status) = helper { snapshot = status.snapshot }
            let reading = Reading(
                snapshot: snapshot ?? (try? reader.readSnapshot()),
                limit: hasNativeLimit ? try? client.readState() : nil,
                conflicts: ConflictDetector.detectRunningConflicts(in: processes.map(\.path)),
                workingAgents: awake.enabled
                    ? monitor.workingAgents(among: awake.watchedProcesses, processes: processes) : [],
                helper: helper,
                localPowerMode: shouldReadLocalPower ? PowerModeState.current() : nil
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
        }
        if let snapshot = reading.snapshot { self.snapshot = snapshot }

        switch reading.helper {
        case .connected(let status):
            helperOutdated = false
            applyHelperStatus(status)
        case .absent, .outdated:
            if case .outdated = reading.helper { helperOutdated = true } else { helperOutdated = false }
            if helperConnected {
                helperConnected = false
                helperRunningAsRoot = false
                decision = nil
                calibrationStartedAt = nil
                isMacOSCalibrating = false
                capabilities = localCapabilities
                limitCheckPending = true
            }
            if let local = reading.localPowerMode, powerMode != local { powerMode = local }
            if !supportsNativeLimit, let caps = capabilities {
                decision = previewEngine.evaluate(snapshot: snapshot, settings: settings, capabilities: caps)
            }
        }

        updateAwake(workingAgents: settings.agentAwake.enabled ? reading.workingAgents : [])
        if usesNativeLimit { applyNativeLimit(reading.limit, epoch: epoch) }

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
            calibrationCompletedDate: finishedCalibration,
            calibrationSnoozed: isCalibrationSnoozed
        )
        let announcesTopUp = alerts.contains(.topUpComplete) && extra.alerts.contains(.topUpComplete)
        for alert in alerts where !(announcesTopUp && alert == .limitReached) { notify(alert) }
        runSchedule()
    }

    private func applyHelperStatus(_ status: DaemonStatusPayload) {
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
        // Keeps the app's own messages, which the helper knows nothing about.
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
        guard isNew else { return }
        saveSettings {
            if supportsNativeLimit, !$0.extra.helperAdopted, let chosen = $0.preferredLimit, chosen != 80 {
                $0.mode = .manual
                $0.manualUpperLimit = chosen
            }
            $0.extra.helperAdopted = true
            $0.topUp = nil // The helper keeps its own.
        }
        persistAndSyncSettings()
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
        settings.extra.calibrationSnoozedUntil = Date().addingTimeInterval(Double(days) * 86_400)
        persistAndSyncSettings()
    }

    /// Where charging stops at the moment.
    var currentLimit: Int {
        if usesNativeLimit { return nativeLimit?.effectiveLimit ?? 100 }
        return decision?.topUpActive == true ? 100 : settings.effectivePolicy.upperLimit
    }

    func persistAndSyncSettings() {
        if supportsNativeLimit, helperConnected {
            // What the app goes back to when the helper is removed.
            settings.preferredLimit = max(80, settings.effectivePolicy.upperLimit)
        }
        try? settingsStore.save(settings)
        syncHotkeys()
        updateAwake(workingAgents: settings.agentAwake.enabled ? awakeStatus.workingAgents : [])
        sendHelperCommand(.applySettings(settings))
    }

    // MARK: - Sleep Prevention

    /// nil hours keep the Mac awake until the user stops it.
    func startAwakeSession(hours: Int?) {
        sessionNotice = nil
        settings.agentAwake.session = AwakeSession(
            until: hours.map { Date().addingTimeInterval(Double($0) * 3600) },
            includesLid: true
        )
        persistAndSyncSettings()
    }

    func stopAwakeSession() {
        sessionNotice = nil
        settings.agentAwake.session = nil
        persistAndSyncSettings()
    }

    func setSafetyAutoStop(_ enabled: Bool) {
        settings.agentAwake.safetyAutoStop = enabled
        persistAndSyncSettings()
    }

    var isMaxLongevityPresetActive: Bool {
        settings.isMaxLongevityPresetActive(
            usesNativeLimit: usesNativeLimit,
            nativeEffectiveLimit: nativeLimit?.effectiveLimit
        )
    }

    func applyMaxLongevityPreset() {
        lastError = nil
        settingsBeforePreset = settings
        nativeLimitBeforePreset = nativeLimit?.effectiveLimit
        settings.applyMaxLongevityPreset()
        notifier.requestPermission { [weak self] allowed in
            self?.needsNotificationSettings = !allowed
        }
        if usesNativeLimit {
            try? settingsStore.save(settings)
            syncHotkeys()
            updateAwake(workingAgents: settings.agentAwake.enabled ? awakeStatus.workingAgents : [])
            if nativeLimit?.effectiveLimit != 80 {
                setNativeLimit(80)
            }
            showStatusBanner(
                "수명 극대화 세팅 적용 완료 (80% 제한 · Top Up 자동복귀 · 보호 알림)",
                action: .undoPreset,
                duration: 8.0
            )
        } else {
            persistAndSyncSettings()
            showStatusBanner(
                "수명 극대화 세팅 적용 완료 (70–80% Sailing · 36°C 발열보호 · 수면차단 · 20% 저전력)",
                action: .undoPreset,
                duration: 8.0
            )
        }
    }

    func undoMaxLongevityPreset() {
        guard let previous = settingsBeforePreset else { return }
        let prevLimit = nativeLimitBeforePreset
        settingsBeforePreset = nil
        nativeLimitBeforePreset = nil
        settings = previous
        if usesNativeLimit {
            try? settingsStore.save(settings)
            syncHotkeys()
            updateAwake(workingAgents: settings.agentAwake.enabled ? awakeStatus.workingAgents : [])
            if let prevLimit, prevLimit != nativeLimit?.effectiveLimit {
                setNativeLimit(prevLimit)
            }
        } else {
            persistAndSyncSettings()
        }
        showStatusBanner("이전 설정으로 되돌렸습니다.")
    }

    private static let knownConflictBundlePrefixes = [
        "com.apphousekitchen.aldente",
        "software.micropixels.batfi",
        "com.appgineers.energiza",
        "com.mhaeuser.battery-toolkit"
    ]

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
            lastError = "백그라운드 Helper만 실행 중입니다. 해당 앱에서 Helper를 제거해 주세요."
            return
        }
        showStatusBanner("충돌 앱 \(requested.count)개에 종료 요청을 보냈습니다.")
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
            overheated: ProcessInfo.processInfo.thermalState == .critical
        )
        if let session = settings.agentAwake.session, block != nil || session.isExpired(at: Date()) {
            saveSettings { $0.agentAwake.session = nil }
            let time = Date().formatted(date: .omitted, time: .shortened)
            let reason = "\(block.map(Self.reason) ?? "정한 시간이 지나") 절전 방지를 껐습니다."
            sessionNotice = "\(time) \(reason)"
            notify(.awakeEnded, detail: reason)
        }
        let paused = workingAgents.isEmpty ? nil : block.map { "\(Self.reason($0)) 작업 중에도 절전을 막지 않습니다." }
        let notice = paused ?? sessionNotice
        if awakeNotice != notice { awakeNotice = notice }
        let isCalibrating = decision?.phase == .calibrating
        let isDischarging = decision?.phase == .discharging
        let isFilling = settings.extra.keepsAwakeUntilLimit && snapshot.isCharging && snapshot.percentage < currentLimit
        let keepAwakeForDischarge = settings.extra.keepsAwakeWhileDischarging && (isCalibrating || isDischarging)
        let safeForWake = block != .overheated
        let holdLidForDischarge = keepAwakeForDischarge && settings.extra.allowsClamshellDischarge && block == nil
        let holdLidForAgents = !workingAgents.isEmpty && settings.extra.agentAwakeCoversLid && block == nil
        let status = awakeGuard.tick(
            settings: settings.agentAwake,
            workingAgents: block == nil ? workingAgents : [],
            forceAwake: (isCalibrating && safeForWake) || ((keepAwakeForDischarge || isFilling) && block == nil),
            holdLid: holdLidForDischarge || holdLidForAgents
        )
        if awakeStatus != status { awakeStatus = status }
    }

    private static func reason(_ block: AwakeBlock) -> String {
        switch block {
        case .overheated: return "맥이 너무 뜨거워"
        case .lowBattery(let limit): return "배터리가 \(limit)% 이하라"
        case .unplugged: return "충전기가 빠져"
        }
    }

    func setMode(_ mode: BatteryControlMode) {
        settings.mode = mode
        persistAndSyncSettings()
    }

    func resetManualToOptimal() {
        settings.resetManualToOptimal()
        settings.mode = .autoOptimal
        persistAndSyncSettings()
    }

    // MARK: - Charging

    func setLimit(_ percent: Int) {
        if usesNativeLimit {
            guard NativeChargeLimitClient.supportedRange.contains(percent) else { return askForHelper() }
            setNativeLimit(percent)
        } else {
            settings.mode = .manual
            settings.manualUpperLimit = percent
            settings.manualSailingLower = min(settings.manualSailingLower, max(40, percent - 5))
            persistAndSyncSettings()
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
        sendHelperCommand(.hold(percent))
    }

    func resumeCharging() {
        if usesNativeLimit {
            if settings.topUp != nil { toggleTopUp() }
        } else {
            previewEngine.resumeNormalCharging()
            sendHelperCommand(.resumeCharging)
        }
    }

    private func askForHelper() {
        lastError = "이 기능은 확장 제어(Helper)가 필요합니다. 설정 탭에서 설치 명령을 복사해 주세요."
    }

    func toggleTopUp() {
        if usesNativeLimit {
            if let session = settings.topUp {
                writeNativeLimit(session.restoreLimit, topUp: nil)
            } else if let limit = nativeLimit?.effectiveLimit, limit < 100 {
                writeNativeLimit(100, topUp: TopUpSession(restoreLimit: limit))
            }
            return
        }
        if decision?.topUpActive == true {
            previewEngine.cancelTopUp()
            sendHelperCommand(.cancelTopUp)
        } else {
            previewEngine.startTopUp()
            sendHelperCommand(.startTopUp)
        }
    }

    func toggleCalibration() {
        guard !usesNativeLimit else { return askForHelper() }
        if decision?.calibrationStage != .idle && decision != nil {
            previewEngine.cancelCalibration()
            sendHelperCommand(.cancelCalibration)
        } else {
            previewEngine.startCalibration()
            sendHelperCommand(.startCalibration)
        }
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
            lastError = "알 수 없는 주소라 실행하지 않았습니다: \(url.absoluteString.prefix(80))"
            return
        }
        perform(action)
    }

    func perform(_ action: AutomationAction) {
        lastError = nil
        switch action {
        case .setLimit(let percent): setLimit(percent)
        case .autoOptimal: setMode(.autoOptimal)
        case .topUp: if !isTopUpActive { toggleTopUp() }
        case .normalCharging: resumeCharging()
        case .pauseCharging: pauseCharging()
        case .discharge(let percent): discharge(to: percent)
        case .calibrate: if decision?.calibrationStage ?? .idle == .idle { toggleCalibration() }
        case .lowPower(let on): switchPowerMode(.lowPower, on)
        case .highPower(let on): switchPowerMode(.highPower, on)
        case .powerMode(let level):
            setPowerMode(level)
        case .sailing(let on):
            guard !usesNativeLimit else { return askForHelper() }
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
            lastError = "이 Mac은 고성능 모드를 지원하지 않습니다."
            return
        }
        settings.extra.lowPower = .unmanaged
        settings.extra.highPower = .unmanaged
        persistAndSyncSettings()
        sendHelperCommand(.setPowerMode(level))
    }

    func applyQuickProfile(upper: Int, sailingLower: Int) {
        if usesNativeLimit {
            setLimit(upper)
            return
        }
        settings.mode = .manual
        settings.manualUpperLimit = upper
        settings.manualSailingEnabled = upper < 100
        settings.manualSailingLower = min(sailingLower, max(40, upper - 5))
        persistAndSyncSettings()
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
            : "일부 단축키가 다른 앱과 충돌해 등록되지 않았습니다: \(failed.map(\.label).joined(separator: ", "))"
    }

    // MARK: - Export / Import

    func exportHistoryCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MacBatteryGuard-history.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try history.exportCSV().write(to: url, atomically: true, encoding: .utf8)
            showStatusBanner("배터리 기록을 CSV로 저장했습니다.", action: .revealFile(url), duration: 6.0)
        } catch {
            lastError = "기록 내보내기 실패: \(error.localizedDescription)"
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
            showStatusBanner("설정을 파일로 내보냈습니다.", action: .revealFile(url), duration: 6.0)
        } catch {
            lastError = "설정 내보내기 실패: \(error.localizedDescription)"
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
            showStatusBanner("설정을 복원했습니다.")
        } catch {
            lastError = "설정 파일 형식이 올바르지 않습니다: \(error.localizedDescription)"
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
        let due = settings.extra.schedule.filter { $0.isDue(since: lastScheduleCheck, now: now) }
        lastScheduleCheck = now
        guard !due.isEmpty else { return }
        saveSettings { settings in
            for rule in due where rule.weekdays.isEmpty {
                guard let index = settings.extra.schedule.firstIndex(where: { $0.id == rule.id }) else { continue }
                settings.extra.schedule[index].isOn = false
            }
        }
        for rule in due {
            perform(rule.action)
            notify(.schedule, detail: rule.action.title)
        }
    }

    // MARK: - Alerts

    func setAlert(_ kind: AlertKind, _ on: Bool) {
        if on {
            settings.extra.alerts.insert(kind)
            notifier.requestPermission { [weak self] allowed in
                self?.needsNotificationSettings = !allowed
                if !allowed {
                    self?.lastError = "알림이 꺼져 있습니다. 시스템 설정에서 MacBatteryGuard 알림을 허용해 주세요."
                }
            }
        } else {
            settings.extra.alerts.remove(kind)
        }
        persistAndSyncSettings()
    }

    private func notify(_ kind: AlertKind, detail: String? = nil) {
        guard settings.extra.alerts.contains(kind) else { return }
        let text: String
        switch kind {
        case .limitReached: text = "배터리가 \(snapshot.percentage)%입니다. 충전 제한에 도달했습니다."
        case .topUpComplete: text = "배터리가 100%까지 충전되었습니다. 외출 시 충전기를 분리하면 원래 제한으로 돌아갑니다."
        case .lowBattery: text = "배터리가 \(snapshot.percentage)% 남았습니다."
        case .hot: text = "배터리 온도가 \(formatTemperature(snapshot.temperatureC, decimals: 0))입니다."
        case .thermalPaused: text = "배터리 온도가 \(formatTemperature(snapshot.temperatureC))에 도달해 충전을 일시 정지했습니다."
        case .calibrationDue: text = "마지막 보정 이후 \(settings.effectivePolicy.calibrationIntervalDays)일이 지났습니다. 배터리 보정을 권장합니다."
        case .calibrationComplete: text = "배터리 보정이 완료되어 \(settings.effectivePolicy.upperLimit)% 제한으로 돌아왔습니다."
        case .slowCharger: text = "충전기가 연결되어 있지만 소비 전력이 더 커서 배터리가 소모되고 있습니다."
        case .awakeEnded, .schedule: text = detail ?? ""
        }
        notifier.send(title: kind.title, body: text)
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
            lastError = "로그인 시 자동 실행 설정은 /Applications에 앱 설치 후 동작합니다."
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
            lastError = "앱 번들(/Applications/MacBatteryGuard.app)에서 실행할 때만 바로 설치할 수 있습니다. 터미널 명령 복사를 이용해 주세요."
            return
        }
        helperActionInProgress = script
        lastError = nil
        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = HelperScriptRunner.runElevated(scriptURL: url)
            await self?.finishHelperScript(script, outcome: outcome)
        }
    }

    private func finishHelperScript(_ script: HelperScript, outcome: HelperScriptRunner.Outcome) {
        helperActionInProgress = nil
        switch outcome {
        case .succeeded:
            showStatusBanner(script == .install ? "확장 제어(Helper)를 설치했습니다." : "확장 제어(Helper)를 제거했습니다.")
            refresh()
        case .cancelled:
            break
        case .failed(let detail):
            lastError = "Helper \(script == .install ? "설치" : "제거") 실패: \(detail)"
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
        hotkeys.unregisterAll()
        systemHooks.restoreMuteIfNeeded()
        awakeGuard.stop()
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
            lastError = "macOS 충전 제한을 읽지 못했습니다."
            return
        }
        if !wasReadable { lastError = nil }

        if let write = lastNativeWrite {
            if limit.effectiveLimit != write.limit {
                lastError = "\(write.limit)%로 설정했지만 다른 앱이나 시스템 설정이 \(limit.effectiveLimit)%로 바꿨습니다."
                lastNativeWrite = nil
            } else if Date().timeIntervalSince(write.date) > 10 {
                lastNativeWrite = nil
            }
        }

        if let session = settings.topUp {
            switch session.next(
                snapshot: snapshot,
                limit: limit,
                autoCancelHours: settings.extra.topUpAutoCancelHours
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
            lastError = "\(conflicts.joined(separator: ", "))이(가) 실행 중이라 충전 제한을 바꾸지 않았습니다."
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
                let time = Date().formatted(date: .omitted, time: .shortened)
                limitNotice = "\(time) 제한이 \(changed)%로 바뀌어 있어 고른 \(percent)%로 되돌렸습니다."
            }
        case .failure(let error):
            lastError = "충전 제한을 바꾸지 못했습니다: \(error.localizedDescription)"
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
            lastError = response?.message ?? "Helper가 응답하지 않습니다."
            return
        }
        lastError = status.lastHardwareError
        if helperConnected { applyHelperStatus(status) }
    }
}
