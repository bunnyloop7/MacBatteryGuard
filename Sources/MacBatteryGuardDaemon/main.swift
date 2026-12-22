import Darwin
import Foundation
import MacBatteryGuardCore

private let daemonVersion = "0.1.0"

final class DaemonController: @unchecked Sendable {
    private let lock = NSLock()
    private let smc = SMCClient()
    private let telemetry: BatteryTelemetryReader
    private let settingsStore: SettingsStore
    private var settings: AppSettings
    private var engine: BatteryPolicyEngine
    private var capabilities: SMCCapabilities
    private var lastSnapshot: BatterySnapshot?
    private var lastDecision: PolicyDecision?
    private var lastHardwareError: String?
    private var lastAppliedAction: HardwareAction?

    init() {
        self.telemetry = BatteryTelemetryReader(smc: smc)
        let storeURL = URL(fileURLWithPath: HelperConstants.daemonSettingsPath)
        self.settingsStore = SettingsStore(fileURL: storeURL)
        let loaded = settingsStore.load()
        self.settings = loaded
        self.engine = BatteryPolicyEngine(lastCalibrationDate: loaded.lastCalibrationDate)
        self.capabilities = (try? smc.probeCapabilities()) ?? SMCCapabilities(
            chargeBackend: .unsupported,
            adapterBackend: .unsupported,
            supportsMagSafeLED: false,
            probedKeys: []
        )
    }

    func tick(applyHardware: Bool = true) {
        lock.lock()
        defer { lock.unlock() }

        guard let snapshot = try? telemetry.readSnapshot() else { return }
        lastSnapshot = snapshot

        let prevCalDate = engine.lastCalibrationCompletedDate
        let decision = engine.evaluate(
            snapshot: snapshot,
            settings: settings,
            capabilities: capabilities,
            now: Date()
        )
        lastDecision = decision

        if engine.lastCalibrationCompletedDate != prevCalDate, let completed = engine.lastCalibrationCompletedDate {
            settings.lastCalibrationDate = completed
            try? settingsStore.save(settings)
        }

        guard applyHardware, geteuid() == 0 else { return }
        applyHardwareActionLocked(decision: decision)
    }

    private func applyHardwareActionLocked(decision: PolicyDecision) {
        do {
            switch decision.action {
            case .allowCharging:
                try? smc.setAdapterEnabled(true)
                try smc.setChargingEnabled(true)
            case .inhibitCharging:
                try? smc.setAdapterEnabled(true)
                try smc.setChargingEnabled(false)
            case .setFirmwareHysteresis(let lower, let upper):
                try? smc.setAdapterEnabled(true)
                if lastAppliedAction != decision.action {
                    try smc.setFirmwareChargeLimit(lower: lower, upper: upper)
                }
            case .disableFirmwareHysteresis:
                try? smc.setAdapterEnabled(true)
                try smc.disableFirmwareChargeLimit()
            case .forceDischarge:
                try smc.setAdapterEnabled(false)
            case .noChange:
                break
            }

            if settings.effectivePolicy.magSafeLEDSync && capabilities.supportsMagSafeLED {
                try? smc.setMagSafeLED(decision.magSafeLED)
            }
            lastAppliedAction = decision.action
            lastHardwareError = nil
        } catch {
            lastHardwareError = error.localizedDescription
        }
    }

    func handle(_ command: HelperCommand) -> HelperResponse {
        lock.lock()
        defer { lock.unlock() }

        switch command {
        case .probe:
            if let probed = try? smc.probeCapabilities() {
                capabilities = probed
                return HelperResponse(ok: true, message: "SMC probe succeeded", capabilities: probed)
            }
            return HelperResponse(ok: false, message: "SMC probe failed")

        case .status:
            return HelperResponse(ok: true, status: buildStatusLocked())

        case .applySettings(let newSettings):
            settings = newSettings
            lastAppliedAction = nil
            try? settingsStore.save(newSettings)
            reEvaluateLocked()
            return HelperResponse(ok: true, message: "Settings applied", status: buildStatusLocked())

        case .startTopUp:
            engine.startTopUp()
            lastAppliedAction = nil
            reEvaluateLocked()
            return HelperResponse(ok: true, message: "Top Up started", status: buildStatusLocked())

        case .cancelTopUp:
            engine.cancelTopUp()
            lastAppliedAction = nil
            reEvaluateLocked()
            return HelperResponse(ok: true, message: "Top Up cancelled", status: buildStatusLocked())

        case .startCalibration:
            engine.startCalibration()
            lastAppliedAction = nil
            reEvaluateLocked()
            return HelperResponse(ok: true, message: "Calibration started", status: buildStatusLocked())

        case .cancelCalibration:
            engine.cancelCalibration()
            lastAppliedAction = nil
            reEvaluateLocked()
            return HelperResponse(ok: true, message: "Calibration cancelled", status: buildStatusLocked())

        case .restoreDefault:
            engine.cancelTopUp()
            engine.cancelCalibration()
            lastAppliedAction = nil
            if geteuid() == 0 {
                try? smc.restoreDefaultCharging()
            }
            return HelperResponse(ok: true, message: "Restored default charging", status: buildStatusLocked())
        }
    }

