import AppKit
import Charts
import MacBatteryGuardCore
import SwiftUI

struct BatteryTab: View {
    @ObservedObject var vm: AppViewModel
    @StateObject private var energy = EnergyMonitor()

    var body: some View {
        if vm.usesNativeLimit {
            nativeLimitSection
        } else if !vm.hasNoChargeControl {
            Picker("제어 모드", selection: vm.binding(\.mode)) {
                Text("오토 수명 최적화").tag(BatteryControlMode.autoOptimal)
                Text("수동 설정").tag(BatteryControlMode.manual)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            quickActions
            if vm.settings.mode == .manual { manualSection } else { autoSection }
        }

        let hidden = vm.settings.extra.hiddenSections
        if !hidden.contains(.powerFlow) { powerFlowSection }
        if !hidden.contains(.history) { historySection }
        if !hidden.contains(.energyApps) { energySection }
        if !hidden.contains(.details) { detailsSection }
    }

    // MARK: - macOS Charge Limit

    private var nativeLimitSection: some View {
        let topUpActive = vm.settings.topUp != nil
        let locked = vm.isApplyingLimit || !vm.conflicts.isEmpty || vm.nativeLimit == nil
        return Card(tint: .green) {
            Text("충전 제한")
                .font(.caption.weight(.semibold))
            Picker("충전 제한", selection: Binding(
                get: { vm.nativeLimit?.effectiveLimit ?? 0 },
                set: { vm.setLimit($0) }
            )) {
                ForEach(vm.limitOptions, id: \.self) { Text("\($0)%").tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(locked)

            topUpButton
                .disabled(locked || (!topUpActive && vm.nativeLimit?.effectiveLimit == 100))

            Note(vm.settings.topUp.map {
                "100% 충전 후 충전기를 빼거나 앱을 종료하면 \($0.restoreLimit)% 제한으로 돌아갑니다."
            } ?? "macOS가 제한을 유지하므로 앱을 종료해도 적용됩니다. 다른 곳에서 제한을 바꾸면 앱을 켤 때와 맥이 깨어날 때 고른 값으로 되돌립니다. 잔량이 제한보다 높으면 충전기를 꽂아도 제한까지 배터리를 씁니다.")
        }
    }

    // MARK: - Quick Actions

    private var topUpButton: some View {
        Button {
            vm.toggleTopUp()
        } label: {
            Label(
                vm.isTopUpActive ? "Top Up 중지" : "외출용 Top Up (100%)",
                systemImage: vm.isTopUpActive ? "stop.circle" : "battery.100percent.bolt"
            )
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(vm.isTopUpActive ? .orange : .primary)
        .controlSize(.small)
    }

    private var quickActions: some View {
        let phase = vm.decision?.phase
        let isHeld = phase == .paused || phase == .discharging
        let isCalibrating = vm.decision.map { $0.calibrationStage != .idle } ?? false
        let levels = stride(from: 90, through: 20, by: -10).filter { $0 < vm.snapshot.percentage }
        return VStack(spacing: 6) {
            topUpButton
            HStack(spacing: 6) {
                Button {
                    if isHeld { vm.resumeCharging() } else { vm.pauseCharging() }
                } label: {
                    Label(isHeld ? "다시 충전" : "일시정지", systemImage: isHeld ? "play.circle" : "pause.circle")
                        .frame(maxWidth: .infinity)
                }
                .tint(isHeld ? .orange : .primary)
                Menu {
                    ForEach(levels, id: \.self) { level in
                        Button("\(level)%까지") { vm.discharge(to: level) }
                    }
                } label: {
                    Label("방전", systemImage: "battery.25percent")
                        .frame(maxWidth: .infinity)
                }
                .disabled(vm.capabilities?.canDischarge != true || levels.isEmpty)
                Button {
                    vm.toggleCalibration()
                } label: {
                    Label(isCalibrating ? "보정 중지" : "보정", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .tint(isCalibrating ? .purple : .primary)
                .disabled(vm.capabilities?.canDischarge != true)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .disabled(!vm.helperConnected)
    }

    // MARK: - Auto and Manual

    private var autoSection: some View {
        Card(tint: .green) {
            Text("오토 수명 최적화 적용 중")
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 4) {
                bullet("dial.medium", "70–80% 사이만 사용 (고전압·잦은 재충전 방지)")
                bullet("thermometer.sun", "36°C 이상이면 충전을 멈추고 33°C에서 재개")
                bullet("calendar.badge.clock", "30일마다 보정 권장")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private func bullet(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .frame(width: 14)
                .foregroundStyle(.green)
            Text(text)
        }
    }

    private var manualSection: some View {
        let settings = vm.settings
        return Card {
            HStack {
                Text("수동 세부 설정")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("오토 최적값 복원") { vm.resetManualToOptimal() }
                    .font(.caption2)
                    .buttonStyle(.link)
            }

            row("충전 상한", "\(settings.manualUpperLimit)%")
            Slider(
                value: Binding(get: { Double(settings.manualUpperLimit) }, set: { vm.setLimit(Int($0)) }),
                in: 50...100, step: 5
            )
            if !vm.acceptsLowLimits, settings.manualUpperLimit < 80 {
                Note("macOS가 80% 미만을 받아들이지 않아 80%로 유지하고 있습니다. 한 시간 뒤 다시 시도합니다.")
            }

            Toggle("Sailing (하한까지 쓴 뒤 다시 충전)", isOn: vm.binding(\.manualSailingEnabled))
            if settings.manualSailingEnabled {
                row("Sailing 하한", "\(settings.effectivePolicy.sailingLower)%")
                Slider(
                    value: Binding(
                        get: { Double(settings.manualSailingLower) },
                        set: {
                            vm.settings.manualSailingLower = Int($0)
                            vm.persistAndSyncSettings()
                        }
                    ),
                    in: 40...Double(max(45, settings.manualUpperLimit - 2)), step: 1
                )
            }

            Toggle("발열 보호 (뜨거우면 충전 멈춤)", isOn: vm.binding(\.manualThermalGuardEnabled))
            if settings.manualThermalGuardEnabled {
                row("멈춤 / 재개", String(
                    format: "%.0f°C / %.0f°C", settings.manualThermalPauseC, settings.manualThermalResumeC
                ))
                Slider(
                    value: Binding(
                        get: { settings.manualThermalPauseC },
                        set: {
                            vm.settings.manualThermalPauseC = $0
                            vm.settings.manualThermalResumeC = max(25, $0 - 3)
                            vm.persistAndSyncSettings()
                        }
                    ),
                    in: 32...45, step: 1
                )
            }
        }
        .font(.caption)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .monospacedDigit()
                .fontWeight(.medium)
        }
        .font(.caption)
    }

    // MARK: - Power Flow

    private var powerFlowSection: some View {
        let snapshot = vm.snapshot
        let battery = snapshot.powerW
        return Card {
            Text("전력 흐름")
                .font(.caption.weight(.semibold))
            HStack(spacing: 4) {
                node("powerplug.fill", "충전기", snapshot.externalConnected ? snapshot.adapterPowerW : 0)
                arrow(active: (snapshot.adapterPowerW ?? 0) > 0.5, "arrow.right")
                node("laptopcomputer", "맥", snapshot.systemPowerW)
                arrow(active: abs(battery) > 0.5, battery > 0 ? "arrow.right" : "arrow.left")
                node("battery.75percent", battery > 0.5 ? "충전" : "배터리", abs(battery))
            }
        }
    }

    private func node(_ icon: String, _ name: String, _ watts: Double?) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon)
                .font(.body)
            Text(watts.map { String(format: "%.1fW", $0) } ?? "--")
                .font(.caption.monospacedDigit().weight(.medium))
            Text(name)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func arrow(active: Bool, _ name: String) -> some View {
        Image(systemName: name)
            .font(.caption)
            .foregroundStyle(active ? Color.green : Color.secondary.opacity(0.3))
    }

    // MARK: - History

    private var historySection: some View {
        let samples = vm.history.recent(hours: 24)
        return Card {
            HStack {
                Text("최근 24시간 잔량")
                    .font(.caption.weight(.semibold))
                Spacer()
                if let low = samples.map(\.percentage).min(), let high = samples.map(\.percentage).max() {
                    Text("\(low)–\(high)%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if samples.count < 2 {
                Note("앱을 켜 두면 5분마다 기록합니다. 조금 뒤에 그래프가 나타납니다.")
            } else {
                Chart(samples) { sample in
                    AreaMark(x: .value("시각", sample.date), y: .value("잔량", sample.percentage))
                        .foregroundStyle(.green.opacity(0.2))
                    LineMark(x: .value("시각", sample.date), y: .value("잔량", sample.percentage))
                        .foregroundStyle(.green)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(values: [0, 50, 100]) }
                .frame(height: 80)
            }
        }
    }

    // MARK: - Energy

    private var energySection: some View {
        Card {
            Text("전력을 많이 쓰는 앱")
                .font(.caption.weight(.semibold))
            if let apps = energy.apps, !apps.isEmpty {
                ForEach(apps) { app in
                    HStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(app.name)
                            .lineLimit(1)
                        Spacer()
                        Text(String(format: "%.0f", app.impact))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        if let running = EnergyMonitor.quittable(app) {
                            Button("종료") { running.terminate() }
                                .controlSize(.mini)
                        }
                    }
                    .font(.caption)
                }
                Note("숫자는 활성 상태 보기의 '에너지 영향'과 같은 종류의 상대 값입니다.")
            } else {
                Note(energy.apps == nil ? "측정하는 중입니다." : "지금은 전력을 유난히 많이 쓰는 앱이 없습니다.")
            }
        }
        .task { await energy.watch() }
    }

    // MARK: - Details

    private var detailsSection: some View {
        let snapshot = vm.snapshot
        return Card {
            Text("배터리·충전기 정보")
                .font(.caption.weight(.semibold))
            Group {
                if let hardware = snapshot.hardwarePercentage {
                    row("하드웨어 잔량", String(format: "%.1f%%", hardware))
                }
                row("용량", "\(snapshot.maxCapacityMAh) / \(snapshot.designCapacityMAh) mAh")
                row("마지막 완전 충전", vm.history.lastFullCharge.map {
                    $0.formatted(date: .abbreviated, time: .shortened)
                } ?? "기록 없음")
                if let date = vm.settings.lastCalibrationDate, vm.helperConnected {
                    row("마지막 보정", date.formatted(date: .abbreviated, time: .omitted))
                }
                if let adapter = snapshot.adapter {
                    row("충전기", adapter.name.isEmpty ? "\(snapshot.adapterWatts)W" : adapter.name)
                    row("공급", String(format: "%dW (%.0fV %.1fA)", snapshot.adapterWatts, adapter.volts, adapter.amps))
                    if let firmware = adapter.firmware { row("충전기 펌웨어", firmware) }
                }
            }
            .foregroundStyle(.secondary)
        }
    }
}
