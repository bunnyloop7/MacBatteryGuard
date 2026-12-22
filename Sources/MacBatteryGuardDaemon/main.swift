import Darwin
import Foundation
import MacBatteryGuardCore

// MARK: - Command Line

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

/// Tries a limit below 80% for a few seconds and puts the old one back, before anything relies on it.
if subcommand == "test-low-limit" {
    let limit = RootChargeLimit()
    guard geteuid() == 0, limit.isSupported, let before = try? limit.read() else {
        fputs("Needs sudo and macOS 27 or later.\n", stderr)
        exit(1)
    }
    func wait(for percent: Int) -> NativeLimitState? {
        for _ in 0..<20 {
            usleep(500_000)
            if let state = try? limit.read(), state.effectiveLimit == percent { return state }
        }
        return nil
    }
    signal(SIGINT, SIG_IGN) // Always reaches the restore below.
    print("before   : \(before.effectiveLimit)%")
    var worked = false
    do {
        try limit.write(75)
        worked = wait(for: 75) != nil
        print("wrote 75 : \(worked ? "accepted" : "not accepted, now \((try? limit.read())?.effectiveLimit ?? -1)%")")
        print(PowerModeState.run(["-g", "battlimit"]) ?? "")
    } catch {
        print("wrote 75 : failed, \(error.localizedDescription)")
    }
    let old = max(80, before.effectiveLimit)
    try? limit.write(old)
    print("restored : \(wait(for: old) != nil ? "\(old)%" : "FAILED, now \((try? limit.read())?.effectiveLimit ?? -1)%")")
    exit(worked ? 0 : 2)
}

/// Used by the uninstaller: leaves a state that System Settings can show and change.
if subcommand == "release" {
    DaemonController().release()
    exit(0)
}

guard subcommand == "serve" else {
    fputs("usage: macbatteryguardd [serve | status | probe | selftest | test-low-limit | release]\n", stderr)
    exit(64)
}

runHelperServer()
