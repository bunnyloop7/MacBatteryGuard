import AppKit
import MacBatteryGuardCore
import SwiftUI

struct AwakeTab: View {
    @ObservedObject var vm: AppViewModel
    private let untilTimeState = State(initialValue: Calendar.current.date(byAdding: .hour, value: 2, to: Date()) ?? Date())

    var body: some View {
        awakeSessionSection
        agentAwakeSection
        customAwakeSection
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
                    HStack(spacing: 4) {
                        if vm.awakeStatus.isKeepingDisplayAwake {
                            Text(l.displayAwakeBadge)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.16), in: Capsule())
                                .foregroundStyle(.blue)
                        }
                        Text(session.until.map { l.untilTime(l.formatTime($0)) } ?? l.indefiniteOn)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.16), in: Capsule())
                            .foregroundStyle(.green)
                    }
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
                HStack(spacing: 4) {
                    ForEach([15, 30, 60, 120, 240], id: \.self) { mins in
                        Button(l.duration(mins)) {
                            vm.startAwakeSession(minutes: mins)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .frame(maxWidth: .infinity)
                    }
                }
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

                HStack(spacing: 6) {
                    DatePicker(
                        l.untilClockLabel,
                        selection: untilTimeState.projectedValue,
                        displayedComponents: .hourAndMinute
                    )
                    .font(.caption)
                    .controlSize(.small)
                    Spacer()
                    Button(l.startUntilClock) {
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: untilTimeState.wrappedValue)
                        vm.startAwakeSession(untilHour: comps.hour ?? 18, minute: comps.minute ?? 0)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help(l.helpStartUntilClock)
                }

                Toggle(l.keepDisplayAwakeToggle, isOn: Binding(
                    get: { awake.sessionKeepDisplayAwake ?? false },
                    set: {
                        vm.settings.agentAwake.sessionKeepDisplayAwake = $0
                        vm.persistAndSyncSettings()
                    }
                ))
                .font(.caption)
                .help(l.helpKeepDisplayAwake)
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

    private var customAwakeSection: some View {
        let l = vm.l
        let watched = vm.settings.extra.awakeWatchedAppBundleIDs
        let runningMap: [String: (name: String, path: String?)] = Dictionary(
            NSWorkspace.shared.runningApplications.compactMap { app in
                guard let id = app.bundleIdentifier else { return nil }
                return (id.lowercased(), (app.localizedName ?? id, app.bundleURL?.path))
            },
            uniquingKeysWith: { first, _ in first }
        )
        let addableApps = AppThrottleController.eligibleRunningApps().filter { app in
            !watched.contains { $0.caseInsensitiveCompare(app.bundleID) == .orderedSame }
        }
        let triggerActive = !vm.activeAwakeWatchedApps.isEmpty
            || vm.isCPUAwakeActive
            || vm.isAudioAwakeActive
            || vm.isDisplayAwakeTriggerActive
        return Card {
            HStack {
                Label(l.customAwakeTitle, systemImage: "cpu")
                    .font(.caption.weight(.semibold))
                Spacer()
                if triggerActive {
                    Text(vm.isCPUAwakeActive ? l.cpuTriggerActiveBadge : l.awakeActive)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.16), in: Capsule())
                        .foregroundStyle(.green)
                } else if let cpu = vm.currentCPUUsagePercent {
                    Text(l.cpuNowLabel(cpu))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text(l.cpuThresholdLabel)
                    .font(.caption)
                Spacer()
                Picker(l.cpuThresholdLabel, selection: vm.binding(\.extra.awakeCPUThresholdPercent)) {
                    Text(l.cpuOff).tag(0)
                    Text("30%").tag(30)
                    Text("50%").tag(50)
                    Text("70%").tag(70)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 175)
            }

            HStack {
                Toggle(l.awakeOnAudioToggle, isOn: vm.binding(\.extra.awakeOnActiveAudio))
                    .font(.caption)
                    .help(l.helpAwakeOnAudio)
                Spacer()
                if vm.isAudioAwakeActive {
                    Text(l.awakeActive)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.16), in: Capsule())
                        .foregroundStyle(.green)
                }
            }

            HStack {
                Toggle(l.awakeOnExtDisplayToggle, isOn: vm.binding(\.extra.awakeOnExternalDisplay))
                    .font(.caption)
                    .help(l.helpAwakeOnExtDisplay)
                Spacer()
                if vm.isDisplayAwakeTriggerActive {
                    Text(l.awakeActive)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.16), in: Capsule())
                        .foregroundStyle(.green)
                }
            }

            Divider()

            HStack {
                Text(l.watchedAppsLabel)
                    .font(.caption)
                Spacer()
                Menu(l.addRunningApp) {
                    if addableApps.isEmpty {
                        Text(l.noEligibleApps)
                    } else {
                        ForEach(addableApps, id: \.bundleID) { app in
                            Button(app.name) {
                                vm.addAwakeWatchedApp(app.bundleID)
                            }
                        }
                    }
                }
                .controlSize(.mini)
                .fixedSize()
            }

            if watched.isEmpty {
                Note(l.watchedAppsEmpty)
            } else {
                ForEach(watched, id: \.self) { bundleID in
                    let runningInfo = runningMap[bundleID.lowercased()]
                    let appURL = runningInfo?.path.map(URL.init(fileURLWithPath:))
                        ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                    let displayName = runningInfo?.name
                        ?? appURL?.deletingPathExtension().lastPathComponent
                        ?? bundleID
                    HStack(spacing: 6) {
                        if let url = appURL {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable()
                                .frame(width: 15, height: 15)
                        }
                        Text(displayName)
                            .font(.caption)
                            .lineLimit(1)
                        if runningInfo != nil {
                            Text(l.runningBadge)
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.16), in: Capsule())
                                .foregroundStyle(.green)
                        }
                        Spacer()
                        Button {
                            vm.removeAwakeWatchedApp(bundleID)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            Note(l.customAwakeNote)
        }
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
