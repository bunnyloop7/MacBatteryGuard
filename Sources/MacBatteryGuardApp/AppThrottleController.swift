import AppKit
import CoreAudio
import Darwin
import Foundation
import MacBatteryGuardCore

@MainActor
final class AppThrottleController {
    private static let procPidCoalitionInfoFlavor: Int32 = 20

    private let store: ThrottleLedgerStore
    private var ledger: [ThrottleLedgerEntry] = []
    private var previousActiveBundleID: String?
    private var deactivatedAt: [String: Date] = [:]
    private var quittingUntil: [String: Date] = [:]
    private var observers: [NSObjectProtocol] = []
    private var onChange: (() -> Void)?
    private var graceTimer: Timer?

    private(set) var activelyThrottledBundleIDs: Set<String> = []

    init(store: ThrottleLedgerStore = ThrottleLedgerStore()) {
        self.store = store
        self.ledger = store.load()
        self.previousActiveBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.lowercased()
    }

    func start(onWorkspaceChange: @escaping @MainActor () -> Void) {
        stopObservers()
        self.onChange = onWorkspaceChange
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let newBundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                    .bundleIdentifier?.lowercased()
                MainActor.assumeIsolated {
                    self?.handleAppActivated(newBundleID)
                }
            },
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onChange?() }
            },
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onChange?() }
            }
        ]
    }

    private func handleAppActivated(_ newBundleID: String?) {
        let now = Date()
        if let prev = previousActiveBundleID, prev != newBundleID {
            deactivatedAt[prev] = now
            scheduleGraceRecheck()
        }
        if let newBundleID {
            deactivatedAt.removeValue(forKey: newBundleID)
        }
        previousActiveBundleID = newBundleID
        onChange?()
    }

    private func scheduleGraceRecheck() {
        graceTimer?.invalidate()
        graceTimer = Timer.scheduledTimer(withTimeInterval: AppThrottlePolicy.deactivationGraceSeconds + 0.3, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onChange?()
            }
        }
    }

    func restoreBeforeQuit(bundleID: String, now: Date = Date()) {
        let lowered = bundleID.lowercased()
        quittingUntil[lowered] = now.addingTimeInterval(15)
        let matching = ledger.filter { $0.bundleID.lowercased() == lowered }
        guard !matching.isEmpty else { return }
        let processes = Self.uidProcessRecords()
        let plan = AppThrottlePolicy.plan(
            enabled: false,
            isOnBattery: false,
            throttledBundleIDs: [],
            runningApps: [],
            processes: processes,
            audioActivePIDs: [],
            ledger: matching,
            ownBundleID: Bundle.main.bundleIdentifier,
            ownPID: getpid(),
            now: now
        )
        var ledgerMap = Dictionary(ledger.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in plan.forget { ledgerMap.removeValue(forKey: entry.identity) }
        for entry in plan.restore {
            _ = Self.setBackgroundPriority(pid: entry.identity.pid, background: false)
            ledgerMap.removeValue(forKey: entry.identity)
        }
        ledger = Array(ledgerMap.values)
        activelyThrottledBundleIDs = Set(ledger.map { $0.bundleID.lowercased() })
        try? store.save(ledger)
    }

    func reconcile(
        enabled: Bool,
        isOnBattery: Bool,
        throttledBundleIDs: [String],
        now: Date = Date()
    ) {
        let ownBundleID = Bundle.main.bundleIdentifier
        let ownPID = getpid()
        let apps = Self.runningAppSnapshots()
        let processes = Self.uidProcessRecords()
        let audioPIDs = Self.audioActivePIDs()
        quittingUntil = quittingUntil.filter { $0.value > now }
        let quitting = Set(quittingUntil.keys)

        let plan = AppThrottlePolicy.plan(
            enabled: enabled,
            isOnBattery: isOnBattery,
            throttledBundleIDs: throttledBundleIDs,
            runningApps: apps,
            processes: processes,
            audioActivePIDs: audioPIDs,
            ledger: ledger,
            deactivatedAt: deactivatedAt,
            quittingBundleIDs: quitting,
            ownBundleID: ownBundleID,
            ownPID: ownPID,
            now: now
        )

        var ledgerMap = Dictionary(ledger.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false

        for entry in plan.forget {
            if ledgerMap.removeValue(forKey: entry.identity) != nil {
                changed = true
            }
        }

        for entry in plan.restore {
            _ = Self.setBackgroundPriority(pid: entry.identity.pid, background: false)
            if ledgerMap.removeValue(forKey: entry.identity) != nil {
                changed = true
            }
        }

        for entry in plan.demote {
            if Self.setBackgroundPriority(pid: entry.identity.pid, background: true) {
                ledgerMap[entry.identity] = entry
                changed = true
            }
        }

        if changed {
            ledger = Array(ledgerMap.values)
            try? store.save(ledger)
        }
        activelyThrottledBundleIDs = Set(ledger.map { $0.bundleID.lowercased() })
    }

    func prepareForTermination() {
        stopObservers()
        guard !ledger.isEmpty else { return }
        let processes = Self.uidProcessRecords()
        let plan = AppThrottlePolicy.plan(
            enabled: false,
            isOnBattery: false,
            throttledBundleIDs: [],
            runningApps: [],
            processes: processes,
            audioActivePIDs: [],
            ledger: ledger,
            ownBundleID: Bundle.main.bundleIdentifier,
            ownPID: getpid()
        )
        for entry in plan.restore {
            _ = Self.setBackgroundPriority(pid: entry.identity.pid, background: false)
        }
        ledger = []
        activelyThrottledBundleIDs = []
        try? store.save([])
    }

    private func stopObservers() {
        graceTimer?.invalidate()
        graceTimer = nil
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach { center.removeObserver($0) }
        observers.removeAll()
    }

    static func eligibleRunningApps() -> [(bundleID: String, name: String, path: String?)] {
        let own = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        var result: [(bundleID: String, name: String, path: String?)] = []
        for app in NSWorkspace.shared.runningApplications {
            let bundleID = app.bundleIdentifier
            let path = app.bundleURL?.path
            let info = app.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary }
            let isAgent = AppThrottleEligibility.isAgentOrBackgroundOnly(infoDictionary: info)
            guard AppThrottleEligibility.isEligible(
                bundleID: bundleID,
                bundlePath: path,
                isRegularApp: app.activationPolicy == .regular,
                isAgentOrBackgroundOnly: isAgent,
                ownBundleID: own
            ), let id = bundleID else { continue }
            let key = id.lowercased()
            guard seen.insert(key).inserted else { continue }
            let name = app.localizedName ?? id
            result.append((bundleID: id, name: name, path: path))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func runningAppSnapshots() -> [RunningAppSnapshot] {
        var result: [RunningAppSnapshot] = []
        for app in NSWorkspace.shared.runningApplications {
            guard let bundleID = app.bundleIdentifier, app.processIdentifier > 0 else { continue }
            let path = app.bundleURL?.path
            let info = app.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary }
            let isAgent = AppThrottleEligibility.isAgentOrBackgroundOnly(infoDictionary: info)
            result.append(RunningAppSnapshot(
                pid: app.processIdentifier,
                bundleID: bundleID,
                bundlePath: path,
                isRegularApp: app.activationPolicy == .regular,
                isAgentOrBackgroundOnly: isAgent,
                isActive: app.isActive,
                isTerminating: app.isTerminated
            ))
        }
        return result
    }

    private static func uidProcessRecords() -> [ProcessRecord] {
        let uid = getuid()
        let byteCount = proc_listpids(UInt32(PROC_UID_ONLY), uid, nil, 0)
        guard byteCount > 0 else { return [] }
        let capacity = Int(byteCount) / MemoryLayout<pid_t>.stride + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let returnedBytes = proc_listpids(
            UInt32(PROC_UID_ONLY),
            uid,
            &pids,
            Int32(capacity * MemoryLayout<pid_t>.stride)
        )
        guard returnedBytes > 0 else { return [] }
        let count = min(Int(returnedBytes) / MemoryLayout<pid_t>.stride, capacity)

        var records: [ProcessRecord] = []
        records.reserveCapacity(count)
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        for i in 0..<count {
            let pid = pids[i]
            guard pid > 0 else { continue }
            var bsd = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, bsdSize) == bsdSize else { continue }
            let identity = ProcessIdentity(
                pid: pid,
                startSec: bsd.pbi_start_tvsec,
                startUsec: bsd.pbi_start_tvusec
            )
            let coalitionID = readCoalitionID(pid: pid)
            records.append(ProcessRecord(
                identity: identity,
                ppid: pid_t(bsd.pbi_ppid),
                uid: bsd.pbi_uid,
                coalitionID: coalitionID
            ))
        }
        return records
    }

    private static func readCoalitionID(pid: pid_t) -> UInt64? {
        var buffer: (UInt64, UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0, 0)
        let size = Int32(MemoryLayout.size(ofValue: buffer))
        let ret = withUnsafeMutableBytes(of: &buffer) { raw -> Int32 in
            guard let ptr = raw.baseAddress else { return 0 }
            return proc_pidinfo(pid, procPidCoalitionInfoFlavor, 0, ptr, size)
        }
        guard ret == size, buffer.0 != 0 else { return nil }
        return buffer.0
    }

    private static func audioActivePIDs() -> Set<pid_t> {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize
        ) == noErr, dataSize > 0 else { return [] }

        let count = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        var objects = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &objects
        ) == noErr else { return [] }

        var active = Set<pid_t>()
        for obj in objects {
            var running: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            var runAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunning,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let status = AudioObjectGetPropertyData(obj, &runAddr, 0, nil, &runSize, &running)
            if status != noErr {
                runAddr.mSelector = kAudioProcessPropertyIsRunningOutput
                _ = AudioObjectGetPropertyData(obj, &runAddr, 0, nil, &runSize, &running)
            }
            guard running != 0 else { continue }

            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyData(obj, &pidAddr, 0, nil, &pidSize, &pid) == noErr, pid > 0 {
                active.insert(pid)
            }
        }
        return active
    }

    @discardableResult
    private static func setBackgroundPriority(pid: pid_t, background: Bool) -> Bool {
        Darwin.setpriority(PRIO_DARWIN_PROCESS, id_t(pid), background ? PRIO_DARWIN_BG : 0) == 0
    }
}
