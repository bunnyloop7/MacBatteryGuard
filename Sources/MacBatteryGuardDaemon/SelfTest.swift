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

        // 14. Everything the helper does through the macOS charge limit
        checkMacOSLimitPolicy(check)

        // 15. Newer settings, alerts, schedules, links, history and energy figures
        checkExtras(check)

        // 16. Premium feature additions: Top Up auto-cancel, After macOS Calibration, High Power Mode,
        // health history & CSV, rolling power averages, extended alerts & links, conflict list
        checkPremiumAdditions(check)

        print("Summary: \(passed) passed, \(failed) failed")
        return failed == 0 ? 0 : 1
    }

    /// Plays the policy against a battery that behaves like macOS does: it charges to the limit, and above the
    /// limit it runs the Mac from the battery although the charger is attached.
    private struct SimulatedMac {
        var percentage: Int
        var plugged = true
        var temperature = 30.0
        var limit = NativeLimitState(target: 80, isEnforced: true)
        var refusesLow = false
        var engine = BatteryPolicyEngine()
        var keeper = ChargeLimitKeeper()
        var writes: [Int] = []
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        private var wasCharging = false

        init(percentage: Int) { self.percentage = percentage }

        static let caps = SMCCapabilities(
            chargeBackend: .unsupported, adapterBackend: .tahoeCHIE, supportsMagSafeLED: true, probedKeys: []
        ).usingMacOSLimit()

        /// One helper round, then one percent of charging or use.
        @discardableResult
        mutating func round(_ settings: AppSettings, moves: Bool = true) -> PolicyDecision {
            let snapshot = SelfTestRunner.makeSnapshot(
                pct: percentage, charging: wasCharging, ac: plugged, full: percentage >= 100, tempC: temperature
            )
            let decision = engine.evaluate(snapshot: snapshot, settings: settings, capabilities: Self.caps, now: clock)
            let wanted = engine.macOSLimit(for: decision, percentage: percentage, settings: settings)
            if let wanted, let write = keeper.next(desired: wanted, current: limit, now: clock) {
                writes.append(write)
                if !(refusesLow && write < 80) {
                    limit = NativeLimitState(target: write, isEnforced: write < 100)
                }
            }
            clock += 5
            if moves {
                wasCharging = plugged && percentage < limit.effectiveLimit
                if wasCharging { percentage += 1 } else if !plugged || percentage > limit.effectiveLimit { percentage -= 1 }
            }
            return decision
        }
    }

    private static func checkMacOSLimitPolicy(_ check: (Bool, String, String) -> Void) {
        var low = AppSettings(mode: .manual)
        low.manualUpperLimit = 60
        low.manualSailingLower = 50

        // Charging to a limit below 80%, then Sailing
        var mac = SimulatedMac(percentage: 40)
        for _ in 0..<40 { mac.round(low) }
        let reached = mac.percentage
        mac.plugged = false
        for _ in 0..<5 { mac.round(low) }
        mac.plugged = true
        for _ in 0..<10 { mac.round(low) }
        let rested = mac.percentage
        mac.plugged = false
        for _ in 0..<6 { mac.round(low) }
        let floor = mac.percentage
        mac.plugged = true
        for _ in 0..<30 { mac.round(low) }
        check(
            reached == 60 && rested == 55 && floor == 49 && mac.percentage == 60,
            "Helper: charges to 60%, does not refill at 55%, refills from the lower bound",
            "\(reached) \(rested) \(floor) \(mac.percentage)"
        )

        // A raised limit is charged to at once, also while Sailing rests
        mac = SimulatedMac(percentage: 60)
        for _ in 0..<5 { mac.round(low) }
        var raised = low
        raised.manualUpperLimit = 65
        for _ in 0..<10 { mac.round(raised) }
        check(mac.percentage == 65, "Helper: raising the limit charges to the new one", "\(mac.percentage)")

        // Above the limit: down to it by default, or left alone
        mac = SimulatedMac(percentage: 90)
        for _ in 0..<50 { mac.round(low) }
        let lowered = mac.percentage
        var gentle = low
        gentle.extra.drainsToLimit = false
        mac = SimulatedMac(percentage: 90)
        for _ in 0..<20 { mac.round(gentle) }
        let left = mac.percentage
        mac.plugged = false
        for _ in 0..<20 { mac.round(gentle) }
        mac.plugged = true
        for _ in 0..<20 { mac.round(gentle) }
        check(
            lowered == 60 && left == 90 && mac.percentage == 70,
            "Helper: drains to the limit, or never drains and never charges above it", "\(lowered) \(left) \(mac.percentage)"
        )

        // Heat
        mac = SimulatedMac(percentage: 50)
        mac.round(low)
        mac.temperature = 37
        for _ in 0..<10 { mac.round(low) }
        let paused = mac.percentage
        mac.temperature = 32
        for _ in 0..<20 { mac.round(low) }
        check(
            paused <= 52 && mac.percentage == 60, "Helper: heat stops charging where it is, and cooling resumes it",
            "\(paused) \(mac.percentage)"
        )

        // Pause, discharge and resume
        mac = SimulatedMac(percentage: 50)
        mac.engine.hold(at: 50)
        for _ in 0..<10 { mac.round(low) }
        let held = mac.percentage
        mac.engine.hold(at: 45)
        for _ in 0..<20 { mac.round(low) }
        let drained = mac.percentage
        mac.engine.resumeNormalCharging()
        for _ in 0..<30 { mac.round(low) }
        check(
            held == 50 && drained == 45 && mac.percentage == 60, "Helper: pause holds, discharge stops at its level, resume charges",
            "\(held) \(drained) \(mac.percentage)"
        )

        // Top Up
        mac = SimulatedMac(percentage: 60)
        mac.engine.startTopUp()
        for _ in 0..<50 { mac.round(low) }
        let full = mac.percentage
        mac.plugged = false
        for _ in 0..<3 { mac.round(low) }
        mac.plugged = true
        for _ in 0..<60 { mac.round(low) }
        check(
            full == 100 && mac.percentage == 60, "Helper: Top Up fills the battery and ends after unplugging",
            "\(full) \(mac.percentage)"
        )

        // Calibration, with the charger pulled for a while in the middle
        mac = SimulatedMac(percentage: 60)
        mac.engine.startCalibration()
        var seen: [CalibrationStage] = []
        var lowest = 100
        for step in 0..<400 {
            mac.plugged = !(60..<70).contains(step)
            let decision = mac.round(low)
            lowest = min(lowest, mac.percentage)
            if seen.last != decision.calibrationStage { seen.append(decision.calibrationStage) }
        }
        check(
            seen == [.chargingTo100, .dischargingTo15, .rechargingTo100, .dischargingToTarget, .idle]
                && (14...15).contains(lowest) && mac.percentage == 60
                && mac.engine.lastCalibrationCompletedDate != nil,
            "Helper: calibration goes full, 15%, full and back to the limit, even if unplugged on the way",
            "\(seen) \(lowest) \(mac.percentage)"
        )

        // Writes stay rare, and a refusal ends in a protected battery
        mac = SimulatedMac(percentage: 60)
        for _ in 0..<200 { mac.round(low) }
        let quiet = mac.writes
        mac = SimulatedMac(percentage: 60)
        mac.refusesLow = true
        mac.limit = NativeLimitState(target: 80, isEnforced: false)
        for _ in 0..<20 { mac.round(low, moves: false) }
        check(
            quiet == [60] && mac.limit == NativeLimitState(target: 80, isEnforced: true)
                && !mac.keeper.acceptsLowLimits && mac.writes.count <= 4,
            "Helper: writes the limit once, and falls back to 80% when macOS refuses less",
            "\(quiet) \(mac.limit) \(mac.writes)"
        )

        // Another program that keeps changing the limit
        var keeper = ChargeLimitKeeper()
        var contested = 0
        let start = Date()
        for second in stride(from: 0, to: 600, by: 5) {
            let now = start.addingTimeInterval(Double(second))
            if keeper.next(desired: 80, current: NativeLimitState(target: 95, isEnforced: true), now: now) != nil {
                contested += 1
            }
        }
        check(
            contested <= 14 && keeper.isContested, "Helper: does not fight another program over the limit", "\(contested)"
        )

        // Cutting the adapter looks like unplugging on macOS 26 and earlier
        let legacy = SMCCapabilities(
            chargeBackend: .tahoeCHTE, adapterBackend: .tahoeCHIE, supportsMagSafeLED: true, probedKeys: []
        )
        var cutter = BatteryPolicyEngine()
        cutter.startCalibration()
        let actions = [(100, true), (99, false), (50, false), (15, false), (15, true)].map { pct, ac in
            cutter.evaluate(
                snapshot: makeSnapshot(pct: pct, charging: false, ac: ac, full: pct == 100),
                settings: AppSettings(), capabilities: legacy
            ).action
        }
        check(
            actions == [.forceDischarge, .forceDischarge, .forceDischarge, .allowCharging, .allowCharging],
            "Calibration keeps discharging while the adapter is cut, then gives the adapter back", "\(actions)"
        )
        var draining = AppSettings()
        draining.extra.drainsToLimit = true
        var drainer = BatteryPolicyEngine()
        let drain = [(82, true), (81, false), (80, false), (80, true)].map { pct, ac in
            drainer.evaluate(
                snapshot: makeSnapshot(pct: pct, charging: false, ac: ac), settings: draining, capabilities: legacy
            ).action
        }
        check(
            drain == [.forceDischarge, .forceDischarge, .inhibitCharging, .inhibitCharging],
            "Automatic discharge cuts the adapter above the limit and gives it back at the limit", "\(drain)"
        )
    }

    private static func checkExtras(_ check: (Bool, String, String) -> Void) {
        // Settings
        var settings = AppSettings()
        settings.extra.schedule = [ScheduleRule(action: .setLimit(85), hour: 7, minute: 30, weekdays: [2, 3])]
        settings.extra.alerts = [.hot]
        settings.extra.lowPower = .belowLevel
        let coded = (try? JSONEncoder().encode(settings)).flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) }
        let strange = #"{"menuBarStyle":"hologram","lowPowerLevel":400,"menuBarShowsPower":true}"#
        let tolerant = try? JSONDecoder().decode(ExtraSettings.self, from: Data(strange.utf8))
        check(
            coded == settings && tolerant?.menuBarStyle == .iconAndPercent && tolerant?.lowPowerLevel == 90
                && tolerant?.menuBarShowsPower == true,
            "Newer settings survive a restart, and unknown values fall back to defaults", ""
        )

        var lit = AppSettings()
        let untouched = lit.ledMode(for: .macOSLimit) == .system && lit.ledMode(for: .tahoeCHTE) == .status
        lit.extra.led = .off
        check(
            untouched && lit.ledMode(for: .macOSLimit) == .off,
            "The MagSafe light stays with macOS 27 until the user chooses otherwise", ""
        )

        // Alerts
        var tracker = AlertTracker()
        func alerts(_ pct: Int, ac: Bool = true, tempC: Double = 30) -> [AlertKind] {
            tracker.update(snapshot: makeSnapshot(pct: pct, ac: ac, tempC: tempC), limit: 80)
        }
        let fired = [
            alerts(80), alerts(79), alerts(80), alerts(70), alerts(80), alerts(80, tempC: 41), alerts(80, tempC: 39),
            alerts(80, tempC: 40), alerts(21, ac: false), alerts(20, ac: false), alerts(19, ac: false)
        ]
        check(
            fired == [[], [], [], [], [.limitReached], [.hot], [], [], [], [.lowBattery], []],
            "Alerts fire once, and not for what was already true at launch", "\(fired)"
        )

        // Schedule, in a fixed time zone. 2027-01-04 is a Monday.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
        }
        let weekday = ScheduleRule(action: .topUp, hour: 7, minute: 30, weekdays: [2, 3, 4, 5, 6])
        let once = ScheduleRule(action: .topUp, hour: 7, minute: 30, weekdays: [])
        var off = weekday
        off.isOn = false
        check(
            weekday.nextRun(after: at(8, 8, 0), calendar: calendar) == at(11, 7, 30)
                && once.nextRun(after: at(8, 8, 0), calendar: calendar) == at(9, 7, 30)
                && off.nextRun(after: at(8, 8, 0), calendar: calendar) == nil
                && weekday.isDue(since: at(4, 7, 29), now: at(4, 7, 30), calendar: calendar)
                && !weekday.isDue(since: at(4, 7, 30), now: at(4, 7, 31), calendar: calendar)
                && weekday.isDue(since: at(4, 1, 0), now: at(4, 7, 55), calendar: calendar)
                && !weekday.isDue(since: at(4, 1, 0), now: at(4, 8, 5), calendar: calendar)
                && !weekday.isDue(since: at(3, 7, 0), now: at(3, 8, 0), calendar: calendar),
            "Schedules run on their days, up to half an hour late, and only once", ""
        )

        // Links
        func action(_ text: String) -> AutomationAction? {
            URL(string: "macbatteryguard://" + text).flatMap { AutomationAction(url: $0) }
        }
        let good: [(String, AutomationAction)] = [
            ("limit/85", .setLimit(85)), ("topup", .topUp), ("normal", .normalCharging), ("pause", .pauseCharging),
            ("discharge/60", .discharge(60)), ("calibrate", .calibrate), ("lowpower/on", .lowPower(true)),
            ("lowpower/off", .lowPower(false)), ("awake", .keepAwake(hours: nil)), ("awake/3", .keepAwake(hours: 3)),
            ("awake/off", .allowSleep)
        ]
        let bad = ["limit", "limit/49", "limit/101", "limit/8x", "limit/85/1", "awake/0", "awake/13", "discharge/5", "lowpower", "format"]
        check(
            good.allSatisfy { action($0.0) == $0.1 } && bad.allSatisfy { action($0) == nil }
                && AutomationAction(url: URL(string: "https://limit/85")!) == nil,
            "Links: known actions are read, anything else is refused", ""
        )

        // History
        var history = BatteryHistory()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for minute in stride(from: 0, to: 9 * 24 * 60, by: 1) {
            _ = history.record(makeSnapshot(pct: minute == 500 ? 100 : 80), now: start.addingTimeInterval(Double(minute) * 60))
        }
        let end = start.addingTimeInterval(9 * 86_400)
        check(
            (2015...2017).contains(history.samples.count) && history.lastFullCharge == start.addingTimeInterval(30_000)
                && (287...289).contains(history.recent(hours: 24, now: end).count),
            "History keeps a week in five-minute steps and remembers the last full charge",
            "\(history.samples.count) \(history.recent(hours: 24, now: end).count)"
        )

        // Energy
        let output = "PID POWER\n10 0.0\n\nProcesses: 3\nPID    POWER\n10     20.5\n11     4.5 \n12     30.0\n99     8.0\n13     0.0\n"
        let energy = EnergyUse.summarize(output, processes: [
            RunningProcess(pid: 10, path: "/Applications/A.app/Contents/MacOS/A"),
            RunningProcess(pid: 11, path: "/Applications/A.app/Contents/Frameworks/H.app/Contents/MacOS/H"),
            RunningProcess(pid: 12, path: "/usr/sbin/tool"), RunningProcess(pid: 13, path: "/usr/sbin/idle")
        ])
        check(
            energy.map(\.name) == ["tool", "A"] && energy.map(\.impact) == [30, 25],
            "Energy use adds an app's helpers to the app and skips idle programs", "\(energy)"
        )

        // Low Power Mode
        let custom = "Battery Power:\n Sleep On Power Button 1\n powermode            1\nAC Power:\n powermode            2\n"
        let state = PowerModeState(custom)
        var extra = ExtraSettings()
        func changes(_ rule: LowPowerRule, _ percentage: Int = 50) -> [[String]] {
            extra.lowPower = rule
            return state?.changes(for: extra, percentage: percentage) ?? [["unreadable"]]
        }
        check(
            state == PowerModeState(battery: 1, adapter: 2) && changes(.unmanaged).isEmpty && changes(.onBattery).isEmpty
                && changes(.always) == [["-c", "lowpowermode", "1"]]
                && changes(.onAdapter) == [["-b", "lowpowermode", "0"], ["-c", "lowpowermode", "1"]]
                && changes(.belowLevel) == [["-b", "lowpowermode", "0"]] && changes(.belowLevel, 30).isEmpty,
            "Low Power Mode changes only what a rule needs", ""
        )

        // Readings
        let charging = BatterySnapshot(
            percentage: 60, isCharging: true, externalConnected: true, fullyCharged: false, temperatureC: 30,
            voltageV: 12, amperageA: 3, powerW: 36, adapterWatts: 70, cycleCount: 1, healthPercent: 100,
            designCapacityMAh: 6000, maxCapacityMAh: 6000, adapterPowerW: 50, minutesToFull: 90
        )
        check(
            charging.systemPowerW == 14 && charging.minutesToReach(80) == 24 && charging.minutesToReach(100) == 90
                && charging.minutesToReach(60) == nil
                && NativeChargePhase(snapshot: charging, limit: 50) == .chargingPastLimit
                && ConflictDetector.detectRunningConflicts(in: [
                    "/Applications/Battery Toolkit.app/Contents/MacOS/Battery Toolkit",
                    "/Applications/battery.app/Contents/MacOS/battery", "/usr/bin/battery"
                ]) == ["Battery Toolkit", "battery"],
            "Power flow, time to the limit, macOS charging past the limit and more battery apps are recognized",
            "\(String(describing: charging.systemPowerW)) \(String(describing: charging.minutesToReach(80)))"
        )
    }

    private static func checkPremiumAdditions(_ check: (Bool, String, String) -> Void) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // 1. Top Up auto-cancel after N hours (both Helper engine and Native TopUpSession)
        var autoCancelSettings = AppSettings()
        autoCancelSettings.extra.topUpAutoCancelHours = 2
        var topUpEngine = BatteryPolicyEngine()
        topUpEngine.startTopUp()
        let dFull = topUpEngine.evaluate(
            snapshot: makeSnapshot(pct: 100, charging: false, full: true),
            settings: autoCancelSettings, capabilities: SimulatedMac.caps, now: now
        )
        let dStill = topUpEngine.evaluate(
            snapshot: makeSnapshot(pct: 100, charging: false, full: true),
            settings: autoCancelSettings, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(3600)
        )
        let dExpired = topUpEngine.evaluate(
            snapshot: makeSnapshot(pct: 100, charging: false, full: true),
            settings: autoCancelSettings, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(2 * 3600)
        )
        let nativeNoLimit = NativeLimitState(target: 80, isEnforced: false)
        let s0 = TopUpSession(restoreLimit: 80)
        let step1 = s0.next(snapshot: makeSnapshot(pct: 100, charging: false, full: true), limit: nativeNoLimit, autoCancelHours: 2, now: now)
        var step2: TopUpSession.Step?
        if case .keep(let s1) = step1 {
            step2 = s1.next(snapshot: makeSnapshot(pct: 100, charging: false, full: true), limit: nativeNoLimit, autoCancelHours: 2, now: now.addingTimeInterval(2 * 3600))
        }
        check(
            dFull.phase == .topUpFull && dStill.phase == .topUpFull && dExpired.phase == .holdingAtLimit
                && !dExpired.topUpActive && step2 == .restore(80),
            "Top Up auto-cancels after configured hours at 100% (Helper & Native)",
            "\(dFull.phase) \(dStill.phase) \(dExpired.phase) \(String(describing: step2))"
        )

        // 2. After macOS Calibration actions (sustained >=60s past enforced limit <100; ignores Top Up & limit drops)
        var holdAfter = AppSettings()
        holdAfter.extra.afterMacOSCalibration = .holdWithoutDischarge
        var holdEngine = BatteryPolicyEngine()
        _ = holdEngine.evaluate(snapshot: makeSnapshot(pct: 85, charging: true), settings: holdAfter, capabilities: SimulatedMac.caps, observedMacOSLimit: 80, now: now)
        let tooEarly = holdEngine.isMacOSCalibrating
        _ = holdEngine.evaluate(snapshot: makeSnapshot(pct: 90, charging: true), settings: holdAfter, capabilities: SimulatedMac.caps, observedMacOSLimit: 80, now: now.addingTimeInterval(65))
        let detected = holdEngine.isMacOSCalibrating
        let afterHold = holdEngine.evaluate(snapshot: makeSnapshot(pct: 100, charging: false, full: true), settings: holdAfter, capabilities: SimulatedMac.caps, observedMacOSLimit: 80, now: now.addingTimeInterval(600))

        var contAfter = AppSettings()
        contAfter.extra.afterMacOSCalibration = .continueCalibration
        var contEngine = BatteryPolicyEngine()
        _ = contEngine.evaluate(snapshot: makeSnapshot(pct: 85, charging: true), settings: contAfter, capabilities: SimulatedMac.caps, observedMacOSLimit: 80, now: now)
        _ = contEngine.evaluate(snapshot: makeSnapshot(pct: 92, charging: true), settings: contAfter, capabilities: SimulatedMac.caps, observedMacOSLimit: 80, now: now.addingTimeInterval(65))
        let afterCont = contEngine.evaluate(snapshot: makeSnapshot(pct: 100, charging: false, full: true), settings: contAfter, capabilities: SimulatedMac.caps, observedMacOSLimit: 80, now: now.addingTimeInterval(600))

        // Must NOT false-trigger when Top Up was cancelled at 98% or observed limit is 100%
        var falseEngine = BatteryPolicyEngine()
        falseEngine.startTopUp()
        _ = falseEngine.evaluate(snapshot: makeSnapshot(pct: 98, charging: true), settings: contAfter, capabilities: SimulatedMac.caps, observedMacOSLimit: 100, now: now)
        falseEngine.cancelTopUp()
        _ = falseEngine.evaluate(snapshot: makeSnapshot(pct: 99, charging: true), settings: contAfter, capabilities: SimulatedMac.caps, observedMacOSLimit: 100, now: now.addingTimeInterval(10))
        let afterCancelledTopUp = falseEngine.evaluate(snapshot: makeSnapshot(pct: 100, charging: false, full: true), settings: contAfter, capabilities: SimulatedMac.caps, observedMacOSLimit: 80, now: now.addingTimeInterval(20))

        check(
            !tooEarly && detected && afterHold.phase == .paused && holdEngine.holdTarget == 100 && holdEngine.lastCalibrationCompletedDate != nil
                && afterCont.phase == .calibrating && afterCont.calibrationStage == .dischargingTo15 && contEngine.calibrationStartedAt != nil
                && afterCancelledTopUp.calibrationStage == .idle,
            "After macOS Calibration requires sustained override past enforced limit and avoids Top Up false triggers",
            "\(tooEarly) \(detected) \(afterHold.phase) \(afterCont.phase) \(afterCancelledTopUp.calibrationStage)"
        )

        // 3. High Power Mode capabilities and rules
        let caps = PowerModeCapabilities(capOutput: "Capabilities for AC Power:\n lowpowermode\n highpowermode\n")
        let pmState = PowerModeState(battery: 0, adapter: 0)
        var pmExtra = ExtraSettings()
        pmExtra.highPower = .onAdapter
        let hpChanges = pmState.changes(for: pmExtra, percentage: 80, supportsHighPower: caps.supportsHighPower)
        pmExtra.lowPower = .onBattery
        let comboChanges = pmState.changes(for: pmExtra, percentage: 80, supportsHighPower: caps.supportsHighPower)
        let pmBatHigh = PowerModeState(battery: 2, adapter: 2)
        pmExtra.lowPower = .unmanaged
        let resetBatHigh = pmBatHigh.changes(for: pmExtra, percentage: 80, supportsHighPower: true)
        check(
            caps.supportsLowPower && caps.supportsHighPower
                && hpChanges == [["-c", "powermode", "2"]]
                && comboChanges == [["-b", "lowpowermode", "1"], ["-c", "powermode", "2"]]
                && resetBatHigh == [["-b", "powermode", "0"]],
            "High Power Mode rules combine cleanly with Low Power Mode and reset battery high-power when onAdapter",
            "\(hpChanges) \(comboChanges) \(resetBatHigh)"
        )

        // 4. Extended URL links
        func parse(_ text: String) -> AutomationAction? {
            URL(string: "macbatteryguard://" + text).flatMap { AutomationAction(url: $0) }
        }
        check(
            parse("auto") == .autoOptimal
                && parse("highpower/on") == .highPower(true)
                && parse("highpower/off") == .highPower(false)
                && parse("powermode/auto") == .powerMode(.automatic)
                && parse("powermode/low") == .powerMode(.lowPower)
                && parse("powermode/high") == .powerMode(.highPower)
                && parse("sailing/on") == .sailing(true)
                && parse("sailing/off") == .sailing(false)
                && parse("heat/off") == nil
                && parse("powermode/turbo") == nil,
            "Extended URL links parse power mode, sailing, and auto-optimal while blocking heat/off",
            ""
        )

        // 5. Health history, lifetime stats, backward-compatible decode, and CSV export
        var history = BatteryHistory()
        let day1 = makeSnapshot(pct: 80, charging: true, ac: true, tempC: 35.0)
        let day2Snap = BatterySnapshot(
            percentage: 75, isCharging: false, externalConnected: false, fullyCharged: false,
            temperatureC: 28.0, voltageV: 12.2, amperageA: -1.5, powerW: -18.3, adapterWatts: 0,
            cycleCount: 40, healthPercent: 96.5, designCapacityMAh: 6249, maxCapacityMAh: 6030,
            rawMaxCapacityMAh: 5900, designCycleCount: 1000, systemLoadW: 18.3
        )
        _ = history.record(day1, now: now)
        _ = history.record(day2Snap, now: now.addingTimeInterval(86_400))
        let csv = history.exportCSV()
        let oldHistoryJSON = #"{"samples":[]}"#
        let decodedOldHistory = try? JSONDecoder().decode(BatteryHistory.self, from: Data(oldHistoryJSON.utf8))
        check(
            history.healthRecords.count == 2
                && history.stats.minTemperatureC == 28.0 && history.stats.maxTemperatureC == 35.0
                && history.stats.maxDischargePowerW == 18.3
                && csv.contains("section,timestamp") && csv.contains("telemetry,") && csv.contains("health,")
                && decodedOldHistory != nil && day2Snap.rawHealthPercent == 94.4,
            "BatteryHistory records daily health, lifetime extremes, CSV export, and decodes legacy files",
            "\(history.healthRecords.count) \(String(describing: history.stats)) \(String(describing: day2Snap.rawHealthPercent))"
        )

        // 6. Rolling power average
        var avg = PowerRollingAverage()
        let s10 = BatterySnapshot(
            percentage: 50, isCharging: false, externalConnected: false, fullyCharged: false,
            temperatureC: 30, voltageV: 12.0, amperageA: -1.0, powerW: -12.0, adapterWatts: 0,
            cycleCount: 10, healthPercent: 100, designCapacityMAh: 6000, maxCapacityMAh: 6000
        )
        let s20 = BatterySnapshot(
            percentage: 50, isCharging: false, externalConnected: false, fullyCharged: false,
            temperatureC: 30, voltageV: 12.0, amperageA: -2.0, powerW: -24.0, adapterWatts: 0,
            cycleCount: 10, healthPercent: 100, designCapacityMAh: 6000, maxCapacityMAh: 6000
        )
        avg.record(s10, now: now)
        avg.record(s20, now: now.addingTimeInterval(60))
        let avgSys = avg.averageSystemPowerW(minutes: 5, now: now.addingTimeInterval(60))
        let estMins = avg.estimatedMinutesToEmpty(snapshot: s20, minutes: 5, now: now.addingTimeInterval(60))
        // 50% of 6Ah * 12V = 36Wh / 18W = 2h = 120 mins
        check(
            avgSys == 18.0 && estMins == 120,
            "Rolling power average computes 5-minute mean wattage and battery time remaining",
            "\(String(describing: avgSys)) \(String(describing: estMins))"
        )

        // Hours on the charger before unplugging must not stretch the estimate.
        var unplugged = PowerRollingAverage()
        for minute in 0..<14 {
            unplugged.record(makeSnapshot(pct: 50, charging: false), now: now.addingTimeInterval(Double(minute) * 60))
        }
        let unpluggedAt = now.addingTimeInterval(14 * 60)
        unplugged.record(s20, now: unpluggedAt)
        let afterUnplug = unplugged.estimatedMinutesToEmpty(snapshot: s20, minutes: 15, now: unpluggedAt)
        check(
            afterUnplug == 90, "Time left after unplugging counts only readings on battery", "\(String(describing: afterUnplug))"
        )

        var slow = SlowChargerDetector()
        let draining = BatterySnapshot(
            percentage: 70, isCharging: false, externalConnected: true, fullyCharged: false,
            temperatureC: 30, voltageV: 12.0, amperageA: -1.0, powerW: -12.0, adapterWatts: 20,
            cycleCount: 10, healthPercent: 100, designCapacityMAh: 6000, maxCapacityMAh: 6000
        )
        let slowSteps = [
            slow.update(snapshot: draining, wantsCharge: true, now: now),
            slow.update(snapshot: draining, wantsCharge: true, now: now.addingTimeInterval(55)),
            slow.update(snapshot: draining, wantsCharge: true, now: now.addingTimeInterval(60)),
            slow.update(snapshot: makeSnapshot(pct: 70), wantsCharge: true, now: now.addingTimeInterval(65)),
            slow.update(snapshot: draining, wantsCharge: true, now: now.addingTimeInterval(70)),
            slow.update(snapshot: draining, wantsCharge: false, now: now.addingTimeInterval(200))
        ]
        check(
            slowSteps == [false, false, true, false, false, false]
                && GuardPhase.charging.wantsCharge && !GuardPhase.holdingAtLimit.wantsCharge
                && !GuardPhase.discharging.wantsCharge,
            "A weak charger is reported after a minute of draining, never while the battery drains on purpose",
            "\(slowSteps)"
        )

        var nativeTopUp = AlertTracker()
        func nativeAlerts(_ pct: Int, full: Bool) -> [AlertKind] {
            nativeTopUp.update(
                snapshot: makeSnapshot(pct: pct), limit: 100, decision: nil, lowLevel: 20, hotC: 40,
                isSlowCharger: false, isTopUpFull: full, calibrationCompletedDate: nil, calibrationSnoozed: false
            )
        }
        let topUpSteps = [nativeAlerts(90, full: false), nativeAlerts(100, full: true), nativeAlerts(100, full: true)]
        check(
            topUpSteps == [[], [.limitReached, .topUpComplete], []],
            "Top Up without the helper also announces 100%, once", "\(topUpSteps)"
        )

        // 7. Extended AlertTracker + Energiza conflict detection + resilient ExtraSettings decoding
        var tracker = AlertTracker()
        let calDueDecision = PolicyDecision(
            phase: .thermalPaused, action: .inhibitCharging, magSafeLED: .green, reason: "",
            calibrationStage: .idle, topUpActive: false, calibrationDue: true
        )
        _ = tracker.update(
            snapshot: makeSnapshot(pct: 70, tempC: 30), limit: 80, decision: nil,
            lowLevel: 25, hotC: 38, isSlowCharger: false, calibrationCompletedDate: nil, calibrationSnoozed: false
        )
        let triggered = tracker.update(
            snapshot: makeSnapshot(pct: 70, tempC: 39), limit: 80, decision: calDueDecision,
            lowLevel: 25, hotC: 38, isSlowCharger: true, calibrationCompletedDate: now.addingTimeInterval(100), calibrationSnoozed: false
        )
        let conflicts = ConflictDetector.detectRunningConflicts(in: [
            "/Applications/Energiza Pro.app/Contents/MacOS/Energiza Pro",
            "/Library/PrivilegedHelperTools/com.appgineers.energiza.helper",
            "/Applications/Charge Limiter.app/Contents/MacOS/Charge Limiter"
        ])
        let futureSettingsJSON = #"{"alerts":["hot","futureUnknownAlert"],"lowBatteryAlertLevel":99,"hotAlertC":10,"topUpAutoCancelHours":100}"#
        let decodedFuture = try? JSONDecoder().decode(ExtraSettings.self, from: Data(futureSettingsJSON.utf8))
        check(
            triggered.contains(.hot) && triggered.contains(.thermalPaused) && triggered.contains(.calibrationDue)
                && triggered.contains(.slowCharger) && triggered.contains(.calibrationComplete)
                && conflicts == ["Charge Limiter", "Energiza", "Energiza Pro"]
                && decodedFuture?.alerts == [.hot] && decodedFuture?.lowBatteryAlertLevel == 50
                && decodedFuture?.hotAlertC == 33.0 && decodedFuture?.topUpAutoCancelHours == 24,
            "Extended alerts (including first calibration), Energiza conflicts, and resilient ExtraSettings work",
            "\(triggered) \(conflicts) \(String(describing: decodedFuture?.alerts))"
        )

        // 8. Non-5% limit fallback in ChargeLimitKeeper, 100% history write throttling, legacy 0.1.x decode, sanitize
        var snapKeeper = ChargeLimitKeeper()
        let stuckAt85 = NativeLimitState(target: 85, isEnforced: true)
        var snappedTarget: Int?
        for step in 0..<5 {
            if let write = snapKeeper.next(desired: 83, current: stuckAt85, now: now.addingTimeInterval(Double(step) * 5)) {
                snappedTarget = write
            }
        }
        var throttleHist = BatteryHistory()
        let first100 = throttleHist.record(makeSnapshot(pct: 100, charging: false, full: true), now: now)
        let fiveSecLater100 = throttleHist.record(makeSnapshot(pct: 100, charging: false, full: true), now: now.addingTimeInterval(5))
        let legacy010 = #"{"mode":"autoOptimal","manualUpperLimit":80,"manualSailingEnabled":true,"manualSailingLower":70,"manualThermalGuardEnabled":true,"manualThermalPauseC":36,"manualThermalResumeC":33,"manualCalibrationIntervalDays":30,"manualAutoCalibrationEnabled":false,"magSafeLEDSync":true,"agentAwake":{"enabled":true,"watchedProcesses":["codex"],"graceSeconds":10}}"#
        let decodedLegacy = try? JSONDecoder().decode(AppSettings.self, from: Data(legacy010.utf8))
        var wild = AppSettings(mode: .manual)
        wild.manualUpperLimit = 10
        wild.manualThermalPauseC = 99
        wild.manualThermalResumeC = 99
        wild.extra.topUpAutoCancelHours = 999
        wild.sanitize()
        check(
            snappedTarget == 80 && first100 && !fiveSecLater100
                && decodedLegacy?.mode == .autoOptimal && decodedLegacy?.extra.keepsAwakeWhileDischarging == false
                && wild.manualUpperLimit == 50 && wild.manualThermalPauseC == 45.0 && wild.manualThermalResumeC == 44.0
                && wild.extra.topUpAutoCancelHours == 24,
            "ChargeLimitKeeper snaps refused non-5% limit down to 5%, history throttles 100% writes, 0.1.x JSON decodes, and sanitize clamps",
            "\(String(describing: snappedTarget)) \(first100) \(fiveSecLater100) \(wild.manualUpperLimit)"
        )

        // 9. Sleep safetyAutoStop override, 2 longevity presets (desk60 / portable80), sleep-pause safety, Top Up cancel, and AppLanguage defaults
        var forcedAwake = AgentAwakeSettings()
        forcedAwake.safetyAutoStop = false
        var forcedUnplug = forcedAwake
        forcedUnplug.stopsOnBattery = true
        var presetSettings = AppSettings(mode: .manual)
        presetSettings.manualUpperLimit = 95
        presetSettings.extra.pausesChargingAsleep = false
        presetSettings.agentAwake.safetyAutoStop = false
        let savedBeforePreset = presetSettings
        let beforeDesk = presetSettings.isLongevityPresetActive(.desk60, usesNativeLimit: false, nativeEffectiveLimit: nil, helperConnected: true)
        presetSettings.applyLongevityPreset(.desk60, hardwareHoldsLimitAsleep: true, now: now)
        let deskActive = presetSettings.isLongevityPresetActive(.desk60, usesNativeLimit: false, nativeEffectiveLimit: nil, hardwareHoldsLimitAsleep: true, helperConnected: true)
        let deskNoHelper = !presetSettings.isLongevityPresetActive(.desk60, usesNativeLimit: false, nativeEffectiveLimit: nil, hardwareHoldsLimitAsleep: true, helperConnected: false)
        let deskNotPortable = !presetSettings.isLongevityPresetActive(.portable80, usesNativeLimit: false, nativeEffectiveLimit: nil, hardwareHoldsLimitAsleep: true, helperConnected: true)
        let deskBlockedNative = !presetSettings.isLongevityPresetActive(.desk60, usesNativeLimit: true, nativeEffectiveLimit: 80, helperConnected: false)
        // desk60 enforces 60% via Helper while keeping preferredLimit=80 only for macOS-native fallback
        let deskValues = presetSettings.effectivePolicy.upperLimit == 60
            && presetSettings.manualSailingLower == 50
            && presetSettings.manualCalibrationIntervalDays == 60
            && presetSettings.extra.pausesChargingAsleep == true
            && presetSettings.preferredLimit == 80
        // Automatic calibration runs next to a preset: neither one switches the other off
        var deskAutoCal = presetSettings
        deskAutoCal.manualAutoCalibrationEnabled = true
        let autoCalKeepsPreset = deskAutoCal.isLongevityPresetActive(.desk60, usesNativeLimit: false, nativeEffectiveLimit: nil, helperConnected: true)
        deskAutoCal.applyLongevityPreset(.portable80, now: now)
        let presetKeepsAutoCal = deskAutoCal.manualAutoCalibrationEnabled && !presetSettings.manualAutoCalibrationEnabled
            && deskAutoCal.isLongevityPresetActive(.portable80, usesNativeLimit: false, nativeEffectiveLimit: nil, helperConnected: true)
        deskAutoCal.applyLongevityPreset(.desk60, now: now)
        deskAutoCal.manualUpperLimit = 65
        let otherLimitEndsPreset = !deskAutoCal.isLongevityPresetActive(.desk60, usesNativeLimit: false, nativeEffectiveLimit: nil, helperConnected: true)
        // Applying desk60 while Top Up or hold is active cancels override via resumeNormalCharging()
        var overrideEngine = BatteryPolicyEngine()
        overrideEngine.startTopUp()
        let duringTopUp = overrideEngine.evaluate(snapshot: makeSnapshot(pct: 82, charging: true), settings: presetSettings, capabilities: SimulatedMac.caps, now: now)
        overrideEngine.resumeNormalCharging()
        let afterPresetResume = overrideEngine.evaluate(snapshot: makeSnapshot(pct: 82, charging: true), settings: presetSettings, capabilities: SimulatedMac.caps, now: now)
        let presetClearsTopUp = duringTopUp.topUpActive && !afterPresetResume.topUpActive
            && overrideEngine.macOSLimit(for: afterPresetResume, percentage: 82, settings: presetSettings) == 60
        // Undo restores exact prior snapshot
        let restored = savedBeforePreset
        let undoRestores = restored.manualUpperLimit == 95 && !restored.agentAwake.isSafetyAutoStopEnabled
        // portable80: sleep pause off on macOS27/firmware-hysteresis, on for legacy SMC
        presetSettings.applyLongevityPreset(.portable80, hardwareHoldsLimitAsleep: true, now: now)
        let portableActive = presetSettings.isLongevityPresetActive(.portable80, usesNativeLimit: false, nativeEffectiveLimit: nil, hardwareHoldsLimitAsleep: true, helperConnected: true)
        let portableNoHelper = !presetSettings.isLongevityPresetActive(.portable80, usesNativeLimit: false, nativeEffectiveLimit: nil, hardwareHoldsLimitAsleep: true, helperConnected: false)
        let portableNative80 = presetSettings.isLongevityPresetActive(.portable80, usesNativeLimit: true, nativeEffectiveLimit: 80, helperConnected: false)
        let portableNative90 = !presetSettings.isLongevityPresetActive(.portable80, usesNativeLimit: true, nativeEffectiveLimit: 90, helperConnected: false)
        var legacySMCPortable = AppSettings()
        legacySMCPortable.applyLongevityPreset(.portable80, hardwareHoldsLimitAsleep: false, now: now)
        let legacySMCSafeAsleep = legacySMCPortable.extra.pausesChargingAsleep == true
            && legacySMCPortable.isLongevityPresetActive(.portable80, usesNativeLimit: false, nativeEffectiveLimit: nil, hardwareHoldsLimitAsleep: false, helperConnected: true)
        // Legacy pre-i18n JSON (pausesChargingAsleep=true, no language) decodes cleanly to English
        let legacyPreI18nJSON = #"{"pausesChargingAsleep":true}"#
        let decodedPreI18n = try? JSONDecoder().decode(ExtraSettings.self, from: Data(legacyPreI18nJSON.utf8))
        let defaultLang = AppSettings().extra.language == .english
        let langJSON = #"{"language":"ja"}"#
        let decodedLang = (try? JSONDecoder().decode(ExtraSettings.self, from: Data(langJSON.utf8)))?.language
        let badLangJSON = #"{"language":"klingon"}"#
        let fallbackLang = (try? JSONDecoder().decode(ExtraSettings.self, from: Data(badLangJSON.utf8)))?.language
        check(
            forcedAwake.block(percentage: 5, onBattery: true, overheated: true) == nil
                && forcedUnplug.block(percentage: 5, onBattery: true, overheated: true) == .unplugged
                && !beforeDesk && deskActive && deskNoHelper && deskNotPortable && deskBlockedNative && deskValues
                && autoCalKeepsPreset && presetKeepsAutoCal && otherLimitEndsPreset
                && presetClearsTopUp && undoRestores
                && portableActive && portableNoHelper && portableNative80 && portableNative90 && legacySMCSafeAsleep
                && presetSettings.extra.topUpAutoCancelHours == 4
                && !presetSettings.extra.pausesChargingAsleep
                && presetSettings.extra.lowPower == .belowLevel
                && presetSettings.extra.lowPowerLevel == 20
                && AppSettings.recommendedAlerts.isSubset(of: presetSettings.extra.alerts)
                && decodedPreI18n?.language == .english && decodedPreI18n?.pausesChargingAsleep == true
                && defaultLang && decodedLang == .japanese && fallbackLang == .english
                && AppLanguage.chinese.nativeName == "简体中文",
            "safetyAutoStop=false, desk60/portable80 presets (sleep-safe, Top Up cancel, native checks), and AppLanguage decoding work",
            "\(deskActive) \(deskValues) \(autoCalKeepsPreset) \(presetKeepsAutoCal) \(otherLimitEndsPreset) \(presetClearsTopUp) \(portableActive) \(legacySMCSafeAsleep) \(String(describing: decodedLang))"
        )

        // 10. LidDisplayState condition-based display sleep with 30s cooldown, retry cap, accidental-wake recovery, and external-display guard
        var lidState = LidDisplayState()
        let firstSleep = lidState.shouldSleepDisplay(isLidClosed: true, isHoldingLid: true, hasExternalDisplay: false, isBuiltinDisplayAwake: true, now: now)
        let cooldownBlocked = !lidState.shouldSleepDisplay(isLidClosed: true, isHoldingLid: true, hasExternalDisplay: false, isBuiltinDisplayAwake: true, now: now.addingTimeInterval(10))
        let secondTry = lidState.shouldSleepDisplay(isLidClosed: true, isHoldingLid: true, hasExternalDisplay: false, isBuiltinDisplayAwake: true, now: now.addingTimeInterval(35))
        let thirdTry = lidState.shouldSleepDisplay(isLidClosed: true, isHoldingLid: true, hasExternalDisplay: false, isBuiltinDisplayAwake: true, now: now.addingTimeInterval(70))
        let cappedOut = !lidState.shouldSleepDisplay(isLidClosed: true, isHoldingLid: true, hasExternalDisplay: false, isBuiltinDisplayAwake: true, now: now.addingTimeInterval(110))
        // Once display sleeps, an accidental wake while still closed can re-sleep after cooldown
        lidState.onDisplaySlept()
        let accidentalWakeSleep = lidState.shouldSleepDisplay(isLidClosed: true, isHoldingLid: true, hasExternalDisplay: false, isBuiltinDisplayAwake: true, now: now.addingTimeInterval(150))
        // Opening lid resets state so next close fires immediately without waiting cooldown
        let openReset = !lidState.shouldSleepDisplay(isLidClosed: false, isHoldingLid: true, hasExternalDisplay: false, isBuiltinDisplayAwake: true, now: now.addingTimeInterval(155))
        let nextCloseImmediate = lidState.shouldSleepDisplay(isLidClosed: true, isHoldingLid: true, hasExternalDisplay: false, isBuiltinDisplayAwake: true, now: now.addingTimeInterval(160))
        let skipExternal = !lidState.shouldSleepDisplay(isLidClosed: true, isHoldingLid: true, hasExternalDisplay: true, isBuiltinDisplayAwake: true, now: now.addingTimeInterval(200))
        let skipNotHeld = !lidState.shouldSleepDisplay(isLidClosed: true, isHoldingLid: false, hasExternalDisplay: false, isBuiltinDisplayAwake: true, now: now.addingTimeInterval(200))
        let skipAlreadyAsleep = !lidState.shouldSleepDisplay(isLidClosed: true, isHoldingLid: true, hasExternalDisplay: false, isBuiltinDisplayAwake: false, now: now.addingTimeInterval(200))
        check(
            firstSleep && cooldownBlocked && secondTry && thirdTry && cappedOut
                && accidentalWakeSleep && openReset && nextCloseImmediate
                && skipExternal && skipNotHeld && skipAlreadyAsleep,
            "LidDisplayState sleeps built-in display on lid close with cooldown/retry cap, accidental-wake recovery, and external-display guard",
            "\(firstSleep) \(cooldownBlocked) \(secondTry) \(thirdTry) \(cappedOut) \(accidentalWakeSleep) \(nextCloseImmediate)"
        )

        var lidLock = LidDisplayState()
        let lidSteps = [(true, true), (true, true), (false, true), (true, false), (true, true), (false, true), (true, true)]
            .map { lidLock.shouldLock(isLidClosed: $0.0, isHoldingLid: $0.1, isEnabled: true) }
        var closedAtLaunch = LidDisplayState(isLidClosed: true)
        var lockOff = LidDisplayState()
        check(
            lidSteps == [true, false, false, false, false, false, true]
                && !closedAtLaunch.shouldLock(isLidClosed: true, isHoldingLid: true, isEnabled: true)
                && !lockOff.shouldLock(isLidClosed: true, isHoldingLid: true, isEnabled: false),
            "Closing the lid while awake locks once, whether or not a display goes to sleep", "\(lidSteps)"
        )

        var autoCal = AppSettings()
        autoCal.manualAutoCalibrationEnabled = true
        let startsWhenDue = autoCal.startsCalibration(isDue: true, now: now)
        autoCal.snoozeCalibration(now: now)
        let day: TimeInterval = 86_400
        check(
            startsWhenDue && !autoCal.startsCalibration(isDue: true, now: now)
                && !autoCal.startsCalibration(isDue: true, now: now.addingTimeInterval(6 * day))
                && autoCal.startsCalibration(isDue: true, now: now.addingTimeInterval(7 * day))
                && !autoCal.startsCalibration(isDue: false, now: now.addingTimeInterval(7 * day)),
            "A cancelled automatic calibration waits a week instead of starting again", ""
        )

        let firmware = SMCCapabilities(
            chargeBackend: .firmwareHysteresis, adapterBackend: .tahoeCHIE, supportsMagSafeLED: true, probedKeys: []
        )
        func heldLevels(_ target: Int) -> Set<Int> {
            var engine = BatteryPolicyEngine()
            engine.hold(at: firmware.holdTarget(for: target))
            var level = 60
            var isCharging = false
            var levels: [Int] = []
            for _ in 0..<120 {
                let action = engine.evaluate(
                    snapshot: makeSnapshot(pct: level, charging: isCharging), settings: AppSettings(), capabilities: firmware
                ).action
                if action == .forceDischarge {
                    isCharging = false
                    level -= 1
                } else {
                    if level < SMCClient.firmwareInhibitWindow.lower { isCharging = true }
                    if level >= SMCClient.firmwareInhibitWindow.upper { isCharging = false }
                    if isCharging { level += 1 }
                }
                levels.append(level)
            }
            return Set(levels.suffix(40))
        }
        check(
            heldLevels(20) == [50] && heldLevels(55) == [55] && SimulatedMac.caps.holdTarget(for: 20) == 20,
            "Firmware backend holds at a level it can keep instead of recharging below it", "\(heldLevels(20)) \(heldLevels(55))"
        )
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
