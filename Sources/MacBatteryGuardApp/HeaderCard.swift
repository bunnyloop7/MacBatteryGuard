import MacBatteryGuardCore
import SwiftUI

struct HeaderCard: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.shield.fill")
                        .foregroundStyle(.green)
                    Text("MacBatteryGuard")
                        .font(.headline)
                    if vm.activePowerMode != .automatic {
                        Text(vm.activePowerMode.title)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (vm.activePowerMode == .lowPower ? Color.yellow : Color.purple).opacity(0.18),
                                in: Capsule()
                            )
                            .foregroundStyle(vm.activePowerMode == .lowPower ? .orange : .purple)
                            .help(vm.activePowerMode == .lowPower
                                ? "현재 macOS 저전력 모드가 켜져 있어 전력 소비를 줄입니다."
                                : "현재 macOS 고성능 모드가 켜져 있어 냉각·성능을 최대로 유지합니다.")
                    }
                }
                Spacer()
                Text(vm.phaseBadgeText)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(vm.phaseBadgeColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(vm.phaseBadgeColor)
                    .help(vm.phaseDetail ?? "현재 배터리 충전 및 보호 상태입니다.")
            }

            HStack(alignment: .lastTextBaseline, spacing: 14) {
                Text("\(vm.shownPercentage)%")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .help(vm.settings.extra.usesHardwarePercentage
                        ? "배터리 칩이 직접 측정한 원시 잔량입니다."
                        : "macOS가 표시하는 현재 배터리 잔량입니다.")

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) {
                        Label(
                            vm.formatTemperature(vm.snapshot.temperatureC),
                            systemImage: "thermometer.medium"
                        )
                        .help("현재 배터리 팩 온도입니다. 36°C 이상 고온 충전은 수명 저하를 가속합니다.")
                        Label(
                            String(format: "%.1fW", abs(vm.snapshot.powerW)),
                            systemImage: vm.snapshot.isCharging ? "bolt.fill" : "powerplug"
                        )
                        .help(vm.snapshot.isCharging
                            ? "배터리로 들어가는 실시간 충전 전력입니다."
                            : "배터리에서 나가는 실시간 방전 전력입니다.")
                        if let remaining = vm.remainingText {
                            Label(remaining, systemImage: "clock")
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Text(String(format: "수명 %.1f%%", vm.snapshot.healthPercent))
                            .help("공장 설계 용량(\(vm.snapshot.designCapacityMAh) mAh) 대비 현재 최대 충전 용량(\(vm.snapshot.maxCapacityMAh) mAh) 비율입니다.")
                        if let rated = vm.snapshot.designCycleCount {
                            Text("사이클 \(vm.snapshot.cycleCount)/\(rated)회")
                                .help("누적 완전 충방전 횟수 / Apple 설계 수명 기준(\(rated)회)입니다.")
                        } else {
                            Text("사이클 \(vm.snapshot.cycleCount)회")
                                .help("누적 완전 충방전 횟수입니다.")
                        }
                        Text(vm.backendLabel)
                            .help("현재 사용 중인 충전 제어 방식입니다.")
                    }
                    .font(.caption2)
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
        let isActive = vm.isMaxLongevityPresetActive
        return Button {
            vm.applyMaxLongevityPreset()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isActive ? "checkmark.seal.fill" : "sparkles")
                Text(isActive ? "수명 극대화 세팅 적용 중" : "원클릭 수명 극대화 자동 세팅")
                    .font(.caption.weight(.medium))
                Spacer()
                if !isActive {
                    Text("추천 적용")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background((isActive ? Color.green : Color.accentColor).opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(isActive ? Color.green : Color.primary)
        }
        .buttonStyle(.plain)
        .disabled(vm.isApplyingLimit || !vm.conflicts.isEmpty)
        .help("복잡한 설정 없이 한 번에 배터리 수명을 최대화합니다: 80% 상한 · 70–80% Sailing · 36°C 발열 보호 · 수면 중 충전 멈춤 · Top Up 4시간 자동 복귀 · 20% 저전력 전환 · 과열/저배터리 안전 해제 · 핵심 보호 알림")
    }
}

struct BannersSection: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        if !vm.conflicts.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 6) {
                    Text("충돌 앱 감지: \(vm.conflicts.joined(separator: ", "))")
                        .font(.caption.weight(.semibold))
                    Note("서로 충전 제한을 덮어쓰지 않도록 제어를 멈췄습니다.")
                    Button("충돌 앱 종료") { vm.terminateConflictApps() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .font(.caption)
                        .help("감지된 다른 배터리 제어 앱에 정상 종료를 요청합니다.")
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        }

        if vm.isSlowCharger {
            banner(
                "충전기 출력 부족", icon: "bolt.trianglebadge.exclamationmark.fill", .orange,
                String(
                    format: "충전기가 연결되어 있지만 현재 소비 전력이 더 커서 배터리가 %.1fW로 소모되고 있습니다.",
                    abs(vm.snapshot.powerW)
                )
            )
        }

        if vm.isCalibrationDueBannerVisible {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundStyle(.purple)
                VStack(alignment: .leading, spacing: 6) {
                    Text("배터리 보정 권장")
                        .font(.caption.weight(.semibold))
                    Note("마지막 보정 이후 \(vm.settings.effectivePolicy.calibrationIntervalDays)일이 지났습니다. 잔량 정확도를 유지하려면 보정을 진행해 주세요.")
                    HStack(spacing: 6) {
                        Button("지금 보정") { vm.toggleCalibration() }
                            .buttonStyle(.borderedProminent)
                            .tint(.purple)
                            .help("충전기를 꽂은 채 100%→15%→100%→제한 순서로 잔량 센서를 보정합니다.")
                        Button("7일 뒤 알림") { vm.snoozeCalibration(days: 7) }
                            .buttonStyle(.bordered)
                            .help("보정 권장 알림을 7일 동안 숨깁니다.")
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
                "이 macOS에서는 충전을 제어할 수 없습니다", icon: "exclamationmark.triangle.fill", .yellow,
                "충전 제한 방식이 바뀐 것 같습니다. 앱을 업데이트해야 하며, 절전 방지와 배터리 정보는 그대로 동작합니다."
            )
        } else if vm.helperOutdated {
            helperActionBanner(
                "확장 제어(Helper) 업데이트 필요",
                "앱과 Helper 버전이 다릅니다. 관리자 인증 한 번으로 바로 업데이트할 수 있습니다.",
                buttonTitle: vm.helperActionInProgress == .install ? "설치 중..." : "지금 다시 설치"
            )
        } else if !vm.supportsNativeLimit && !vm.helperConnected {
            helperActionBanner(
                "충전 제어 Helper 미연결 (모니터링 전용)",
                "관리자 인증 한 번으로 Helper를 설치하면 충전 제어가 바로 켜집니다.",
                buttonTitle: vm.helperActionInProgress == .install ? "설치 중..." : "지금 설치"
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
                    Button("알림 설정 열기") { SystemShortcuts.openNotificationSettings() }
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
                        Button("Finder에서 보기") { SystemShortcuts.revealInFinder(url) }
                            .buttonStyle(.link)
                            .font(.caption2)
                    case .undoPreset:
                        Button("되돌리기") { vm.undoMaxLongevityPreset() }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .font(.caption2)
                            .help("방금 적용한 수명 극대화 세팅 직전의 설정으로 복원합니다.")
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
        HStack(alignment: .top, spacing: 8) {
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
                    .help("macOS 관리자 암호 또는 Touch ID 인증으로 확장 제어 Helper를 바로 설치합니다.")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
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
