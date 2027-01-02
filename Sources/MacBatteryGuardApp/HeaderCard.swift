import MacBatteryGuardCore
import SwiftUI

struct HeaderCard: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        let l = vm.l
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.shield.fill")
                        .foregroundStyle(.green)
                    Text("MacBatteryGuard")
                        .font(.headline)
                    if vm.activePowerMode != .automatic {
                        Text(l.powerModeTitle(vm.activePowerMode))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (vm.activePowerMode == .lowPower ? Color.yellow : Color.purple).opacity(0.18),
                                in: Capsule()
                            )
                            .foregroundStyle(vm.activePowerMode == .lowPower ? .orange : .purple)
                            .help(vm.activePowerMode == .lowPower ? l.helpPowerLowPill : l.helpPowerHighPill)
                    }
                    if vm.awakeStatus.isPreventingSleep {
                        Label(
                            vm.awakeStatus.isHoldingLid ? l.headerAwakeLidPill : l.headerAwakePill,
                            systemImage: vm.awakeStatus.isHoldingLid ? "laptopcomputer" : "cup.and.saucer.fill"
                        )
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.16), in: Capsule())
                        .foregroundStyle(.blue)
                        .help(vm.awakeStatus.isHoldingLid ? l.helpHeaderAwakeLid : l.helpHeaderAwake)
                    }
                }
                Spacer()
                Text(vm.phaseBadgeText)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(vm.phaseBadgeColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(vm.phaseBadgeColor)
                    .help(vm.phaseDetail ?? l.helpPhaseDefault)
            }

            HStack(alignment: .lastTextBaseline, spacing: 14) {
                Text("\(vm.shownPercentage)%")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .help(vm.settings.extra.usesHardwarePercentage ? l.helpHardwarePercent : l.helpMacOSPercent)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) {
                        Label(
                            vm.formatTemperature(vm.snapshot.temperatureC, valid: vm.snapshot.isTemperatureValid),
                            systemImage: "thermometer.medium"
                        )
                        .help(l.helpTemperature)
                        Label(
                            String(format: "%.1fW", abs(vm.snapshot.powerW)),
                            systemImage: vm.snapshot.isCharging ? "bolt.fill" : "powerplug"
                        )
                        .help(vm.snapshot.isCharging ? l.helpPowerCharging : l.helpPowerDischarging)
                        if let remaining = vm.remainingText {
                            Label(remaining, systemImage: "clock")
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Text(l.healthSummary(vm.snapshot.healthPercent))
                            .help(l.helpHealth(vm.snapshot.designCapacityMAh, vm.snapshot.maxCapacityMAh))
                        Text(l.cycleSummary(vm.snapshot.cycleCount, rated: vm.snapshot.designCycleCount))
                            .help(l.helpCycles(vm.snapshot.designCycleCount))
                        Text(vm.backendLabel)
                            .help(l.helpBackend)
                    }
                    .font(.caption2)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(.tertiary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }

            if let detail = vm.phaseDetail { Note(detail) }

            if !vm.hasNoChargeControl {
                longevityPresetBar
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    private var longevityPresetBar: some View {
        let l = vm.l
        let deskActive = vm.isLongevityPresetActive(.desk60)
        let portableActive = vm.isLongevityPresetActive(.portable80)
        let isCalibrating = vm.decision.map { $0.calibrationStage != .idle } ?? false
        let locked = vm.isApplyingLimit || !vm.conflicts.isEmpty || isCalibrating
        return VStack(alignment: .leading, spacing: 4) {
            Text(l.presetSectionLabel)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                presetChip(
                    title: l.presetDeskTitle,
                    icon: deskActive ? "checkmark.seal.fill" : "desktopcomputer",
                    active: deskActive,
                    disabled: locked || !vm.helperConnected,
                    help: vm.helperConnected ? l.helpPresetDesk : l.helpPresetDeskNeedsHelper
                ) {
                    vm.applyLongevityPreset(.desk60)
                }
                presetChip(
                    title: l.presetPortableTitle,
                    icon: portableActive ? "checkmark.seal.fill" : "laptopcomputer",
                    active: portableActive,
                    disabled: locked || !vm.canControlCharging,
                    help: vm.canControlCharging ? l.helpPresetPortable : l.helpPresetNeedsHelper
                ) {
                    vm.applyLongevityPreset(.portable80)
                }
            }
            if !vm.canControlCharging {
                Note(l.presetNeedsHelperInline)
            } else if vm.usesNativeLimit {
                Note(l.presetDeskNeedsHelperInline)
            }
        }
    }

    private func presetChip(
        title: String, icon: String, active: Bool, disabled: Bool, help: String,
        action: @escaping () -> Void
    ) -> some View {
        Group {
            Button(action: action) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.caption)
                    Text(title)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .background(
                    (active ? Color.green : Color.accentColor).opacity(disabled ? 0.07 : 0.14),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .foregroundStyle(active ? Color.green : (disabled ? Color.secondary : Color.primary))
            }
            .buttonStyle(.plain)
            .disabled(disabled)
        }
        .help(help)
    }
}

struct BannersSection: View {
    @ObservedObject var vm: AppViewModel
    private let conflictGuideExpandedState = State(initialValue: false)
    private let residualExpandedState = State(initialValue: false)

