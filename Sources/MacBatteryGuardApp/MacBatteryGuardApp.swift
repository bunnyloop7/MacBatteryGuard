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

private struct HeaderHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct FooterHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct PopoverContentView: View {
    @ObservedObject var vm: AppViewModel
    private let tab = State(initialValue: PopoverTab.battery)
    private let screenHeightState = State(initialValue: PopoverContentView.activeScreenVisibleHeight())
    private let headerHeightState = State(initialValue: CGFloat(190))
    private let contentHeightState = State(initialValue: CGFloat(540))
    private let footerHeightState = State(initialValue: CGFloat(42))

    private static func activeScreenVisibleHeight() -> CGFloat {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        return screen?.visibleFrame.height ?? 900
    }

    private var popoverMaxHeight: CGFloat {
        min(840, max(640, (screenHeightState.wrappedValue - 64).rounded(.down)))
    }

    private var scrollHeight: CGFloat {
        let chrome = headerHeightState.wrappedValue + footerHeightState.wrappedValue + 2
        let available = max(240, popoverMaxHeight - chrome)
        return min(max(120, contentHeightState.wrappedValue), available)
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
            .background(measureHeight(HeaderHeightKey.self))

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
                .background(measureHeight(ContentHeightKey.self))
            }
            .id(tab.wrappedValue)
            .frame(height: scrollHeight)

            Divider()

            footer(l)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(measureHeight(FooterHeightKey.self))
        }
        .onPreferenceChange(HeaderHeightKey.self) { height in
            if height > 0, abs(headerHeightState.wrappedValue - height) > 0.5 {
                headerHeightState.wrappedValue = height
            }
        }
        .onPreferenceChange(ContentHeightKey.self) { height in
            if height > 0, abs(contentHeightState.wrappedValue - height) > 0.5 {
                contentHeightState.wrappedValue = height
            }
        }
        .onPreferenceChange(FooterHeightKey.self) { height in
            if height > 0, abs(footerHeightState.wrappedValue - height) > 0.5 {
                footerHeightState.wrappedValue = height
            }
        }
        .environment(\.locale, vm.settings.extra.language.locale)
        // Gives the MenuBarExtra window an exact height matching sticky chrome + active scroll viewport.
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            screenHeightState.wrappedValue = Self.activeScreenVisibleHeight()
            vm.refresh()
        }
    }

    private func measureHeight<K: PreferenceKey>(_ key: K.Type) -> some View where K.Value == CGFloat {
        GeometryReader { proxy in
            Color.clear.preference(key: key, value: proxy.size.height)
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