    func restoreOnShutdown() {
        lock.lock()
        defer { lock.unlock() }
        if geteuid() == 0 {
            try? smc.restoreDefaultCharging()
        }
    }

    private func reEvaluateLocked() {
        guard let snapshot = try? telemetry.readSnapshot() else { return }
        lastSnapshot = snapshot
        let decision = engine.evaluate(
            snapshot: snapshot,
            settings: settings,
            capabilities: capabilities,
            now: Date()
        )
        lastDecision = decision
        if geteuid() == 0 {
            applyHardwareActionLocked(decision: decision)
        }
    }

    private func buildStatusLocked() -> DaemonStatusPayload {
        let snapshot = (try? telemetry.readSnapshot()) ?? lastSnapshot ?? BatterySnapshot(
            percentage: 0, isCharging: false, externalConnected: false, fullyCharged: false,
            temperatureC: 0, voltageV: 0, amperageA: 0, powerW: 0, adapterWatts: 0,
            cycleCount: 0, healthPercent: 100, designCapacityMAh: 0, maxCapacityMAh: 0
        )
        let decision = lastDecision ?? engine.evaluate(
            snapshot: snapshot,
            settings: settings,
            capabilities: capabilities,
            now: Date()
        )
        return DaemonStatusPayload(
            daemonVersion: daemonVersion,
            isRunningAsRoot: geteuid() == 0,
            snapshot: snapshot,
            capabilities: capabilities,
            decision: decision,
            settings: settings,
            conflicts: ConflictDetector.detectRunningConflicts(),
            lastHardwareError: lastHardwareError
        )
    }
}

// MARK: - CLI & Socket Server Entrypoint

let args = Array(CommandLine.arguments.dropFirst())
let subcommand = args.first ?? "serve"

if subcommand == "selftest" {
    exit(SelfTestRunner.runAll())
}

