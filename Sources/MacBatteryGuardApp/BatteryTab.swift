import AppKit
import Charts
import MacBatteryGuardCore
import SwiftUI

private enum PowerWindow: Int, CaseIterable {
    case instant = 0
    case m5 = 5
    case m15 = 15
    case m30 = 30

    func title(_ l: L10n) -> String {
        switch self {
        case .instant: return l.pwInstant
        case .m5: return l.pw5m
        case .m15: return l.pw15m
        case .m30: return l.pw30m
        }
    }
}

private enum ChartMetric: CaseIterable, Hashable {
    case percentage
    case temperature
    case power
    case health

    func title(_ l: L10n) -> String {
        switch self {
        case .percentage: return l.metricCharge
        case .temperature: return l.metricTemp
        case .power: return l.metricPower
        case .health: return l.metricHealth
        }
    }
}

private enum ChartRange: Double, CaseIterable {
    case day = 24
    case week = 168

    func title(_ l: L10n) -> String { self == .day ? l.range24h : l.range7d }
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
    private let draftColdPauseCState = State(initialValue: Double?.none)
    private let draftColdResumeCState = State(initialValue: Double?.none)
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
        let l = vm.l
        if vm.usesNativeLimit {
            nativeLimitSection
        } else if !vm.hasNoChargeControl {
            VStack(alignment: .leading, spacing: 12) {
                Picker(l.modeLabel, selection: vm.binding(\.mode)) {
                    Text(l.modeAutoOptimal).tag(BatteryControlMode.autoOptimal)
                    Text(l.modeManual).tag(BatteryControlMode.manual)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help(l.helpModePicker)
                quickActions
                if let stage = vm.decision?.calibrationStage, stage != .idle {
                    calibrationProgressCard(stage: stage)
                }
                if vm.settings.mode == .manual { manualSection } else { autoSection }
            }
            .disabled(!vm.helperConnected)
        }

        let hidden = vm.settings.extra.hiddenSections
        if !hidden.contains(.powerFlow) { powerFlowSection }
        if !hidden.contains(.history) { historySection }
        if !hidden.contains(.energyApps) { energySection }
        if !hidden.contains(.details) { detailsSection }
    }

    // MARK: - macOS Charge Limit

