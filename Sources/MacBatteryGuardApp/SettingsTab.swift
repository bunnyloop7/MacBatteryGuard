import AppKit
import MacBatteryGuardCore
import SwiftUI

struct SettingsTab: View {
    @ObservedObject var vm: AppViewModel
    private let helperExpandedState = State(initialValue: false)
    private let menuBarExpandedState = State(initialValue: false)
    private let alertsExpandedState = State(initialValue: false)
    private let sectionsExpandedState = State(initialValue: false)

    var body: some View {
        helperSection
        languageSection
        if vm.helperConnected { chargingOptions }
        appThrottlingSection
        menuBarSection
        alertsSection
        hotkeysSection
        sectionsSection
        backupSection
        updatesAndSkillSection
    }

    // MARK: - Language

    private var languageSection: some View {
        let l = vm.l
        return Card {
            Picker(l.languageLabel, selection: vm.binding(\.extra.language)) {
                ForEach(AppLanguage.allCases, id: \.self) { lang in
                    Text(lang.nativeName).tag(lang)
                }
            }
            .help(l.helpLanguage)
        }
        .font(.caption)
        .controlSize(.small)
    }

    // MARK: - Helper

    /// One line while the helper works. Its buttons matter only when it is missing or being replaced.
    private var helperSection: some View {
        Card(tint: vm.helperConnected ? .green : .blue) {
            if vm.helperConnected {
                DisclosureGroup(isExpanded: helperExpandedState.projectedValue) {
                    helperControls.padding(.top, 6)
                } label: {
                    helperTitle
                }
            } else {
                helperTitle
                helperControls
            }
        }
    }

    private var helperTitle: some View {
        let l = vm.l
        return HStack {
            Label(l.helperTitle, systemImage: "lock.shield")
                .font(.caption.weight(.semibold))
                .help(l.helpHelperTitle)
            Spacer()
            Text(vm.helperConnected ? l.helperConnected : vm.helperOutdated ? l.helperOutdated : l.helperNotInstalled)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(vm.helperConnected ? .green : .secondary)
        }
    }

