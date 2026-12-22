import AppKit
import Foundation
import MacBatteryGuardCore
import ServiceManagement
import SwiftUI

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
    @Published var lastError: String?
    @Published var copiedInstallCommand: Bool = false
    @Published var launchAtLogin: Bool = false

    /// True when macOS itself owns the charge limit (macOS 27+): no helper daemon, no SMC writes.
    let usesNativeLimit: Bool
    @Published private(set) var nativeLimit: NativeLimitState?
    @Published private(set) var isApplyingLimit: Bool = false
    @Published private(set) var limitNotice: String?
    private let nativeClient = NativeChargeLimitClient()
    private let nativeLimitOptions: [Int]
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

    init() {
        self.telemetry = BatteryTelemetryReader(smc: smc)
        let loaded = settingsStore.load()
        self.settings = loaded
        self.previewEngine = BatteryPolicyEngine(lastCalibrationDate: loaded.lastCalibrationDate)
        self.snapshot = (try? telemetry.readSnapshot()) ?? BatterySnapshot(
            percentage: 0, isCharging: false, externalConnected: false, fullyCharged: false,
            temperatureC: 0, voltageV: 0, amperageA: 0, powerW: 0, adapterWatts: 0,
            cycleCount: 0, healthPercent: 100, designCapacityMAh: 0, maxCapacityMAh: 0
        )
        let caps = try? smc.probeCapabilities()
        self.capabilities = caps
        self.usesNativeLimit = nativeClient.isSupported && (caps?.chargeBackend ?? .unsupported) == .unsupported
        self.nativeLimitOptions = usesNativeLimit ? nativeClient.availableLimits() : []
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
        refresh()
        startPolling()
    }

    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    func refresh() {
        if usesNativeLimit {
            refreshNative()
            return
        }
        conflicts = ConflictDetector.detectRunningConflicts()

        let ipcClient = ipc
        let currentSettings = settings
        let localTelemetry = telemetry
        let localCaps = capabilities
        let monitor = agentMonitor

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let working = Self.workingAgents(monitor, currentSettings.agentAwake, ProcessInspector.runningProcesses())
            if let resp = try? ipcClient.send(.status), resp.ok, let status = resp.status {
                await MainActor.run {
                    self.helperConnected = true
                    self.helperRunningAsRoot = status.isRunningAsRoot
                    self.snapshot = status.snapshot
                    self.capabilities = status.capabilities
                    self.decision = status.decision
                    self.conflicts = status.conflicts
                    self.lastError = status.lastHardwareError
                    self.updateAwake(workingAgents: working)
                }
            } else {
                let snap = try? localTelemetry.readSnapshot()
                await MainActor.run {
                    self.helperConnected = false
                    self.helperRunningAsRoot = false
                    if let snap {
                        self.snapshot = snap
                        if let caps = localCaps {
                            self.decision = self.previewEngine.evaluate(
                                snapshot: snap,
                                settings: currentSettings,
                                capabilities: caps
                            )
                        }
                    }
                    self.updateAwake(workingAgents: working)
                }
            }
        }
    }

    func persistAndSyncSettings() {
        try? settingsStore.save(settings)
        updateAwake(workingAgents: settings.agentAwake.enabled ? awakeStatus.workingAgents : [])
        sendHelperCommand(.applySettings(settings))
    }

    // MARK: - Sleep Prevention

    /// nil hours keep the Mac awake until the user stops it.
    func startAwakeSession(hours: Int?) {
        sessionNotice = nil
        settings.agentAwake.session = AwakeSession(
            until: hours.map { Date().addingTimeInterval(Double($0) * 3600) },
            includesLid: settings.agentAwake.coversLid ?? true
        )
        persistAndSyncSettings()
    }

    func stopAwakeSession() {
        sessionNotice = nil
        settings.agentAwake.session = nil
        persistAndSyncSettings()
    }

    func setCoversLid(_ covers: Bool) {
        settings.agentAwake.coversLid = covers
        settings.agentAwake.session?.includesLid = covers
        persistAndSyncSettings()
    }

    nonisolated private static func workingAgents(
        _ monitor: AgentActivityMonitor, _ awake: AgentAwakeSettings, _ processes: [RunningProcess]
    ) -> [String] {
        awake.enabled ? monitor.workingAgents(among: awake.watchedProcesses, processes: processes) : []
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
            sessionNotice = "\(time) \(block.map(Self.reason) ?? "정한 시간이 지나") 절전 방지를 껐습니다."
        }
        let paused = workingAgents.isEmpty ? nil : block.map { "\(Self.reason($0)) 작업 중에도 절전을 막지 않습니다." }
        let notice = paused ?? sessionNotice
        if awakeNotice != notice { awakeNotice = notice }
        let status = awakeGuard.tick(
            settings: settings.agentAwake,
            workingAgents: block == nil ? workingAgents : [],
            forceAwake: decision != nil && decision?.calibrationStage != .idle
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
        if decision?.calibrationStage != .idle && decision != nil {
            previewEngine.cancelCalibration()
            sendHelperCommand(.cancelCalibration)
        } else {
            previewEngine.startCalibration()
            sendHelperCommand(.startCalibration)
        }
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

    func copyHelperInstallCommand() {
        let bundleDir = Bundle.main.bundleURL.deletingLastPathComponent()
        let repoScript = bundleDir.deletingLastPathComponent().appendingPathComponent("scripts/install-helper.sh")
        let cmd: String
        if FileManager.default.fileExists(atPath: repoScript.path) {
            cmd = "sudo bash \"\(repoScript.path)\""
        } else {
            cmd = "sudo bash scripts/install-helper.sh"
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        copiedInstallCommand = true
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            await MainActor.run {
                self.copiedInstallCommand = false
            }
        }
    }

    func quitSafely() {
        if !usesNativeLimit {
            _ = try? ipc.send(.restoreDefault)
        }
        NSApplication.shared.terminate(nil)
    }

    /// Runs for every normal exit (quit button, logout, shutdown). The limit itself stays with macOS;
    /// only an unfinished Top Up is undone, because nothing would restore it while the app is closed.
    /// An awake session ends here too. After a crash it is still saved and continues at the next launch.
    private func prepareForTermination() {
        awakeGuard.stop()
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
        guard usesNativeLimit else { return }
        limitCheckPending = true
        nativeEpoch += 1 // Ignore a refresh that read the limit before the Mac slept.
        refresh()
    }

    private func refreshNative() {
        let epoch = nativeEpoch
        let client = nativeClient
        let reader = telemetry
        let monitor = agentMonitor
        let awake = settings.agentAwake
        Task.detached(priority: .utility) { [weak self] in
            let processes = ProcessInspector.runningProcesses()
            let found = ConflictDetector.detectRunningConflicts(in: processes.map(\.path))
            let working = Self.workingAgents(monitor, awake, processes)
            let snap = try? reader.readSnapshot()
            let limit = try? client.readState()
            await self?.applyNativeRefresh(
                snapshot: snap, limit: limit, conflicts: found, workingAgents: working, epoch: epoch
            )
        }
    }

    private func applyNativeRefresh(
        snapshot newSnapshot: BatterySnapshot?, limit: NativeLimitState?, conflicts found: [String],
        workingAgents: [String], epoch: Int
    ) {
        // Every assignment below redraws the menu, so publish only what changed.
        if conflicts != found {
            if found.isEmpty { lastError = nil }
            conflicts = found
        }
        if let newSnapshot { snapshot = newSnapshot }
        updateAwake(workingAgents: settings.agentAwake.enabled ? workingAgents : [])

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
            switch session.next(snapshot: snapshot, limit: limit) {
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
        guard !usesNativeLimit else { return }
        let ipcClient = ipc
        Task.detached(priority: .userInitiated) { [weak self] in
            if let resp = try? ipcClient.send(command), resp.ok, let status = resp.status {
                await MainActor.run {
                    self?.helperConnected = true
                    self?.helperRunningAsRoot = status.isRunningAsRoot
                    self?.snapshot = status.snapshot
                    self?.capabilities = status.capabilities
                    self?.decision = status.decision
                    self?.lastError = status.lastHardwareError
                }
            } else {
                await MainActor.run {
                    self?.refresh()
                }
            }
        }
    }

    // MARK: - Display Helpers

    var menuBarSymbol: String {
        if decision?.phase == .thermalPaused {
            return "flame.fill"
        }
        if decision?.phase == .calibrating {
            return "arrow.triangle.2.circlepath"
        }
        if awakeStatus.isPreventingSleep {
            return "bolt.shield.fill"
        }
        if snapshot.isCharging {
            return "battery.100percent.bolt"
        }
        switch snapshot.percentage {
        case 80...100: return "battery.100percent"
        case 55..<80: return "battery.75percent"
        case 30..<55: return "battery.50percent"
        case 15..<30: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    var nativePhase: NativeChargePhase {
        NativeChargePhase(snapshot: snapshot, limit: nativeLimit?.effectiveLimit ?? 100)
    }

    /// The official steps, plus the current value when something else set one in between.
    var limitOptions: [Int] {
        Set(nativeLimitOptions + [nativeLimit?.effectiveLimit].compactMap { $0 }).sorted()
    }

    var phaseBadgeText: String {
        if usesNativeLimit {
            let limit = nativeLimit?.effectiveLimit ?? 100
            switch nativePhase {
            case .onBattery: return "배터리 사용 중"
            case .charging: return settings.topUp != nil ? "Top Up 100% 충전 중" : "\(limit)%까지 충전 중"
            case .full: return "충전 완료 (100%)"
            case .holding: return "\(limit)% 유지 중"
            case .drainingToLimit: return "\(limit)%까지 낮추는 중"
            case .waiting: return "충전 대기 중"
            }
        }
        guard let phase = decision?.phase else {
            return snapshot.externalConnected ? "모니터링 중" : "배터리 사용 중"
        }
        switch phase {
        case .onBattery: return "배터리 사용 중"
        case .charging: return settings.mode == .autoOptimal ? "오토 충전 중" : "충전 중"
        case .holdingAtLimit: return "상한 유지 중 (\(settings.effectivePolicy.upperLimit)%)"
        case .sailingResting: return "Sailing 대기 (\(settings.effectivePolicy.sailingLower)%–\(settings.effectivePolicy.upperLimit)%)"
        case .thermalPaused: return "발열 보호 중"
        case .topUpCharging: return "Top Up 100% 충전 중"
        case .topUpFull: return "Top Up 완료 (100%)"
        case .calibrating: return "캘리브레이션 진행 중"
        case .unsupported: return "SMC 미지원"
        }
    }

    var phaseBadgeColor: Color {
        if usesNativeLimit {
            switch nativePhase {
            case .holding, .full: return .green
            case .charging: return .orange
            case .onBattery, .drainingToLimit: return .blue
            case .waiting: return .secondary
            }
        }
        guard let phase = decision?.phase else { return .secondary }
        switch phase {
        case .holdingAtLimit, .sailingResting, .topUpFull: return .green
        case .charging, .topUpCharging: return .orange
        case .thermalPaused: return .red
        case .calibrating: return .purple
        case .onBattery: return .blue
        case .unsupported: return .gray
        }
    }

    var backendLabel: String {
        if usesNativeLimit { return "macOS 충전 제한" }
        guard let caps = capabilities else { return "감지 중" }
        switch caps.chargeBackend {
        case .firmwareHysteresis: return "SMC Firmware (bfF0)"
        case .tahoeCHTE: return "SMC Tahoe (CHTE)"
        case .legacyCH0BC: return "SMC Legacy (CH0B)"
        case .unsupported: return "미지원"
        }
    }
}
