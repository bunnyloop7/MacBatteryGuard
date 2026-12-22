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
        return Card {
            HStack {
                Text("수동 세부 설정")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("오토 최적값 복원") { vm.resetManualToOptimal() }
                    .font(.caption2)
                    .buttonStyle(.link)
            }

            // Quick longevity presets
            HStack(spacing: 4) {
                presetButton("보관 60%", upper: 60, lower: 50)
                presetButton("추천 80%", upper: 80, lower: 70)
                presetButton("균형 90%", upper: 90, lower: 80)
                presetButton("100%", upper: 100, lower: 95)
            }
            .disabled(isCalibrating)

            row("충전 상한", "\(settings.manualUpperLimit)%")
            Slider(
                value: Binding(get: { Double(settings.manualUpperLimit) }, set: { vm.setLimit(Int($0)) }),
                in: 50...100, step: 1
            )
            .disabled(isCalibrating)
            if isCalibrating {
                Note("보정이 진행되는 동안에는 충전 상한을 바꿀 수 없습니다.")
            } else if !vm.acceptsLowLimits, settings.manualUpperLimit < 80 {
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
                row("충전 멈춤 온도", vm.formatTemperature(settings.manualThermalPauseC, decimals: 0))
                Slider(
                    value: Binding(
                        get: { settings.manualThermalPauseC },
                        set: {
                            vm.settings.manualThermalPauseC = $0
                            vm.settings.manualThermalResumeC = min(vm.settings.manualThermalResumeC, max(25, $0 - 1))
                            vm.persistAndSyncSettings()
                        }
                    ),
                    in: 32...45, step: 1
                )
                row("충전 재개 온도", vm.formatTemperature(settings.effectivePolicy.thermalResumeC, decimals: 0))
                Slider(
                    value: Binding(
                        get: { settings.effectivePolicy.thermalResumeC },
                        set: {
                            vm.settings.manualThermalResumeC = $0
                            vm.persistAndSyncSettings()
                        }
                    ),
                    in: 25...max(26, settings.manualThermalPauseC - 1), step: 1
                )
            }
        }
        .font(.caption)
    }

    private func presetButton(_ title: String, upper: Int, lower: Int) -> some View {
        let selected = vm.settings.manualUpperLimit == upper
        return Button(title) {
            vm.applyQuickProfile(upper: upper, sailingLower: lower)
        }
        .buttonStyle(.bordered)
        .tint(selected ? .green : .secondary)
        .controlSize(.mini)
        .frame(maxWidth: .infinity)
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
            }
            HStack(spacing: 4) {
                node("powerplug.fill", "충전기", adapterWatts)
                arrow(active: (adapterWatts ?? 0) > 0.5, "arrow.right")
                node("laptopcomputer", "맥", sysWatts)
                arrow(active: abs(batWatts) > 0.5, batWatts > 0 ? "arrow.right" : "arrow.left")
                node("battery.75percent", batWatts > 0.5 ? "충전" : "배터리", abs(batWatts))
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
                }
                row(
                    "공식 용량 (수명)",
                    String(format: "%d / %d mAh (%.1f%%)", snapshot.maxCapacityMAh, snapshot.designCapacityMAh, snapshot.healthPercent)
                )
                if let rawMax = snapshot.rawMaxCapacityMAh, let rawHealth = snapshot.rawHealthPercent,
                   rawMax != snapshot.maxCapacityMAh {
                    row("실측 원시 용량", String(format: "%d mAh (%.1f%%)", rawMax, rawHealth))
                }
                row("전압 · 전류", String(format: "%.2fV · %+.2fA", snapshot.voltageV, snapshot.amperageA))
                if let rated = snapshot.designCycleCount {
                    row("사이클 수명", "\(snapshot.cycleCount) / \(rated)회")
                }
                if let peak = snapshot.lifetimeMaxTempC {
                    let recRange = stats.minTemperatureC.flatMap { low in
                        stats.maxTemperatureC.map { high in
                            " (앱 기록 \(vm.formatTemperature(low, decimals: 0))–\(vm.formatTemperature(high, decimals: 0)))"
                        }
                    } ?? ""
                    row("배터리 최고 온도", "\(vm.formatTemperature(peak, decimals: 0))\(recRange)")
                } else if let low = stats.minTemperatureC, let high = stats.maxTemperatureC {
                    row("기록 온도 범위", "\(vm.formatTemperature(low, decimals: 0)) – \(vm.formatTemperature(high, decimals: 0))")
                }
                if let minV = snapshot.lifetimeMinVoltageV, let maxV = snapshot.lifetimeMaxVoltageV {
                    row("팩 전압 범위", String(format: "%.2fV – %.2fV", minV, maxV))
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
