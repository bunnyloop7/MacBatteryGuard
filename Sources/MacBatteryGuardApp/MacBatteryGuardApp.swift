import AppKit
import MacBatteryGuardCore
import SwiftUI

@main
enum Main {
    static func main() {
        LidSleepHold.runHolderIfRequested()
        MacBatteryGuardApp.main()
    }
}

struct MacBatteryGuardApp: App {
    @NSApplicationDelegateAdaptor(LinkReceiver.self) private var linkReceiver
    @StateObject private var vm = AppViewModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverContentView(vm: vm)
                .frame(width: 364)
        } label: {
            HStack(spacing: 4) {
                if vm.settings.extra.menuBarStyle != .percent {
                    Image(systemName: vm.menuBarSymbol)
                }
                if !vm.menuBarText.isEmpty {
                    Text(vm.menuBarText)
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

private enum PopoverTab: String, CaseIterable {
    case battery = "배터리"
    case awake = "절전 방지"
    case automation = "자동화"
    case settings = "설정"
}

private struct PopoverContentView: View {
    @ObservedObject var vm: AppViewModel
    private let tab = State(initialValue: PopoverTab.battery)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HeaderCard(vm: vm)
                BannersSection(vm: vm)
                Picker("탭", selection: tab.projectedValue) {
                    ForEach(PopoverTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                switch tab.wrappedValue {
                case .battery: BatteryTab(vm: vm)
                case .awake: AwakeTab(vm: vm)
                case .automation: AutomationTab(vm: vm)
                case .settings: SettingsTab(vm: vm)
                }
                footer
            }
            .padding(14)
        }
        .frame(maxHeight: 640)
        // A ScrollView has no height of its own, so the menu bar popup would collapse to a thin line.
        .fixedSize(horizontal: false, vertical: true)
    }

    private var footer: some View {
        HStack {
            Toggle("로그인 시 실행", isOn: Binding(
                get: { vm.launchAtLogin },
                set: { vm.toggleLaunchAtLogin($0) }
            ))
            .font(.caption)
            .toggleStyle(.checkbox)

            Spacer()

            Button(vm.supportsNativeLimit ? "종료" : "안전 종료") {
                vm.quitSafely()
            }
            .font(.caption)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.top, 2)
    }
}

// MARK: - Shared Pieces

// Views keep `State` values by hand: `@State` is a macro whose plugin ships only with the full Xcode.

/// The rounded box every group of controls sits in.
struct Card<Content: View>: View {
    var tint: Color?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                tint.map { AnyShapeStyle($0.opacity(0.1)) } ?? AnyShapeStyle(.quaternary.opacity(0.35)),
                in: RoundedRectangle(cornerRadius: 10)
            )
    }
}

/// Small explanatory text that wraps instead of being cut off.
struct Note: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension AppViewModel {
    /// A binding that saves the change and tells the helper about it.
    func binding<Value>(_ path: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: path] },
            set: {
                self.settings[keyPath: path] = $0
                self.persistAndSyncSettings()
            }
        )
    }
}
