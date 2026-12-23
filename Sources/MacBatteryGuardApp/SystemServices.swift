import AppKit
import Carbon.HIToolbox
import CoreAudio
import IOKit
import MacBatteryGuardCore
import UserNotifications

/// Shows macOS notifications. Does nothing when the program does not run from an app bundle.
@MainActor
final class Notifier {
    private let center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()

    func requestPermission(_ done: @escaping @MainActor (Bool) -> Void) {
        guard let center else { return done(false) }
        center.requestAuthorization(options: [.alert, .sound]) { allowed, _ in
            Task { @MainActor in done(allowed) }
        }
    }

    func send(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        center?.add(UNNotificationRequest(identifier: title, content: content, trigger: nil))
    }
}

/// Receives `macbatteryguard://` links, also the one that started the app.
@MainActor
final class LinkReceiver: NSObject, NSApplicationDelegate {
    private static var waiting: [URL] = []
    static var onOpen: ((URL) -> Void)? {
        didSet {
            waiting.forEach { onOpen?($0) }
            waiting = []
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let onOpen = Self.onOpen { onOpen(url) } else { Self.waiting.append(url) }
        }
    }
}

/// Locks the screen when the lid closes on a Mac that stays awake, and silences it while the display is off.
@MainActor
final class SystemHooks {
    private var observers: [NSObjectProtocol] = []
    private var didMute = false

    func start(_ wants: @escaping @MainActor () -> (lock: Bool, mute: Bool)) {
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    let (lock, mute) = wants()
                    if lock, Self.isLidClosed { Self.lockScreen() }
                    if mute, Self.setMuted(true) { self?.didMute = true }
                }
            },
            center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.restoreMuteIfNeeded()
                }
            }
        ]
    }

    func restoreMuteIfNeeded() {
        guard didMute else { return }
        didMute = false
        Self.setMuted(false)
    }

    static var isLidClosed: Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, nil, 0)
        return value?.takeRetainedValue() as? Bool ?? false
    }

    /// The call behind the menu's own Lock Screen item. There is no public one.
    static let lockFunction: (@convention(c) () -> Void)? = {
        let path = "/System/Library/PrivateFrameworks/login.framework/login"
        guard let library = dlopen(path, RTLD_NOW), let symbol = dlsym(library, "SACLockScreenImmediate") else {
            return nil
        }
        return unsafeBitCast(symbol, to: (@convention(c) () -> Void).self)
    }()

    private static func lockScreen() { lockFunction?() }

    /// Returns true when this call changed the sound output, so only our own mute is undone.
    @discardableResult
    static func setMuted(_ muted: Bool) -> Bool {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device
        ) == noErr else { return false }
        address.mSelector = kAudioDevicePropertyMute
        address.mScope = kAudioDevicePropertyScopeOutput
        var current: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &current) == noErr,
              (current != 0) != muted else { return false }
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &address, 0, nil, size, &value) == noErr
    }
}

/// Lists the apps that use the most energy, and only measures while someone looks.
@MainActor
final class EnergyMonitor: ObservableObject {
    struct Row: Identifiable {
        let use: EnergyUse
        /// Set when the user may quit it from here.
        let app: NSRunningApplication?
        var id: EnergyUse.ID { use.id }
    }

    @Published private(set) var rows: [Row]?
    @Published private(set) var isRefreshing = false

    func watch(options: @escaping @MainActor () -> (threshold: EnergyThreshold, includeBackground: Bool)) async {
        while !Task.isCancelled {
            // The popup is this app's only window, and it is the key window while it is open.
            if rows == nil || NSApp.keyWindow != nil {
                let config = options()
                await sample(threshold: config.threshold, includeBackground: config.includeBackground)
            }
            try? await Task.sleep(for: .seconds(10))
        }
    }

    func refreshNow(threshold: EnergyThreshold, includeBackground: Bool) {
        Task { await sample(threshold: threshold, includeBackground: includeBackground) }
    }

    private func sample(threshold: EnergyThreshold, includeBackground: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let all = await Task.detached(priority: .utility) { EnergyUse.current() }.value
        let own = Bundle.main.bundlePath
        let minImpact = threshold.minimumImpact
        rows = all
            .filter { $0.impact >= minImpact && $0.path != own && (includeBackground || $0.isAppBundle) }
            .prefix(5)
            .map { Row(use: $0, app: Self.quittable($0)) }
    }

    /// Only regular apps can be asked to quit. The system's own services must not be.
    private static func quittable(_ use: EnergyUse) -> NSRunningApplication? {
        guard use.path.hasSuffix(".app") else { return nil }
        return NSWorkspace.shared.runningApplications.first {
            $0.bundleURL?.path == use.path && $0.activationPolicy == .regular
        }
    }
}