    private var nativeLimitSection: some View {
        let l = vm.l
        let topUpActive = vm.settings.topUp != nil
        let locked = vm.isApplyingLimit || !vm.conflicts.isEmpty || vm.nativeLimit == nil
        return Card(tint: .green) {
            Text(l.chargeLimit)
                .font(.caption.weight(.semibold))
            Picker(l.chargeLimit, selection: Binding(
                get: { vm.nativeLimit?.effectiveLimit ?? 0 },
                set: { vm.setLimit($0) }
            )) {
                ForEach(vm.limitOptions, id: \.self) { Text("\($0)%").tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(locked)

            topUpControls
                .disabled(locked || (!topUpActive && vm.nativeLimit?.effectiveLimit == 100))

            Note(vm.settings.topUp.map {
                $0.targetPercent < 100
                    ? l.nativeTopUpTargetNote($0.targetPercent, $0.restoreLimit)
                    : l.nativeTopUpNote($0.restoreLimit)
            } ?? l.nativeLimitNote)
        }
    }

    // MARK: - Quick Actions

    private var topUpControls: some View {
        let l = vm.l
        let upperLimit = vm.settings.effectivePolicy.upperLimit
        let targetOptions: [Int] = {
            if vm.usesNativeLimit {
                return [80, 90, 100].filter { $0 > (vm.nativeLimit?.effectiveLimit ?? 80) && vm.limitOptions.contains($0) }
            }
            var opts = [80, 90, 100]
            if vm.decision?.phase == .sailingResting
                && AutomationAction.topUpTargetRange.contains(upperLimit)
                && upperLimit < 100
                && vm.snapshot.percentage < upperLimit
                && !opts.contains(upperLimit) {
                opts.insert(upperLimit, at: 0)
            }
            return opts.sorted()
        }()
        return HStack(spacing: 4) {
            Button {
                vm.toggleTopUp()
            } label: {
                let activeLabel: String = {
                    if let target = vm.activeTopUpTarget, target < 100 {
                        return "\(l.stopTopUp) (\(target)%)"
                    }
                    return l.stopTopUp
                }()
                Label(
                    vm.isTopUpActive ? activeLabel : l.startTopUp,
                    systemImage: vm.isTopUpActive ? "stop.circle" : "battery.100percent.bolt"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(vm.isTopUpActive ? .orange : .primary)
            .controlSize(.small)
            .help(l.helpTopUp)

            if !vm.isTopUpActive && !targetOptions.isEmpty {
                Menu {
                    ForEach(targetOptions, id: \.self) { pct in
                        Button(l.topUpToTarget(pct)) { vm.startTopUp(target: pct) }
                    }
                } label: {
                    Image(systemName: "slider.horizontal.below.rectangle")
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()
                .help(l.helpTopUpMenu)
            }
        }
    }

    private var quickActions: some View {
        let l = vm.l
        let phase = vm.decision?.phase
        let isHeld = phase == .paused || phase == .discharging
        let isCalibrating = vm.decision.map { $0.calibrationStage != .idle } ?? false
        let limit = vm.settings.effectivePolicy.upperLimit
        let levels = stride(from: 90, through: vm.capabilities?.holdFloor ?? 20, by: -10)
            .filter { $0 < vm.snapshot.percentage }
        let canDrainToLimit = vm.snapshot.percentage > limit && limit >= 20
        let canChargeToLimitNow = phase == .sailingResting
            && AutomationAction.topUpTargetRange.contains(limit)
            && vm.snapshot.percentage < limit
            && !isCalibrating
        return VStack(spacing: 6) {
            if canChargeToLimitNow {
                Button {
                    vm.chargeToCurrentLimitNow()
                } label: {
                    Label(l.chargeToLimitNow(limit), systemImage: "bolt.batteryblock.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)
                .help(l.helpChargeToLimitNow(limit))
            }
            topUpControls
            HStack(spacing: 6) {
                Button {
                    if isHeld { vm.resumeCharging() } else { vm.pauseCharging() }
                } label: {
                    Label(isHeld ? l.resumeCharging : l.pauseCharging, systemImage: isHeld ? "play.circle" : "pause.circle")
                        .frame(maxWidth: .infinity)
                }
                .tint(isHeld ? .orange : .primary)
                .help(isHeld ? l.helpResume : l.helpPause)
                Menu {
                    if canDrainToLimit {
                        Button(l.toCurrentLimit(limit)) { vm.discharge(to: limit) }
                        Divider()
                    }
                    ForEach(levels, id: \.self) { level in
                        Button(l.toLevel(level)) { vm.discharge(to: level) }
                    }
                } label: {
                    Label(l.discharge, systemImage: "battery.25percent")
                        .frame(maxWidth: .infinity)
                }
                .disabled(vm.capabilities?.canDischarge != true || (levels.isEmpty && !canDrainToLimit))
                .help(l.helpDischarge)
                Button {
                    vm.toggleCalibration()
                } label: {
                    Label(isCalibrating ? l.stopCalibrate : l.calibrate, systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .tint(isCalibrating ? .purple : .primary)
                .disabled(vm.capabilities?.canDischarge != true)
                .help(l.helpCalibrate)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .disabled(!vm.helperConnected)
    }

    private func calibrationProgressCard(stage: CalibrationStage) -> some View {
        let l = vm.l
        let stepIndex: Int
        switch stage {
        case .chargingTo100: stepIndex = 1
        case .dischargingTo15: stepIndex = 2
        case .rechargingTo100: stepIndex = 3
        case .dischargingToTarget: stepIndex = 4
        case .idle: stepIndex = 0
        }
        let stepTitle = l.calStep(stage, upper: vm.settings.effectivePolicy.upperLimit)
        return Card(tint: vm.isCalibrationPaused ? .yellow : .purple) {
            HStack {
                Label(
                    vm.isCalibrationPaused ? l.phaseCalibratingPaused : l.calInProgress,
                    systemImage: vm.isCalibrationPaused ? "pause.circle" : "arrow.triangle.2.circlepath"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(vm.isCalibrationPaused ? .orange : .purple)
                Spacer()
                if let elapsed = vm.calibrationElapsedText {
                    Text(l.elapsed(elapsed))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 4) {
                ForEach(1...4, id: \.self) { index in
                    Capsule()
                        .fill(index <= stepIndex ? (vm.isCalibrationPaused ? Color.orange : Color.purple) : Color.secondary.opacity(0.25))
                        .frame(height: 5)
                }
            }
            HStack(spacing: 6) {
                Text(stepTitle)
                    .font(.caption)
                Spacer()
                Button(vm.isCalibrationPaused ? l.resumeShort : l.pauseShort) {
                    vm.toggleCalibrationPause()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help(l.helpCalPauseResume)
                Button(l.stopShort) { vm.toggleCalibration() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
            Note(vm.isCalibrationPaused ? l.calPausedNote : l.calRunningNote)
        }
    }

    // MARK: - Auto and Manual

    private var autoSection: some View {
        let l = vm.l
        return Card(tint: .green) {
            Text(l.autoActiveTitle)
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 4) {
                bullet("dial.medium", l.autoBulletSailing)
                bullet(
                    "thermometer.sun",
                    l.autoBulletThermal(
                        vm.formatTemperature(36, decimals: 0),
                        vm.formatTemperature(33, decimals: 0)
                    )
                )
                bullet("calendar.badge.clock", l.autoBulletCal)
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
        let l = vm.l
        let settings = vm.settings
        let isCalibrating = vm.decision.map { $0.calibrationStage != .idle } ?? false
        let shownUpper = Int((draftUpperState.wrappedValue ?? Double(settings.manualUpperLimit)).rounded())
        let shownSailing = Int((draftSailingState.wrappedValue ?? Double(settings.effectivePolicy.sailingLower)).rounded())
        let shownPauseC = draftPauseCState.wrappedValue ?? settings.manualThermalPauseC
        let shownResumeC = draftResumeCState.wrappedValue ?? settings.effectivePolicy.thermalResumeC
        return Card {
            HStack {
                Text(l.manualTitle)
                    .font(.caption.weight(.semibold))
                Spacer()
                Button(l.resetOptimal) { vm.resetManualToOptimal() }
                    .font(.caption2)
                    .buttonStyle(.link)
                    .help(l.helpResetOptimal)
            }

            HStack(spacing: 4) {
                presetButton(l.quickDesk60, upper: 60, lower: 50, tip: l.helpQuick60)
                presetButton(l.quickRec80, upper: 80, lower: 70, tip: l.helpQuick80)
                presetButton(l.quickBal90, upper: 90, lower: 80, tip: l.helpQuick90)
                presetButton("100%", upper: 100, lower: 95, tip: l.helpQuick100)
            }
            .disabled(isCalibrating)

            HStack {
                Text(l.upperLimitLabel)
                    .help(l.helpUpperLimit)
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
            .help(l.helpSliderCommit)
            if isCalibrating {
                Note(l.calLocksSlider)
            } else if !vm.acceptsLowLimits, settings.manualUpperLimit < 80 {
                Note(l.lowLimitRefused)
            }

            Toggle(l.sailingToggle, isOn: vm.binding(\.manualSailingEnabled))
                .help(l.helpSailing)
            if settings.manualSailingEnabled {
                row(l.sailingLower, "\(shownSailing)%")
                    .help(l.helpSailingLower)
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

            Toggle(l.thermalToggle, isOn: vm.binding(\.manualThermalGuardEnabled))
                .help(l.helpThermal)
            if settings.manualThermalGuardEnabled {
                row(l.thermalPause, vm.formatTemperature(shownPauseC, decimals: 0))
                    .help(l.helpThermalPause)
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
                row(l.thermalResume, vm.formatTemperature(shownResumeC, decimals: 0))
                    .help(l.helpThermalResume)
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

            Toggle(l.coldGuardToggle, isOn: vm.binding(\.extra.coldGuardEnabled))
                .help(l.helpColdGuard)
            if settings.extra.coldGuardEnabled {
                let shownColdPause = draftColdPauseCState.wrappedValue ?? settings.extra.coldPauseC
                let shownColdResume = draftColdResumeCState.wrappedValue ?? settings.extra.coldResumeC
                row(l.coldPauseLabel, vm.formatTemperature(shownColdPause, decimals: 0))
                    .help(l.helpColdPause)
                Slider(
                    value: Binding(
                        get: { draftColdPauseCState.wrappedValue ?? settings.extra.coldPauseC },
                        set: { value in
                            if isDraggingSliderState.wrappedValue {
                                draftColdPauseCState.wrappedValue = value
                            } else {
                                draftColdPauseCState.wrappedValue = nil
                                vm.settings.extra.coldPauseC = value
                                vm.settings.extra.coldResumeC = max(vm.settings.extra.coldResumeC, min(18, value + 1))
                                vm.persistAndSyncSettings()
                            }
                        }
                    ),
                    in: 0...12, step: 1,
                    onEditingChanged: { editing in
                        isDraggingSliderState.wrappedValue = editing
                        if !editing, let picked = draftColdPauseCState.wrappedValue {
                            draftColdPauseCState.wrappedValue = nil
                            vm.settings.extra.coldPauseC = picked
                            vm.settings.extra.coldResumeC = max(vm.settings.extra.coldResumeC, min(18, picked + 1))
                            vm.persistAndSyncSettings()
                        }
                    }
                )
                row(l.coldResumeLabel, vm.formatTemperature(shownColdResume, decimals: 0))
                    .help(l.helpColdResume)
                Slider(
                    value: Binding(
                        get: { draftColdResumeCState.wrappedValue ?? settings.extra.coldResumeC },
                        set: { value in
                            if isDraggingSliderState.wrappedValue {
                                draftColdResumeCState.wrappedValue = value
                            } else {
                                draftColdResumeCState.wrappedValue = nil
                                vm.settings.extra.coldResumeC = value
                                vm.persistAndSyncSettings()
                            }
                        }
                    ),
                    in: min(17, settings.extra.coldPauseC + 1)...18, step: 1,
                    onEditingChanged: { editing in
                        isDraggingSliderState.wrappedValue = editing
                        if !editing, let picked = draftColdResumeCState.wrappedValue {
                            draftColdResumeCState.wrappedValue = nil
                            vm.settings.extra.coldResumeC = picked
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
        let l = vm.l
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
                Text(l.powerFlowTitle)
                    .font(.caption.weight(.semibold))
                Spacer()
                Picker(l.powerFlowTitle, selection: powerWindowState.projectedValue) {
                    ForEach(PowerWindow.allCases, id: \.self) { Text($0.title(l)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 175)
                .help(l.helpPowerWindow)
            }
            HStack(spacing: 4) {
                node("powerplug.fill", l.nodeCharger, adapterWatts)
                    .help(l.helpNodeCharger)
                arrow(active: (adapterWatts ?? 0) > 0.5, "arrow.right")
                node("laptopcomputer", l.nodeMac, sysWatts)
                    .help(l.helpNodeMac)
                arrow(active: abs(batWatts) > 0.5, batWatts > 0 ? "arrow.right" : "arrow.left")
                node("battery.75percent", batWatts > 0.5 ? l.nodeCharging : l.nodeBattery, abs(batWatts))
                    .help(l.helpNodeBattery)
            }
            if let mins = avgRemaining {
                Note(l.avgRemainingNote(powerWindow.title(l), l.duration(mins)))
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
        let l = vm.l
        let samples = vm.history.recent(hours: chartRange.rawValue)
        return Card {
            HStack(spacing: 6) {
                Text(l.historyTitle)
                    .font(.caption.weight(.semibold))
                Picker(l.historyTitle, selection: chartMetricState.projectedValue) {
                    ForEach(ChartMetric.allCases, id: \.self) { Text($0.title(l)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .help(l.helpChartMetric)
                Button {
                    vm.exportHistoryCSV()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .help(l.helpExportCSV)
            }

            if chartMetric != .health {
                HStack {
                    Picker(l.timeLabel, selection: chartRangeState.projectedValue) {
                        ForEach(ChartRange.allCases, id: \.self) { Text($0.title(l)).tag($0) }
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
        let l = vm.l
        if samples.count < 2 {
            Note(l.historyCollecting)
        } else {
            switch chartMetric {
            case .percentage:
                Chart(samples) { sample in
                    AreaMark(x: .value(l.timeLabel, sample.date), y: .value(l.metricCharge, sample.percentage))
                        .foregroundStyle(.green.opacity(0.2))
                    LineMark(x: .value(l.timeLabel, sample.date), y: .value(l.metricCharge, sample.percentage))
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
                    Note(l.tempCollecting)
                } else {
                    Chart(valid) { sample in
                        let val = useF ? sample.temperatureC * 9.0 / 5.0 + 32.0 : sample.temperatureC
                        AreaMark(x: .value(l.timeLabel, sample.date), y: .value(l.metricTemp, val))
                            .foregroundStyle(.orange.opacity(0.2))
                        LineMark(x: .value(l.timeLabel, sample.date), y: .value(l.metricTemp, val))
                            .foregroundStyle(.orange)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    .frame(height: 84)
                }
            case .power:
                Chart {
                    RuleMark(y: .value(l.axisZero, 0))
                        .foregroundStyle(.secondary.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3]))
                    ForEach(samples) { sample in
                        LineMark(x: .value(l.timeLabel, sample.date), y: .value(l.metricPower, sample.powerW))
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
        let l = vm.l
        let records = vm.history.healthRecords
        if records.isEmpty {
            Note(l.healthEmpty)
        } else {
            HStack {
                if let first = records.first, let last = records.last {
                    Text(l.healthSummaryLeft(records.count, first.cycleCount, last.cycleCount))
                }
                Spacer()
                if let last = records.last {
                    Text(l.healthSummaryRight(last.healthPercent, last.maxCapacityMAh))
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)

            if records.count < 2 {
                Note(l.healthNeeds2Days)
            } else {
                let minH = max(50.0, (records.map(\.healthPercent).min() ?? 80.0) - 5.0)
                Chart(records) { rec in
                    // From the bottom of the scale: an area from 0 would be drawn over the cards below.
                    AreaMark(
                        x: .value(l.axisDate, rec.date),
                        yStart: .value(l.axisBaseline, minH), yEnd: .value(l.metricHealth, rec.healthPercent)
                    )
                        .foregroundStyle(.green.opacity(0.2))
                    LineMark(x: .value(l.axisDate, rec.date), y: .value(l.metricHealth, rec.healthPercent))
                        .foregroundStyle(.green)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartYScale(domain: minH...100.0)
                .frame(height: 84)
            }

            let analysis = vm.healthAnalysis
            VStack(alignment: .leading, spacing: 3) {
                if let loss = analysis.healthLossPer100Cycles {
                    row(l.healthWearPer100Cycles, String(format: "-%.1f%%", loss))
                }
                if let monthly = analysis.healthChangePerMonth {
                    row(l.healthMonthlyTrend, String(format: "%+.2f%%/mo", monthly))
                }
                if let remCycles = analysis.estimatedRemainingCyclesTo80 {
                    row(l.healthEstCyclesTo80, l.cyclesCount(remCycles))
                }
                if let drift = analysis.bmsGaugeDriftPercent {
                    row(l.healthBmsDrift, String(format: "%+.1f%%", drift))
                }
                if analysis.recommendsCalibrationForDrift {
                    Note(l.healthDriftCalibrationHint)
                }
            }
            .foregroundStyle(.secondary)
            .padding(.top, 2)
        }
    }

    // MARK: - Energy

    private var energySection: some View {
        let l = vm.l
        let threshold = vm.settings.extra.energyThreshold
        let includeBg = vm.settings.extra.energyIncludesBackground
        return Card {
            HStack(spacing: 6) {
                Text(l.energyTitle)
                    .font(.caption.weight(.semibold))
                Spacer()
                Picker(l.energyTitle, selection: Binding(
                    get: { vm.settings.extra.energyThreshold },
                    set: {
                        vm.settings.extra.energyThreshold = $0
                        vm.persistAndSyncSettings()
                        energy.refreshNow(threshold: $0, includeBackground: vm.settings.extra.energyIncludesBackground)
                    }
                )) {
                    ForEach(EnergyThreshold.allCases, id: \.self) { Text(l.energyThresholdTitle($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 112)
                .help(l.helpEnergyThreshold)
                Button {
                    energy.refreshNow(threshold: threshold, includeBackground: includeBg)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .disabled(energy.isRefreshing)
                .help(l.helpRefreshEnergy)
            }

            Toggle(l.includeBgProcesses, isOn: Binding(
                get: { vm.settings.extra.energyIncludesBackground },
                set: {
                    vm.settings.extra.energyIncludesBackground = $0
                    vm.persistAndSyncSettings()
                    energy.refreshNow(threshold: vm.settings.extra.energyThreshold, includeBackground: $0)
                }
            ))
            .font(.caption2)
            .controlSize(.mini)
            .help(l.helpIncludeBg)

            if let rows = energy.rows, !rows.isEmpty {
                let ownBundleID = Bundle.main.bundleIdentifier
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
                        if let app = row.app,
                           let bundleID = app.bundleIdentifier,
                           AppThrottleEligibility.isEligible(
                               bundleID: bundleID,
                               bundlePath: app.bundleURL?.path,
                               isRegularApp: app.activationPolicy == .regular,
                               isAgentOrBackgroundOnly: AppThrottleEligibility.isAgentOrBackgroundOnly(
                                   infoDictionary: app.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary }
                               ),
                               ownBundleID: ownBundleID
                           ) {
                            let registered = vm.isAppRegisteredForThrottling(bundleID)
                            Button {
                                vm.toggleAppThrottling(bundleID: bundleID)
                            } label: {
                                Image(systemName: registered ? "tortoise.fill" : "tortoise")
                            }
                            .buttonStyle(.bordered)
                            .tint(registered ? .green : .secondary)
                            .controlSize(.mini)
                            .help(l.helpThrottleAppBtn)
                        }
                        if let app = row.app {
                            Button(l.quit) { vm.terminateEnergyApp(app) }
                                .controlSize(.mini)
                        }
                    }
                    .font(.caption)
                }
                Note(l.energyNote)
            } else {
                Note(energy.rows == nil ? l.energyMeasuring : l.energyNone(l.energyThresholdTitle(threshold)))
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
        let l = vm.l
        let snapshot = vm.snapshot
        let stats = vm.history.stats
        return Card {
            Text(l.detailsTitle)
                .font(.caption.weight(.semibold))
            Group {
                if let hardware = snapshot.hardwarePercentage {
                    row(l.rowHardwarePct, String(format: "%.1f%%", hardware))
                        .help(l.helpHardwarePercent)
                }
                row(
                    l.rowOfficialCap,
                    String(format: "%d / %d mAh (%.1f%%)", snapshot.maxCapacityMAh, snapshot.designCapacityMAh, snapshot.healthPercent)
                )
                .help(l.helpHealth(snapshot.designCapacityMAh, snapshot.maxCapacityMAh))
                if let rawMax = snapshot.rawMaxCapacityMAh, let rawHealth = snapshot.rawHealthPercent,
                   rawMax != snapshot.maxCapacityMAh {
                    row(l.rowRawCap, String(format: "%d mAh (%.1f%%)", rawMax, rawHealth))
                        .help(l.helpRawCap)
                }
                row(l.rowVoltAmp, String(format: "%.2fV · %+.2fA", snapshot.voltageV, snapshot.amperageA))
                    .help(l.helpVoltAmp)
                if let rated = snapshot.designCycleCount {
                    row(l.rowCycleRating, l.cycleSummary(snapshot.cycleCount, rated: rated))
                        .help(l.helpCycles(rated))
                }
                if let peak = snapshot.lifetimeMaxTempC {
                    let recRange = stats.minTemperatureC.flatMap { low in
                        stats.maxTemperatureC.map { high in
                            l.appRecorded(vm.formatTemperature(low, decimals: 0), vm.formatTemperature(high, decimals: 0))
                        }
                    } ?? ""
                    row(l.rowPeakTemp, "\(vm.formatTemperature(peak, decimals: 0))\(recRange)")
                        .help(l.helpPeakTemp)
                } else if let low = stats.minTemperatureC, let high = stats.maxTemperatureC {
                    row(l.rowRecordedTemp, "\(vm.formatTemperature(low, decimals: 0)) – \(vm.formatTemperature(high, decimals: 0))")
                }
                if let minV = snapshot.lifetimeMinVoltageV, let maxV = snapshot.lifetimeMaxVoltageV {
                    row(l.rowPackVoltage, String(format: "%.2fV – %.2fV", minV, maxV))
                        .help(l.helpPackVoltage)
                }
                let analysis = vm.healthAnalysis
                if let fullWh = analysis.fullCapacityWh, let designWh = analysis.designCapacityWh {
                    row(l.rowEnergyCapacity, String(format: "%.1f / %.1f Wh", fullWh, designWh))
                }
                if stats.maxChargePowerW != nil || stats.maxDischargePowerW != nil {
                    let peakIn = stats.maxChargePowerW.map { String(format: "+%.1fW", $0) } ?? "--"
                    let peakOut = stats.maxDischargePowerW.map { String(format: "-%.1fW", $0) } ?? "--"
                    row(l.rowPeakPower, "\(peakIn) / \(peakOut)")
                }
                row(l.rowLastFull, vm.history.lastFullCharge.map { l.formatDateTime($0) } ?? l.noRecord)
                if let date = vm.settings.lastCalibrationDate, vm.helperConnected {
                    row(l.rowLastCal, l.formatDate(date))
                    if let next = vm.nextCalibrationDate {
                        row(l.rowNextCal, l.formatDate(next))
                    }
                }
                if let adapter = snapshot.adapter {
                    let name = adapter.name.isEmpty ? "\(snapshot.adapterWatts)W" : adapter.name
                    row(l.rowCharger, adapter.manufacturer.map { "\(name) (\($0))" } ?? name)
                    row(l.rowSupply, String(format: "%dW (%.0fV %.1fA)", snapshot.adapterWatts, adapter.volts, adapter.amps))
                    if let firmware = adapter.firmware {
                        row(l.rowFirmware, adapter.hwVersion.map { "\(firmware) (HW \($0))" } ?? firmware)
                    }
                }
            }
            .foregroundStyle(.secondary)
        }
    }
}
