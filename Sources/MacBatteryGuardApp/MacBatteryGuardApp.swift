import AppKit
import MacBatteryGuardCore
import SwiftUI

@main
enum Main {
    static func main() {
        LidSleepHold.runHolderIfRequested()
        MacBatteryGuardApp.main()
    }
}

struct MacBatteryGuardApp: App {
    @StateObject private var vm = AppViewModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverContentView(vm: vm)
                .frame(width: 364)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: vm.menuBarSymbol)
                Text("\(vm.snapshot.percentage)%")
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)
    }
}

private struct PopoverContentView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                headerCard
                bannersSection
                if vm.usesNativeLimit {
                    nativeLimitSection
                } else {
                    modeSection
                    quickActionsSection
                    if vm.settings.mode == .manual {
                        manualSettingsSection
                    } else {
                        autoOptimalSummaryCard
                    }
                }
                agentAwakeSection
                awakeSessionSection
                footerSection
            }
            .padding(14)
        }
        .frame(maxHeight: 640)
        // A ScrollView has no height of its own, so the menu bar popup would collapse to a thin line.
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Header Telemetry Card

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.shield.fill")
                        .foregroundStyle(.green)
                    Text("MacBatteryGuard")
                        .font(.headline)
                }
                Spacer()
                Text(vm.phaseBadgeText)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(vm.phaseBadgeColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(vm.phaseBadgeColor)
            }

            HStack(alignment: .lastTextBaseline, spacing: 14) {
                Text("\(vm.snapshot.percentage)%")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) {
                        Label(
                            vm.snapshot.temperatureC > 0
                                ? String(format: "%.1f°C", vm.snapshot.temperatureC)
                                : "--°C",
                            systemImage: "thermometer.medium"
                        )
                        Label(
                            String(format: "%.1fW", abs(vm.snapshot.powerW)),
                            systemImage: vm.snapshot.isCharging ? "bolt.fill" : "powerplug"
                        )
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Text(String(format: "수명 %.1f%%", vm.snapshot.healthPercent))
                        Text("사이클 \(vm.snapshot.cycleCount)회")
                        Text(vm.backendLabel)
                    }
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }
                Spacer()
            }

            if let reason = vm.decision?.reason {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Banners (Conflicts / Helper Daemon)

    @ViewBuilder
    private var bannersSection: some View {
        if !vm.conflicts.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text("충돌 앱 감지: \(vm.conflicts.joined(separator: ", "))")
                        .font(.caption.weight(.semibold))
                    Text(vm.usesNativeLimit
                        ? "서로 제한을 덮어쓰지 않도록 멈췄습니다. 해당 앱을 종료하면 다시 바꿀 수 있습니다."
                        : "SMC 충돌 방지를 위해 기존 배터리 제한 앱을 종료해 주세요.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        }

        if !vm.usesNativeLimit && !vm.helperConnected {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(.blue)
                    Text("충전 제어 Helper 데몬 미연결 (모니터링 전용)")
                        .font(.caption.weight(.semibold))
                }
                Text("최초 1회 Helper를 설치하면 실제 SMC 충전 제어가 활성화됩니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button {
                    vm.copyHelperInstallCommand()
                } label: {
                    Label(
                        vm.copiedInstallCommand ? "설치 명령 복사됨!" : "Helper 설치 명령 복사",
                        systemImage: vm.copiedInstallCommand ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }

        if let err = vm.lastError {
            Text(err)
                .font(.caption2)
                .foregroundStyle(.red)
        }

        if let notice = vm.limitNotice {
            Label(notice, systemImage: "arrow.uturn.backward.circle")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - macOS Charge Limit

    private var nativeLimitSection: some View {
        let topUpActive = vm.settings.topUp != nil
        let locked = vm.isApplyingLimit || !vm.conflicts.isEmpty || vm.nativeLimit == nil
        return VStack(alignment: .leading, spacing: 8) {
            Text("충전 제한")
                .font(.caption.weight(.semibold))
            Picker("충전 제한", selection: Binding(
                get: { vm.nativeLimit?.effectiveLimit ?? 0 },
                set: { vm.setNativeLimit($0) }
            )) {
                ForEach(vm.limitOptions, id: \.self) { Text("\($0)%").tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(locked)

            Button {
                vm.toggleTopUp()
            } label: {
                Label(
                    topUpActive ? "Top Up 중지" : "외출용 Top Up (100%)",
                    systemImage: topUpActive ? "stop.circle" : "battery.100percent.bolt"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(topUpActive ? .orange : .primary)
            .controlSize(.small)
            .disabled(locked || (!topUpActive && vm.nativeLimit?.effectiveLimit == 100))

            Text(vm.settings.topUp.map {
                "100% 충전 후 충전기를 빼거나 앱을 종료하면 \($0.restoreLimit)% 제한으로 돌아갑니다."
            } ?? "macOS가 제한을 유지하므로 앱을 종료해도 적용됩니다. 다른 곳에서 제한을 바꾸면 앱을 켤 때와 맥이 깨어날 때 고른 값으로 되돌립니다. 잔량이 제한보다 높으면 충전기를 꽂아도 제한까지 배터리를 씁니다.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Mode Picker

    private var modeSection: some View {
        Picker("제어 모드", selection: Binding(
            get: { vm.settings.mode },
            set: { vm.setMode($0) }
        )) {
            Text("오토 수명 최적화").tag(BatteryControlMode.autoOptimal)
            Text("수동 설정").tag(BatteryControlMode.manual)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    // MARK: - Quick Actions

    private var quickActionsSection: some View {
        HStack(spacing: 8) {
            Button {
                vm.toggleTopUp()
            } label: {
                Label(
                    vm.decision?.topUpActive == true ? "Top Up 중지" : "외출용 Top Up (100%)",
                    systemImage: vm.decision?.topUpActive == true ? "stop.circle" : "battery.100percent.bolt"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(vm.decision?.topUpActive == true ? .orange : .primary)
            .controlSize(.small)

            Button {
                vm.toggleCalibration()
            } label: {
                Label(
                    vm.decision?.calibrationStage != .idle && vm.decision != nil
                        ? "캘리브레이션 중지"
                        : "캘리브레이션",
                    systemImage: "arrow.triangle.2.circlepath"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(vm.decision?.calibrationStage != .idle && vm.decision != nil ? .purple : .primary)
            .controlSize(.small)
            .disabled(vm.capabilities?.adapterBackend == .unsupported)
        }
    }

    // MARK: - Auto Optimal Summary

    private var autoOptimalSummaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("오토 수명 극대화 규칙 적용 중")
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 4) {
                bulletRow(icon: "dial.medium", text: "Sailing 구간 70%–80% (고전압·미세재충전 방지)")
                bulletRow(icon: "thermometer.sun", text: "발열 보호 36°C 이상 충전 일시정지 → 33°C 재개")
                bulletRow(icon: "calendar.badge.clock", text: "30일 주기 캘리브레이션 권장 (원클릭 실행)")
                bulletRow(icon: "shield.checkered", text: "Helper 종료 시 기본 충전 상태로 자동 복구")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
    }

    private func bulletRow(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .frame(width: 14)
                .foregroundStyle(.green)
            Text(text)
        }
    }

    // MARK: - Manual Settings

    private var manualSettingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("수동 세부 설정")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("오토 최적값 복원") {
                    vm.resetManualToOptimal()
                }
                .font(.caption2)
                .buttonStyle(.link)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("충전 상한")
                    Spacer()
                    Text("\(vm.settings.manualUpperLimit)%")
                        .monospacedDigit()
                        .fontWeight(.medium)
                }
                .font(.caption)
                Slider(
                    value: Binding(
                        get: { Double(vm.settings.manualUpperLimit) },
                        set: { newVal in
                            vm.settings.manualUpperLimit = Int(newVal)
                            if vm.settings.manualSailingLower >= vm.settings.manualUpperLimit - 1 {
                                vm.settings.manualSailingLower = max(40, vm.settings.manualUpperLimit - 5)
                            }
                            vm.persistAndSyncSettings()
                        }
                    ),
                    in: 50...100,
                    step: 1
                )
            }

            Toggle(isOn: Binding(
                get: { vm.settings.manualSailingEnabled },
                set: {
                    vm.settings.manualSailingEnabled = $0
                    vm.persistAndSyncSettings()
                }
            )) {
                Text("Sailing 모드 (하한 도달 시 재충전)")
                    .font(.caption)
            }

            if vm.settings.manualSailingEnabled {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Sailing 하한")
                        Spacer()
                        Text("\(vm.settings.manualSailingLower)%")
                            .monospacedDigit()
                            .fontWeight(.medium)
                    }
                    .font(.caption)
                    Slider(
                        value: Binding(
                            get: { Double(vm.settings.manualSailingLower) },
                            set: {
                                vm.settings.manualSailingLower = Int($0)
                                vm.persistAndSyncSettings()
                            }
                        ),
                        in: 40...Double(max(45, vm.settings.manualUpperLimit - 2)),
                        step: 1
                    )
                }
            }

            Toggle(isOn: Binding(
                get: { vm.settings.manualThermalGuardEnabled },
                set: {
                    vm.settings.manualThermalGuardEnabled = $0
                    vm.persistAndSyncSettings()
                }
            )) {
                Text("발열 보호 (고온 시 충전 일시정지)")
                    .font(.caption)
            }

            if vm.settings.manualThermalGuardEnabled {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("차단 온도 / 재개 온도")
                        Spacer()
                        Text(String(format: "%.0f°C / %.0f°C", vm.settings.manualThermalPauseC, vm.settings.manualThermalResumeC))
                            .monospacedDigit()
                            .fontWeight(.medium)
                    }
                    .font(.caption)
                    Slider(
                        value: Binding(
                            get: { vm.settings.manualThermalPauseC },
                            set: {
                                vm.settings.manualThermalPauseC = $0
                                vm.settings.manualThermalResumeC = max(25, $0 - 3)
                                vm.persistAndSyncSettings()
                            }
                        ),
                        in: 32...45,
                        step: 1
                    )
                }
            }

            Toggle(isOn: Binding(
                get: { vm.settings.magSafeLEDSync },
                set: {
                    vm.settings.magSafeLEDSync = $0
                    vm.persistAndSyncSettings()
                }
            )) {
                Text("MagSafe LED 상태 연동")
                    .font(.caption)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Coding Agent Awake Guard

    private var agentAwakeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("코딩 에이전트 절전 방지", systemImage: "terminal.fill")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(vm.awakeStatus.isPreventingSleep ? "절전 방지 활성" : "대기 중")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        (vm.awakeStatus.isPreventingSleep ? Color.green : Color.secondary).opacity(0.16),
                        in: Capsule()
                    )
                    .foregroundStyle(vm.awakeStatus.isPreventingSleep ? .green : .secondary)
            }

            Toggle(isOn: Binding(
                get: { vm.settings.agentAwake.enabled },
                set: {
                    vm.settings.agentAwake.enabled = $0
                    vm.persistAndSyncSettings()
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("프롬프트 실행 중 자동 절전 방지")
                        .font(.caption)
                    Text("앱과 터미널 모두 감지합니다. 켜 두기만 한 상태는 제외하고, 화면은 평소처럼 꺼집니다.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 5) {
                ForEach(CodingAgent.allCases, id: \.self) { agent in
                    let isActive = vm.awakeStatus.workingAgents.contains(agent.rawValue)
                    Text(agent.displayName)
                        .font(.caption2)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (isActive ? Color.green : Color.secondary).opacity(isActive ? 0.22 : 0.12),
                            in: Capsule()
                        )
                        .foregroundStyle(isActive ? .green : .secondary)
                }
            }

            if let notice = vm.awakeNotice {
                Label(notice, systemImage: "moon.zzz")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Manual Awake Session

    private var awakeSessionSection: some View {
        let awake = vm.settings.agentAwake
        let hours = awake.sessionHours ?? 1
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("직접 절전 방지", systemImage: "cup.and.saucer.fill")
                    .font(.caption.weight(.semibold))
                Spacer()
                if let session = awake.session {
                    Text(session.until.map { "\($0.formatted(date: .omitted, time: .shortened))까지" } ?? "계속 켜짐")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.16), in: Capsule())
                        .foregroundStyle(.green)
                }
            }

            Toggle(isOn: Binding(
                get: { awake.coversLid ?? true },
                set: { vm.setCoversLid($0) }
            )) {
                Text("덮개를 닫아도 잠들지 않기")
                    .font(.caption)
            }

            if awake.session != nil {
                Button {
                    vm.stopAwakeSession()
                } label: {
                    Label("절전 방지 끄기", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.orange)
                .controlSize(.small)
            } else {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { Double(hours) },
                            set: {
                                vm.settings.agentAwake.sessionHours = Int($0)
                                vm.persistAndSyncSettings()
                            }
                        ),
                        in: Double(AwakeSession.hourRange.lowerBound)...Double(AwakeSession.hourRange.upperBound),
                        step: 1
                    )
                    Text("\(hours)시간")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .frame(width: 44, alignment: .trailing)
                }
                HStack(spacing: 8) {
                    Button {
                        vm.startAwakeSession(hours: hours)
                    } label: {
                        Label("\(hours)시간 절전 방지", systemImage: "timer")
                            .frame(maxWidth: .infinity)
                    }
                    Button {
                        vm.startAwakeSession(hours: nil)
                    } label: {
                        Label("계속 절전 방지", systemImage: "infinity")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                Picker("배터리가 낮으면 끄기", selection: Binding(
                    get: { awake.lowBatteryStop ?? AgentAwakeSettings.defaultLowBatteryStop },
                    set: {
                        vm.settings.agentAwake.lowBatteryStop = $0
                        vm.persistAndSyncSettings()
                    }
                )) {
                    ForEach([10, 20, 30, 50], id: \.self) { Text("\($0)% 이하").tag($0) }
                    Text("안 끔").tag(0)
                }
                .controlSize(.small)
                .fixedSize()
                Spacer()
                Toggle("충전기 빠지면 끄기", isOn: Binding(
                    get: { awake.stopsOnBattery ?? false },
                    set: {
                        vm.settings.agentAwake.stopsOnBattery = $0
                        vm.persistAndSyncSettings()
                    }
                ))
            }
            .font(.caption2)

            Text("자동 절전 방지에도 같은 기준을 씁니다. 덮개를 닫고 가방에 넣으면 뜨거워질 수 있어, 맥이 과열되면 바로 끕니다.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack {
            Toggle("로그인 시 실행", isOn: Binding(
                get: { vm.launchAtLogin },
                set: { vm.toggleLaunchAtLogin($0) }
            ))
            .font(.caption)
            .toggleStyle(.checkbox)

            Spacer()

            Button(vm.usesNativeLimit ? "종료" : "안전 종료") {
                vm.quitSafely()
            }
            .font(.caption)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.top, 2)
    }
}
