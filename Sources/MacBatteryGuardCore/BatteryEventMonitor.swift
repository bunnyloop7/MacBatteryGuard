import Darwin
import Foundation
import IOKit
import notify

private let batteryInterestCallback: IOServiceInterestCallback = { refcon, _, _, _ in
    guard let refcon else { return }
    let monitor = Unmanaged<BatteryEventMonitor>.fromOpaque(refcon).takeUnretainedValue()
    monitor.scheduleDebouncedSignal()
}

/// Coalesces IOKit `AppleSmartBattery` updates and Darwin charge-limit notifications
/// on a dedicated serial queue so both the daemon and GUI react immediately without
/// polling delays or callback storms.
public final class BatteryEventMonitor: @unchecked Sendable {
    public static let mclStatusChangedNotification = "com.apple.powerui.mclstatuschanged"
    public static let fullChargeOverrideNotification = PowerdChargePolicy.fullChargeOverrideNotification

    private let queue: DispatchQueue
    private let debounceSeconds: TimeInterval
    private let stateLock = NSLock()
    private var isRunning = false
    private var notifyPort: IONotificationPortRef?
    private var batteryService: io_service_t = 0
    private var interestNotifier: io_object_t = 0
    private var mclNotifyToken: Int32 = NOTIFY_TOKEN_INVALID
    private var overrideNotifyToken: Int32 = NOTIFY_TOKEN_INVALID
    private var pendingWorkItem: DispatchWorkItem?
    private var handler: (@Sendable () -> Void)?

    public init(
        label: String = "com.bunnyloop7.MacBatteryGuard.events",
        debounceSeconds: TimeInterval = 0.3
    ) {
        self.queue = DispatchQueue(label: label, qos: .utility)
        self.debounceSeconds = max(0.05, debounceSeconds)
    }

    deinit {
        stop()
    }

    public func start(onChange: @escaping @Sendable () -> Void) {
        stop()
        stateLock.lock()
        handler = onChange
        isRunning = true
        stateLock.unlock()

        queue.async { [weak self] in
            self?.registerOnQueue()
        }
    }

    public func stop() {
        stateLock.lock()
        let wasRunning = isRunning
        isRunning = false
        handler = nil
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        let mclToken = mclNotifyToken
        mclNotifyToken = NOTIFY_TOKEN_INVALID
        let overrideToken = overrideNotifyToken
        overrideNotifyToken = NOTIFY_TOKEN_INVALID
        let notifier = interestNotifier
        interestNotifier = 0
        let port = notifyPort
        notifyPort = nil
        let service = batteryService
        batteryService = 0
        stateLock.unlock()

        guard wasRunning || mclToken != NOTIFY_TOKEN_INVALID || overrideToken != NOTIFY_TOKEN_INVALID || port != nil else {
            return
        }

        // Cancel Darwin notify tokens first, then tear down IOKit interest notifier and port.
        if mclToken != NOTIFY_TOKEN_INVALID {
            notify_cancel(mclToken)
        }
        if overrideToken != NOTIFY_TOKEN_INVALID {
            notify_cancel(overrideToken)
        }
        if notifier != 0 {
            IOObjectRelease(notifier)
        }
        if let port {
            IONotificationPortDestroy(port)
        }
        if service != 0 {
            IOObjectRelease(service)
        }
    }

    private func registerOnQueue() {
        stateLock.lock()
        guard isRunning else {
            stateLock.unlock()
            return
        }
        stateLock.unlock()

        var mclToken: Int32 = NOTIFY_TOKEN_INVALID
        if notify_register_dispatch(Self.mclStatusChangedNotification, &mclToken, queue, { [weak self] _ in
            PowerdChargePolicy.invalidateCache()
            self?.scheduleDebouncedSignal()
        }) == NOTIFY_STATUS_OK {
            stateLock.lock()
            if isRunning {
                mclNotifyToken = mclToken
            } else {
                stateLock.unlock()
                notify_cancel(mclToken)
                return
            }
            stateLock.unlock()
        }

        var overrideToken: Int32 = NOTIFY_TOKEN_INVALID
        if notify_register_dispatch(Self.fullChargeOverrideNotification, &overrideToken, queue, { [weak self] _ in
            PowerdChargePolicy.invalidateCache()
            self?.scheduleDebouncedSignal()
        }) == NOTIFY_STATUS_OK {
            stateLock.lock()
            if isRunning {
                overrideNotifyToken = overrideToken
            } else {
                stateLock.unlock()
                notify_cancel(overrideToken)
                return
            }
            stateLock.unlock()
        }

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            IOObjectRelease(service)
            return
        }
        IONotificationPortSetDispatchQueue(port, queue)
        var notifier: io_object_t = 0
        let status = IOServiceAddInterestNotification(
            port,
            service,
            kIOGeneralInterest,
            batteryInterestCallback,
            Unmanaged.passUnretained(self).toOpaque(),
            &notifier
        )
        guard status == KERN_SUCCESS else {
            IONotificationPortDestroy(port)
            IOObjectRelease(service)
            return
        }

        stateLock.lock()
        if isRunning {
            batteryService = service
            notifyPort = port
            interestNotifier = notifier
            stateLock.unlock()
        } else {
            stateLock.unlock()
            IOObjectRelease(notifier)
            IONotificationPortDestroy(port)
            IOObjectRelease(service)
        }
    }

    fileprivate func scheduleDebouncedSignal() {
        stateLock.lock()
        guard isRunning else {
            stateLock.unlock()
            return
        }
        pendingWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let active = self.isRunning
            let callback = self.handler
            self.pendingWorkItem = nil
            self.stateLock.unlock()
            guard active, let callback else { return }
            callback()
        }
        pendingWorkItem = work
        let delay = debounceSeconds
        stateLock.unlock()

        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
