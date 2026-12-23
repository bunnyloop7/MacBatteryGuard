import AppKit
import MacBatteryGuardCore
import SwiftUI

private enum ActionKind: String, CaseIterable {
    case setLimit = "충전 제한 설정"
    case autoOptimal = "오토 수명 최적화"
    case topUp = "Top Up (100%)"
    case normalCharging = "평소 충전으로 돌아가기"
    case pauseCharging = "충전 일시정지"
    case discharge = "정한 잔량까지 방전"
    case calibrate = "보정 시작"
    case powerMode = "전원 모드 변경"
    case sailing = "Sailing 전환"
    case keepAwake = "절전 방지 시작"
    case allowSleep = "절전 방지 끄기"

    var needsHelper: Bool {
        switch self {
        case .pauseCharging, .discharge, .calibrate, .powerMode, .sailing: return true
        default: return false
        }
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

    private static let dayNames = ["일", "월", "화", "수", "목", "금", "토"]
    private static let links: [(String, String)] = [
        ("충전 제한 80%", "limit/80"), ("오토 최적화", "auto"), ("Top Up (100%)", "topup"),
        ("평소 충전", "normal"), ("충전 일시정지", "pause"), ("60%까지 방전", "discharge/60"),
        ("보정 시작", "calibrate"), ("저전력 모드 켜기", "lowpower/on"), ("고성능 모드 켜기", "highpower/on"),
        ("전원 모드 자동", "powermode/auto"), ("Sailing 켜기", "sailing/on"),
        ("3시간 절전 방지", "awake/3"), ("계속 절전 방지", "awake"), ("절전 방지 끄기", "awake/off")
    ]

    var body: some View {
        scheduleSection
        powerModeSection
        shortcutsSection
    }

    // MARK: - Schedule

    private var scheduleSection: some View {
        Card {
            HStack {
                Text("예약")
                    .font(.caption.weight(.semibold))
                Spacer()
                Menu("템플릿") {
                    Button("출근 전 Top Up (평일 07:00)") {
                        addTemplate(ScheduleRule(action: .topUp, hour: 7, minute: 0, weekdays: Set(2...6)))
                    }
                    Button("야간 80% 수명 보호 (매일 23:00)") {
                        addTemplate(ScheduleRule(action: .setLimit(80), hour: 23, minute: 0, weekdays: Set(1...7)))
                    }
                    if vm.helperConnected {
                        Button("주말 배터리 보정 (일 10:00)") {
                            addTemplate(ScheduleRule(action: .calibrate, hour: 10, minute: 0, weekdays: [1]))
                        }
                        if vm.powerCapabilities.supportsHighPower {
                            Button("작업 시간 고성능 (평일 09:00)") {
                                addTemplate(ScheduleRule(action: .powerMode(.highPower), hour: 9, minute: 0, weekdays: Set(2...6)))
                            }
                        }
                    }
                }
                .controlSize(.small)
                .fixedSize()
                .help("자주 쓰는 출근·야간·보정 예약을 한 번에 추가합니다.")
                Button(isEditorOpen ? "취소" : "추가") {
                    if isEditorOpen {
                        isEditorOpen = false
                        editingID = nil
                    } else {
                        editingID = nil
                        draft = ScheduleRule(action: .topUp, hour: 7, minute: 0)
                        isEditorOpen = true
                    }
                }
                .controlSize(.small)
            }
            if isEditorOpen { editor }
            let rules = vm.settings.extra.schedule
            if rules.isEmpty && !isEditorOpen {
                Note("정한 요일과 시각에 충전 제한, Top Up, 절전 방지, 전원 모드 전환 등을 자동으로 실행합니다.")
            }
            ForEach(rules) { rule in ruleRow(rule) }
            if !rules.isEmpty {
                Note("앱이 켜져 있어야 실행됩니다. 맥이 잠들어 놓친 예약은 30분 안에 깨어나면 실행합니다.")
            }
        }
    }

    private func addTemplate(_ rule: ScheduleRule) {
        vm.settings.extra.schedule.append(rule)
        vm.persistAndSyncSettings()
    }

    private var editor: some View {
        let kind = ActionKind(from: draft.action)
        let availableKinds = ActionKind.allCases.filter { vm.helperConnected || !$0.needsHelper }
        return VStack(alignment: .leading, spacing: 8) {
            Picker("동작", selection: Binding(
                get: { kind },
                set: { newKind in draft.action = defaultAction(for: newKind) }
            )) {
                ForEach(availableKinds, id: \.self) { Text($0.rawValue).tag($0) }
            }

            actionParametersView

            DatePicker("시각", selection: Binding(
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
                    Button(Self.dayNames[day - 1]) {
                        if isOn { draft.weekdays.remove(day) } else { draft.weekdays.insert(day) }
                    }
                    .buttonStyle(.bordered)
                    .tint(isOn ? .green : .secondary)
                    .controlSize(.small)
                }
            }
            HStack {
                Note(draft.weekdays.isEmpty ? "요일을 고르지 않으면 한 번만 실행합니다." : "")
                Spacer()
                Button(editingID == nil ? "저장" : "수정 완료") {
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
        switch draft.action {
        case .setLimit(let percent):
            let minLimit = vm.helperConnected ? 50 : 80
            let step = vm.helperConnected ? 1.0 : 5.0
            HStack {
                Text("상한: \(percent)%").monospacedDigit()
                Slider(
                    value: Binding(
                        get: { Double(max(minLimit, percent)) },
                        set: { draft.action = .setLimit(Int($0)) }
                    ),
                    in: Double(minLimit)...100, step: step
                )
            }
        case .discharge(let percent):
            HStack {
                Text("목표: \(percent)%").monospacedDigit()
                Slider(
                    value: Binding(
                        get: { Double(percent) },
                        set: { draft.action = .discharge(Int($0)) }
                    ),
                    in: 20...95, step: 5
                )
            }
        case .keepAwake(let hours):
            Picker("유지 시간", selection: Binding(
                get: { hours ?? 0 },
                set: { draft.action = .keepAwake(hours: $0 == 0 ? nil : $0) }
            )) {
                Text("계속").tag(0)
                ForEach(Array(AwakeSession.hourRange), id: \.self) { Text("\($0)시간").tag($0) }
            }
        case .powerMode(let level):
            Picker("모드", selection: Binding(
                get: { level },
                set: { draft.action = .powerMode($0) }
            )) {
                Text("자동").tag(PowerModeLevel.automatic)
                Text("저전력").tag(PowerModeLevel.lowPower)
                if vm.powerCapabilities.supportsHighPower {
                    Text("고성능").tag(PowerModeLevel.highPower)
                }
            }
        case .lowPower(let on):
            Picker("모드", selection: Binding(
                get: { on ? PowerModeLevel.lowPower : PowerModeLevel.automatic },
                set: { draft.action = .powerMode($0) }
            )) {
                Text("자동").tag(PowerModeLevel.automatic)
                Text("저전력").tag(PowerModeLevel.lowPower)
                if vm.powerCapabilities.supportsHighPower {
                    Text("고성능").tag(PowerModeLevel.highPower)
                }
            }
        case .highPower(let on):
            Picker("모드", selection: Binding(
                get: { on ? PowerModeLevel.highPower : PowerModeLevel.automatic },
                set: { draft.action = .powerMode($0) }
            )) {
                Text("자동").tag(PowerModeLevel.automatic)
                Text("저전력").tag(PowerModeLevel.lowPower)
                if vm.powerCapabilities.supportsHighPower {
                    Text("고성능").tag(PowerModeLevel.highPower)
                }
            }
        case .sailing(let on):
            Toggle("Sailing 켜기", isOn: Binding(get: { on }, set: { draft.action = .sailing($0) }))
        default:
            EmptyView()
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
        let nextText = rule.nextRun(after: Date()).map { next -> String in
            let rel = Calendar.current.isDateInToday(next) ? "오늘"
                : Calendar.current.isDateInTomorrow(next) ? "내일"
                : next.formatted(.dateTime.month().day().weekday(.abbreviated))
            return "다음: \(rel) \(next.formatted(date: .omitted, time: .shortened))"
        }
        return HStack {
            Toggle(isOn: Binding(
                get: { rule.isOn },
                set: { on in update(rule) { $0.isOn = on } }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(rule.action.title)
                        .font(.caption)
                    Note("\(days(rule.weekdays)) \(String(format: "%02d:%02d", rule.hour, rule.minute))"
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
            .help("예약 수정")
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
            .help("예약 삭제")
        }
    }

    private func update(_ rule: ScheduleRule, _ change: (inout ScheduleRule) -> Void) {
        guard let index = vm.settings.extra.schedule.firstIndex(where: { $0.id == rule.id }) else { return }
        change(&vm.settings.extra.schedule[index])
        vm.persistAndSyncSettings()
    }

    private func days(_ days: Set<Int>) -> String {
        switch days {
        case []: return "한 번"
        case Set(1...7): return "매일"
        case Set(2...6): return "평일"
        case [1, 7]: return "주말"
        default: return days.sorted().map { Self.dayNames[$0 - 1] }.joined(separator: "·")
        }
    }

    // MARK: - Power Mode

    private var powerModeSection: some View {
        Card {
            HStack {
                Text("전원 모드 제어")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("현재: \(vm.activePowerMode.title)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                powerModeButton(.lowPower)
                    .help("CPU·화면 전력을 아껴 배터리 사용 시간을 늘리고 발열을 낮춥니다.")
                powerModeButton(.automatic)
                    .help("macOS가 작업 부하에 맞춰 전력과 성능을 자동 조절합니다.")
                if vm.powerCapabilities.supportsHighPower {
                    powerModeButton(.highPower)
                        .help("팬 속도와 전력을 최대로 풀어 고부하 작업 성능을 극대화합니다(지원 모델).")
                }
            }
            .disabled(!vm.helperConnected)

            Picker("저전력 자동 전환", selection: vm.binding(\.extra.lowPower)) {
                Text("관리 안 함").tag(LowPowerRule.unmanaged)
                Text("항상").tag(LowPowerRule.always)
                Text("배터리 사용 중").tag(LowPowerRule.onBattery)
                Text("충전기 연결 중").tag(LowPowerRule.onAdapter)
                Text("배터리가 낮을 때").tag(LowPowerRule.belowLevel)
            }
            .help("설정한 조건이 될 때 macOS 저전력 모드를 자동으로 켜거나 끕니다.")
            if vm.settings.extra.lowPower == .belowLevel {
                Picker("저전력 기준 잔량", selection: vm.binding(\.extra.lowPowerLevel)) {
                    ForEach([10, 20, 30, 40, 50, 60], id: \.self) { Text("\($0)% 이하").tag($0) }
                }
            }
            if vm.powerCapabilities.supportsHighPower {
                Picker("고성능 자동 전환", selection: vm.binding(\.extra.highPower)) {
                    Text("관리 안 함").tag(HighPowerRule.unmanaged)
                    Text("충전기 연결 중").tag(HighPowerRule.onAdapter)
                    Text("항상").tag(HighPowerRule.always)
                }
                .help("충전기 연결 시 또는 항상 macOS 고성능 모드로 자동 전환합니다.")
            }
            if !vm.helperConnected { Note("확장 제어(Helper)를 설치하면 전원 모드를 직접 바꾸거나 자동 전환할 수 있습니다.") }
        }
        .font(.caption)
        .controlSize(.small)
        .disabled(!vm.helperConnected)
    }

    private func powerModeButton(_ level: PowerModeLevel) -> some View {
        let active = vm.activePowerMode == level
        return Button(level.title) {
            vm.setPowerMode(level)
        }
        .buttonStyle(.bordered)
        .tint(active ? (level == .lowPower ? .orange : level == .highPower ? .purple : .green) : .secondary)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Shortcuts

    private var shortcutsSection: some View {
        Card {
            HStack {
                Text("단축어 연결 (URL)")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("단축어 앱 열기") { SystemShortcuts.openShortcutsApp() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .font(.caption2)
                    .help("Apple 단축어 앱을 열어 시간·장소·Wi-Fi 자동화에 URL 열기 동작을 추가합니다.")
            }
            Note("단축어 앱의 'URL 열기' 동작에 주소를 넣으면 장소·Wi-Fi·집중모드 자동화와 연동됩니다.")
            DisclosureGroup("URL 주소 목록 (\(Self.links.count)개)", isExpanded: linksExpandedState.projectedValue) {
                VStack(spacing: 5) {
                    ForEach(Self.links, id: \.1) { name, path in
                        let link = "macbatteryguard://\(path)"
                        HStack(spacing: 6) {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(link, forType: .string)
                                copiedLink = link
                            } label: {
                                HStack {
                                    Text(name)
                                    Spacer()
                                    Text(copiedLink == link ? "복사됨" : link)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("클릭하면 단축어용 URL 주소를 복사합니다.")

                            Button {
                                if let url = URL(string: link) { vm.open(url) }
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.caption2)
                            }
                            .buttonStyle(.borderless)
                            .help("이 동작을 지금 바로 실행합니다.")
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
