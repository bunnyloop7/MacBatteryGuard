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
    @Published var conflicts: [String] = []
    @Published var helperConnected: Bool = false
    @Published var helperRunningAsRoot: Bool = false
    @Published var lastError: String?
    @Published var copiedInstallCommand: Bool = false
    @Published var launchAtLogin: Bool = false

    private let settingsStore = SettingsStore()
    private let smc = SMCClient()
    private let telemetry: BatteryTelemetryReader
    private let ipc = HelperIPCClient()
    private let awakeGuard = AgentAwakeGuard()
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
        self.capabilities = try? smc.probeCapabilities()
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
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
        conflicts = ConflictDetector.detectRunningConflicts()

        let ipcClient = ipc
        let currentSettings = settings
        let localTelemetry = telemetry
        let localCaps = capabilities

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            if let resp = try? ipcClient.send(.status), resp.ok, let status = resp.status {
                await MainActor.run {
                    self.helperConnected = true
                    self.helperRunningAsRoot = status.isRunningAsRoot
                    self.snapshot = status.snapshot
                    self.capabilities = status.capabilities
                    self.decision = status.decision
                    self.conflicts = status.conflicts
                    self.lastError = status.lastHardwareError
                    let calibrating = status.decision.calibrationStage != .idle
                    self.awakeStatus = self.awakeGuard.tick(
                        settings: self.settings.agentAwake,
                        forceAwake: calibrating
                    )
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
                    self.awakeStatus = self.awakeGuard.tick(
                        settings: self.settings.agentAwake,
                        forceAwake: false
                    )
                }
            }
        }
    }

    func persistAndSyncSettings() {
        try? settingsStore.save(settings)
        awakeStatus = awakeGuard.tick(
            settings: settings.agentAwake,
            forceAwake: decision?.calibrationStage != .idle && decision != nil
        )
        sendHelperCommand(.applySettings(settings))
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
        awakeGuard.stopCaffeinate()
        _ = try? ipc.send(.restoreDefault)
        NSApplication.shared.terminate(nil)
    }

    private func sendHelperCommand(_ command: HelperCommand) {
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

    var phaseBadgeText: String {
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
        guard let caps = capabilities else { return "감지 중" }
        switch caps.chargeBackend {
        case .firmwareHysteresis: return "SMC Firmware (bfF0)"
        case .tahoeCHTE: return "SMC Tahoe (CHTE)"
        case .legacyCH0BC: return "SMC Legacy (CH0B)"
        case .unsupported: return "미지원"
        }
    }
}
