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

private let lidInterestCallback: IOServiceInterestCallback = { refcon, _, _, _ in
    guard let refcon else { return }
    let hooks = Unmanaged<SystemHooks>.fromOpaque(refcon).takeUnretainedValue()
    // Delivered on DispatchQueue.main via IONotificationPortSetDispatchQueue.
    MainActor.assumeIsolated {
        hooks.checkLidState()
    }
}

/// Dynamically loads private `DisplayServices` brightness APIs via `dlopen` so CLT-only builds require no private headers.
final class DynamicDisplayBrightnessDriver: DisplayBrightnessDriver, @unchecked Sendable {
    private typealias GetBrightnessFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (UInt32, Float) -> Int32

    private static let functions: (get: GetBrightnessFn, set: SetBrightnessFn)? = {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY),
              let getSym = dlsym(handle, "DisplayServicesGetBrightness"),
              let setSym = dlsym(handle, "DisplayServicesSetBrightness") else {
            return nil
        }
        return (
            unsafeBitCast(getSym, to: GetBrightnessFn.self),
            unsafeBitCast(setSym, to: SetBrightnessFn.self)
        )
    }()

    func getBrightness(displayID: UInt32) -> Float? {
        guard let fns = Self.functions else { return nil }
        var value: Float = 0
        guard fns.get(displayID, &value) == 0 else { return nil }
        return value
    }

    func setBrightness(displayID: UInt32, value: Float) -> Bool {
        guard let fns = Self.functions else { return false }
        let clamped = min(1.0, max(0.0, value))
        return fns.set(displayID, clamped) == 0
    }

    func displayUUID(displayID: UInt32) -> String? {
        guard let uuidRef = CGDisplayCreateUUIDFromDisplayID(displayID) else { return nil }
        let uuid = uuidRef.takeRetainedValue()
        return CFUUIDCreateString(nil, uuid) as String?
    }
}

/// Locks the screen when the lid closes on a Mac that stays awake, sleeps the built-in panel on lid close
/// when no external monitor is attached (or dims it to 0% in experimental closed-lid display-awake mode),
/// and silences audio while the display is off.
@MainActor
final class SystemHooks {
    struct State {
        let isHoldingLid: Bool
        let locksWhenLidCloses: Bool
        let mutesWhenDisplaySleeps: Bool
        let allowsClosedLidDisplayAwake: Bool
    }

    private var observers: [NSObjectProtocol] = []
    private var didMute = false
    private var isStopped = true
    private var lidDisplay = LidDisplayState()
    private var dimCoordinator = ClosedLidDimCoordinator(driver: DynamicDisplayBrightnessDriver())
    private var stateProvider: (@MainActor () -> State)?
    private var notifyPort: IONotificationPortRef?
    private var lidNotifier: io_object_t = 0

    var lastDimStatus: DimStatus { dimCoordinator.lastStatus }

