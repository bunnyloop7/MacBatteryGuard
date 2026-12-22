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
                    }
                }
                Spacer()
                Text(vm.phaseBadgeText)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(vm.phaseBadgeColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(vm.phaseBadgeColor)
            }

            HStack(alignment: .lastTextBaseline, spacing: 14) {
                Text("\(vm.shownPercentage)%")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) {
                        Label(
                            vm.formatTemperature(vm.snapshot.temperatureC),
                            systemImage: "thermometer.medium"
                        )
                        Label(
                            String(format: "%.1fW", abs(vm.snapshot.powerW)),
                            systemImage: vm.snapshot.isCharging ? "bolt.fill" : "powerplug"
                        )
                        if let remaining = vm.remainingText {
                            Label(remaining, systemImage: "clock")
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Text(String(format: "수명 %.1f%%", vm.snapshot.healthPercent))
                        if let rated = vm.snapshot.designCycleCount {
                            Text("사이클 \(vm.snapshot.cycleCount)/\(rated)회")
                        } else {
                            Text("사이클 \(vm.snapshot.cycleCount)회")
                        }
                        Text(vm.backendLabel)
                    }
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }

            if let detail = vm.phaseDetail { Note(detail) }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct BannersSection: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        if !vm.conflicts.isEmpty {
            banner(
                "충돌 앱 감지: \(vm.conflicts.joined(separator: ", "))", icon: "exclamationmark.triangle.fill", .yellow,
                "서로 제한을 덮어쓰지 않도록 멈췄습니다. 해당 앱을 종료하면 다시 바꿀 수 있습니다."
            )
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
                        Button("7일 뒤 알림") { vm.snoozeCalibration(days: 7) }
                            .buttonStyle(.bordered)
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
            banner(
                "확장 제어(Helper)를 다시 설치해 주세요", icon: "lock.shield", .blue,
                "앱과 Helper의 버전이 다릅니다. 설정 탭에서 설치 명령을 복사할 수 있습니다."
            )
        } else if !vm.supportsNativeLimit && !vm.helperConnected {
            banner(
                "충전 제어 Helper 미연결 (모니터링 전용)", icon: "lock.shield", .blue,
                "설정 탭에서 Helper를 한 번 설치하면 충전 제어가 켜집니다."
            )
        }

        if let error = vm.lastError {
            Text(error)
                .font(.caption2)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let status = vm.statusNotice {
            Label(status, systemImage: "checkmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.green)
        }

        if let notice = vm.limitNotice {
            Label(notice, systemImage: "arrow.uturn.backward.circle")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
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