/// Optional global keyboard shortcuts via Carbon `RegisterEventHotKey` (no Accessibility permission needed).
@MainActor
final class GlobalHotkeyManager {
    enum Shortcut: UInt32, CaseIterable {
        case toggleTopUp = 1
        case togglePause = 2
        case toggleAwake = 3
        case toggleLowPower = 4

        var keyCode: UInt32 {
            switch self {
            case .toggleTopUp: return UInt32(kVK_ANSI_T)
            case .togglePause: return UInt32(kVK_ANSI_P)
            case .toggleAwake: return UInt32(kVK_ANSI_A)
            case .toggleLowPower: return UInt32(kVK_ANSI_L)
            }
        }

        var label: String {
            switch self {
            case .toggleTopUp: return "⌃⌥⌘T · Top Up 토글"
            case .togglePause: return "⌃⌥⌘P · 충전 일시정지/재개"
            case .toggleAwake: return "⌃⌥⌘A · 직접 절전 방지 토글"
            case .toggleLowPower: return "⌃⌥⌘L · 저전력 모드 토글"
            }
        }
    }

    private static let signature: OSType = 0x4D42_4744 // 'MBGD'
    private static weak var active: GlobalHotkeyManager?
    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var onTrigger: ((Shortcut) -> Void)?

    /// Registers shortcuts and returns any that could not be registered (e.g. conflict with another app).
    @discardableResult
    func configure(enabled: Bool, onTrigger: @escaping (Shortcut) -> Void) -> [Shortcut] {
        self.onTrigger = onTrigger
        unregisterAll()
        guard enabled else { return [] }
        Self.active = self

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr, hotKeyID.signature == GlobalHotkeyManager.signature,
                      let shortcut = Shortcut(rawValue: hotKeyID.id) else {
                    return OSStatus(eventNotHandledErr)
                }
                Task { @MainActor in
                    GlobalHotkeyManager.active?.onTrigger?(shortcut)
                }
                return noErr
            },
            1,
            &eventSpec,
            nil,
            &handlerRef
        )
        guard status == noErr else { return Shortcut.allCases }

        var failed: [Shortcut] = []
        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        for shortcut in Shortcut.allCases {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: shortcut.rawValue)
            if RegisterEventHotKey(shortcut.keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                hotKeyRefs.append(ref)
            } else {
                failed.append(shortcut)
            }
        }
        return failed
    }

    func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }
}

/// Runs bundled helper scripts directly via macOS's native administrator authorization prompt.
enum HelperScriptRunner {
    enum Outcome: Sendable {
        case succeeded
        case cancelled
        case failed(String)
    }

    /// Resolves a script strictly inside the app bundle (after resolving symlinks) to prevent running arbitrary cwd files as root.
    static func bundledScriptURL(named fileName: String) -> URL? {
        guard let resources = Bundle.main.resourceURL else { return nil }
        let bundleRoot = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        let candidate = resources.appendingPathComponent(fileName).resolvingSymlinksInPath().standardizedFileURL
        guard candidate.path.hasPrefix(bundleRoot + "/"),
              FileManager.default.isReadableFile(atPath: candidate.path) else {
            return nil
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), !isDir.boolValue else {
            return nil
        }
        return candidate
    }

    /// Passes the script path through `argv` and `quoted form of` so there is no shell interpolation.
    static func runElevated(scriptURL: URL) -> Outcome {
        guard FileManager.default.isReadableFile(atPath: scriptURL.path) else {
            return .failed("설치 스크립트를 찾을 수 없습니다.")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e", "on run argv",
            "-e", "do shell script \"/bin/bash \" & quoted form of (item 1 of argv) with administrator privileges",
            "-e", "end run",
            scriptURL.path
        ]
        let stderrPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe
        do {
            try process.run()
        } catch {
            return .failed("관리자 인증 창을 열지 못했습니다: \(error.localizedDescription)")
        }
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus == 0 { return .succeeded }
        let message = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if message.contains("-128") || message.localizedCaseInsensitiveContains("User canceled") {
            return .cancelled
        }
        return .failed(message.isEmpty ? "실행이 완료되지 않았습니다 (코드 \(process.terminationStatus))." : message)
    }
}

enum SystemShortcuts {
    static func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openBatterySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openShortcutsApp() {
        let appURL = URL(fileURLWithPath: "/System/Applications/Shortcuts.app")
        if FileManager.default.fileExists(atPath: appURL.path) {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
        } else if let url = URL(string: "shortcuts://") {
            NSWorkspace.shared.open(url)
        }
    }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
