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
    /// Not observed here: macOS redraws the menu bar item whenever this struct is evaluated again.
    private let vm = AppViewModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverContentView(vm: vm)
                .frame(width: 364)
        } label: {
            MenuBarLabel(item: vm.menuBarItem)
        }
        .menuBarExtraStyle(.window)
    }
}

/// What the menu bar shows. Changes far less often than the readings behind it.
@MainActor
final class MenuBarItem: ObservableObject {
    struct Content: Equatable {
        var symbol: String?
        var awakeSymbol: String?
        var text = ""
    }

    @Published private(set) var content = Content(symbol: "battery.100percent")

    func show(_ new: Content) {
        if content != new { content = new }
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var item: MenuBarItem

    var body: some View {
        HStack(spacing: 4) {
            if let symbol = item.content.symbol { Image(systemName: symbol) }
            if let awakeSymbol = item.content.awakeSymbol {
                Image(systemName: awakeSymbol)
                    .imageScale(.small)
            }
            if !item.content.text.isEmpty {
                Text(item.content.text)
                    .monospacedDigit()
            }
        }
    }
}

private enum PopoverTab: CaseIterable {
    case battery
    case awake
    case automation
    case settings

    func title(_ l: L10n) -> String {
        switch self {
        case .battery: return l.tabBattery
        case .awake: return l.tabAwake
        case .automation: return l.tabAutomation
        case .settings: return l.tabSettings
        }
    }
}

private struct PopoverContentView: View {
    @ObservedObject var vm: AppViewModel
    private let tab = State(initialValue: PopoverTab.battery)
    private let screenHeightState = State(initialValue: PopoverContentView.activeScreenVisibleHeight())

    private static func activeScreenVisibleHeight() -> CGFloat {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        return screen?.visibleFrame.height ?? 900
    }

    private var popoverHeight: CGFloat {
        min(820, max(640, (screenHeightState.wrappedValue - 80).rounded(.down)))
    }

    var body: some View {
        let l = vm.l
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HeaderCard(vm: vm)
                BannersSection(vm: vm)
                Picker("Tab", selection: tab.projectedValue) {
                    ForEach(PopoverTab.allCases, id: \.self) { Text($0.title(l)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .fixedSize(horizontal: false, vertical: true)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch tab.wrappedValue {
                    case .battery: BatteryTab(vm: vm)
                    case .awake: AwakeTab(vm: vm)
                    case .automation: AutomationTab(vm: vm)
                    case .settings: SettingsTab(vm: vm)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .id(tab.wrappedValue)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            footer(l)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Keep one constant window height across all tabs so macOS never shifts the MenuBarExtra top edge.
        .frame(height: popoverHeight)
        .environment(\.locale, vm.settings.extra.language.locale)
        .onAppear {
            let latest = Self.activeScreenVisibleHeight()
            if abs(latest - screenHeightState.wrappedValue) > 10 {
                screenHeightState.wrappedValue = latest
            }
            vm.refresh()
        }
    }

    private func footer(_ l: L10n) -> some View {
        HStack(spacing: 8) {
            Toggle(l.launchAtLogin, isOn: Binding(
                get: { vm.launchAtLogin },
                set: { vm.toggleLaunchAtLogin($0) }
            ))
            .font(.caption)
            .toggleStyle(.checkbox)

            Spacer()

            Menu {
                ForEach(AppLanguage.allCases, id: \.self) { lang in
                    Button {
                        vm.settings.extra.language = lang
                        vm.persistAndSyncSettings()
                    } label: {
                        if vm.settings.extra.language == lang {
                            Label(lang.nativeName, systemImage: "checkmark")
                        } else {
                            Text(lang.nativeName)
                        }
                    }
                }
            } label: {
                Label(vm.settings.extra.language.rawValue.uppercased(), systemImage: "globe")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(l.helpLanguage)

            Button(vm.supportsNativeLimit ? l.quit : l.safeQuit) {
                vm.quitSafely()
            }
            .font(.caption)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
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
