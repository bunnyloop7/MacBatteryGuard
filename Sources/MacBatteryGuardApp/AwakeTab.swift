import MacBatteryGuardCore
import SwiftUI

struct AwakeTab: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        awakeSessionSection
        agentAwakeSection
        optionsSection
    }

    // MARK: - Manual Awake Session

    private var awakeSessionSection: some View {
        let awake = vm.settings.agentAwake
        let hours = awake.sessionHours ?? 1
        let safetyOn = awake.isSafetyAutoStopEnabled
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("직접 절전 방지", systemImage: "cup.and.saucer.fill")
                    .font(.caption.weight(.semibold))
                    .help("버튼을 누르면 화면은 꺼지고 덮개를 닫아도 CPU·네트워크 작업이 계속 실행됩니다.")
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
                .help("절전 방지를 즉시 종료하고 macOS 기본 절전·덮개 동작으로 되돌립니다.")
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
                        Label("\(hours)시간 유지", systemImage: "timer")
                            .frame(maxWidth: .infinity)
                    }
                    .help("정한 시간 동안 덮개를 닫아도 잠들지 않습니다. 화면은 평소처럼 꺼집니다.")
                    Button {
                        vm.startAwakeSession(hours: nil)
                    } label: {
                        Label("계속 유지", systemImage: "infinity")
                            .frame(maxWidth: .infinity)
                    }
                    .help("직접 끌 때까지 덮개를 닫아도 잠들지 않습니다. 앱을 종료하면 원래대로 돌아갑니다.")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Toggle("과열·저배터리 시 자동 해제", isOn: Binding(
                    get: { safetyOn },
                    set: { vm.setSafetyAutoStop($0) }
                ))
                .font(.caption)
                .help("기본 켜짐: 맥이 과열되거나 배터리가 기준 이하로 떨어지면 자동으로 절전 방지를 끕니다. 체크를 해제하면 과열·저배터리 상황에서도 끝까지 유지합니다.")

                if safetyOn {
                    HStack(spacing: 8) {
                        Picker("배터리 기준", selection: Binding(
                            get: { awake.lowBatteryStop ?? AgentAwakeSettings.defaultLowBatteryStop },
                            set: {
                                vm.settings.agentAwake.lowBatteryStop = $0
                                vm.persistAndSyncSettings()
                            }
                        )) {
                            ForEach([10, 20, 30, 50], id: \.self) { Text("\($0)% 이하").tag($0) }
                            Text("저배터리 무시").tag(0)
                        }
                        .controlSize(.small)
                        .fixedSize()
                        .help("배터리 사용 중 이 잔량 이하가 되면 절전 방지를 자동으로 끕니다.")
                        Spacer()
                        Toggle("충전기 빠지면 끄기", isOn: Binding(
                            get: { awake.stopsOnBattery ?? false },
                            set: {
                                vm.settings.agentAwake.stopsOnBattery = $0
                                vm.persistAndSyncSettings()
                            }
                        ))
                        .help("전원 어댑터가 분리되면 즉시 절전 방지를 종료합니다.")
                    }
                    .font(.caption2)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption2)
                        Text("안전 해제 꺼짐: 과열되거나 배터리가 바닥날 때까지 끝까지 동작합니다. 가방 보관을 피하세요.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle("충전기 빠지면 끄기", isOn: Binding(
                        get: { awake.stopsOnBattery ?? false },
                        set: {
                            vm.settings.agentAwake.stopsOnBattery = $0
                            vm.persistAndSyncSettings()
                        }
                    ))
                    .font(.caption2)
                    .help("전원 어댑터가 분리되면 즉시 절전 방지를 종료합니다.")
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Coding Agents

    private var agentAwakeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("코딩 에이전트 자동 절전 방지", systemImage: "terminal.fill")
                    .font(.caption.weight(.semibold))
                    .help("지원 코딩 에이전트가 실제로 응답을 생성하거나 명령을 실행하는 동안에만 절전을 막습니다.")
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
                    Text("켜 두기만 한 상태는 제외하고, 화면은 평소처럼 꺼집니다.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .help("대화 내용은 읽지 않고 각 에이전트의 실행 상태 표시만 감지합니다.")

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
            .help("초록색으로 켜진 에이전트가 현재 작업을 실행 중입니다.")

            Toggle("에이전트 작업 중 덮개를 닫아도 유지", isOn: vm.binding(\.extra.agentAwakeCoversLid))
                .font(.caption)
                .disabled(!vm.settings.agentAwake.enabled)
                .help("코딩 에이전트가 자동으로 절전을 막는 동안 덮개를 닫아도 작업이 멈추지 않게 합니다.")

            if !vm.settings.agentAwake.isSafetyAutoStopEnabled {
                Note("주의: 위에서 과열·저배터리 자동 해제가 꺼져 있어 에이전트 작업 중에도 자동 중단되지 않습니다.")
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

    private var optionsSection: some View {
        Card {
            Text("추가 동작")
                .font(.caption.weight(.semibold))
            Group {
                Toggle("충전이 제한에 닿을 때까지 잠들지 않기", isOn: vm.binding(\.extra.keepsAwakeUntilLimit))
                    .help("충전 중 잠자기로 들어가 충전이 늦어지거나 중단되는 것을 막습니다.")
                Toggle("방전·보정 중 잠들지 않기", isOn: vm.binding(\.extra.keepsAwakeWhileDischarging))
                    .help("직접 시작한 방전이나 배터리 보정이 끝날 때까지 유휴 절전을 막습니다.")
                Toggle("방전·보정 중 덮개 닫힘(클램쉘) 허용", isOn: vm.binding(\.extra.allowsClamshellDischarge))
                    .disabled(!vm.settings.extra.keepsAwakeWhileDischarging)
                    .help("덮개를 닫고 외부 모니터를 쓰는 상태에서도 방전·보정이 끊기지 않게 합니다.")
                Toggle("깨어 있는 채 덮개를 닫으면 화면 잠그기", isOn: vm.binding(\.extra.locksWhenLidCloses))
                    .help("절전 방지 중 덮개를 닫아 자리를 비울 때 화면을 즉시 잠급니다.")
                Toggle("화면이 꺼지면 소리 끄기", isOn: vm.binding(\.extra.mutesWhenDisplaySleeps))
                    .help("화면이 꺼져 있는 동안 알림음·소리를 음소거하고, 화면이 켜지면 원래대로 복원합니다.")
            }
            .font(.caption)
        }
    }
}