    func start(_ stateProvider: @escaping @MainActor () -> State) {
        stop()
        self.stateProvider = stateProvider
        isStopped = false
        lidDisplay = LidDisplayState(isLidClosed: Self.isLidClosed)
        // Recover brightness if a previous run crashed or rebooted while dimmed to 0%.
        restoreBuiltinBrightnessIfNeeded()
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isStopped else { return }
                    self.lidDisplay.onDisplaySlept()
                    guard let state = self.stateProvider?() else { return }
                    if state.locksWhenLidCloses && state.isHoldingLid && Self.isLidClosed { Self.lockScreen() }
                    if state.mutesWhenDisplaySleeps, Self.setMuted(true) { self.didMute = true }
                }
            },
            center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isStopped else { return }
                    self.restoreMuteIfNeeded()
                    if !Self.isLidClosed {
                        self.restoreBuiltinBrightnessIfNeeded()
                    }
                }
            }
        ]
        startLidObserver()
    }

    func stop() {
        isStopped = true
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach { center.removeObserver($0) }
        observers.removeAll()
        if lidNotifier != 0 {
            IOObjectRelease(lidNotifier)
            lidNotifier = 0
        }
        if let port = notifyPort {
            IONotificationPortDestroy(port)
            notifyPort = nil
        }
        restoreMuteIfNeeded()
        restoreBuiltinBrightnessIfNeeded()
    }

    func restoreBuiltinBrightnessIfNeeded() {
        if let builtinID = Self.displayTopology.builtinDisplayID {
            dimCoordinator.restoreIfNeeded(displayID: builtinID)
        }
    }

    func checkLidState() {
        guard !isStopped, let state = stateProvider?() else { return }
        let isLidClosed = Self.isLidClosed
        if !isLidClosed {
            restoreBuiltinBrightnessIfNeeded()
        }
        if lidDisplay.shouldLock(
            isLidClosed: isLidClosed, isHoldingLid: state.isHoldingLid, isEnabled: state.locksWhenLidCloses
        ) {
            Self.lockScreen()
        }
        let topology = Self.displayTopology
        if isLidClosed && state.isHoldingLid && state.allowsClosedLidDisplayAwake {
            if let builtinID = topology.builtinDisplayID, topology.builtinAwake {
                dimCoordinator.dimBuiltinIfNeeded(displayID: builtinID, hasExternalDisplay: topology.hasExternal)
            } else if topology.hasExternal {
                _ = dimCoordinator.dimBuiltinIfNeeded(displayID: 0, hasExternalDisplay: true)
            }
            return
        }
        if lidDisplay.shouldSleepDisplay(
            isLidClosed: isLidClosed,
            isHoldingLid: state.isHoldingLid,
            hasExternalDisplay: topology.hasExternal,
            isBuiltinDisplayAwake: topology.builtinAwake
        ) {
            Self.sleepDisplayNow()
        }
    }

    private func startLidObserver() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        var notifier: io_object_t = 0
        let status = IOServiceAddInterestNotification(
            port,
            service,
            kIOGeneralInterest,
            lidInterestCallback,
            Unmanaged.passUnretained(self).toOpaque(),
            &notifier
        )
        if status == KERN_SUCCESS {
            notifyPort = port
            lidNotifier = notifier
        } else {
            IONotificationPortDestroy(port)
        }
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

    static var displayTopology: (hasExternal: Bool, builtinAwake: Bool, builtinDisplayID: CGDirectDisplayID?) {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return (false, false, nil) }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return (false, false, nil) }
        var hasExternal = false
        var builtinAwake = false
        var builtinID: CGDirectDisplayID?
        for id in ids.prefix(Int(count)) {
            if CGDisplayIsBuiltin(id) == 0 {
                hasExternal = true
            } else {
                builtinID = id
                if CGDisplayIsActive(id) != 0 && CGDisplayIsAsleep(id) == 0 {
                    builtinAwake = true
                }
            }
        }
        return (hasExternal, builtinAwake, builtinID)
    }

    private static func sleepDisplayNow() {
        Task.detached(priority: .utility) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            proc.arguments = ["displaysleepnow"]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus != 0 {
                    fputs("MacBatteryGuard: pmset displaysleepnow exited with \(proc.terminationStatus)\n", stderr)
                }
            } catch {
                fputs("MacBatteryGuard: pmset displaysleepnow failed: \(error.localizedDescription)\n", stderr)
            }
        }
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
    static func runElevated(scriptURL: URL, l: L10n) -> Outcome {
        guard FileManager.default.isReadableFile(atPath: scriptURL.path) else {
            return .failed(l.errScriptMissing)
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
            return .failed(l.errAdminPrompt(error.localizedDescription))
        }
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus == 0 { return .succeeded }
        let message = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if message.contains("-128") || message.localizedCaseInsensitiveContains("User canceled") {
            return .cancelled
        }
        return .failed(message.isEmpty ? l.errScriptExit(process.terminationStatus) : message)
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
