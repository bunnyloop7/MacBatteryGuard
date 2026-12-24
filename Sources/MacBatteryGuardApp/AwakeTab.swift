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
        let l = vm.l
        let awake = vm.settings.agentAwake
        let hours = awake.sessionHours ?? 1
        let safetyOn = awake.isSafetyAutoStopEnabled
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(l.manualAwakeTitle, systemImage: "cup.and.saucer.fill")
                    .font(.caption.weight(.semibold))
                    .help(l.helpManualAwake)
                Spacer()
                if let session = awake.session {
                    Text(session.until.map { l.untilTime(l.formatTime($0)) } ?? l.indefiniteOn)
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
                    Label(l.stopAwake, systemImage: "stop.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.orange)
                .controlSize(.small)
                .help(l.helpStopAwake)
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
                    Text(l.hours(hours))
                        .font(.caption.monospacedDigit().weight(.medium))
                        .frame(width: 44, alignment: .trailing)
                }
                HStack(spacing: 8) {
                    Button {
                        vm.startAwakeSession(hours: hours)
                    } label: {
                        Label(l.keepForHours(hours), systemImage: "timer")
                            .frame(maxWidth: .infinity)
                    }
                    .help(l.helpKeepHours)
                    Button {
                        vm.startAwakeSession(hours: nil)
                    } label: {
                        Label(l.keepIndefinitely, systemImage: "infinity")
                            .frame(maxWidth: .infinity)
                    }
                    .help(l.helpKeepIndef)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Toggle(l.safetyAutoStopToggle, isOn: Binding(
                    get: { safetyOn },
                    set: { vm.setSafetyAutoStop($0) }
                ))
                .font(.caption)
                .help(l.helpSafetyAutoStop)

                if safetyOn {
                    HStack(spacing: 8) {
                        Picker(l.lowBatteryLimitPicker, selection: Binding(
                            get: { awake.lowBatteryStop ?? AgentAwakeSettings.defaultLowBatteryStop },
                            set: {
                                vm.settings.agentAwake.lowBatteryStop = $0
                                vm.persistAndSyncSettings()
                            }
                        )) {
                            ForEach([10, 20, 30, 50], id: \.self) { Text(l.percentOrLess($0)).tag($0) }
                            Text(l.ignoreLowBattery).tag(0)
                        }
                        .controlSize(.small)
                        .fixedSize()
                        .help(l.helpLowBatteryCutoff)
                        Spacer()
                        Toggle(l.stopWhenUnplugged, isOn: Binding(
                            get: { awake.stopsOnBattery ?? false },
                            set: {
                                vm.settings.agentAwake.stopsOnBattery = $0
                                vm.persistAndSyncSettings()
                            }
                        ))
                        .help(l.helpStopUnplugged)
                    }
                    .font(.caption2)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption2)
                        Text(l.safetyOffWarning)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle(l.stopWhenUnplugged, isOn: Binding(
                        get: { awake.stopsOnBattery ?? false },
                        set: {
                            vm.settings.agentAwake.stopsOnBattery = $0
                            vm.persistAndSyncSettings()
                        }
                    ))
                    .font(.caption2)
                    .help(l.helpStopUnplugged)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Coding Agents

    private var agentAwakeSection: some View {
        let l = vm.l
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(l.agentAwakeTitle, systemImage: "terminal.fill")
                    .font(.caption.weight(.semibold))
                    .help(l.helpAgentAwake)
                Spacer()
                Text(vm.awakeStatus.isPreventingSleep ? l.awakeActive : l.awakeIdle)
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
                    Text(l.agentAwakeToggle)
                        .font(.caption)
                    Text(l.agentAwakeSub)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .help(l.helpAgentPrivacy)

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
            .help(l.helpAgentChips)

            Toggle(l.agentCoversLid, isOn: vm.binding(\.extra.agentAwakeCoversLid))
                .font(.caption)
                .disabled(!vm.settings.agentAwake.enabled)
                .help(l.helpAgentCoversLid)

            if !vm.settings.agentAwake.isSafetyAutoStopEnabled {
                Note(l.agentSafetyOffNote)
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
        let l = vm.l
        return Card {
            Text(l.extraActionsTitle)
                .font(.caption.weight(.semibold))
            Group {
                Toggle(l.optAwakeUntilLimit, isOn: vm.binding(\.extra.keepsAwakeUntilLimit))
                    .help(l.helpOptAwakeLimit)
                Toggle(l.optAwakeDischarging, isOn: vm.binding(\.extra.keepsAwakeWhileDischarging))
                    .help(l.helpOptAwakeDischarge)
                Toggle(l.optClamshellDischarge, isOn: vm.binding(\.extra.allowsClamshellDischarge))
                    .disabled(!vm.settings.extra.keepsAwakeWhileDischarging)
                    .help(l.helpOptClamshell)
                Toggle(l.optLockOnLid, isOn: vm.binding(\.extra.locksWhenLidCloses))
                    .help(l.helpOptLockLid)
                Toggle(l.optMuteDisplaySleep, isOn: vm.binding(\.extra.mutesWhenDisplaySleeps))
                    .help(l.helpOptMute)
            }
            .font(.caption)
        }
    }
}