    private var helperControls: some View {
        let l = vm.l
        let busy = vm.helperActionInProgress != nil
        return VStack(alignment: .leading, spacing: 8) {
            Note(vm.supportsNativeLimit ? l.helperNoteNative : l.helperNoteLegacy)
            HStack(spacing: 6) {
                Button {
                    vm.runHelperScript(.install)
                } label: {
                    Label(
                        vm.helperActionInProgress == .install
                            ? l.installing
                            : (vm.helperConnected ? l.helperReinstall : l.helperInstall),
                        systemImage: "arrow.down.circle"
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
                .help(l.helpInstallHelper)

                if vm.helperConnected || vm.helperOutdated {
                    Button {
                        vm.runHelperScript(.uninstall)
                    } label: {
                        Text(vm.helperActionInProgress == .uninstall ? l.uninstalling : l.helperRemove)
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy)
                    .help(l.helpRemoveHelper)
                }

                Spacer(minLength: 0)

                Menu {
                    Button(l.copyInstallCmd) { vm.copyHelperCommand(.install) }
                    Button(l.copyUninstallCmd) { vm.copyHelperCommand(.uninstall) }
                    Divider()
                    Button(l.openMacBatterySettings) { SystemShortcuts.openBatterySettings() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(l.helpHelperMore)
            }
            .controlSize(.small)
            .font(.caption)
            if let copied = vm.copiedScript {
                Note(copied == .install ? l.copiedInstallNote : l.copiedUninstallNote)
            }
        }
    }

    private var chargingOptions: some View {
        let l = vm.l
        return Card {
            Text(l.chargingExtraTitle)
                .font(.caption.weight(.semibold))
            if vm.capabilities?.supportsMagSafeLED == true {
                Picker("MagSafe LED", selection: Binding(
                    get: { vm.settings.ledMode(for: vm.capabilities?.chargeBackend ?? .unsupported) },
                    set: {
                        vm.settings.extra.led = $0
                        vm.persistAndSyncSettings()
                    }
                )) {
                    Text(l.ledSystem).tag(LEDMode.system)
                    Text(l.ledStatus).tag(LEDMode.status)
                    Text(l.ledOff).tag(LEDMode.off)
                }
                .help(l.helpLED)
            }
            if vm.capabilities?.canDischarge == true {
                Toggle(l.drainAboveLimit, isOn: Binding(
                    get: { vm.settings.extra.drainsToLimit ?? (vm.capabilities?.chargeBackend == .macOSLimit) },
                    set: {
                        vm.settings.extra.drainsToLimit = $0
                        vm.persistAndSyncSettings()
                    }
                ))
                .help(l.helpDrainAbove)
            }
            Picker(l.topUpAutoCancel, selection: vm.binding(\.extra.topUpAutoCancelHours)) {
                Text(l.topUpKeepUntilUnplug).tag(0)
                Text(l.topUpAfterHours(2)).tag(2)
                Text(l.topUpAfterHours(4)).tag(4)
                Text(l.topUpAfterHours(8)).tag(8)
            }
            .help(l.helpTopUpAutoCancel)
            if vm.capabilities?.chargeBackend == .macOSLimit {
                Picker(l.afterMacOSCalLabel, selection: vm.binding(\.extra.afterMacOSCalibration)) {
                    ForEach(AfterMacOSCalibrationAction.allCases, id: \.self) {
                        Text(l.afterMacOSCalTitle($0)).tag($0)
                    }
                }
                .help(l.helpAfterMacOSCal)
            }
            Toggle(l.pauseAsleep, isOn: vm.binding(\.extra.pausesChargingAsleep))
                .help(l.helpPauseAsleep)
            if vm.capabilities?.chargeBackend == .macOSLimit {
                Toggle(l.pauseWithoutApp, isOn: vm.binding(\.extra.pausesChargingWithoutApp))
                    .help(l.helpPauseNoApp)
            }
            Toggle(l.coldGuardToggle, isOn: vm.binding(\.extra.coldGuardEnabled))
                .help(l.helpColdGuard)
            Toggle(
                l.autoCalToggle(vm.settings.effectivePolicy.calibrationIntervalDays),
                isOn: Binding(
                    get: { vm.settings.manualAutoCalibrationEnabled },
                    set: { vm.setAutoCalibration($0) }
                )
            )
            .help(l.helpAutoCal)
            if vm.settings.mode == .manual {
                Picker(l.calIntervalLabel, selection: vm.binding(\.manualCalibrationIntervalDays)) {
                    ForEach([14, 30, 60, 90], id: \.self) { Text(l.daysCount($0)).tag($0) }
                }
                .help(l.helpCalInterval)
            }
            Note(l.powerOffCaveat)
        }
        .font(.caption)
        .controlSize(.small)
    }

    // MARK: - Background App Throttling

    private var appThrottlingSection: some View {
        let l = vm.l
        let registered = vm.settings.extra.throttledAppBundleIDs
        let addableApps = AppThrottleController.eligibleRunningApps().filter { app in
            !registered.contains { $0.caseInsensitiveCompare(app.bundleID) == .orderedSame }
        }
        return Card {
            HStack {
                Label(l.appThrottleTitle, systemImage: "tortoise")
                    .font(.caption.weight(.semibold))
                Spacer()
                if !vm.activelyThrottledBundleIDs.isEmpty {
                    Text("\(l.throttledNowBadge) (\(vm.activelyThrottledBundleIDs.count))")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.16), in: Capsule())
                        .foregroundStyle(.green)
                }
            }

            Toggle(l.appThrottleToggle, isOn: Binding(
                get: { vm.settings.extra.appThrottlingEnabled },
                set: {
                    vm.settings.extra.appThrottlingEnabled = $0
                    vm.persistAndSyncSettings()
                    vm.reconcileAppThrottling()
                }
            ))

            HStack {
                Menu(l.addRunningApp) {
                    if addableApps.isEmpty {
                        Text(l.noEligibleApps)
                    } else {
                        ForEach(addableApps, id: \.bundleID) { app in
                            Button(app.name) {
                                vm.toggleAppThrottling(bundleID: app.bundleID)
                            }
                        }
                    }
                }
                .controlSize(.mini)
                .fixedSize()
                Spacer()
            }

            if registered.isEmpty {
                Note(l.throttledAppsEmpty)
            } else {
                ForEach(registered, id: \.self) { bundleID in
                    let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                    let name = appURL?.deletingPathExtension().lastPathComponent ?? bundleID
                    let active = vm.activelyThrottledBundleIDs.contains(bundleID.lowercased())
                    HStack(spacing: 6) {
                        if let url = appURL {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable()
                                .frame(width: 15, height: 15)
                        }
                        Text(name)
                            .lineLimit(1)
                        if active {
                            Text(l.throttledNowBadge)
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.16), in: Capsule())
                                .foregroundStyle(.green)
                        }
                        Spacer()
                        Button {
                            vm.removeThrottledApp(bundleID)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            Note(l.appThrottleNote)
        }
        .font(.caption)
        .controlSize(.small)
    }

    // MARK: - Appearance

    private var menuBarSection: some View {
        let l = vm.l
        return Card {
            DisclosureGroup(l.menuBarSectionTitle, isExpanded: menuBarExpandedState.projectedValue) {
                VStack(alignment: .leading, spacing: 6) {
                    Picker(l.styleLabel, selection: vm.binding(\.extra.menuBarStyle)) {
                        Text(l.styleIconPercent).tag(MenuBarStyle.iconAndPercent)
                        Text(l.styleIcon).tag(MenuBarStyle.icon)
                        Text(l.stylePercent).tag(MenuBarStyle.percent)
                    }
                    Toggle(l.showLimitMenuBar, isOn: vm.binding(\.extra.menuBarShowsLimit))
                        .help(l.helpMBShowLimit)
                    Toggle(l.showTempMenuBar, isOn: vm.binding(\.extra.menuBarShowsTemperature))
                        .help(l.helpMBShowTemp)
                    Toggle(l.showPowerMenuBar, isOn: vm.binding(\.extra.menuBarShowsPower))
                        .help(l.helpMBShowPower)
                    Toggle(l.showTimeMenuBar, isOn: vm.binding(\.extra.menuBarShowsTime))
                        .help(l.helpMBShowTime)
                    Toggle(l.showHardwarePct, isOn: vm.binding(\.extra.usesHardwarePercentage))
                        .help(l.helpMBHardware)
                    Toggle(l.useFahrenheit, isOn: vm.binding(\.extra.usesFahrenheit))
                }
                .padding(.top, 6)
            }
            .font(.caption.weight(.semibold))
        }
        .font(.caption)
        .controlSize(.small)
    }

    private var alertsSection: some View {
        let l = vm.l
        let count = vm.settings.extra.alerts.count
        return Card {
            DisclosureGroup(l.alertsSectionTitle(count), isExpanded: alertsExpandedState.projectedValue) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(AlertKind.allCases, id: \.self) { kind in
                        Toggle(label(kind), isOn: Binding(
                            get: { vm.settings.extra.alerts.contains(kind) },
                            set: { vm.setAlert(kind, $0) }
                        ))
                        .help(l.alertTip(kind))
                    }
                    Divider()
                    Picker(l.alertLowThreshold, selection: vm.binding(\.extra.lowBatteryAlertLevel)) {
                        ForEach([10, 15, 20, 25, 30], id: \.self) { Text(l.percentOrLess($0)).tag($0) }
                    }
                    Picker(l.alertHotThreshold, selection: vm.binding(\.extra.hotAlertC)) {
                        ForEach([36.0, 38.0, 40.0, 42.0, 45.0], id: \.self) {
                            Text(l.tempOrAbove(vm.formatTemperature($0, decimals: 0))).tag($0)
                        }
                    }
                    Picker(l.alertHighEnergyThreshold, selection: vm.binding(\.extra.highEnergyAlertWatts)) {
                        ForEach([15.0, 20.0, 25.0, 30.0, 40.0], id: \.self) {
                            Text(String(format: "≥ %.0fW", $0)).tag($0)
                        }
                    }
                    Button(l.openMacNotifSettings) { SystemShortcuts.openNotificationSettings() }
                        .buttonStyle(.link)
                        .font(.caption2)
                        .help(l.helpOpenNotif)
                }
                .padding(.top, 6)
            }
            .font(.caption.weight(.semibold))
        }
        .font(.caption)
        .controlSize(.small)
    }

    private func label(_ kind: AlertKind) -> String {
        let l = vm.l
        switch kind {
        case .lowBattery:
            return "\(l.alertTitle(kind)) (\(l.percentOrLess(vm.settings.extra.lowBatteryAlertLevel)))"
        case .hot:
            return "\(l.alertTitle(kind)) (\(l.tempOrAbove(vm.formatTemperature(vm.settings.extra.hotAlertC, decimals: 0))))"
        case .highEnergyApp:
            return "\(l.alertTitle(kind)) (≥ \(Int(vm.settings.extra.highEnergyAlertWatts))W)"
        default:
            return l.alertTitle(kind)
        }
    }

    private var hotkeysSection: some View {
        let l = vm.l
        return Card {
            Toggle(l.globalHotkeysToggle, isOn: vm.binding(\.extra.globalHotkeysEnabled))
                .font(.caption.weight(.semibold))
                .help(l.helpGlobalHotkeys)
            if vm.settings.extra.globalHotkeysEnabled {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(GlobalHotkeyManager.Shortcut.allCases, id: \.rawValue) { shortcut in
                        Text(l.hotkeyLabel(shortcut))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                if let warning = vm.hotkeyWarning {
                    Text(warning)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.caption)
    }

    private var sectionsSection: some View {
        let l = vm.l
        let visibleCount = HomeSection.allCases.count - vm.settings.extra.hiddenSections.count
        return Card {
            DisclosureGroup(l.sectionsTitle(visibleCount, HomeSection.allCases.count), isExpanded: sectionsExpandedState.projectedValue) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(HomeSection.allCases, id: \.self) { section in
                        Toggle(l.homeSectionTitle(section), isOn: Binding(
                            get: { !vm.settings.extra.hiddenSections.contains(section) },
                            set: {
                                if $0 {
                                    vm.settings.extra.hiddenSections.remove(section)
                                } else {
                                    vm.settings.extra.hiddenSections.insert(section)
                                }
                                vm.persistAndSyncSettings()
                            }
                        ))
                    }
                }
                .padding(.top, 6)
            }
            .font(.caption.weight(.semibold))
        }
        .font(.caption)
    }

    private var backupSection: some View {
        let l = vm.l
        return Card {
            Text(l.backupTitle)
                .font(.caption.weight(.semibold))
            HStack(spacing: 6) {
                Button(l.exportSettings) { vm.exportSettingsJSON() }
                    .help(l.helpExportSettings)
                Button(l.importSettings) { vm.importSettingsJSON() }
                    .help(l.helpImportSettings)
                Button(l.exportCSV) { vm.exportHistoryCSV() }
                    .help(l.helpExportCSVBtn)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .font(.caption)
        }
    }

    private var updatesAndSkillSection: some View {
        let l = vm.l
        return Card {
            HStack {
                Label(l.updatesAndSkillTitle, systemImage: "arrow.triangle.2.circlepath.circle")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("v\(vm.appVersionString)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                Button(vm.updateCheckState == .checking ? l.checkingUpdates : l.checkForUpdates) {
                    vm.checkForUpdates()
                }
                .disabled(vm.updateCheckState == .checking)
                .help(l.helpCheckForUpdates)

                Button(vm.copiedSkillInstall ? l.copied : l.copyAgentSkillCmd) {
                    vm.copySkillInstallCommand()
                }
                .help(l.helpCopyAgentSkillCmd)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .font(.caption)

            switch vm.updateCheckState {
            case .idle:
                Note(l.manualUpdatePrivacyNote)
            case .checking:
                Note(l.checkingUpdates)
            case .upToDate(let current):
                Text(l.upToDateLabel(current))
                    .font(.caption2)
                    .foregroundStyle(.green)
            case .updateAvailable(let latest, let url):
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.updateAvailableLabel(latest))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                    HStack(spacing: 6) {
                        Button(l.openReleasePage) { NSWorkspace.shared.open(url) }
                        Button(vm.copiedBrewUpgrade ? l.copied : l.copyBrewUpgrade) {
                            vm.copyBrewUpgradeCommand()
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .font(.caption2)
                }
            case .failed(let detail):
                Text(l.updateCheckFailed(detail))
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
