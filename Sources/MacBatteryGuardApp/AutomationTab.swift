import AppKit
import MacBatteryGuardCore
import SwiftUI

private enum ActionKind: CaseIterable, Hashable {
    case setLimit
    case autoOptimal
    case topUp
    case normalCharging
    case pauseCharging
    case discharge
    case calibrate
    case powerMode
    case sailing
    case keepAwake
    case allowSleep

    func title(_ l: L10n) -> String {
        switch self {
        case .setLimit: return l.kindSetLimit
        case .autoOptimal: return l.kindAutoOptimal
        case .topUp: return l.kindTopUp
        case .normalCharging: return l.kindNormalCharging
        case .pauseCharging: return l.kindPauseCharging
        case .discharge: return l.kindDischarge
        case .calibrate: return l.kindCalibrate
        case .powerMode: return l.kindPowerMode
        case .sailing: return l.kindSailing
        case .keepAwake: return l.kindKeepAwake
        case .allowSleep: return l.kindAllowSleep
        }
    }

    var needsChargeControl: Bool {
        switch self {
        case .keepAwake, .allowSleep: return false
        default: return true
        }
    }

    var needsHelper: Bool {
        switch self {
        case .pauseCharging, .discharge, .calibrate, .powerMode, .sailing: return true
        default: return false
        }
    }

    func isAvailable(canControlCharging: Bool, helperConnected: Bool) -> Bool {
        if needsHelper { return helperConnected }
        if needsChargeControl { return canControlCharging }
        return true
    }

    init(from action: AutomationAction) {
        switch action {
        case .setLimit: self = .setLimit
        case .autoOptimal: self = .autoOptimal
        case .topUp: self = .topUp
        case .normalCharging: self = .normalCharging
        case .pauseCharging: self = .pauseCharging
        case .discharge: self = .discharge
        case .calibrate: self = .calibrate
        case .lowPower, .highPower, .powerMode: self = .powerMode
        case .sailing: self = .sailing
        case .keepAwake: self = .keepAwake
        case .allowSleep: self = .allowSleep
        }
    }
}

struct AutomationTab: View {
    @ObservedObject var vm: AppViewModel
    private let draftState = State(initialValue: ScheduleRule(action: .topUp, hour: 7, minute: 0))
    private let editingIDState = State(initialValue: UUID?.none)
    private let isEditorOpenState = State(initialValue: false)
    private let copiedLinkState = State(initialValue: String?.none)
    private let linksExpandedState = State(initialValue: false)

    private var draft: ScheduleRule {
        get { draftState.wrappedValue }
        nonmutating set { draftState.wrappedValue = newValue }
    }
    private var editingID: UUID? {
        get { editingIDState.wrappedValue }
        nonmutating set { editingIDState.wrappedValue = newValue }
    }
    private var isEditorOpen: Bool {
        get { isEditorOpenState.wrappedValue }
        nonmutating set { isEditorOpenState.wrappedValue = newValue }
    }
    private var copiedLink: String? {
        get { copiedLinkState.wrappedValue }
        nonmutating set { copiedLinkState.wrappedValue = newValue }
    }

    private static let links: [(path: String, action: AutomationAction)] = [
        ("limit/80", .setLimit(80)),
        ("auto", .autoOptimal),
        ("topup", .topUp),
        ("normal", .normalCharging),
        ("pause", .pauseCharging),
        ("discharge/60", .discharge(60)),
        ("calibrate", .calibrate),
        ("lowpower/on", .lowPower(true)),
        ("highpower/on", .highPower(true)),
        ("powermode/auto", .powerMode(.automatic)),
        ("sailing/on", .sailing(true)),
        ("awake/3", .keepAwake(hours: 3)),
        ("awake", .keepAwake(hours: nil)),
        ("awake/off", .allowSleep)
    ]

    var body: some View {
        scheduleSection
        powerModeSection
        shortcutsSection
    }

    // MARK: - Schedule

