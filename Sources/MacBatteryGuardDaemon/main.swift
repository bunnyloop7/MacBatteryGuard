import Darwin
import Foundation
import MacBatteryGuardCore

private func printJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    if let data = try? encoder.encode(value), let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

private func printHumanStatus(_ response: HelperResponse) {
    guard let status = response.status else {
        print(response.message ?? (response.ok ? "ok" : "error"))
        return
    }
    let snap = status.snapshot
    let limitText = status.topUpTarget.map { "\($0)% (Top Up)" } ?? "\(status.settings.effectivePolicy.upperLimit)%"
    let powerModeStr = status.powerMode.map {
        let level = $0.activeLevel(externalConnected: snap.externalConnected)
        switch level {
        case .automatic: return "auto"
        case .lowPower: return "low"
        case .highPower: return "high"
        }
    } ?? "unknown"
    print("Charge          : \(snap.percentage)% (AC=\(snap.externalConnected), charging=\(snap.isCharging), direction=\(snap.chargeDirection.rawValue))")
    print("Phase           : \(status.decision.phase.rawValue) (\(status.decision.reason))")
    print("Limit / Mode    : \(limitText) [\(status.settings.mode.rawValue), rev=\(status.settingsRevision)]")
    print("Backend         : \(status.capabilities.chargeBackend.rawValue) (adapter=\(status.capabilities.adapterBackend.rawValue))")
    print("Power Mode      : \(powerModeStr)")
    if status.decision.calibrationStage != .idle {
        print("Calibration     : \(status.decision.calibrationStage.rawValue)\(status.isCalibrationPaused ? " (paused)" : "")")
    }
    if status.chargeHoldDriftWarning {
        print("Warning         : Charge limit drift persisted >10m")
    }
    if !status.conflicts.isEmpty {
        print("Conflicts       : \(status.conflicts.joined(separator: ", "))")
    }
    if let err = status.lastHardwareError {
        print("Hardware Error  : \(err)")
    }
}

private func printHumanAwakeResponse(_ resp: AppControlResponse) {
    if let pre = resp.preflight {
        print("Ready To Close  : \(pre.readyToCloseLid ? "yes" : "no")")
        if !pre.blockers.isEmpty {
            print("Blockers        : \(pre.blockers.joined(separator: ", "))")
        }
        for step in pre.nextSteps {
            print("Next Step       : \(step)")
        }
    }
    if let st = resp.status {
        let timerStr: String
        if !st.manualSessionActive {
            timerStr = "none"
        } else if let ends = st.endsAt {
            let fmt = ISO8601DateFormatter()
            timerStr = "until \(fmt.string(from: ends))"
        } else {
            timerStr = "forever"
        }
        print("Awake Active    : \(st.active) (protected=\(st.protected), lidHold=\(st.isHoldingLid))")
        print("Manual Session  : \(st.manualSessionActive ? (st.sessionId ?? "active") : "inactive") (\(timerStr))")
        print("Display Awake   : \(st.isKeepingDisplayAwake) (closedLidDisplay=\(st.allowsClosedLidDisplay), dim=\(st.lastDimStatus.rawValue))")
        if !st.workingAgents.isEmpty {
            print("Working Agents  : \(st.workingAgents.joined(separator: ", "))")
        }
        print("Power / Lid     : \(st.batteryPercentage)% (AC=\(st.onACPower), lidClosed=\(st.lidClosed), extDisplay=\(st.hasExternalDisplay))")
        if let blocker = st.safetyBlocker {
            print("Safety Blocker  : \(blocker)")
        }
    } else if let msg = resp.message {
        print(msg)
    }
    if let steps = resp.nextSteps {
        for step in steps {
            print("Next Step       : \(step)")
        }
    }
}

