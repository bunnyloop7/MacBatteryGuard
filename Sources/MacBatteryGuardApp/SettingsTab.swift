import MacBatteryGuardCore
import SwiftUI

struct SettingsTab: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        helperSection
        if vm.helperConnected { chargingOptions }
        menuBarSection
        alertsSection
        hotkeysSection
        sectionsSection
        backupSection
    }

    // MARK: - Helper

    private var helperSection: some View {
        Card(tint: vm.helperConnected ? .green : .blue) {
            HStack {
                Label("확장 제어 (Helper)", systemImage: "lock.shield")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(vm.helperConnected ? "연결됨" : vm.helperOutdated ? "다시 설치 필요" : "설치 안 됨")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(vm.helperConnected ? .green : .secondary)
            }
            Note(vm.supportsNativeLimit
                ? "80–100% 제한은 Helper 없이 됩니다. 80% 미만 제한, Sailing, 발열 보호, 일시정지, 방전, 보정, MagSafe LED, 저전력·고성능 모드 전환에는 관리자 권한으로 도는 Helper가 필요합니다."
                : "이 macOS에서 충전을 제어하려면 관리자 권한으로 도는 Helper가 필요합니다.")
            HStack(spacing: 8) {
                copyButton(.install, vm.helperConnected ? "다시 설치 명령 복사" : "설치 명령 복사")
                if vm.helperConnected || vm.helperOutdated { copyButton(.uninstall, "제거 명령 복사") }
            }
            Note("복사한 명령을 터미널에 붙여 넣고 암호를 입력해 주세요.")
        }
    }

    private func copyButton(_ script: AppViewModel.HelperScript, _ title: String) -> some View {
        let isCopied = vm.copiedScript == script
        return Button {
            vm.copyHelperCommand(script)
        } label: {
            Label(isCopied ? "복사됨" : title, systemImage: isCopied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .font(.caption)
    }

    private var chargingOptions: some View {
        Card {
            Text("충전 추가 설정")
                .font(.caption.weight(.semibold))
            Picker("MagSafe LED", selection: Binding(
                get: { vm.settings.ledMode(for: vm.capabilities?.chargeBackend ?? .unsupported) },
                set: {
                    vm.settings.extra.led = $0
                    vm.persistAndSyncSettings()
                }
            )) {
                Text("macOS 기본").tag(LEDMode.system)
                Text("충전 상태 표시").tag(LEDMode.status)
                Text("항상 끄기").tag(LEDMode.off)
            }
            if vm.capabilities?.canDischarge == true {
                Toggle("제한보다 높으면 제한까지 배터리 쓰기", isOn: Binding(
                    get: { vm.settings.extra.drainsToLimit ?? (vm.capabilities?.chargeBackend == .macOSLimit) },
                    set: {
                        vm.settings.extra.drainsToLimit = $0
                        vm.persistAndSyncSettings()
                    }
                ))
            }
            Picker("Top Up 100% 자동 해제", selection: vm.binding(\.extra.topUpAutoCancelHours)) {
                Text("충전기 분리 시까지 유지").tag(0)
                Text("100% 도달 2시간 후 복귀").tag(2)
                Text("100% 도달 4시간 후 복귀").tag(4)
                Text("100% 도달 8시간 후 복귀").tag(8)
            }
            if vm.capabilities?.chargeBackend == .macOSLimit {
                Picker("macOS 자동 보정 후", selection: vm.binding(\.extra.afterMacOSCalibration)) {
                    ForEach(AfterMacOSCalibrationAction.allCases, id: \.self) {
                        Text($0.title).tag($0)
                    }
                }
            }
            Toggle("맥이 잠자는 동안 충전 멈추기", isOn: vm.binding(\.extra.pausesChargingAsleep))
            if vm.capabilities?.chargeBackend == .macOSLimit {
                Toggle("앱을 종료하면 충전 멈추기", isOn: vm.binding(\.extra.pausesChargingWithoutApp))
            }
            Toggle(
                "\(vm.settings.effectivePolicy.calibrationIntervalDays)일마다 자동 보정",
                isOn: Binding(
                    get: { vm.settings.manualAutoCalibrationEnabled },
                    set: { vm.setAutoCalibration($0) }
                )
            )
            if vm.settings.mode == .manual, vm.settings.manualAutoCalibrationEnabled {
                Picker("보정 간격", selection: vm.binding(\.manualCalibrationIntervalDays)) {
                    ForEach([14, 30, 60, 90], id: \.self) { Text("\($0)일").tag($0) }
                }
            }
            Note("보정은 충전기를 꽂은 채 100% → 15% → 100%를 거쳐 제한으로 돌아가며, 몇 시간 걸립니다. Apple Silicon 맥은 전원을 완전히 끄면 하드웨어 특성상 충전 제한이 유지되지 않습니다.")
        }
        .font(.caption)
        .controlSize(.small)
    }

    // MARK: - Appearance

    private var menuBarSection: some View {
        Card {
            Text("메뉴 막대 · 표시")
                .font(.caption.weight(.semibold))
            Picker("표시", selection: vm.binding(\.extra.menuBarStyle)) {
                Text("아이콘 + 잔량").tag(MenuBarStyle.iconAndPercent)
                Text("아이콘만").tag(MenuBarStyle.icon)
                Text("잔량만").tag(MenuBarStyle.percent)
            }
            Toggle("충전 제한 함께 표시 (예: 78%/80%)", isOn: vm.binding(\.extra.menuBarShowsLimit))
            Toggle("배터리 온도 표시", isOn: vm.binding(\.extra.menuBarShowsTemperature))
            Toggle("사용 전력 표시 (W)", isOn: vm.binding(\.extra.menuBarShowsPower))
            Toggle("남은 시간 표시", isOn: vm.binding(\.extra.menuBarShowsTime))
            Toggle("하드웨어 잔량으로 표시", isOn: vm.binding(\.extra.usesHardwarePercentage))
            Toggle("온도를 화씨(°F)로 표시", isOn: vm.binding(\.extra.usesFahrenheit))
            if vm.settings.extra.usesHardwarePercentage {
                Note("배터리가 직접 잰 값이라 macOS 표시와 몇 % 다를 수 있습니다. 충전 제한은 macOS 값을 기준으로 합니다.")
            }
        }
        .font(.caption)
        .controlSize(.small)
    }

    private var alertsSection: some View {
        Card {
            Text("알림")
                .font(.caption.weight(.semibold))
            ForEach(AlertKind.allCases, id: \.self) { kind in
                Toggle(label(kind), isOn: Binding(
                    get: { vm.settings.extra.alerts.contains(kind) },
                    set: { vm.setAlert(kind, $0) }
                ))
            }
            Divider()
            Picker("배터리 부족 기준", selection: vm.binding(\.extra.lowBatteryAlertLevel)) {
                ForEach([10, 15, 20, 25, 30], id: \.self) { Text("\($0)% 이하").tag($0) }
            }
            Picker("배터리 고온 기준", selection: vm.binding(\.extra.hotAlertC)) {
                ForEach([36.0, 38.0, 40.0, 42.0, 45.0], id: \.self) {
                    Text("\(vm.formatTemperature($0, decimals: 0)) 이상").tag($0)
                }
            }
        }
        .font(.caption)
        .controlSize(.small)
    }

    private func label(_ kind: AlertKind) -> String {
        switch kind {
        case .lowBattery: return "\(kind.title) (\(vm.settings.extra.lowBatteryAlertLevel)% 이하)"
        case .hot: return "\(kind.title) (\(vm.formatTemperature(vm.settings.extra.hotAlertC, decimals: 0)) 이상)"
        default: return kind.title
        }
    }

    private var hotkeysSection: some View {
        Card {
            Text("전역 단축키")
                .font(.caption.weight(.semibold))
            Toggle("전역 단축키 사용 (손쉬운 사용 권한 불필요)", isOn: vm.binding(\.extra.globalHotkeysEnabled))
            if vm.settings.extra.globalHotkeysEnabled {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(GlobalHotkeyManager.Shortcut.allCases, id: \.rawValue) { shortcut in
                        Text(shortcut.label)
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
        Card {
            Text("배터리 탭에 보일 항목")
                .font(.caption.weight(.semibold))
            ForEach(HomeSection.allCases, id: \.self) { section in
                Toggle(section.title, isOn: Binding(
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
        .font(.caption)
    }

    private var backupSection: some View {
        Card {
            Text("백업 · 데이터 내보내기")
                .font(.caption.weight(.semibold))
            HStack(spacing: 6) {
                Button("설정 내보내기") { vm.exportSettingsJSON() }
                Button("설정 가져오기") { vm.importSettingsJSON() }
                Button("기록 CSV") { vm.exportHistoryCSV() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .font(.caption)
            Note("모든 충전 규칙·예약·알림 설정을 JSON으로 백업하거나 배터리 잔량·온도·수명 기록을 CSV로 저장합니다.")
        }
    }
}