    private var scheduleSection: some View {
        let l = vm.l
        return Card {
            HStack {
                Text(l.scheduleTitle)
                    .font(.caption.weight(.semibold))
                Spacer()
                Menu(l.templatesLabel) {
                    if vm.canControlCharging {
                        Button(l.tplCommuteTopUp) {
                            addTemplate(ScheduleRule(action: .topUp, hour: 7, minute: 0, weekdays: Set(2...6)))
                        }
                        Button(l.tplNight80) {
                            addTemplate(ScheduleRule(action: .setLimit(80), hour: 23, minute: 0, weekdays: Set(1...7)))
                        }
                    }
                    if vm.helperConnected {
                        Button(l.tplSundayCal) {
                            addTemplate(ScheduleRule(action: .calibrate, hour: 10, minute: 0, weekdays: [1]))
                        }
                        if vm.powerCapabilities.supportsHighPower {
                            Button(l.tplWorkHighPower) {
                                addTemplate(ScheduleRule(action: .powerMode(.highPower), hour: 9, minute: 0, weekdays: Set(2...6)))
                            }
                        }
                    }
                }
                .disabled(!vm.canControlCharging)
                .controlSize(.small)
                .fixedSize()
                .help(l.helpTemplates)
                Button(isEditorOpen ? l.cancel : l.add) {
                    if isEditorOpen {
                        isEditorOpen = false
                        editingID = nil
                    } else {
                        editingID = nil
                        draft = ScheduleRule(action: vm.canControlCharging ? .topUp : .keepAwake(hours: 3), hour: 7, minute: 0)
                        isEditorOpen = true
                    }
                }
                .controlSize(.small)
            }
            if isEditorOpen { editor }
            let rules = vm.settings.extra.schedule
            if rules.isEmpty && !isEditorOpen {
                Note(l.scheduleEmptyNote)
            }
            ForEach(rules) { rule in ruleRow(rule) }
            if !rules.isEmpty {
                Note(l.scheduleGraceNote)
            }
        }
    }

    private func addTemplate(_ rule: ScheduleRule) {
        vm.settings.extra.schedule.append(rule)
        vm.persistAndSyncSettings()
    }

