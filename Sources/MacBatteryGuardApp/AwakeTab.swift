import AppKit
import MacBatteryGuardCore
import SwiftUI

struct AwakeTab: View {
    @ObservedObject var vm: AppViewModel
    private let selectedPresetMinutesState = State(initialValue: 120) // 0 = forever
    private let untilTimeState = State(initialValue: Calendar.current.date(byAdding: .hour, value: 2, to: Date()) ?? Date())
    private let customDurationExpandedState = State(initialValue: false)
    private let triggersExpandedState = State(initialValue: false)
    private let extraActionsExpandedState = State(initialValue: false)

    private static let quickPresets: [(minutes: Int, label: String)] = [
        (0, "∞"),
        (30, "30m"),
        (60, "1h"),
        (120, "2h"),
        (240, "4h"),
        (480, "8h"),
        (720, "12h")
    ]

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
        let hasSession = awake.session != nil
        let selectedPreset = selectedPresetMinutesState.wrappedValue
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(
                        hasSession
                            ? (vm.awakeStatus.isHoldingLid ? l.awakeClosedLidOn : l.manualAwakeTitle)
                            : l.manualAwakeTitle,
                        systemImage: hasSession && vm.awakeStatus.isHoldingLid ? "laptopcomputer" : "cup.and.saucer.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .help(l.helpManualAwake)

                    if let session = awake.session {
                        HStack(spacing: 4) {
                            Text(session.until.map { l.untilTime(l.formatTime($0)) } ?? l.indefiniteOn)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.green)
                            if vm.awakeStatus.isKeepingDisplayAwake {
                                Text("·")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(l.displayAwakeBadge)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.blue)
                            }
                        }
                    } else {
                        Text(l.awakeLidIncludedSub)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                if hasSession {
                    Button(l.stopShort) {
                        vm.stopAwakeSession()
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .controlSize(.small)
                    .help(l.helpStopAwake)
                } else {
                    Button(l.startUntilClock) {
                        vm.startAwakeSession(minutes: selectedPreset == 0 ? nil : selectedPreset)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help(selectedPreset == 0 ? l.helpKeepIndef : l.helpKeepHours)
                }
            }

            HStack(spacing: 4) {
                ForEach(Self.quickPresets, id: \.minutes) { item in
                    let isSelected = !hasSession && selectedPreset == item.minutes
                    Button(item.label) {
                        selectedPresetMinutesState.wrappedValue = item.minutes
                        if item.minutes >= 60 {
                            vm.settings.agentAwake.sessionHours = item.minutes / 60
                        }
                        if hasSession {
                            vm.startAwakeSession(minutes: item.minutes == 0 ? nil : item.minutes)
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(isSelected ? .accentColor : .secondary)
                    .controlSize(.mini)
                    .frame(maxWidth: .infinity)
                }
            }

            Toggle(l.keepDisplayAwakeToggle, isOn: Binding(
                get: { awake.sessionKeepDisplayAwake ?? false },
                set: {
                    vm.settings.agentAwake.sessionKeepDisplayAwake = $0
                    if !$0 {
                        vm.settings.extra.allowsClosedLidDisplayAwake = false
                    }
                    if var active = vm.settings.agentAwake.session {
                        active.keepDisplayAwake = $0 ? true : nil
                        if !$0 { active.allowClosedLidDisplay = nil }
                        vm.settings.agentAwake.session = active
                    }
                    vm.persistAndSyncSettings()
                }
            ))
            .font(.caption)
            .help(l.helpKeepDisplayAwake)

            if awake.sessionKeepDisplayAwake == true {
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(l.closedLidDisplayToggle, isOn: Binding(
                        get: { vm.settings.extra.allowsClosedLidDisplayAwake },
                        set: {
                            vm.settings.extra.allowsClosedLidDisplayAwake = $0
                            if var active = vm.settings.agentAwake.session {
                                active.allowClosedLidDisplay = $0 ? true : nil
                                if $0 { active.keepDisplayAwake = true }
                                vm.settings.agentAwake.session = active
                            }
                            vm.persistAndSyncSettings()
                        }
                    ))
                    .font(.caption2)
                    .help(l.helpClosedLidDisplay)
                    if vm.settings.extra.allowsClosedLidDisplayAwake {
                        Note(l.closedLidDisplayWarning)
                    }
                }
                .padding(.leading, 14)
            }

            DisclosureGroup(l.customDurationTitle, isExpanded: customDurationExpandedState.projectedValue) {
                VStack(alignment: .leading, spacing: 8) {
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
                        Button(l.startUntilClock) {
                            vm.startAwakeSession(hours: hours)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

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
                }
                .padding(.top, 6)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)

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
        let configuredTriggers = (vm.settings.extra.awakeCPUThresholdPercent > 0 ? 1 : 0)
            + (vm.settings.extra.awakeOnActiveAudio ? 1 : 0)
            + (vm.settings.extra.awakeOnExternalDisplay ? 1 : 0)
            + watched.count
        return Card {
            DisclosureGroup(isExpanded: triggersExpandedState.projectedValue) {
                VStack(alignment: .leading, spacing: 8) {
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
                .padding(.top, 6)
            } label: {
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
                    } else if configuredTriggers > 0 {
                        Text("\(configuredTriggers)")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.secondary.opacity(0.14), in: Capsule())
                            .foregroundStyle(.secondary)
                    } else if let cpu = vm.currentCPUUsagePercent {
                        Text(l.cpuNowLabel(cpu))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var optionsSection: some View {
        let l = vm.l
        let ex = vm.settings.extra
        let enabledCount = [
            ex.keepsAwakeUntilLimit,
            ex.keepsAwakeWhileDischarging,
            ex.allowsClamshellDischarge && ex.keepsAwakeWhileDischarging,
            ex.locksWhenLidCloses,
            ex.mutesWhenDisplaySleeps
        ].filter { $0 }.count
        return Card {
            DisclosureGroup(isExpanded: extraActionsExpandedState.projectedValue) {
                VStack(alignment: .leading, spacing: 6) {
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
                .padding(.top, 6)
            } label: {
                HStack {
                    Text(l.extraActionsTitle)
                        .font(.caption.weight(.semibold))
                    Spacer()
                    if enabledCount > 0 {
                        Text("\(enabledCount)")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.secondary.opacity(0.14), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
