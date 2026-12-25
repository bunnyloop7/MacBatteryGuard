import Darwin
import Foundation

public struct HostCPUSample: Sendable, Equatable {
    public let user: UInt64
    public let system: UInt64
    public let idle: UInt64
    public let nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    public static func usagePercent(from previous: HostCPUSample, to current: HostCPUSample) -> Double? {
        let dUser = current.user &- previous.user
        let dSystem = current.system &- previous.system
        let dIdle = current.idle &- previous.idle
        let dNice = current.nice &- previous.nice
        let active = dUser &+ dSystem &+ dNice
        let total = active &+ dIdle
        guard total > 0 else { return nil }
        let pct = (Double(active) / Double(total)) * 100.0
        return (min(100.0, max(0.0, pct)) * 10.0).rounded() / 10.0
    }
}

public final class HostCPUSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var previous: HostCPUSample?

    public init() {}

    public func readTicks() -> HostCPUSample? {
        var cpuCount: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0
        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &cpuInfo,
            &numCPUInfo
        )
        guard kr == KERN_SUCCESS, let info = cpuInfo else { return nil }
        defer {
            let byteSize = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), byteSize)
        }

        let stride = Int(CPU_STATE_MAX)
        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0

        for cpu in 0..<Int(cpuCount) {
            let base = cpu * stride
            guard base + Int(CPU_STATE_NICE) < Int(numCPUInfo) else { break }
            user &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            system &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            idle &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            nice &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
        }
        return HostCPUSample(user: user, system: system, idle: idle, nice: nice)
    }

    public func sampleUsagePercent() -> Double? {
        guard let current = readTicks() else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let prev = previous
        previous = current
        guard let prev else { return nil }
        return HostCPUSample.usagePercent(from: prev, to: current)
    }
}

public struct CPUAwakeTrigger: Sendable, Equatable {
    private var highSince: Date?
    public private(set) var isActive = false

    public init() {}

    public mutating func reset() {
        highSince = nil
        isActive = false
    }

    public mutating func update(
        usagePercent: Double?,
        thresholdPercent: Int,
        sustainSeconds: Int = 30,
        now: Date = Date()
    ) -> Bool {
        guard thresholdPercent > 0, let usage = usagePercent, usage.isFinite else {
            reset()
            return false
        }
        if usage >= Double(thresholdPercent) {
            let start = highSince ?? now
            highSince = start
            isActive = now.timeIntervalSince(start) >= Double(max(0, sustainSeconds))
            return isActive
        }
        reset()
        return false
    }
}