    private var editor: some View {
        let l = vm.l
        let kind = ActionKind(from: draft.action)
        let isKindAvailable = kind.isAvailable(canControlCharging: vm.canControlCharging, helperConnected: vm.helperConnected)
        let availableKinds = ActionKind.allCases.filter {
            $0 == kind || $0.isAvailable(canControlCharging: vm.canControlCharging, helperConnected: vm.helperConnected)
        }
        let dayNames = l.dayNames
        return VStack(alignment: .leading, spacing: 8) {
            Picker(l.actionLabel, selection: Binding(
                get: { kind },
                set: { newKind in draft.action = defaultAction(for: newKind) }
            )) {
                ForEach(availableKinds, id: \.self) { Text($0.title(l)).tag($0) }
            }

            actionParametersView

            DatePicker(l.timeLabel, selection: Binding(
                get: { Calendar.current.date(bySettingHour: draft.hour, minute: draft.minute, second: 0, of: Date()) ?? Date() },
                set: {
                    let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                    draft.hour = parts.hour ?? 0
                    draft.minute = parts.minute ?? 0
                }
            ), displayedComponents: .hourAndMinute)
            HStack(spacing: 4) {
                ForEach(1...7, id: \.self) { day in
                    let isOn = draft.weekdays.contains(day)
                    Button(dayNames[day - 1]) {
                        if isOn { draft.weekdays.remove(day) } else { draft.weekdays.insert(day) }
                    }
                    .buttonStyle(.bordered)
                    .tint(isOn ? .green : .secondary)
                    .controlSize(.small)
                }
            }
            if !isKindAvailable {
                Note(l.errNeedsHelper)
            }
            HStack {
                Note(draft.weekdays.isEmpty ? l.onceNote : "")
                Spacer()
                Button(editingID == nil ? l.save : l.updateDone) {
                    if let id = editingID,
                       let index = vm.settings.extra.schedule.firstIndex(where: { $0.id == id }) {
                        var updated = draft
                        updated.id = id
                        vm.settings.extra.schedule[index] = updated
                    } else {
                        var rule = draft
                        rule.id = UUID()
                        vm.settings.extra.schedule.append(rule)
                    }
                    vm.persistAndSyncSettings()
                    isEditorOpen = false
                    editingID = nil
                }
                .disabled(!isKindAvailable)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .font(.caption)
        .controlSize(.small)
        .padding(8)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var actionParametersView: some View {
        let l = vm.l
        switch draft.action {
        case .setLimit(let percent):
            let minLimit = vm.helperConnected ? 50 : 80
            let step = vm.helperConnected ? 1.0 : 5.0
            HStack {
                Text(l.limitValue(percent)).monospacedDigit()
                Slider(
                    value: Binding(
                        get: { Double(max(minLimit, percent)) },
                        set: { draft.action = .setLimit(Int($0)) }
                    ),
                    in: Double(minLimit)...100, step: step
                )
            }
        case .discharge(let percent):
            let minTarget = vm.capabilities?.holdFloor ?? 20
            HStack {
                Text(l.targetValue(percent)).monospacedDigit()
                Slider(
                    value: Binding(
                        get: { Double(max(minTarget, percent)) },
                        set: { draft.action = .discharge(Int($0)) }
                    ),
                    in: Double(minTarget)...95, step: 5
                )
            }
        case .keepAwake(let hours):
            Picker(l.durationLabel, selection: Binding(
                get: { hours ?? 0 },
                set: { draft.action = .keepAwake(hours: $0 == 0 ? nil : $0) }
            )) {
                Text(l.indefiniteLabel).tag(0)
                ForEach(Array(AwakeSession.hourRange), id: \.self) { Text(l.hours($0)).tag($0) }
            }
        case .powerMode(let level):
            powerModePicker(selection: level)
        case .lowPower(let on):
            powerModePicker(selection: on ? .lowPower : .automatic)
        case .highPower(let on):
            powerModePicker(selection: on ? .highPower : .automatic)
        case .sailing(let on):
            Toggle(l.sailingOnLabel, isOn: Binding(get: { on }, set: { draft.action = .sailing($0) }))
        default:
            EmptyView()
        }
    }

    private func powerModePicker(selection: PowerModeLevel) -> some View {
        let l = vm.l
        return Picker(l.modeLabel, selection: Binding(
            get: { selection },
            set: { draft.action = .powerMode($0) }
        )) {
            Text(l.powerModeTitle(.automatic)).tag(PowerModeLevel.automatic)
            Text(l.powerModeTitle(.lowPower)).tag(PowerModeLevel.lowPower)
            if vm.powerCapabilities.supportsHighPower {
                Text(l.powerModeTitle(.highPower)).tag(PowerModeLevel.highPower)
            }
        }
    }

    private func defaultAction(for kind: ActionKind) -> AutomationAction {
        switch kind {
        case .setLimit: return .setLimit(80)
        case .autoOptimal: return .autoOptimal
        case .topUp: return .topUp
        case .normalCharging: return .normalCharging
        case .pauseCharging: return .pauseCharging
        case .discharge: return .discharge(60)
        case .calibrate: return .calibrate
        case .powerMode: return .powerMode(.lowPower)
        case .sailing: return .sailing(true)
        case .keepAwake: return .keepAwake(hours: 3)
        case .allowSleep: return .allowSleep
        }
    }

    private func ruleRow(_ rule: ScheduleRule) -> some View {
        let l = vm.l
        let nextText = rule.nextRun(after: Date()).map { next -> String in
            let rel = Calendar.current.isDateInToday(next) ? l.today
                : Calendar.current.isDateInTomorrow(next) ? l.tomorrow
                : l.formatMonthDayWeekday(next)
            return l.nextRun(rel, l.formatTime(next))
        }
        return HStack {
            Toggle(isOn: Binding(
                get: { rule.isOn },
                set: { on in update(rule) { $0.isOn = on } }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(l.actionTitle(rule.action))
                        .font(.caption)
                    Note("\(l.daysSummary(rule.weekdays)) \(String(format: "%02d:%02d", rule.hour, rule.minute))"
                        + (nextText.map { " · \($0)" } ?? ""))
                }
            }
            Spacer()
            Button {
                editingID = rule.id
                draft = rule
                isEditorOpen = true
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .help(l.helpEditRule)
            Button {
                if editingID == rule.id {
                    editingID = nil
                    isEditorOpen = false
                }
                vm.settings.extra.schedule.removeAll { $0.id == rule.id }
                vm.persistAndSyncSettings()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help(l.helpDeleteRule)
        }
    }

    private func update(_ rule: ScheduleRule, _ change: (inout ScheduleRule) -> Void) {
        guard let index = vm.settings.extra.schedule.firstIndex(where: { $0.id == rule.id }) else { return }
        change(&vm.settings.extra.schedule[index])
        vm.persistAndSyncSettings()
    }

    // MARK: - Power Mode

    private var powerModeSection: some View {
        let l = vm.l
        return Card {
            HStack {
                Text(l.powerModeSectionTitle)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(l.currentPowerMode(l.powerModeTitle(vm.activePowerMode)))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                powerModeButton(.lowPower)
                    .help(l.helpPMLow)
                powerModeButton(.automatic)
                    .help(l.helpPMAuto)
                if vm.powerCapabilities.supportsHighPower {
                    powerModeButton(.highPower)
                        .help(l.helpPMHigh)
                }
            }
            .disabled(!vm.helperConnected)

            Picker(l.lowPowerAutoLabel, selection: vm.binding(\.extra.lowPower)) {
                Text(l.ruleUnmanaged).tag(LowPowerRule.unmanaged)
                Text(l.ruleAlways).tag(LowPowerRule.always)
                Text(l.ruleOnBattery).tag(LowPowerRule.onBattery)
                Text(l.ruleOnAdapter).tag(LowPowerRule.onAdapter)
                Text(l.ruleBelowLevel).tag(LowPowerRule.belowLevel)
            }
            .help(l.helpLowPowerAuto)
            if vm.settings.extra.lowPower == .belowLevel {
                Picker(l.lowPowerLevelLabel, selection: vm.binding(\.extra.lowPowerLevel)) {
                    ForEach([10, 20, 30, 40, 50, 60], id: \.self) { Text(l.percentOrLess($0)).tag($0) }
                }
            }
            if vm.powerCapabilities.supportsHighPower {
                Picker(l.highPowerAutoLabel, selection: vm.binding(\.extra.highPower)) {
                    Text(l.ruleUnmanaged).tag(HighPowerRule.unmanaged)
                    Text(l.ruleOnAdapter).tag(HighPowerRule.onAdapter)
                    Text(l.ruleAlways).tag(HighPowerRule.always)
                }
                .help(l.helpHighPowerAuto)
            }
            if !vm.helperConnected { Note(l.powerModeNeedsHelper) }
        }
        .font(.caption)
        .controlSize(.small)
        .disabled(!vm.helperConnected)
    }

    private func powerModeButton(_ level: PowerModeLevel) -> some View {
        let l = vm.l
        let active = vm.activePowerMode == level
        return Button(l.powerModeTitle(level)) {
            vm.setPowerMode(level)
        }
        .buttonStyle(.bordered)
        .tint(active ? (level == .lowPower ? .orange : level == .highPower ? .purple : .green) : .secondary)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Shortcuts

    private var shortcutsSection: some View {
        let l = vm.l
        return Card {
            HStack {
                Text(l.shortcutsTitle)
                    .font(.caption.weight(.semibold))
                Spacer()
                Button(l.openShortcutsApp) { SystemShortcuts.openShortcutsApp() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .font(.caption2)
                    .help(l.helpOpenShortcuts)
            }
            Note(l.shortcutsNote)
            DisclosureGroup(l.urlListTitle(Self.links.count), isExpanded: linksExpandedState.projectedValue) {
                VStack(spacing: 5) {
                    ForEach(Self.links, id: \.path) { item in
                        let link = "macbatteryguard://\(item.path)"
                        HStack(spacing: 6) {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(link, forType: .string)
                                copiedLink = link
                            } label: {
                                HStack {
                                    Text(l.actionTitle(item.action))
                                    Spacer()
                                    Text(copiedLink == link ? l.copied : link)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(l.helpCopyURL)

                            Button {
                                if let url = URL(string: link) { vm.open(url) }
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.caption2)
                            }
                            .buttonStyle(.borderless)
                            .help(l.helpRunURL)
                        }
                        .font(.caption)
                    }
                }
                .padding(.top, 4)
            }
            .font(.caption)
        }
    }
}
