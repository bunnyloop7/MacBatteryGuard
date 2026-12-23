import AppKit
import Charts
import MacBatteryGuardCore
import SwiftUI

private enum PowerWindow: Int, CaseIterable {
    case instant = 0
    case m5 = 5
    case m15 = 15
    case m30 = 30

    var title: String {
        switch self {
        case .instant: return "실시간"
        case .m5: return "5분"
        case .m15: return "15분"
        case .m30: return "30분"
        }
    }
}

private enum ChartMetric: String, CaseIterable {
    case percentage = "잔량"
    case temperature = "온도"
    case power = "전력"
    case health = "수명"
}

private enum ChartRange: Double, CaseIterable {
    case day = 24
    case week = 168

    var title: String { self == .day ? "24시간" : "7일" }
}

struct BatteryTab: View {
    @ObservedObject var vm: AppViewModel
    @StateObject private var energy = EnergyMonitor()
    private let powerWindowState = State(initialValue: PowerWindow.instant)
    private let chartMetricState = State(initialValue: ChartMetric.percentage)
    private let chartRangeState = State(initialValue: ChartRange.day)
    private let draftUpperState = State(initialValue: Double?.none)
    private let draftSailingState = State(initialValue: Double?.none)
    private let draftPauseCState = State(initialValue: Double?.none)
    private let draftResumeCState = State(initialValue: Double?.none)
    private let isDraggingSliderState = State(initialValue: false)

