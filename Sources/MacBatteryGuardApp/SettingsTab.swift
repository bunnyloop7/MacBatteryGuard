import MacBatteryGuardCore
import SwiftUI

struct SettingsTab: View {
    @ObservedObject var vm: AppViewModel
    private let menuBarExpandedState = State(initialValue: false)
    private let alertsExpandedState = State(initialValue: false)
    private let sectionsExpandedState = State(initialValue: false)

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
        let busy = vm.helperActionInProgress != nil
        return Card(tint: vm.helperConnected ? .green : .blue) {
            HStack {
                Label("확장 제어 (Helper)", systemImage: "lock.shield")
                    .font(.caption.weight(.semibold))
                    .help("50–79% 제한, Sailing, 발열 보호, 일시정지, 방전, 보정, MagSafe LED, 전원 모드 전환을 담당하는 백그라운드 서비스입니다.")
                Spacer()
                Text(vm.helperConnected ? "연결됨" : vm.helperOutdated ? "업데이트 필요" : "설치 안 됨")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(vm.helperConnected ? .green : .secondary)
            }
            Note(vm.supportsNativeLimit
                ? "80–100% 제한은 Helper 없이 되며, 80% 미만·Sailing·발열 보호·방전·보정·전원 모드에는 Helper가 필요합니다."
                : "이 macOS에서 충전을 제어하려면 관리자 권한 Helper가 필요합니다.")
            HStack(spacing: 6) {
                Button {
                    vm.runHelperScript(.install)
                } label: {
                    Label(
                        vm.helperActionInProgress == .install
                            ? "설치 중..."
                            : (vm.helperConnected ? "다시 설치" : "바로 설치"),
                        systemImage: "arrow.down.circle"
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
                .help("터미널 없이 macOS 관리자 암호 또는 Touch ID 창으로 Helper를 바로 설치·업데이트합니다.")

                if vm.helperConnected || vm.helperOutdated {
                    Button {
                        vm.runHelperScript(.uninstall)
                    } label: {
                        Text(vm.helperActionInProgress == .uninstall ? "제거 중..." : "제거")
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy)
                    .help("Helper를 안전하게 제거하고 macOS 충전 제한을 시스템 설정에서 조절 가능한 80% 이상으로 복원합니다.")
                }

                Spacer(minLength: 0)

                Menu {
                    Button("설치 명령 복사") { vm.copyHelperCommand(.install) }
                    Button("제거 명령 복사") { vm.copyHelperCommand(.uninstall) }
                    Divider()
                    Button("macOS 배터리 설정 열기") { SystemShortcuts.openBatterySettings() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("터미널용 수동 명령을 복사하거나 macOS 시스템 설정 → 배터리를 엽니다.")
            }
            .controlSize(.small)
            .font(.caption)
            if let copied = vm.copiedScript {
                Note(copied == .install ? "설치 명령을 클립보드에 복사했습니다." : "제거 명령을 클립보드에 복사했습니다.")
            }
        }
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
            .help("MagSafe 충전기 불빛을 macOS 기본값에 맡기거나 충전(주황)·유지(초록)·방전(꺼짐)에 맞춰 표시합니다.")
            if vm.capabilities?.canDischarge == true {
                Toggle("제한보다 높으면 제한까지 배터리 쓰기", isOn: Binding(
                    get: { vm.settings.extra.drainsToLimit ?? (vm.capabilities?.chargeBackend == .macOSLimit) },
                    set: {
                        vm.settings.extra.drainsToLimit = $0
                        vm.persistAndSyncSettings()
                    }
                ))
                .help("현재 잔량이 설정한 충전 상한보다 높으면 충전기를 꽂아 두어도 상한까지 배터리를 먼저 사용합니다.")
            }
            Picker("Top Up 100% 자동 해제", selection: vm.binding(\.extra.topUpAutoCancelHours)) {
                Text("충전기 분리 시까지 유지").tag(0)
                Text("100% 도달 2시간 후 복귀").tag(2)
                Text("100% 도달 4시간 후 복귀").tag(4)
                Text("100% 도달 8시간 후 복귀").tag(8)
            }
            .help("외출용 Top Up으로 100%가 된 뒤 충전기를 빼지 않고 방치해도 지정 시간 후 원래 제한으로 자동 복귀합니다.")
            if vm.capabilities?.chargeBackend == .macOSLimit {
                Picker("macOS 자동 보정 후", selection: vm.binding(\.extra.afterMacOSCalibration)) {
                    ForEach(AfterMacOSCalibrationAction.allCases, id: \.self) {
                        Text($0.title).tag($0)
                    }
                }
                .help("macOS가 잔량 측정을 위해 스스로 100%까지 충전한 뒤 제한으로 방전할지, 유지할지, 전체 보정을 이어갈지 정합니다.")
            }
            Toggle("맥이 잠자는 동안 충전 멈추기", isOn: vm.binding(\.extra.pausesChargingAsleep))
                .help("맥이 잠자기에 들어갈 때 현재 잔량에서 충전을 멈춰 밤사이 과충전을 막습니다.")
            if vm.capabilities?.chargeBackend == .macOSLimit {
                Toggle("앱을 종료하면 충전 멈추기", isOn: vm.binding(\.extra.pausesChargingWithoutApp))
                    .help("메뉴바 앱이 종료되어 있는 동안 Helper가 추가 충전을 막아 현재 잔량을 유지합니다.")
            }
            Toggle(
                "\(vm.settings.effectivePolicy.calibrationIntervalDays)일마다 자동 보정",
                isOn: Binding(
                    get: { vm.settings.manualAutoCalibrationEnabled },
                    set: { vm.setAutoCalibration($0) }
                )
            )
            .help("충전기가 연결된 상태에서 정해진 주기가 지나면 자동으로 4단계 배터리 보정을 시작합니다.")
            if vm.settings.mode == .manual, vm.settings.manualAutoCalibrationEnabled {
                Picker("보정 간격", selection: vm.binding(\.manualCalibrationIntervalDays)) {
                    ForEach([14, 30, 60, 90], id: \.self) { Text("\($0)일").tag($0) }
                }
            }
            Note("Apple Silicon 맥은 전원을 완전히 끄면 하드웨어 특성상 충전 제한이 유지되지 않습니다.")
        }
        .font(.caption)
        .controlSize(.small)
    }

    // MARK: - Appearance

    private var menuBarSection: some View {
        Card {
            DisclosureGroup("메뉴 막대 · 표시", isExpanded: menuBarExpandedState.projectedValue) {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("표시", selection: vm.binding(\.extra.menuBarStyle)) {
                        Text("아이콘 + 잔량").tag(MenuBarStyle.iconAndPercent)
                        Text("아이콘만").tag(MenuBarStyle.icon)
                        Text("잔량만").tag(MenuBarStyle.percent)
                    }
                    Toggle("충전 제한 함께 표시 (예: 78%/80%)", isOn: vm.binding(\.extra.menuBarShowsLimit))
                        .help("메뉴 막대에 현재 충전 상한을 함께 보여줍니다.")
                    Toggle("배터리 온도 표시", isOn: vm.binding(\.extra.menuBarShowsTemperature))
                        .help("메뉴 막대에 실시간 배터리 온도를 표시합니다.")
                    Toggle("사용 전력 표시 (W)", isOn: vm.binding(\.extra.menuBarShowsPower))
                        .help("메뉴 막대에 현재 맥 시스템 소비 전력(W)을 표시합니다.")
                    Toggle("남은 시간 표시", isOn: vm.binding(\.extra.menuBarShowsTime))
                        .help("메뉴 막대에 제한 도달 또는 방전까지 남은 예상 시간을 표시합니다.")
                    Toggle("하드웨어 잔량으로 표시", isOn: vm.binding(\.extra.usesHardwarePercentage))
                        .help("macOS 보정값이 아닌 배터리 칩의 원시 잔량을 표시합니다. 충전 제한 기준은 macOS 값 그대로입니다.")
                    Toggle("온도를 화씨(°F)로 표시", isOn: vm.binding(\.extra.usesFahrenheit))
                }
                .padding(.top, 6)
            }
            .font(.caption.weight(.semibold))
        }
        .font(.caption)
        .controlSize(.small)
    }

    private var alertsSection: some View {
        let count = vm.settings.extra.alerts.count
        return Card {
            DisclosureGroup("알림 (\(count)개 켜짐)", isExpanded: alertsExpandedState.projectedValue) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(AlertKind.allCases, id: \.self) { kind in
                        Toggle(label(kind), isOn: Binding(
                            get: { vm.settings.extra.alerts.contains(kind) },
                            set: { vm.setAlert(kind, $0) }
                        ))
                        .help(alertTip(kind))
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
                    Button("macOS 알림 설정 열기") { SystemShortcuts.openNotificationSettings() }
                        .buttonStyle(.link)
                        .font(.caption2)
                        .help("알림이 뜨지 않을 때 시스템 설정의 알림 권한 화면으로 바로 이동합니다.")
                }
                .padding(.top, 6)
            }
            .font(.caption.weight(.semibold))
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

    private func alertTip(_ kind: AlertKind) -> String {
        switch kind {
        case .limitReached: return "배터리가 설정한 충전 상한에 도달했을 때 알립니다."
        case .topUpComplete: return "외출용 Top Up이 100% 충전 완료되었을 때 알립니다."
        case .lowBattery: return "충전기 없이 사용 중 잔량이 설정 기준 이하로 떨어질 때 알립니다."
        case .hot: return "배터리 온도가 설정 기준 이상으로 높아질 때 알립니다."
        case .thermalPaused: return "발열 보호가 작동해 충전을 일시 정지했을 때 알립니다."
        case .calibrationDue: return "마지막 보정 이후 권장 주기가 지났을 때 알립니다."
        case .calibrationComplete: return "4단계 배터리 보정이 완료되었을 때 알립니다."
        case .slowCharger: return "충전기 연결 중 소비 전력이 더 커서 배터리가 줄어들 때 알립니다."
        case .awakeEnded: return "직접 절전 방지가 시간 만료나 안전 조건으로 종료될 때 알립니다."
        case .schedule: return "예약해 둔 자동화 규칙이 실행되었을 때 알립니다."
        }
    }

    private var hotkeysSection: some View {
        Card {
            Toggle("전역 단축키 사용", isOn: vm.binding(\.extra.globalHotkeysEnabled))
                .font(.caption.weight(.semibold))
                .help("다른 앱을 쓰는 중에도 단축키로 Top Up·일시정지·절전 방지·저전력 모드를 바로 전환합니다(손쉬운 사용 권한 불필요).")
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
        let visibleCount = HomeSection.allCases.count - vm.settings.extra.hiddenSections.count
        return Card {
            DisclosureGroup("배터리 탭 항목 표시 (\(visibleCount)/\(HomeSection.allCases.count))", isExpanded: sectionsExpandedState.projectedValue) {
                VStack(alignment: .leading, spacing: 6) {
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
                .padding(.top, 6)
            }
            .font(.caption.weight(.semibold))
        }
        .font(.caption)
    }

    private var backupSection: some View {
        Card {
            Text("백업 · 데이터 내보내기")
                .font(.caption.weight(.semibold))
            HStack(spacing: 6) {
                Button("설정 내보내기") { vm.exportSettingsJSON() }
                    .help("현재 모든 충전 규칙·예약·알림 설정을 JSON 파일로 백업합니다.")
                Button("설정 가져오기") { vm.importSettingsJSON() }
                    .help("백업해 둔 JSON 설정 파일을 불러와 바로 적용합니다.")
                Button("기록 CSV") { vm.exportHistoryCSV() }
                    .help("최근 7일 잔량·온도·전력 및 일별 수명 추이를 CSV 파일로 저장합니다.")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .font(.caption)
        }
    }
}
