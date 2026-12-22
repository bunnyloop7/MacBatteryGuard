import AppKit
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
final class LinkReceiver: NSObject {
    static let shared = LinkReceiver()
    private var waiting: [URL] = []
    var onOpen: ((URL) -> Void)? {
        didSet {
            waiting.forEach { onOpen?($0) }
            waiting = []
        }
    }

    func register() {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(open(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc private func open(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let url = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue.flatMap(URL.init(string:))
        else { return }
        if let onOpen { onOpen(url) } else { waiting.append(url) }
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
                    guard self?.didMute == true else { return }
                    self?.didMute = false
                    Self.setMuted(false)
                }
            }
        ]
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

    func watch() async {
        while !Task.isCancelled {
            // The popup is this app's only window, and it is the key window while it is open.
            if rows == nil || NSApp.keyWindow != nil {
                let all = await Task.detached(priority: .utility) { EnergyUse.current() }.value
                let own = Bundle.main.bundlePath
                rows = all.filter { $0.impact >= EnergyUse.significant && $0.path != own }.prefix(5)
                    .map { Row(use: $0, app: Self.quittable($0)) }
            }
            try? await Task.sleep(for: .seconds(10))
        }
    }

    /// Only regular apps can be asked to quit. The system's own services must not be.
    private static func quittable(_ use: EnergyUse) -> NSRunningApplication? {
        guard use.path.hasSuffix(".app") else { return nil }
        return NSWorkspace.shared.runningApplications.first {
            $0.bundleURL?.path == use.path && $0.activationPolicy == .regular
        }
    }
}
