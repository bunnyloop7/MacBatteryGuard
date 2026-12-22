import MacBatteryGuardCore
import SwiftUI

struct AwakeTab: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        agentAwakeSection
        awakeSessionSection
        optionsSection
    }

    private var optionsSection: some View {
        Card {
            Text("추가 동작")
                .font(.caption.weight(.semibold))
            Group {
                Toggle("충전이 제한에 닿을 때까지 잠들지 않기", isOn: vm.binding(\.extra.keepsAwakeUntilLimit))
                Toggle("방전·보정 중 잠들지 않기", isOn: vm.binding(\.extra.keepsAwakeWhileDischarging))
                Toggle("방전·보정 중 덮개 닫힘(클램쉘) 허용", isOn: vm.binding(\.extra.allowsClamshellDischarge))
                    .disabled(!vm.settings.extra.keepsAwakeWhileDischarging)
                Toggle("깨어 있는 채 덮개를 닫으면 화면 잠그기", isOn: vm.binding(\.extra.locksWhenLidCloses))
                Toggle("화면이 꺼지면 소리 끄기", isOn: vm.binding(\.extra.mutesWhenDisplaySleeps))
            }
            .font(.caption)
            Note("클램쉘 방전을 켜면 덮개를 닫고 외부 모니터를 쓰는 동안에도 방전과 보정이 끊기지 않습니다. 과열 시 즉시 해제됩니다.")
        }
    }

    // MARK: - Coding Agents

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

            Toggle("에이전트 작업 중 덮개를 닫아도 잠들지 않기", isOn: vm.binding(\.extra.agentAwakeCoversLid))
                .font(.caption)
                .disabled(!vm.settings.agentAwake.enabled)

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
}
