import Foundation
import MacBatteryGuardCore
import SQLite3

enum SelfTestRunner {
    private static func makeSnapshot(
        pct: Int,
        charging: Bool = true,
        ac: Bool = true,
        full: Bool = false,
        tempC: Double = 30.0
    ) -> BatterySnapshot {
        BatterySnapshot(
            percentage: pct,
            isCharging: charging,
            externalConnected: ac,
            fullyCharged: full,
            temperatureC: tempC,
            voltageV: 12.5,
            amperageA: charging ? 2.5 : 0.0,
            powerW: charging ? 31.2 : 0.0,
            adapterWatts: ac ? 70 : 0,
            cycleCount: 38,
            healthPercent: 97.3,
            designCapacityMAh: 6249,
            maxCapacityMAh: 6078
        )
    }

    static func runAll() -> Int32 {
        var passed = 0
        var failed = 0
        func check(_ condition: Bool, _ name: String, detail: String = "") {
            if condition {
                passed += 1
                print("  [PASS] \(name)")
            } else {
                failed += 1
                print("  [FAIL] \(name)\(detail.isEmpty ? "" : " — \(detail)")")
            }
        }
        print("=== MacBatteryGuard Self-Test Suite ===")

        let legacyCaps = SMCCapabilities(
            chargeBackend: .tahoeCHTE,
            adapterBackend: .tahoeCHIE,
            supportsMagSafeLED: true,
            probedKeys: []
        )
        let firmwareCaps = SMCCapabilities(
            chargeBackend: .firmwareHysteresis,
            adapterBackend: .tahoeCHIE,
            supportsMagSafeLED: true,
            probedKeys: []
        )

        // 1. C ABI SMC struct exact size
        check(MemoryLayout<SMCKeyData>.size == 80, "SMCKeyData C ABI size == 80 bytes")

        // 2. Auto-Optimal defaults
        let defaults = AppSettings()
        let eff = defaults.effectivePolicy
        check(
            defaults.mode == .autoOptimal && eff.upperLimit == 80 && eff.sailingLower == 70
                && eff.thermalPauseC == 36.0 && eff.thermalResumeC == 33.0,
            "Auto-Optimal preset defaults (70-80% Sailing, 36/33C Thermal Guard)"
        )

        // 3. Sailing hysteresis (legacy/Tahoe direct SMC)
        var sailEngine = BatteryPolicyEngine()
        let d1 = sailEngine.evaluate(snapshot: makeSnapshot(pct: 65), settings: defaults, capabilities: legacyCaps)
        let d2 = sailEngine.evaluate(snapshot: makeSnapshot(pct: 80), settings: defaults, capabilities: legacyCaps)
        let d3 = sailEngine.evaluate(snapshot: makeSnapshot(pct: 75, charging: false), settings: defaults, capabilities: legacyCaps)
        let d4 = sailEngine.evaluate(snapshot: makeSnapshot(pct: 70, charging: false), settings: defaults, capabilities: legacyCaps)
        check(
            d1.action == .allowCharging && d2.action == .inhibitCharging && d2.phase == .holdingAtLimit
                && d3.action == .inhibitCharging && d3.phase == .sailingResting
                && d4.action == .allowCharging && d4.phase == .charging,
            "Sailing hysteresis 70%-80% prevents micro-recharging"
        )

        // 4. macOS 27+ Firmware hysteresis
        var fwEngine = BatteryPolicyEngine()
        let fwDec = fwEngine.evaluate(snapshot: makeSnapshot(pct: 74), settings: defaults, capabilities: firmwareCaps)
        check(
            fwDec.action == .setFirmwareHysteresis(lower: 70, upper: 80),
            "Firmware hysteresis backend selects bfF0/bfD0/bfE0 window [70, 80]"
        )

        // 5. Thermal Guard hysteresis
        var thermalEngine = BatteryPolicyEngine()
        let hot = thermalEngine.evaluate(snapshot: makeSnapshot(pct: 60, tempC: 36.5), settings: defaults, capabilities: legacyCaps)
        let warm = thermalEngine.evaluate(snapshot: makeSnapshot(pct: 60, tempC: 34.5), settings: defaults, capabilities: legacyCaps)
        let cool = thermalEngine.evaluate(snapshot: makeSnapshot(pct: 60, tempC: 33.0), settings: defaults, capabilities: legacyCaps)
        check(
            hot.phase == .thermalPaused && hot.action == .inhibitCharging
                && warm.phase == .thermalPaused && warm.action == .inhibitCharging
                && cool.phase == .charging && cool.action == .allowCharging,
            "Thermal Guard pauses at >=36C and resumes at <=33C"
        )

        // 6. Top Up 100% + auto-reset on unplug
        var topUpEngine = BatteryPolicyEngine()
        topUpEngine.startTopUp()
        let t1 = topUpEngine.evaluate(snapshot: makeSnapshot(pct: 85), settings: defaults, capabilities: legacyCaps)
        let t2 = topUpEngine.evaluate(snapshot: makeSnapshot(pct: 100, charging: false, full: true), settings: defaults, capabilities: legacyCaps)
        let t3 = topUpEngine.evaluate(snapshot: makeSnapshot(pct: 95, charging: false, ac: false), settings: defaults, capabilities: legacyCaps)
        check(
            t1.phase == .topUpCharging && t2.phase == .topUpFull && t2.topUpActive
                && t3.phase == .onBattery && !t3.topUpActive,
            "Top Up 100% charges to full and auto-resets after unplug"
        )

        // 7. Full Calibration 4-stage state machine
        var calEngine = BatteryPolicyEngine()
        calEngine.startCalibration()
        let c1 = calEngine.evaluate(snapshot: makeSnapshot(pct: 85), settings: defaults, capabilities: legacyCaps)
        let c2 = calEngine.evaluate(snapshot: makeSnapshot(pct: 100, full: true), settings: defaults, capabilities: legacyCaps)
        let c3 = calEngine.evaluate(snapshot: makeSnapshot(pct: 15, charging: false), settings: defaults, capabilities: legacyCaps)
        let c4 = calEngine.evaluate(snapshot: makeSnapshot(pct: 100, full: true), settings: defaults, capabilities: legacyCaps)
        let c5 = calEngine.evaluate(snapshot: makeSnapshot(pct: 80, charging: false), settings: defaults, capabilities: legacyCaps)
        check(
            c1.calibrationStage == .chargingTo100 && c1.action == .allowCharging
                && c2.calibrationStage == .dischargingTo15 && c2.action == .forceDischarge
                && c3.calibrationStage == .rechargingTo100 && c3.action == .allowCharging
                && c4.calibrationStage == .dischargingToTarget && c4.action == .forceDischarge
                && c5.calibrationStage == .idle && c5.phase == .holdingAtLimit
                && calEngine.lastCalibrationCompletedDate != nil,
            "Calibration 4-stage plugged-in cycle (100 -> 15 -> 100 -> 80)"
        )

        // 8. Manual custom overrides + reset to optimal
        var manual = AppSettings(mode: .manual)
        manual.manualUpperLimit = 75
        manual.manualSailingLower = 60
        manual.manualThermalPauseC = 38.0
        manual.manualThermalResumeC = 35.0
        let mEff = manual.effectivePolicy
        manual.resetManualToOptimal()
        check(
            mEff.upperLimit == 75 && mEff.sailingLower == 60 && mEff.thermalPauseC == 38.0
                && manual.manualUpperLimit == 80 && manual.manualSailingLower == 70 && manual.manualThermalPauseC == 36.0,
            "Manual custom limits and one-click reset to Auto-Optimal"
        )

        // 9. macOS charge limit: Top Up session and display state
        let limit80 = NativeLimitState(target: 80, isEnforced: true)
        let noLimit = NativeLimitState(target: 80, isEnforced: false)
        let topUp = TopUpSession(restoreLimit: 80)
        let fullTopUp = TopUpSession(restoreLimit: 80, reachedFull: true)
        check(
            topUp.next(snapshot: makeSnapshot(pct: 90), limit: noLimit) == .keep(topUp)
                && topUp.next(snapshot: makeSnapshot(pct: 90, charging: false, ac: false), limit: noLimit) == .keep(topUp)
                && topUp.next(snapshot: makeSnapshot(pct: 100, charging: false), limit: noLimit) == .keep(fullTopUp)
                && fullTopUp.next(snapshot: makeSnapshot(pct: 99, charging: false, ac: false), limit: noLimit) == .restore(80),
            "macOS limit: Top Up returns to the previous limit only after full charge and unplug"
        )
        check(
            topUp.next(snapshot: makeSnapshot(pct: 90), limit: limit80) == .superseded
                && fullTopUp.next(snapshot: makeSnapshot(pct: 99, ac: false), limit: limit80) == .superseded,
            "macOS limit: Top Up yields when the limit was changed elsewhere"
        )
        check(
            NativeChargePhase(snapshot: makeSnapshot(pct: 83, charging: false), limit: 80) == .drainingToLimit
                && NativeChargePhase(snapshot: makeSnapshot(pct: 80, charging: false), limit: 80) == .holding
                && NativeChargePhase(snapshot: makeSnapshot(pct: 70, charging: false), limit: 80) == .waiting
                && NativeChargePhase(snapshot: makeSnapshot(pct: 70), limit: 80) == .charging
                && NativeChargePhase(snapshot: makeSnapshot(pct: 100, charging: false), limit: 100) == .full
                && NativeChargePhase(snapshot: makeSnapshot(pct: 83, charging: false, ac: false), limit: 80) == .onBattery,
            "macOS limit: display state follows charge, limit and power source"
        )

        // 10. Out-of-range limits never reach macOS, and older settings files still load
        var rejected = true
        for value in [0, 79, 101, 300] {
            do { try NativeChargeLimitClient().setLimit(value); rejected = false }
            catch NativeChargeLimitError.outOfRange { continue }
            catch { rejected = false }
        }
        check(rejected, "macOS limit: values outside 80-100% are refused before any request")

        let coder = JSONEncoder()
        let oldFile = try? coder.encode(AppSettings())
        var withTopUp = AppSettings()
        withTopUp.topUp = fullTopUp
        withTopUp.preferredLimit = 80
        let decodedOld = oldFile.flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) }
        let decodedNew = (try? coder.encode(withTopUp)).flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) }
        check(
            oldFile.map { String(decoding: $0, as: UTF8.self) }
                .map { !$0.contains("topUp") && !$0.contains("preferredLimit") } == true
                && decodedOld == AppSettings() && decodedNew == withTopUp,
            "Older settings files load, and a saved Top Up and limit choice survive a restart"
        )

        check(
            limit80.check(preferred: 80) == .keep
                && NativeLimitState(target: 85, isEnforced: true).check(preferred: 80) == .restore(80)
                && noLimit.check(preferred: 80) == .restore(80)
                && noLimit.check(preferred: 100) == .keep
                && limit80.check(preferred: 100) == .restore(100)
                && limit80.check(preferred: nil) == .adopt(80)
                && noLimit.check(preferred: nil) == .keep,
            "macOS limit: a changed limit goes back to the user's choice, and an unset choice changes nothing"
        )

        // 11. Process matching for other battery apps
        check(
            ConflictDetector.detectRunningConflicts(in: [
                "/Applications/AlDente.app/Contents/MacOS/AlDente", "/opt/homebrew/bin/batt",
                "/Library/PrivilegedHelperTools/com.apphousekitchen.aldente-pro.helper"
            ]) == ["AlDente", "batt"]
                && ConflictDetector.detectRunningConflicts(in: ["/usr/bin/battery-notes", "/tmp/AlDente.txt", ""]).isEmpty,
            "Conflict detection matches battery apps by exact name only"
        )
        check(
            ProcessInspector.runningExecutablePaths().contains { $0.hasSuffix("/macbatteryguardd") },
            "Process scan covers every running process, including this one"
        )

        // 12. Coding agents: only a running prompt counts, in desktop apps and CLIs alike
        checkAgentActivity(check)

        // 13. Sleep prevention sessions and the reasons to end them
        let awake = AgentAwakeSettings()
        var careful = awake
        careful.stopsOnBattery = true
        var fearless = awake
        fearless.lowBatteryStop = 0
        check(
            awake.block(percentage: 20, onBattery: true, overheated: false) == .lowBattery(20)
                && awake.block(percentage: 21, onBattery: true, overheated: false) == nil
                && awake.block(percentage: 5, onBattery: false, overheated: false) == nil
                && awake.block(percentage: 0, onBattery: true, overheated: false) == nil
                && awake.block(percentage: 90, onBattery: false, overheated: true) == .overheated
                && careful.block(percentage: 90, onBattery: true, overheated: false) == .unplugged
                && careful.block(percentage: 90, onBattery: false, overheated: false) == nil
                && fearless.block(percentage: 3, onBattery: true, overheated: false) == nil,
            "Sleep prevention yields to low battery, unplugging and overheating"
        )
        let start = Date()
        check(
            !AwakeSession(until: start.addingTimeInterval(3600)).isExpired(at: start.addingTimeInterval(3599))
                && AwakeSession(until: start.addingTimeInterval(3600)).isExpired(at: start.addingTimeInterval(3600))
                && !AwakeSession(until: nil).isExpired(at: .distantFuture),
            "A timed session ends on time, and an unlimited one never does"
        )
        let earlier = #"{"enabled":true,"graceSeconds":10,"manualKeepAwake":true,"watchedProcesses":["codex"]}"#
        check(
            (try? JSONDecoder().decode(AgentAwakeSettings.self, from: Data(earlier.utf8)))
                == AgentAwakeSettings(watchedProcesses: ["codex"]),
            "Sleep prevention settings from earlier versions still load"
        )

        print("Summary: \(passed) passed, \(failed) failed")
        return failed == 0 ? 0 : 1
    }

    /// Runs the detector on made-up records in a temporary home folder.
    private static func checkAgentActivity(_ check: (Bool, String, String) -> Void) {
        let files = FileManager.default
        let home = files.temporaryDirectory.appendingPathComponent("mbg-selftest-\(UUID().uuidString)")
        defer { try? files.removeItem(at: home) }
        let now = Date()
        let launch = now.addingTimeInterval(-600)

        func write(_ path: String, _ text: String, append: Bool = false, age: TimeInterval = 1) {
            let url = home.appendingPathComponent(path)
            try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let old = append ? (try? Data(contentsOf: url)) ?? Data() : Data()
            try? (old + Data(text.utf8)).write(to: url)
            try? files.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        func sql(_ path: String, _ statement: String) {
            let url = home.appendingPathComponent(path)
            try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var database: OpaquePointer?
            sqlite3_open(url.path, &database)
            sqlite3_exec(database, statement, nil, nil, nil)
            sqlite3_close(database)
        }
        let apps = [
            RunningProcess(pid: 11, path: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/codex"),
            RunningProcess(pid: 12, path: "/Applications/Claude.app/Contents/MacOS/Claude"),
            RunningProcess(pid: 13, path: "/Applications/Antigravity.app/Contents/MacOS/Antigravity"),
            RunningProcess(pid: 14, path: "/Applications/OpenCode.app/Contents/MacOS/OpenCode"),
            RunningProcess(pid: 15, path: "/Applications/Kiro.app/Contents/MacOS/Kiro")
        ]
        let names = AgentAwakeSettings.defaultWatchedProcesses
        // A new monitor each time, unless a check is about following the same file.
        func working(_ monitor: AgentActivityMonitor? = nil, running: [RunningProcess]? = nil) -> [String] {
            (monitor ?? AgentActivityMonitor(home: home, startTime: { _ in launch }))
                .workingAgents(among: names, processes: running ?? apps, now: now)
        }

        check(working() == [], "Agents: open apps without a running prompt do not count", "\(working())")

        // Claude Code
        func claude(_ status: String, pid: Int = 12, startedAt: Date) {
            write(".claude/sessions/s.json", #"{"pid":\#(pid),"status":"\#(status)","startedAt":\#(Int(startedAt.timeIntervalSince1970 * 1000))}"#)
        }
        claude("busy", startedAt: launch)
        let busy = working()
        claude("idle", startedAt: launch)
        let idle = working()
        claude("busy", pid: 99, startedAt: launch)
        let ended = working()
        claude("busy", startedAt: launch.addingTimeInterval(-60))
        let reused = working()
        check(
            busy == ["claude"] && idle.isEmpty && ended.isEmpty && reused.isEmpty,
            "Agents: Claude Code counts while busy, not when idle, ended or a reused process number",
            "\(busy) \(idle) \(ended) \(reused)"
        )
        try? files.removeItem(at: home)

        // Codex, followed through one growing log
        let log = ".codex/sessions/2026/01/02/rollout-a.jsonl"
        func event(_ type: String) -> String { #"{"type":"event_msg","payload":{"type":"\#(type)","turn_id":"x"}}"# + "\n" }
        let quoted = #"{"payload":{"type":"message","text":"\"payload\":{\"type\":\"task_complete\""}}"# + "\n"
        let follower = AgentActivityMonitor(home: home, startTime: { _ in launch })
        write(log, event("task_started") + quoted)
        var steps = [working(follower)]
        write(log, String(repeating: #"{"payload":{"type":"token_count"}}"# + "\n", count: 40_000), append: true)
        steps += [working(follower), working()]
        write(log, event("task_complete"), append: true)
        steps += [working(follower), working()]
        write(log, event("task_started"), append: true)
        steps += [working(follower)]
        write(log, event("turn_aborted"), append: true)
        steps += [working(follower)]
        check(
            steps == [["codex"], ["codex"], ["codex"], [], [], ["codex"], []],
            "Agents: Codex counts from the start to the end of a turn, however long the log is", "\(steps)"
        )
        write(log, event("task_started"), age: 700)
        let crashed = working()
        let veteran = AgentActivityMonitor(home: home, startTime: { _ in now.addingTimeInterval(-90_000) })
        let quiet = working(veteran)
        write(log, "", append: true, age: 3700)
        let stale = working(veteran)
        write(log, "", append: true)
        check(
            crashed.isEmpty && quiet == ["codex"] && stale.isEmpty && working(running: [apps[1]]).isEmpty,
            "Agents: a turn left open by a crash, an hour of silence or a closed app does not count",
            "\(crashed) \(quiet) \(stale)"
        )
        try? files.removeItem(at: home)

        // Kiro
        let messages = ".kiro/sessions/w/sess_1/messages.jsonl"
        write(messages, #"{"id":"1","payload":{"type":"turn_start"}}"# + "\n")
        let kiroOpen = working()
        write(messages, #"{"id":"2","payload":{"type":"turn_end"}}"# + "\n", append: true)
        let kiroDone = working()
        write("Library/Application Support/kiro-cli/turn-markers/15.json", #"{"pid":15,"engine":"x"}"#)
        let kiroMarker = working()
        check(
            kiroOpen == ["kiro-cli"] && kiroDone.isEmpty && kiroMarker == ["kiro-cli"],
            "Agents: Kiro counts while a turn is open, in the app and the CLI", "\(kiroOpen) \(kiroDone) \(kiroMarker)"
        )
        try? files.removeItem(at: home)

        // OpenCode
        let millis = Int(now.timeIntervalSince1970 * 1000)
        let store = ".local/share/opencode/opencode.db"
        sql(store, """
            CREATE TABLE session_v2 (time_busy INTEGER, time_idle INTEGER, time_updated INTEGER);
            INSERT INTO session_v2 VALUES (\(millis - 9000), \(millis - 5000), \(millis - 5000));
            """)
        let openIdle = working()
        sql(store, "INSERT INTO session_v2 VALUES (\(millis - 2000), \(millis - 5000), \(millis - 2000))")
        let openBusy = working()
        check(
            openIdle.isEmpty && openBusy == ["opencode"],
            "Agents: OpenCode counts while a session is busier than it is idle", "\(openIdle) \(openBusy)"
        )
        try? files.removeItem(at: home)

        // Antigravity
        let summaries = ".gemini/antigravity/conversation_summaries.db"
        let stamp = now.addingTimeInterval(-3).ISO8601Format().replacingOccurrences(of: "T", with: " ")
        sql(summaries, """
            CREATE TABLE conversation_summaries (status TEXT, not_fully_idle NUMERIC, last_modified_time DATETIME);
            INSERT INTO conversation_summaries VALUES ('CASCADE_RUN_STATUS_IDLE', 0, '\(stamp)');
            """)
        let gravityIdle = working()
        sql(summaries, "UPDATE conversation_summaries SET status = 'CASCADE_RUN_STATUS_RUNNING'")
        let gravityBusy = working()
        sql(summaries, "UPDATE conversation_summaries SET status = 'CASCADE_RUN_STATUS_IDLE'")
        write(".gemini/antigravity/conversations/a.db", "x", age: 120)
        let gravityQuiet = working()
        write(".gemini/antigravity/conversations/a.db", "x", age: 5)
        let gravityWriting = working()
        check(
            gravityIdle.isEmpty && gravityBusy == ["agy"] && gravityQuiet.isEmpty && gravityWriting == ["agy"],
            "Agents: Antigravity counts while it runs or writes steps",
            "\(gravityIdle) \(gravityBusy) \(gravityQuiet) \(gravityWriting)"
        )
    }
}