if subcommand == "probe" {
    let smc = SMCClient()
    let telemetry = BatteryTelemetryReader(smc: smc)
    do {
        let caps = try smc.probeCapabilities()
        let snap = try telemetry.readSnapshot()
        let fwLimit = smc.readFirmwareChargeLimit()
        let conflicts = ConflictDetector.detectRunningConflicts()

        print("=== MacBatteryGuard Hardware Probe (Read-Only) ===")
        print("SMC Struct Size : \(MemoryLayout<SMCKeyData>.size) bytes (expected: 80)")
        print("Charge Backend  : \(caps.chargeBackend.rawValue)")
        print("Adapter Backend : \(caps.adapterBackend.rawValue)")
        print("MagSafe LED     : \(caps.supportsMagSafeLED ? "supported" : "not detected")")
        if let fw = fwLimit {
            print("Firmware Limit  : active=\(fw.active), lower=\(fw.lower)%, upper=\(fw.upper)%")
        }
        let native = NativeChargeLimitClient()
        if native.isSupported {
            let state = try native.readState()
            print("macOS Limit     : \(state.effectiveLimit)% (enforced=\(state.isEnforced), options=\(native.availableLimits()))")
        } else {
            print("macOS Limit     : not available")
        }
        print("Probed SMC Keys (\(caps.probedKeys.count)):")
        for key in caps.probedKeys {
            print("  - \(key.key) [type=\(key.dataType), size=\(key.dataSize)] = 0x\(key.valueHex ?? "")")
        }
        print("Charge-key diagnostics:")
        for key in ["bfF0", "bfD0", "bfE0", "CHTE", "CH0B", "CH0C", "CH0I", "CH0J", "CHWA", "BCLM"] {
            do {
                let info = try smc.readKeyInfo(key)
                let typeStr = SMCClient.decodeFourCC(info.dataType)
                do {
                    let (_, bytes) = try smc.readBytes(key)
                    let hex = bytes.map { String(format: "%02x", $0) }.joined()
                    print("  - \(key): info(type='\(typeStr)', size=\(info.dataSize)) read=0x\(hex)")
                } catch {
                    print("  - \(key): info(type='\(typeStr)', size=\(info.dataSize)) readErr=\(error.localizedDescription)")
                }
            } catch {
                print("  - \(key): infoErr=\(error.localizedDescription)")
            }
        }
        print("--- Battery Telemetry ---")
        print("Charge          : \(snap.percentage)% (charging=\(snap.isCharging), AC=\(snap.externalConnected), adapter=\(snap.adapterWatts)W)")
        print(String(format: "Temperature     : %.1f °C", snap.temperatureC))
        print(String(format: "Voltage / Power : %.2f V / %.1f W (%.2f A)", snap.voltageV, snap.powerW, snap.amperageA))
        print(String(format: "Health / Cycles : %.1f%% (%d cycles, %d/%d mAh)", snap.healthPercent, snap.cycleCount, snap.maxCapacityMAh, snap.designCapacityMAh))
        print("Conflicts       : \(conflicts.isEmpty ? "none" : conflicts.joined(separator: ", "))")
        exit(0)
    } catch {
        fputs("Probe failed: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

if subcommand == "status" {
    let client = HelperIPCClient()
    do {
        let resp = try client.send(.status)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(resp)
        if let str = String(data: data, encoding: .utf8) {
            print(str)
        }
        exit(0)
    } catch {
        fputs("Daemon not running: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

// Default: serve mode (Unix socket + 5s telemetry/policy loop)
let controller = DaemonController()
let socketPath = HelperConstants.socketPath

unlink(socketPath)
let serverFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
guard serverFD >= 0 else {
    fputs("Failed to create server socket (errno \(errno))\n", stderr)
    exit(1)
}

var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
let pathBytes = Array(socketPath.utf8)
withUnsafeMutableBytes(of: &addr.sun_path) { dest in
    for (i, b) in pathBytes.enumerated() {
        dest[i] = b
    }
    dest[pathBytes.count] = 0
}

let bindRes = withUnsafePointer(to: &addr) { ptr in
    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        Darwin.bind(serverFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
}
guard bindRes == 0 else {
    fputs("Failed to bind \(socketPath) (errno \(errno))\n", stderr)
    exit(1)
}

// Allow unprivileged GUI app of the logged-in user to talk to the helper socket
chmod(socketPath, 0o666)
guard Darwin.listen(serverFD, 16) == 0 else {
    fputs("Failed to listen on \(socketPath) (errno \(errno))\n", stderr)
    exit(1)
}

signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)

let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
let shutdownHandler: () -> Void = {
    controller.restoreOnShutdown()
    Darwin.close(serverFD)
    unlink(socketPath)
    exit(0)
}
termSource.setEventHandler(handler: shutdownHandler)
intSource.setEventHandler(handler: shutdownHandler)
termSource.resume()
intSource.resume()

// Periodic policy evaluation timer (every 5 seconds)
let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
timer.schedule(deadline: .now(), repeating: .seconds(5))
timer.setEventHandler {
    controller.tick(applyHardware: true)
}
timer.resume()

fputs("macbatteryguardd v\(daemonVersion) listening on \(socketPath) (uid=\(geteuid()))\n", stderr)

let decoder = JSONDecoder()
decoder.dateDecodingStrategy = .iso8601
let encoder = JSONEncoder()
encoder.dateEncodingStrategy = .iso8601

while true {
    let clientFD = Darwin.accept(serverFD, nil, nil)
    if clientFD < 0 { continue }

    DispatchQueue.global(qos: .userInitiated).async {
        defer { Darwin.close(clientFD) }
        var reqData = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(clientFD, &buf, buf.count)
            if n > 0 {
                reqData.append(contentsOf: buf.prefix(n))
                if buf.prefix(n).contains(0x0A) { break }
            } else {
                break
            }
        }

        let response: HelperResponse
        if let cmd = try? decoder.decode(HelperCommand.self, from: reqData) {
            response = controller.handle(cmd)
        } else {
            response = HelperResponse(ok: false, message: "Invalid command JSON")
        }

        if let outData = try? encoder.encode(response) {
            _ = outData.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return 0 }
                return Darwin.write(clientFD, base, outData.count)
            }
        }
    }
}