    var body: some View {
        let l = vm.l
        if !vm.conflicts.isEmpty {
            let runningDetails = vm.installedConflicts.filter { $0.isRunning }
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 6) {
                    Text(l.conflictTitle(vm.conflicts.joined(separator: ", ")))
                        .font(.caption.weight(.semibold))
                    Note(l.conflictNote)
                    HStack(spacing: 6) {
                        Button(l.quitConflictApps) { vm.terminateConflictApps() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .font(.caption)
                            .help(l.helpQuitConflict)
                    }
                    if !runningDetails.isEmpty {
                        DisclosureGroup(l.removalGuideLabel, isExpanded: conflictGuideExpandedState.projectedValue) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(runningDetails) { item in
                                    conflictGuideRow(item, l: l)
                                }
                            }
                            .padding(.top, 4)
                        }
                        .font(.caption2)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        }

        if !vm.residualConflicts.isEmpty {
            let names = vm.residualConflicts.map(\.displayName).joined(separator: ", ")
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.orange)
                DisclosureGroup(isExpanded: residualExpandedState.projectedValue) {
                    VStack(alignment: .leading, spacing: 6) {
                        Note(l.residualConflictNote)
                        ForEach(vm.residualConflicts) { item in
                            conflictGuideRow(item, l: l)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("\(l.residualConflictTitle): \(names)")
                        .font(.caption.weight(.semibold))
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
        }

        if vm.chargeHoldDriftWarning {
            banner(
                l.driftBannerTitle,
                icon: "exclamationmark.octagon.fill",
                .red,
                l.driftBannerNote(vm.currentLimit)
            )
        }

        if vm.calibrationStallWarning {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 6) {
                    Text(l.calStallTitle)
                        .font(.caption.weight(.semibold))
                    Note(l.calStallNote)
                    HStack(spacing: 6) {
                        Button(l.pauseShort) { vm.toggleCalibrationPause() }
                            .buttonStyle(.bordered)
                        Button(l.stopCalibrate) { vm.toggleCalibration() }
                            .buttonStyle(.bordered)
                    }
                    .controlSize(.small)
                    .font(.caption)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        }

        if vm.isSlowCharger {
            banner(
                l.slowChargerTitle, icon: "bolt.trianglebadge.exclamationmark.fill", .orange,
                l.slowChargerNote(abs(vm.snapshot.powerW))
            )
        }

        if vm.isCalibrationDueBannerVisible {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundStyle(.purple)
                VStack(alignment: .leading, spacing: 6) {
                    Text(l.calDueTitle)
                        .font(.caption.weight(.semibold))
                    Note(l.calDueNote(vm.settings.effectivePolicy.calibrationIntervalDays))
                    HStack(spacing: 6) {
                        Button(l.calibrateNow) { vm.toggleCalibration() }
                            .buttonStyle(.borderedProminent)
                            .tint(.purple)
                            .help(l.helpCalibrateNow)
                        Button(l.snooze7Days) { vm.snoozeCalibration(days: 7) }
                            .buttonStyle(.bordered)
                            .help(l.helpSnooze7d)
                    }
                    .controlSize(.small)
                    .font(.caption)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.purple.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        }

        if vm.hasNoChargeControl {
            banner(
                l.noChargeControlTitle, icon: "exclamationmark.triangle.fill", .yellow,
                l.noChargeControlNote
            )
        } else if vm.helperOutdated {
            helperActionBanner(
                l.helperUpdateTitle,
                l.helperUpdateNote,
                buttonTitle: vm.helperActionInProgress == .install ? l.installing : l.reinstallNow
            )
        } else if !vm.supportsNativeLimit && !vm.helperConnected {
            helperActionBanner(
                l.helperMissingTitle,
                l.helperMissingNote,
                buttonTitle: vm.helperActionInProgress == .install ? l.installing : l.installNow
            )
        }

        if let error = vm.lastError {
            HStack(alignment: .top, spacing: 6) {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                if vm.needsNotificationSettings {
                    Spacer(minLength: 4)
                    Button(l.openNotificationSettings) { SystemShortcuts.openNotificationSettings() }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .font(.caption2)
                }
            }
        }

        if let banner = vm.statusBanner {
            HStack(spacing: 6) {
                Label(banner.message, systemImage: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = banner.action {
                    Spacer(minLength: 4)
                    switch action {
                    case .revealFile(let url):
                        Button(l.revealInFinder) { SystemShortcuts.revealInFinder(url) }
                            .buttonStyle(.link)
                            .font(.caption2)
                    case .undoPreset:
                        Button(l.undo) { vm.undoLongevityPreset() }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .font(.caption2)
                            .help(l.helpUndoPreset)
                    }
                }
            }
        }

        if let notice = vm.limitNotice {
            Label(notice, systemImage: "arrow.uturn.backward.circle")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func helperActionBanner(_ title: String, _ text: String, buttonTitle: String) -> some View {
        let l = vm.l
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.shield")
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Note(text)
                Button(buttonTitle) { vm.runHelperScript(.install) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .font(.caption)
                    .disabled(vm.helperActionInProgress != nil)
                    .help(l.helpInstallHelper)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
    }

    private func conflictGuideRow(_ item: InstalledConflict, l: L10n) -> some View {
        let scopeText = item.scope == .chargeLimit ? l.scopeChargeLimit : l.scopeLedDischarge
        let scopeColor: Color = item.scope == .chargeLimit ? .orange : .secondary
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(item.displayName)
                    .font(.caption2.weight(.semibold))
                Text(scopeText)
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(scopeColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(scopeColor)
                Spacer()
                Button(vm.copiedConflictID == item.id ? l.copied : l.copyCommand) {
                    vm.copyConflictRemovalCommand(item)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .font(.caption2)
            }
            Note(l.conflictRemovalSteps(item.id))
            Text(item.removalCommand)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .textSelection(.enabled)
        }
        .padding(6)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
    }

    private func banner(_ title: String, icon: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Note(text)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
    }
}