private func runAwakeCommand(_ subcommand: AwakeCLICommand, json: Bool) -> Never {
    if case .schema = subcommand {
        printJSON(AwakeSchemaPayload.current)
        exit(0)
    }

    let command: AppControlCommand
    switch subcommand {
    case .status:
        command = .awakeStatus
    case .ensure(let minutes, let keepDisplay, let allowClosed):
        command = .awakeEnsure(minutes: minutes, keepDisplayAwake: keepDisplay, allowClosedLidDisplay: allowClosed)
    case .start(let minutes, let keepDisplay, let allowClosed):
        command = .awakeStart(minutes: minutes, keepDisplayAwake: keepDisplay, allowClosedLidDisplay: allowClosed)
    case .stop(let sessionId, let force):
        command = .awakeStop(sessionId: sessionId, force: force)
    case .preflight:
        command = .awakePreflight
    case .display(let keepDisplay, let allowClosed):
        command = .awakeDisplay(keepDisplayAwake: keepDisplay, allowClosedLidDisplay: allowClosed)
    case .schema:
        exit(0)
    }

    let client = AppControlIPCClient()
    do {
        let resp = try client.send(command)
        let succeeded: Bool
        switch subcommand {
        case .preflight:
            succeeded = resp.ok && (resp.preflight?.readyToCloseLid == true)
        case .ensure, .start:
            succeeded = resp.ok && (resp.protected == true)
        default:
            succeeded = resp.ok
        }
        if json {
            printJSON(resp)
        } else if succeeded {
            printHumanAwakeResponse(resp)
        } else {
            if resp.preflight != nil || resp.status != nil {
                printHumanAwakeResponse(resp)
            }
            if let msg = resp.message {
                fputs("Error: \(msg)\n", stderr)
            }
        }
        exit(succeeded ? 0 : 1)
    } catch {
        let nextSteps = [
            "Open /Applications/MacBatteryGuard.app and retry.",
            "Do not use `pmset disablesleep` as a fallback."
        ]
        let isUnreachable: Bool
        if let appErr = error as? AppControlError {
            switch appErr {
            case .connectFailed, .readFailed, .writeFailed:
                isUnreachable = true
            default:
                isUnreachable = false
            }
        } else {
            isUnreachable = false
        }
        let code: Int32 = isUnreachable ? AppControlConstants.exitCodeAppUnreachable : 1
        let errResp = AppControlResponse(
            ok: false,
            errorCode: isUnreachable ? "APP_UNREACHABLE" : "IPC_ERROR",
            message: error.localizedDescription,
            protected: false,
            nextSteps: nextSteps
        )
        if json {
            printJSON(errResp)
        } else {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            for step in nextSteps {
                fputs("Next Step: \(step)\n", stderr)
            }
        }
        exit(code)
    }
}

