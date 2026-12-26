import AppKit
import MacBatteryGuardCore
import SwiftUI

private enum ActionKind: CaseIterable, Hashable {
    case setLimit
    case autoOptimal
    case topUp
    case topUpTarget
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
        case .topUpTarget: return l.kindTopUpTarget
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
        case .topUpTarget: self = .topUpTarget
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
    private let profileDraftState = State(initialValue: ContextProfileRule(name: "", requiresExternalDisplay: true, upperLimit: 60, sailingLower: 50))
    private let profileEditingIDState = State(initialValue: UUID?.none)
    private let isProfileEditorOpenState = State(initialValue: false)

    private var profileDraft: ContextProfileRule {
        get { profileDraftState.wrappedValue }
        nonmutating set { profileDraftState.wrappedValue = newValue }
    }
    private var profileEditingID: UUID? {
        get { profileEditingIDState.wrappedValue }
        nonmutating set { profileEditingIDState.wrappedValue = newValue }
    }
    private var isProfileEditorOpen: Bool {
        get { isProfileEditorOpenState.wrappedValue }
        nonmutating set { isProfileEditorOpenState.wrappedValue = newValue }
    }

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
        ("topup/90", .topUpTarget(90)),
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
        contextProfilesSection
        scheduleSection
        powerModeSection
        shortcutsSection
    }

    // MARK: - Context Auto Profiles

    private var contextProfilesSection: some View {
        let l = vm.l
        let rules = vm.settings.extra.contextProfiles
        return Card {
            HStack(spacing: 6) {
                Text(l.contextProfilesTitle)
                    .font(.caption.weight(.semibold))
                if let active = vm.activeContextProfile {
                    Text(active.name)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.16), in: Capsule())
                        .foregroundStyle(.green)
                        .lineLimit(1)
                } else if vm.overriddenContextRuleID != nil {
                    Button(l.profileReapply) { vm.reapplyContextProfile() }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .font(.caption2)
                }
                Spacer()
                Menu(l.templatesLabel) {
                    if vm.helperConnected {
                        Button(l.tplDisplay60) {
                            addContextProfileTemplate(ContextProfileRule(
                                name: l.tplDisplay60,
                                requiresExternalDisplay: true,
                                upperLimit: 60,
                                sailingLower: 50
                            ))
                        }
                    }
                    if let net = vm.currentNetwork {
                        let targetLimit = vm.helperConnected ? 60 : 80
                        Button(l.tplCurrentNetwork(targetLimit)) {
                            addContextProfileTemplate(ContextProfileRule(
                                name: l.tplCurrentNetwork(targetLimit),
                                networkFingerprint: net.fingerprint,
                                networkLabel: net.shortTag,
                                upperLimit: targetLimit,
                                sailingLower: vm.helperConnected ? targetLimit - 10 : nil
                            ))
                        }
                    }
                    Button(l.tplNightWindow80) {
                        addContextProfileTemplate(ContextProfileRule(
                            name: l.tplNightWindow80,
                            timeWindow: TimeWindow(startHour: 23, startMinute: 0, endHour: 7, endMinute: 0, weekdays: Set(1...7)),
                            upperLimit: 80,
                            sailingLower: 70
                        ))
                    }
                }
                .disabled(!vm.canControlCharging)
                .controlSize(.small)
                .fixedSize()

                Button(isProfileEditorOpen ? l.cancel : l.add) {
                    if isProfileEditorOpen {
                        isProfileEditorOpen = false
                        profileEditingID = nil
                    } else {
                        profileEditingID = nil
                        let defaultLimit = vm.helperConnected ? 60 : 80
                        profileDraft = ContextProfileRule(
                            name: "",
                            requiresExternalDisplay: true,
                            upperLimit: defaultLimit,
                            sailingLower: defaultLimit - 10
                        )
                        isProfileEditorOpen = true
                    }
                }
                .disabled(!vm.canControlCharging)
                .controlSize(.small)
            }

            if isProfileEditorOpen { contextProfileEditor }

            if rules.isEmpty && !isProfileEditorOpen {
                Note(l.contextProfilesEmpty)
            }

            ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                contextProfileRow(rule, index: index, total: rules.count)
            }
        }
    }

    private func addContextProfileTemplate(_ rule: ContextProfileRule) {
        vm.settings.extra.contextProfiles.append(rule)
        vm.persistAndSyncSettings()
        vm.evaluateContextProfiles()
    }

    private var contextProfileEditor: some View {
        let l = vm.l
        let minLimit = vm.helperConnected ? 50 : 80
        let step = vm.helperConnected ? 1.0 : 5.0
        let displayChoice: Int = {
            switch profileDraft.requiresExternalDisplay {
            case nil: return 0
            case true?: return 1
            case false?: return 2
            }
        }()
        let hasAdapterFilter = profileDraft.minAdapterWatts != nil || profileDraft.maxAdapterWatts != nil
        let hasTimeFilter = profileDraft.timeWindow != nil
        let hasNetworkFilter = profileDraft.networkFingerprint != nil
        let dayNames = l.dayNames
        return VStack(alignment: .leading, spacing: 8) {
            TextField(l.profileNameLabel, text: Binding(
                get: { profileDraft.name },
                set: { profileDraft.name = $0 }
            ))
            .textFieldStyle(.roundedBorder)

            Picker(l.profileDisplayLabel, selection: Binding(
                get: { displayChoice },
                set: { choice in
                    profileDraft.requiresExternalDisplay = choice == 0 ? nil : (choice == 1)
                }
            )) {
                Text(l.profileDisplayAny).tag(0)
                Text(l.profileDisplayConnected).tag(1)
                Text(l.profileDisplayBuiltin).tag(2)
            }
            .pickerStyle(.segmented)

            Toggle(l.profileAdapterFilter, isOn: Binding(
                get: { hasAdapterFilter },
                set: { on in
                    if on {
                        profileDraft.minAdapterWatts = 60
                        profileDraft.maxAdapterWatts = 140
                    } else {
                        profileDraft.minAdapterWatts = nil
                        profileDraft.maxAdapterWatts = nil
                    }
                }
            ))
            if hasAdapterFilter {
                HStack(spacing: 8) {
                    Stepper("\(l.profileMinWatts): \(profileDraft.minAdapterWatts ?? 0)W", value: Binding(
                        get: { profileDraft.minAdapterWatts ?? 0 },
                        set: { profileDraft.minAdapterWatts = $0 }
                    ), in: 0...240, step: 10)
                    Stepper("\(l.profileMaxWatts): \(profileDraft.maxAdapterWatts ?? 140)W", value: Binding(
                        get: { profileDraft.maxAdapterWatts ?? 140 },
                        set: { profileDraft.maxAdapterWatts = $0 }
                    ), in: 10...240, step: 10)
                }
                .font(.caption2.monospacedDigit())
            }

            Toggle(l.profileTimeFilter, isOn: Binding(
                get: { hasTimeFilter },
                set: { on in
                    profileDraft.timeWindow = on
                        ? TimeWindow(startHour: 23, startMinute: 0, endHour: 7, endMinute: 0, weekdays: Set(1...7))
                        : nil
                }
            ))
            if let tw = profileDraft.timeWindow {
                HStack(spacing: 8) {
                    DatePicker(l.profileStartTime, selection: Binding(
                        get: { Calendar.current.date(bySettingHour: tw.startHour, minute: tw.startMinute, second: 0, of: Date()) ?? Date() },
                        set: {
                            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                            profileDraft.timeWindow?.startHour = c.hour ?? 0
                            profileDraft.timeWindow?.startMinute = c.minute ?? 0
                        }
                    ), displayedComponents: .hourAndMinute)
                    DatePicker(l.profileEndTime, selection: Binding(
                        get: { Calendar.current.date(bySettingHour: tw.endHour, minute: tw.endMinute, second: 0, of: Date()) ?? Date() },
                        set: {
                            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                            profileDraft.timeWindow?.endHour = c.hour ?? 0
                            profileDraft.timeWindow?.endMinute = c.minute ?? 0
                        }
                    ), displayedComponents: .hourAndMinute)
                }
                HStack(spacing: 4) {
                    ForEach(1...7, id: \.self) { day in
                        let isOn = tw.weekdays.contains(day)
                        Button(dayNames[day - 1]) {
                            if isOn { profileDraft.timeWindow?.weekdays.remove(day) }
                            else { profileDraft.timeWindow?.weekdays.insert(day) }
                        }
                        .buttonStyle(.bordered)
                        .tint(isOn ? .green : .secondary)
                        .controlSize(.small)
                    }
                }
            }

            Toggle(l.profileNetworkFilter, isOn: Binding(
                get: { hasNetworkFilter },
                set: { on in
                    if on {
                        if let net = vm.currentNetwork {
                            profileDraft.networkFingerprint = net.fingerprint
                            if (profileDraft.networkLabel ?? "").isEmpty {
                                profileDraft.networkLabel = net.shortTag
                            }
                        } else {
                            vm.refreshNetworkFingerprint()
                        }
                    } else {
                        profileDraft.networkFingerprint = nil
                        profileDraft.networkLabel = nil
                    }
                }
            ))
            .help(l.helpProfileNetwork)
            if hasNetworkFilter || vm.currentNetwork != nil {
                if hasNetworkFilter {
                    HStack(spacing: 6) {
                        TextField(l.profileNetworkLabelPlaceholder, text: Binding(
                            get: { profileDraft.networkLabel ?? "" },
                            set: { profileDraft.networkLabel = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        if let net = vm.currentNetwork {
                            Button(l.useCurrentNetwork) {
                                profileDraft.networkFingerprint = net.fingerprint
                                if (profileDraft.networkLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    profileDraft.networkLabel = net.shortTag
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    if let fp = profileDraft.networkFingerprint {
                        Note(l.profileNetworkMatchedHint(String(fp.suffix(6))))
                    }
                } else if let net = vm.currentNetwork {
                    Button(l.bindCurrentNetwork(net.shortTag)) {
                        profileDraft.networkFingerprint = net.fingerprint
                        profileDraft.networkLabel = net.shortTag
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            } else {
                Note(l.profileNetworkUnavailable)
            }

            Divider()

            HStack {
                Text(l.limitValue(profileDraft.upperLimit)).monospacedDigit()
                Slider(
                    value: Binding(
                        get: { Double(max(minLimit, profileDraft.upperLimit)) },
                        set: { val in
                            let u = Int(val.rounded())
                            profileDraft.upperLimit = u
                            if let lo = profileDraft.sailingLower, lo > u - 2 {
                                profileDraft.sailingLower = max(40, u - 5)
                            }
                        }
                    ),
                    in: Double(minLimit)...100, step: step
                )
            }

            if vm.helperConnected {
                Toggle(l.profileSailingToggle, isOn: Binding(
                    get: { profileDraft.sailingLower != nil },
                    set: { on in
                        profileDraft.sailingLower = on ? max(40, profileDraft.upperLimit - 10) : nil
                    }
                ))
                if let lo = profileDraft.sailingLower {
                    HStack {
                        Text("\(l.sailingLower): \(lo)%").monospacedDigit()
                        Slider(
                            value: Binding(
                                get: { Double(lo) },
                                set: { profileDraft.sailingLower = Int($0.rounded()) }
                            ),
                            in: 40...Double(max(45, profileDraft.upperLimit - 2)), step: 1
                        )
                    }
                }
                Picker(l.profilePowerModeLabel, selection: Binding(
                    get: { profileDraft.powerMode?.rawValue ?? -1 },
                    set: { profileDraft.powerMode = $0 < 0 ? nil : PowerModeLevel(rawValue: $0) }
                )) {
                    Text(l.profilePowerModeKeep).tag(-1)
                    Text(l.powerModeTitle(.automatic)).tag(PowerModeLevel.automatic.rawValue)
                    Text(l.powerModeTitle(.lowPower)).tag(PowerModeLevel.lowPower.rawValue)
                    if vm.powerCapabilities.supportsHighPower {
                        Text(l.powerModeTitle(.highPower)).tag(PowerModeLevel.highPower.rawValue)
                    }
                }
            }

            if !profileDraft.hasAnyCondition {
                Note(l.profileNeedCondition)
            }

            HStack {
                Spacer()
                Button(profileEditingID == nil ? l.save : l.updateDone) {
                    var toSave = profileDraft
                    toSave.sanitize()
                    if toSave.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        toSave.name = contextProfileSummary(toSave, l: l)
                    }
                    if let id = profileEditingID,
                       let idx = vm.settings.extra.contextProfiles.firstIndex(where: { $0.id == id }) {
                        toSave.id = id
                        vm.settings.extra.contextProfiles[idx] = toSave
                    } else {
                        toSave.id = UUID()
                        vm.settings.extra.contextProfiles.append(toSave)
                    }
                    vm.persistAndSyncSettings()
                    vm.evaluateContextProfiles()
                    isProfileEditorOpen = false
                    profileEditingID = nil
                }
                .disabled(!profileDraft.hasAnyCondition)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .font(.caption)
        .controlSize(.small)
        .padding(8)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
    }

    private func contextProfileRow(_ rule: ContextProfileRule, index: Int, total: Int) -> some View {
        let l = vm.l
        let isActive = vm.activeContextProfile?.id == rule.id
        let isOverridden = vm.overriddenContextRuleID == rule.id
        return HStack(spacing: 4) {
            Toggle(isOn: Binding(
                get: { rule.isOn },
                set: { on in
                    guard let idx = vm.settings.extra.contextProfiles.firstIndex(where: { $0.id == rule.id }) else { return }
                    vm.settings.extra.contextProfiles[idx].isOn = on
                    vm.persistAndSyncSettings()
                    vm.evaluateContextProfiles()
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(rule.name)
                            .font(.caption)
                            .lineLimit(1)
                        if isActive {
                            Text(l.profileActiveBadge)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.16), in: Capsule())
                                .foregroundStyle(.green)
                        } else if isOverridden {
                            Text(l.profileOverriddenBadge)
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.16), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                    }
                    Note(contextProfileSummary(rule, l: l))
                }
            }
            Spacer(minLength: 2)
            Button {
                guard index > 0 else { return }
                vm.settings.extra.contextProfiles.swapAt(index, index - 1)
                vm.persistAndSyncSettings()
                vm.evaluateContextProfiles()
            } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .disabled(index == 0)
            .help(l.helpMoveRuleUp)
            Button {
                guard index + 1 < total else { return }
                vm.settings.extra.contextProfiles.swapAt(index, index + 1)
                vm.persistAndSyncSettings()
                vm.evaluateContextProfiles()
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .disabled(index + 1 >= total)
            .help(l.helpMoveRuleDown)
            Button {
                profileEditingID = rule.id
                profileDraft = rule
                isProfileEditorOpen = true
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .help(l.helpEditRule)
            Button {
                if profileEditingID == rule.id {
                    profileEditingID = nil
                    isProfileEditorOpen = false
                }
                vm.settings.extra.contextProfiles.removeAll { $0.id == rule.id }
                vm.persistAndSyncSettings()
                vm.evaluateContextProfiles()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help(l.helpDeleteRule)
        }
    }

    private func contextProfileSummary(_ rule: ContextProfileRule, l: L10n) -> String {
        var conds: [String] = []
        if let req = rule.requiresExternalDisplay {
            conds.append(req ? l.profileCondDisplayOn : l.profileCondDisplayOff)
        }
        if let minW = rule.minAdapterWatts, let maxW = rule.maxAdapterWatts {
            conds.append("\(minW)–\(maxW)W")
        } else if let minW = rule.minAdapterWatts {
            conds.append("≥\(minW)W")
        } else if let maxW = rule.maxAdapterWatts {
            conds.append("≤\(maxW)W")
        }
        if let tw = rule.timeWindow {
            conds.append(String(format: "%02d:%02d–%02d:%02d", tw.startHour, tw.startMinute, tw.endHour, tw.endMinute))
        }
        if let fp = rule.networkFingerprint {
            let label = rule.networkLabel?.isEmpty == false ? rule.networkLabel! : "#\(fp.suffix(6))"
            conds.append("Wi-Fi \(label)")
        }
        var targets: [String] = ["\(rule.upperLimit)%"]
        if let lo = rule.sailingLower { targets.append("Sailing \(lo)%") }
        if let pm = rule.powerMode { targets.append(l.powerModeTitle(pm)) }
        return "\(conds.joined(separator: " · ")) → \(targets.joined(separator: ", "))"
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
        case .topUpTarget(let percent):
            let minTarget = vm.helperConnected ? 55 : 80
            let step = vm.helperConnected ? 1.0 : 5.0
            HStack {
                Text(l.targetValue(percent)).monospacedDigit()
                Slider(
                    value: Binding(
                        get: { Double(max(minTarget, percent)) },
                        set: { draft.action = .topUpTarget(Int($0)) }
                    ),
                    in: Double(minTarget)...100, step: step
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
        case .topUpTarget: return .topUpTarget(90)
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