    private var powerWindow: PowerWindow {
        get { powerWindowState.wrappedValue }
        nonmutating set { powerWindowState.wrappedValue = newValue }
    }
    private var chartMetric: ChartMetric {
        get { chartMetricState.wrappedValue }
        nonmutating set { chartMetricState.wrappedValue = newValue }
    }
    private var chartRange: ChartRange {
        get { chartRangeState.wrappedValue }
        nonmutating set { chartRangeState.wrappedValue = newValue }
    }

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
            .help("오토는 권장 70–80% Sailing과 36°C 발열 보호를 자동 적용하고, 수동은 모든 한계값을 직접 지정합니다.")
            quickActions
            if let stage = vm.decision?.calibrationStage, stage != .idle {
                calibrationProgressCard(stage: stage)
            }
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
        .help("외출 전 일시적으로 100%까지 충전합니다. 충전기를 빼거나 자동 해제 시간이 지나면 원래 제한으로 돌아갑니다.")
    }

    private var quickActions: some View {
        let phase = vm.decision?.phase
        let isHeld = phase == .paused || phase == .discharging
        let isCalibrating = vm.decision.map { $0.calibrationStage != .idle } ?? false
        let limit = vm.settings.effectivePolicy.upperLimit
        let levels = stride(from: 90, through: 20, by: -10).filter { $0 < vm.snapshot.percentage }
        let canDrainToLimit = vm.snapshot.percentage > limit && limit >= 20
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
                .help(isHeld
                    ? "일시정지·방전을 끝내고 설정된 충전 제한 정책으로 돌아갑니다."
                    : "현재 잔량에서 충전을 멈추고 어댑터 전원으로만 맥을 사용합니다.")
                Menu {
                    if canDrainToLimit {
                        Button("현재 제한(\(limit)%)까지") { vm.discharge(to: limit) }
                        Divider()
                    }
                    ForEach(levels, id: \.self) { level in
                        Button("\(level)%까지") { vm.discharge(to: level) }
                    }
                } label: {
                    Label("방전", systemImage: "battery.25percent")
                        .frame(maxWidth: .infinity)
                }
                .disabled(vm.capabilities?.canDischarge != true || (levels.isEmpty && !canDrainToLimit))
                .help("충전기를 꽂은 상태에서 목표 잔량까지 배터리를 먼저 사용합니다.")
                Button {
                    vm.toggleCalibration()
                } label: {
                    Label(isCalibrating ? "보정 중지" : "보정", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .tint(isCalibrating ? .purple : .primary)
                .disabled(vm.capabilities?.canDischarge != true)
                .help("100%→15%→100%→제한 4단계 자동 사이클로 배터리 잔량 표시 오차를 보정합니다(월 1회 권장).")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .disabled(!vm.helperConnected)
    }

    private func calibrationProgressCard(stage: CalibrationStage) -> some View {
        let stepIndex: Int
        let stepTitle: String
        let target = vm.settings.effectivePolicy.upperLimit
        switch stage {
        case .chargingTo100:
            stepIndex = 1
            stepTitle = "1/4 · 100%까지 충전 중"
        case .dischargingTo15:
            stepIndex = 2
            stepTitle = "2/4 · 15%까지 방전 중"
        case .rechargingTo100:
            stepIndex = 3
            stepTitle = "3/4 · 100%까지 재충전 중"
        case .dischargingToTarget:
            stepIndex = 4
            stepTitle = "4/4 · \(target)% 제한으로 복귀 중"
        case .idle:
            stepIndex = 0
            stepTitle = ""
        }
        return Card(tint: .purple) {
            HStack {
                Label("배터리 보정 진행 중", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.purple)
                Spacer()
                if let elapsed = vm.calibrationElapsedText {
                    Text("경과 \(elapsed)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 4) {
                ForEach(1...4, id: \.self) { index in
                    Capsule()
                        .fill(index <= stepIndex ? Color.purple : Color.secondary.opacity(0.25))
                        .frame(height: 5)
                }
            }
            HStack {
                Text(stepTitle)
                    .font(.caption)
                Spacer()
                Button("중지") { vm.toggleCalibration() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
            Note("보정 중에는 절전이 자동으로 방지됩니다. 충전기를 빼면 잠시 대기하고 다시 꽂으면 이어집니다.")
        }
    }

    // MARK: - Auto and Manual

    private var autoSection: some View {
        Card(tint: .green) {
            Text("오토 수명 최적화 적용 중")
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 4) {
                bullet("dial.medium", "70–80% 사이만 사용 (고전압·잦은 재충전 방지)")
                bullet(
                    "thermometer.sun",
                    "\(vm.formatTemperature(36, decimals: 0)) 이상이면 충전을 멈추고 \(vm.formatTemperature(33, decimals: 0))에서 재개"
                )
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
        let isCalibrating = vm.decision.map { $0.calibrationStage != .idle } ?? false
        let shownUpper = Int((draftUpperState.wrappedValue ?? Double(settings.manualUpperLimit)).rounded())
        let shownSailing = Int((draftSailingState.wrappedValue ?? Double(settings.effectivePolicy.sailingLower)).rounded())
        let shownPauseC = draftPauseCState.wrappedValue ?? settings.manualThermalPauseC
        let shownResumeC = draftResumeCState.wrappedValue ?? settings.effectivePolicy.thermalResumeC
        return Card {
            HStack {
                Text("수동 세부 설정")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("오토 최적값 복원") { vm.resetManualToOptimal() }
                    .font(.caption2)
                    .buttonStyle(.link)
                    .help("충전 상한 80%, Sailing 70%, 발열 보호 36°C/33°C 기본값으로 되돌립니다.")
            }

            // Quick longevity presets
            HStack(spacing: 4) {
                presetButton("보관 60%", upper: 60, lower: 50, tip: "항상 충전기를 꽂아 두는 데스크톱·장기 보관에 가장 유리합니다(50–60%).")
                presetButton("추천 80%", upper: 80, lower: 70, tip: "일상 사용과 배터리 수명 보호의 가장 균형 잡힌 권장 구간입니다(70–80%).")
                presetButton("균형 90%", upper: 90, lower: 80, tip: "외출이 잦아 여유 잔량이 필요할 때 적합합니다(80–90%).")
                presetButton("100%", upper: 100, lower: 95, tip: "충전 제한을 해제하고 100%까지 충전합니다.")
            }
            .disabled(isCalibrating)

            HStack {
                Text("충전 상한")
                    .help("배터리가 이 잔량에 도달하면 충전을 멈추고 어댑터 전원으로 직결 구동합니다.")
                Spacer()
                Button {
                    draftUpperState.wrappedValue = nil
                    vm.setLimit(max(50, settings.manualUpperLimit - 1))
                } label: { Image(systemName: "minus") }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isCalibrating || settings.manualUpperLimit <= 50)
                Text("\(shownUpper)%")
                    .monospacedDigit()
                    .fontWeight(.medium)
                    .frame(width: 36, alignment: .center)
                Button {
                    draftUpperState.wrappedValue = nil
                    vm.setLimit(min(100, settings.manualUpperLimit + 1))
                } label: { Image(systemName: "plus") }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isCalibrating || settings.manualUpperLimit >= 100)
            }
            Slider(
                value: Binding(
                    get: { draftUpperState.wrappedValue ?? Double(settings.manualUpperLimit) },
                    set: { value in
                        if isDraggingSliderState.wrappedValue {
                            draftUpperState.wrappedValue = value
                        } else {
                            draftUpperState.wrappedValue = nil
                            vm.setLimit(Int(value.rounded()))
                        }
                    }
                ),
                in: 50...100, step: 1,
                onEditingChanged: { editing in
                    isDraggingSliderState.wrappedValue = editing
                    if !editing, let picked = draftUpperState.wrappedValue {
                        draftUpperState.wrappedValue = nil
                        vm.setLimit(Int(picked.rounded()))
                    }
                }
            )
            .disabled(isCalibrating)
            .help("드래그 후 손을 떼면 적용됩니다.")
            if isCalibrating {
                Note("보정이 진행되는 동안에는 충전 상한을 바꿀 수 없습니다.")
            } else if !vm.acceptsLowLimits, settings.manualUpperLimit < 80 {
                Note("macOS가 80% 미만을 받아들이지 않아 80%로 유지하고 있습니다. 한 시간 뒤 다시 시도합니다.")
            }

            Toggle("Sailing (하한까지 쓴 뒤 다시 충전)", isOn: vm.binding(\.manualSailingEnabled))
                .help("상한 도달 후 1%만 줄어도 바로 재충전하는 미세 사이클을 막기 위해, 하한까지 떨어질 때만 다시 충전합니다.")
            if settings.manualSailingEnabled {
                row("Sailing 하한", "\(shownSailing)%")
                    .help("이 잔량 이하로 내려가면 충전 상한까지 다시 충전합니다.")
                Slider(
                    value: Binding(
                        get: { draftSailingState.wrappedValue ?? Double(settings.manualSailingLower) },
                        set: { value in
                            if isDraggingSliderState.wrappedValue {
                                draftSailingState.wrappedValue = value
                            } else {
                                draftSailingState.wrappedValue = nil
                                vm.settings.manualSailingLower = Int(value.rounded())
                                vm.persistAndSyncSettings()
                            }
                        }
                    ),
                    in: 40...Double(max(45, settings.manualUpperLimit - 2)), step: 1,
                    onEditingChanged: { editing in
                        isDraggingSliderState.wrappedValue = editing
                        if !editing, let picked = draftSailingState.wrappedValue {
                            draftSailingState.wrappedValue = nil
                            vm.settings.manualSailingLower = Int(picked.rounded())
                            vm.persistAndSyncSettings()
                        }
                    }
                )
            }

            Toggle("발열 보호 (뜨거우면 충전 멈춤)", isOn: vm.binding(\.manualThermalGuardEnabled))
                .help("고온에서 충전하면 리튬이온 배터리 열화가 빨라집니다. 기준 온도 이상이면 충전을 잠시 멈춥니다.")
            if settings.manualThermalGuardEnabled {
                row("충전 멈춤 온도", vm.formatTemperature(shownPauseC, decimals: 0))
                    .help("배터리 온도가 이 값 이상이면 충전을 일시 정지합니다.")
                Slider(
                    value: Binding(
                        get: { draftPauseCState.wrappedValue ?? settings.manualThermalPauseC },
                        set: { value in
                            if isDraggingSliderState.wrappedValue {
                                draftPauseCState.wrappedValue = value
                            } else {
                                draftPauseCState.wrappedValue = nil
                                vm.settings.manualThermalPauseC = value
                                vm.settings.manualThermalResumeC = min(vm.settings.manualThermalResumeC, max(25, value - 1))
                                vm.persistAndSyncSettings()
                            }
                        }
                    ),
                    in: 32...45, step: 1,
                    onEditingChanged: { editing in
                        isDraggingSliderState.wrappedValue = editing
                        if !editing, let picked = draftPauseCState.wrappedValue {
                            draftPauseCState.wrappedValue = nil
                            vm.settings.manualThermalPauseC = picked
                            vm.settings.manualThermalResumeC = min(vm.settings.manualThermalResumeC, max(25, picked - 1))
                            vm.persistAndSyncSettings()
                        }
                    }
                )
                row("충전 재개 온도", vm.formatTemperature(shownResumeC, decimals: 0))
                    .help("충전이 멈춘 뒤 배터리가 이 온도 이하로 식으면 충전을 다시 시작합니다.")
                Slider(
                    value: Binding(
                        get: { draftResumeCState.wrappedValue ?? settings.effectivePolicy.thermalResumeC },
                        set: { value in
                            if isDraggingSliderState.wrappedValue {
                                draftResumeCState.wrappedValue = value
                            } else {
                                draftResumeCState.wrappedValue = nil
                                vm.settings.manualThermalResumeC = value
                                vm.persistAndSyncSettings()
                            }
                        }
                    ),
                    in: 25...max(26, settings.manualThermalPauseC - 1), step: 1,
                    onEditingChanged: { editing in
                        isDraggingSliderState.wrappedValue = editing
                        if !editing, let picked = draftResumeCState.wrappedValue {
                            draftResumeCState.wrappedValue = nil
                            vm.settings.manualThermalResumeC = picked
                            vm.persistAndSyncSettings()
                        }
                    }
                )
            }
        }
        .font(.caption)
    }

    private func presetButton(_ title: String, upper: Int, lower: Int, tip: String) -> some View {
        let selected = vm.settings.manualUpperLimit == upper
        return Button(title) {
            draftUpperState.wrappedValue = nil
            draftSailingState.wrappedValue = nil
            vm.applyQuickProfile(upper: upper, sailingLower: lower)
        }
        .buttonStyle(.bordered)
        .tint(selected ? .green : .secondary)
        .controlSize(.mini)
        .frame(maxWidth: .infinity)
        .help(tip)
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
        let sysWatts: Double? = powerWindow == .instant
            ? snapshot.systemPowerW
            : (vm.powerAverage.averageSystemPowerW(minutes: powerWindow.rawValue) ?? snapshot.systemPowerW)
        let batWatts: Double = powerWindow == .instant
            ? snapshot.powerW
            : (vm.powerAverage.averageBatteryPowerW(minutes: powerWindow.rawValue) ?? snapshot.powerW)
        let adapterWatts: Double? = snapshot.externalConnected
            ? (powerWindow == .instant ? snapshot.adapterPowerW : sysWatts.map { max(0, $0 + batWatts) })
            : 0
        let avgRemaining = powerWindow == .instant
            ? nil
            : vm.powerAverage.estimatedMinutesToEmpty(snapshot: snapshot, minutes: powerWindow.rawValue)

        return Card {
            HStack {
                Text("전력 흐름")
                    .font(.caption.weight(.semibold))
                Spacer()
                Picker("평균", selection: powerWindowState.projectedValue) {
                    ForEach(PowerWindow.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 175)
                .help("순간 전력 출렁임을 줄여 최근 5·15·30분 평균 소비 전력과 예상 사용 시간을 봅니다.")
            }
            HStack(spacing: 4) {
                node("powerplug.fill", "충전기", adapterWatts)
                    .help("어댑터에서 맥으로 실제 유입되는 전력(W)입니다.")
                arrow(active: (adapterWatts ?? 0) > 0.5, "arrow.right")
                node("laptopcomputer", "맥", sysWatts)
                    .help("CPU·GPU·화면 등 맥 시스템 전체가 소비하는 전력(W)입니다.")
                arrow(active: abs(batWatts) > 0.5, batWatts > 0 ? "arrow.right" : "arrow.left")
                node("battery.75percent", batWatts > 0.5 ? "충전" : "배터리", abs(batWatts))
                    .help("배터리로 충전되거나(→) 배터리에서 소모되는(←) 전력(W)입니다.")
            }
            if let mins = avgRemaining {
                let text = mins < 60 ? "\(mins)분" : "\(mins / 60)시간 \(mins % 60)분"
                Note("\(powerWindow.title) 평균 소비 기준 예상 사용 시간: 약 \(text)")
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

    // MARK: - History & Charts

    private var historySection: some View {
        let samples = vm.history.recent(hours: chartRange.rawValue)
        return Card {
            HStack(spacing: 6) {
                Text("기록")
                    .font(.caption.weight(.semibold))
                Picker("지표", selection: chartMetricState.projectedValue) {
                    ForEach(ChartMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .help("최근 7일 잔량·온도·전력 추이 또는 일별 배터리 수명 장기 추이를 전환해 봅니다.")
                Button {
                    vm.exportHistoryCSV()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .help("배터리 기록 CSV 내보내기")
            }

            if chartMetric != .health {
                HStack {
                    Picker("기간", selection: chartRangeState.projectedValue) {
                        ForEach(ChartRange.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.mini)
                    .frame(width: 112)
                    Spacer()
                    telemetryRangeSummary(samples: samples)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                telemetryChart(samples: samples)
            } else {
                healthHistoryChart
            }
        }
    }

    @ViewBuilder
    private func telemetryRangeSummary(samples: [BatterySample]) -> some View {
        switch chartMetric {
        case .percentage:
            if let low = samples.map(\.percentage).min(), let high = samples.map(\.percentage).max() {
                Text("\(low)–\(high)%")
            }
        case .temperature:
            let temps = samples.map(\.temperatureC).filter { $0 > 0 }
            if let low = temps.min(), let high = temps.max() {
                Text("\(vm.formatTemperature(low, decimals: 0))–\(vm.formatTemperature(high, decimals: 0))")
            }
        case .power:
            let powers = samples.map(\.powerW)
            if let low = powers.min(), let high = powers.max() {
                Text(String(format: "%.0fW ~ %+.0fW", low, high))
            }
        case .health:
            EmptyView()
        }
    }

    @ViewBuilder
    private func telemetryChart(samples: [BatterySample]) -> some View {
        if samples.count < 2 {
            Note("앱을 켜 두면 5분마다 기록합니다. 조금 뒤에 그래프가 나타납니다.")
        } else {
            switch chartMetric {
            case .percentage:
                Chart(samples) { sample in
                    AreaMark(x: .value("시각", sample.date), y: .value("잔량", sample.percentage))
                        .foregroundStyle(.green.opacity(0.2))
                    LineMark(x: .value("시각", sample.date), y: .value("잔량", sample.percentage))
                        .foregroundStyle(.green)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(values: [0, 50, 100]) }
                .frame(height: 84)
            case .temperature:
                let useF = vm.settings.extra.usesFahrenheit
                let valid = samples.filter { $0.temperatureC > 0 }
                if valid.count < 2 {
                    Note("유효한 온도 기록이 쌓이면 그래프가 나타납니다.")
                } else {
                    Chart(valid) { sample in
                        let val = useF ? sample.temperatureC * 9.0 / 5.0 + 32.0 : sample.temperatureC
                        AreaMark(x: .value("시각", sample.date), y: .value("온도", val))
                            .foregroundStyle(.orange.opacity(0.2))
                        LineMark(x: .value("시각", sample.date), y: .value("온도", val))
                            .foregroundStyle(.orange)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    .frame(height: 84)
                }
            case .power:
                Chart {
                    RuleMark(y: .value("기준", 0))
                        .foregroundStyle(.secondary.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3]))
                    ForEach(samples) { sample in
                        LineMark(x: .value("시각", sample.date), y: .value("전력", sample.powerW))
                            .foregroundStyle(.blue)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                }
                .frame(height: 84)
            case .health:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private var healthHistoryChart: some View {
        let records = vm.history.healthRecords
        if records.isEmpty {
            Note("일별 배터리 수명·용량·사이클 추이가 하루에 한 번씩 누적 기록됩니다.")
        } else {
            HStack {
                if let first = records.first, let last = records.last {
                    Text("\(records.count)일 기록 · 사이클 \(first.cycleCount)→\(last.cycleCount)회")
                }
                Spacer()
                if let last = records.last {
                    Text(String(format: "현재 %.1f%% (%d mAh)", last.healthPercent, last.maxCapacityMAh))
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)

            if records.count < 2 {
                Note("2일 이상 기록이 쌓이면 수명 추이 그래프가 표시됩니다.")
            } else {
                let minH = max(50.0, (records.map(\.healthPercent).min() ?? 80.0) - 5.0)
                Chart(records) { rec in
                    // From the bottom of the scale: an area from 0 would be drawn over the cards below.
                    AreaMark(
                        x: .value("날짜", rec.date),
                        yStart: .value("바닥", minH), yEnd: .value("수명", rec.healthPercent)
                    )
                        .foregroundStyle(.green.opacity(0.2))
                    LineMark(x: .value("날짜", rec.date), y: .value("수명", rec.healthPercent))
                        .foregroundStyle(.green)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartYScale(domain: minH...100.0)
                .frame(height: 84)
            }
        }
    }

    // MARK: - Energy

    private var energySection: some View {
        let threshold = vm.settings.extra.energyThreshold
        let includeBg = vm.settings.extra.energyIncludesBackground
        return Card {
            HStack(spacing: 6) {
                Text("전력을 많이 쓰는 앱")
                    .font(.caption.weight(.semibold))
                Spacer()
                Picker("민감도", selection: Binding(
                    get: { vm.settings.extra.energyThreshold },
                    set: {
                        vm.settings.extra.energyThreshold = $0
                        vm.persistAndSyncSettings()
                        energy.refreshNow(threshold: $0, includeBackground: vm.settings.extra.energyIncludesBackground)
                    }
                )) {
                    ForEach(EnergyThreshold.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 112)
                .help("에너지 영향 표시 기준입니다. 낮음(5+)은 더 많은 앱을, 높음(30+)은 전력 소모가 큰 앱만 보여줍니다.")
                Button {
                    energy.refreshNow(threshold: threshold, includeBackground: includeBg)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .disabled(energy.isRefreshing)
                .help("지금 다시 측정")
            }

            Toggle("백그라운드 프로세스 포함", isOn: Binding(
                get: { vm.settings.extra.energyIncludesBackground },
                set: {
                    vm.settings.extra.energyIncludesBackground = $0
                    vm.persistAndSyncSettings()
                    energy.refreshNow(threshold: vm.settings.extra.energyThreshold, includeBackground: $0)
                }
            ))
            .font(.caption2)
            .controlSize(.mini)
            .help("일반 앱(.app) 외에 시스템 데몬이나 CLI 도구 같은 백그라운드 프로세스도 목록에 포함합니다.")

            if let rows = energy.rows, !rows.isEmpty {
                ForEach(rows) { row in
                    HStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: row.use.path))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(row.use.name)
                            .lineLimit(1)
                        Spacer()
                        Text(String(format: "%.0f", row.use.impact))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        if let app = row.app {
                            Button("종료") { app.terminate() }
                                .controlSize(.mini)
                        }
                    }
                    .font(.caption)
                }
                Note("숫자는 활성 상태 보기의 '에너지 영향'과 같은 종류의 상대 값입니다.")
            } else {
                Note(energy.rows == nil ? "측정하는 중입니다." : "기준(\(threshold.title))을 넘는 앱이 없습니다.")
            }
        }
        .task {
            await energy.watch {
                (vm.settings.extra.energyThreshold, vm.settings.extra.energyIncludesBackground)
            }
        }
    }

    // MARK: - Details

    private var detailsSection: some View {
        let snapshot = vm.snapshot
        let stats = vm.history.stats
        return Card {
            Text("배터리·충전기 정보")
                .font(.caption.weight(.semibold))
            Group {
                if let hardware = snapshot.hardwarePercentage {
                    row("하드웨어 잔량", String(format: "%.1f%%", hardware))
                        .help("macOS 보정 전 배터리 칩이 직접 보고하는 원시 충전 비율입니다.")
                }
                row(
                    "공식 용량 (수명)",
                    String(format: "%d / %d mAh (%.1f%%)", snapshot.maxCapacityMAh, snapshot.designCapacityMAh, snapshot.healthPercent)
                )
                .help("macOS 기준 최대 충전 용량 / 공장 설계 용량입니다.")
                if let rawMax = snapshot.rawMaxCapacityMAh, let rawHealth = snapshot.rawHealthPercent,
                   rawMax != snapshot.maxCapacityMAh {
                    row("실측 원시 용량", String(format: "%d mAh (%.1f%%)", rawMax, rawHealth))
                        .help("배터리 게이지의 비보정 최대 용량입니다. 공식 용량과 차이가 크면 보정을 권장합니다.")
                }
                row("전압 · 전류", String(format: "%.2fV · %+.2fA", snapshot.voltageV, snapshot.amperageA))
                    .help("현재 배터리 팩 전압(V)과 충전(+)/방전(-) 전류(A)입니다.")
                if let rated = snapshot.designCycleCount {
                    row("사이클 수명", "\(snapshot.cycleCount) / \(rated)회")
                        .help("누적 사이클 횟수 / Apple 기준 설계 수명(\(rated)회)입니다.")
                }
                if let peak = snapshot.lifetimeMaxTempC {
                    let recRange = stats.minTemperatureC.flatMap { low in
                        stats.maxTemperatureC.map { high in
                            " (앱 기록 \(vm.formatTemperature(low, decimals: 0))–\(vm.formatTemperature(high, decimals: 0)))"
                        }
                    } ?? ""
                    row("배터리 최고 온도", "\(vm.formatTemperature(peak, decimals: 0))\(recRange)")
                        .help("배터리 칩이 출고 이후 기록한 역대 최고 온도입니다.")
                } else if let low = stats.minTemperatureC, let high = stats.maxTemperatureC {
                    row("기록 온도 범위", "\(vm.formatTemperature(low, decimals: 0)) – \(vm.formatTemperature(high, decimals: 0))")
                }
                if let minV = snapshot.lifetimeMinVoltageV, let maxV = snapshot.lifetimeMaxVoltageV {
                    row("팩 전압 범위", String(format: "%.2fV – %.2fV", minV, maxV))
                        .help("배터리 출고 이후 관측된 최저–최고 전압 범위입니다.")
                }
                row("마지막 완전 충전", vm.history.lastFullCharge.map {
                    $0.formatted(date: .abbreviated, time: .shortened)
                } ?? "기록 없음")
                if let date = vm.settings.lastCalibrationDate, vm.helperConnected {
                    row("마지막 보정", date.formatted(date: .abbreviated, time: .omitted))
                    if let next = vm.nextCalibrationDate {
                        row("다음 권장 보정", next.formatted(date: .abbreviated, time: .omitted))
                    }
                }
                if let adapter = snapshot.adapter {
                    let name = adapter.name.isEmpty ? "\(snapshot.adapterWatts)W" : adapter.name
                    row("충전기", adapter.manufacturer.map { "\(name) (\($0))" } ?? name)
                    row("공급", String(format: "%dW (%.0fV %.1fA)", snapshot.adapterWatts, adapter.volts, adapter.amps))
                    if let firmware = adapter.firmware {
                        row("충전기 펌웨어", adapter.hwVersion.map { "\(firmware) (HW \($0))" } ?? firmware)
                    }
                }
            }
            .foregroundStyle(.secondary)
        }
    }
}