private func runIPCCommand(_ helperCommand: HelperCommand, json: Bool) -> Never {
    let client = HelperIPCClient()
    do {
        let resp = try client.send(helperCommand)
        if json {
            printJSON(resp)
        } else if resp.ok {
            printHumanStatus(resp)
        } else {
            fputs("Error: \(resp.message ?? "Command rejected by daemon.")\n", stderr)
        }
        exit(resp.ok ? 0 : 1)
    } catch {
        if json {
            printJSON(HelperResponse(ok: false, message: error.localizedDescription))
        } else {
            fputs("Daemon not running: \(error.localizedDescription)\n", stderr)
        }
        exit(1)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
let parsed = DaemonCLICommand.parse(args)

switch parsed {
case .failure(let error):
    fputs("\(error.localizedDescription)\n\n\(DaemonCLICommand.usageText)\n", stderr)
    exit(64)

case .success(.help):
    print(DaemonCLICommand.usageText)
    exit(0)

case .success(.selftest):
    exit(SelfTestRunner.runAll())

case .success(.probe):
    let smc = SMCClient()
    let telemetry = BatteryTelemetryReader(smc: smc)
    do {
        let caps = try smc.probeCapabilities()
        let snap = try telemetry.readSnapshot()
        let fwLimit = smc.readFirmwareChargeLimit()
        let conflicts = ConflictDetector.detectRunningConflicts()
        let enforced = PowerdChargePolicy.readEnforcedLimit()
        let pmsetLive = PowerdChargePolicy.livePmsetReading()
        let bootUUID = PowerdChargePolicy.currentBootSessionUUID()
        let fullOverride = PowerdChargePolicy.isFullChargeOverrideActive()
        let netInfo = NetworkContextReader().currentFingerprint()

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
        if let limitVal = enforced.limit {
            print("powerd Policy   : soclimit=\(limitVal)% (pmset=\(pmsetLive), boot=\(bootUUID != nil ? "verified" : "n/a"))")
        } else {
            print("powerd Policy   : \(enforced) (pmset=\(pmsetLive))")
        }
        print("Full Override   : \(fullOverride ? "active" : "inactive")")
        if let netInfo {
            print("Network Profile : \(netInfo.shortTag)")
        }
        if let reason = snap.parsedNotChargingReason {
            print(String(format: "CHNC Reason     : 0x%016llx (holdsChargeBack=%@)", reason.rawValue, reason.holdsChargeBack ? "true" : "false"))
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
        print("Charge          : \(snap.percentage)% (charging=\(snap.isCharging), AC=\(snap.externalConnected), adapter=\(snap.adapterWatts)W, dir=\(snap.chargeDirection.rawValue))")
        print(String(format: "Temperature     : %.1f °C", snap.temperatureC))
        print(String(format: "Voltage / Power : %.2f V / %.1f W (%.2f A)", snap.voltageV, snap.powerW, snap.amperageA))
        if let sysW = snap.systemLoadW {
            print(String(format: "System Load     : %.1f W", sysW))
        }
        if let batW = snap.smcBatteryPowerW {
            print(String(format: "SMC Batt Power  : %.1f W", batW))
        }
        print(String(format: "Health / Cycles : %.1f%% (%d cycles, %d/%d mAh)", snap.healthPercent, snap.cycleCount, snap.maxCapacityMAh, snap.designCapacityMAh))
        print("Conflicts       : \(conflicts.isEmpty ? "none" : conflicts.joined(separator: ", "))")
        exit(0)
    } catch {
        fputs("Probe failed: \(error.localizedDescription)\n", stderr)
        exit(1)
    }

case .success(.testLowLimit):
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
    signal(SIGINT, SIG_IGN)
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

case .success(.release):
    DaemonController().release()
    exit(0)

case .success(.status(let json)):
    runIPCCommand(.status, json: json)

case .success(.limit(let percent, let json)):
    runIPCCommand(.setLimit(percent), json: json)

case .success(.auto(let json)):
    runIPCCommand(.setAutoOptimal, json: json)

case .success(.topUp(let target, let json)):
    runIPCCommand(target == 100 ? .startTopUp : .startTopUpTarget(target), json: json)

case .success(.pause(let json)):
    let client = HelperIPCClient()
    do {
        let current = try client.send(.status)
        guard current.ok, let pct = current.status?.snapshot.percentage else {
            let msg = current.message ?? "Could not read current battery percentage."
            if json { printJSON(HelperResponse(ok: false, message: msg)) } else { fputs("Error: \(msg)\n", stderr) }
            exit(1)
        }
        runIPCCommand(.hold(pct), json: json)
    } catch {
        if json { printJSON(HelperResponse(ok: false, message: error.localizedDescription)) }
        else { fputs("Daemon not running: \(error.localizedDescription)\n", stderr) }
        exit(1)
    }

case .success(.discharge(let target, let json)):
    runIPCCommand(.hold(target), json: json)

case .success(.resume(let json)):
    runIPCCommand(.resumeCharging, json: json)

case .success(.calibrate(let action, let json)):
    switch action {
    case .start: runIPCCommand(.startCalibration, json: json)
    case .pause: runIPCCommand(.pauseCalibration, json: json)
    case .resume: runIPCCommand(.resumeCalibration, json: json)
    case .cancel: runIPCCommand(.cancelCalibration, json: json)
    }

case .success(.powerMode(let level, let json)):
    runIPCCommand(.setPowerMode(level), json: json)

case .success(.awake(let subcmd, let json)):
    runAwakeCommand(subcmd, json: json)

case .success(.serve):
    runHelperServer()
}
