import AppKit
import MacBatteryGuardCore
import SwiftUI

struct AutomationTab: View {
    @ObservedObject var vm: AppViewModel
    private let draftState = State(initialValue: ScheduleRule(action: .topUp, hour: 7, minute: 0))
    private let isAddingState = State(initialValue: false)
    private let copiedLinkState = State(initialValue: String?.none)

    private var draft: ScheduleRule {
        get { draftState.wrappedValue }
        nonmutating set { draftState.wrappedValue = newValue }
    }
    private var isAdding: Bool {
        get { isAddingState.wrappedValue }
        nonmutating set { isAddingState.wrappedValue = newValue }
    }
    private var copiedLink: String? {
        get { copiedLinkState.wrappedValue }
        nonmutating set { copiedLinkState.wrappedValue = newValue }
    }

    private static let dayNames = ["일", "월", "화", "수", "목", "금", "토"]
    private static let actions: [AutomationAction] = [
        .setLimit(80), .setLimit(85), .setLimit(90), .setLimit(100), .topUp, .normalCharging,
        .keepAwake(hours: 3), .keepAwake(hours: 8), .allowSleep,
        .setLimit(60), .setLimit(70), .pauseCharging, .discharge(80), .discharge(60), .discharge(40), .calibrate,
        .lowPower(true), .lowPower(false)
    ]
    private static let links: [(String, String)] = [
        ("충전 제한 85%", "limit/85"), ("Top Up", "topup"), ("평소 충전", "normal"),
        ("3시간 절전 방지", "awake/3"), ("계속 절전 방지", "awake"), ("절전 방지 끄기", "awake/off"),
        ("충전 일시정지", "pause"), ("60%까지 방전", "discharge/60"), ("보정", "calibrate"),
        ("저전력 모드 켜기", "lowpower/on")
    ]

    var body: some View {
        scheduleSection
        lowPowerSection
        shortcutsSection
    }

    // MARK: - Schedule

    private var scheduleSection: some View {
        Card {
            HStack {
                Text("예약")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button(isAdding ? "취소" : "추가") { isAdding.toggle() }
                    .controlSize(.small)
            }
            if isAdding { editor }
            let rules = vm.settings.extra.schedule
            if rules.isEmpty && !isAdding {
                Note("정한 요일과 시각에 충전 제한, Top Up, 절전 방지 등을 자동으로 실행합니다.")
            }
            ForEach(rules) { rule in ruleRow(rule) }
            if !rules.isEmpty {
                Note("앱이 켜져 있어야 실행됩니다. 맥이 잠들어 놓친 예약은 30분 안에 깨어나면 실행합니다.")
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("동작", selection: draftState.projectedValue.action) {
                ForEach(Self.actions.filter { vm.helperConnected || !$0.needsHelper }, id: \.self) {
                    Text($0.title).tag($0)
                }
            }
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
                Button("저장") {
                    var rule = draft
                    rule.id = UUID()
                    vm.settings.extra.schedule.append(rule)
                    vm.persistAndSyncSettings()
                    isAdding = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .font(.caption)
        .controlSize(.small)
    }

    private func ruleRow(_ rule: ScheduleRule) -> some View {
        HStack {
            Toggle(isOn: Binding(
                get: { rule.isOn },
                set: { on in update(rule) { $0.isOn = on } }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(rule.action.title)
                        .font(.caption)
                    Note("\(days(rule.weekdays)) \(String(format: "%02d:%02d", rule.hour, rule.minute))")
                }
            }
            Spacer()
            Button {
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

    // MARK: - Low Power Mode

    private var lowPowerSection: some View {
        Card {
            Text("저전력 모드 자동 전환")
                .font(.caption.weight(.semibold))
            Picker("켜는 때", selection: vm.binding(\.extra.lowPower)) {
                Text("관리 안 함").tag(LowPowerRule.unmanaged)
                Text("항상").tag(LowPowerRule.always)
                Text("배터리 사용 중").tag(LowPowerRule.onBattery)
                Text("충전기 연결 중").tag(LowPowerRule.onAdapter)
                Text("배터리가 낮을 때").tag(LowPowerRule.belowLevel)
            }
            if vm.settings.extra.lowPower == .belowLevel {
                Picker("잔량", selection: vm.binding(\.extra.lowPowerLevel)) {
                    ForEach([10, 20, 30, 40, 50, 60], id: \.self) { Text("\($0)% 이하").tag($0) }
                }
            }
            if !vm.helperConnected { Note("확장 제어(Helper)를 설치하면 쓸 수 있습니다. 설정 탭을 봐 주세요.") }
        }
        .font(.caption)
        .controlSize(.small)
        .disabled(!vm.helperConnected)
    }

    // MARK: - Shortcuts

    private var shortcutsSection: some View {
        Card {
            Text("단축어 연결")
                .font(.caption.weight(.semibold))
            Note("단축어 앱에서 'URL 열기' 동작에 아래 주소를 넣으면 됩니다. 단축어 자동화의 시간·장소·충전기 연결 조건과 함께 쓸 수 있습니다. 눌러서 복사하세요.")
            ForEach(Self.links, id: \.1) { name, path in
                let link = "macbatteryguard://\(path)"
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
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.caption)
            }
        }
    }
}
