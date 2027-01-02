import Foundation
import MacBatteryGuardCore
import SQLite3

enum SelfTestRunner {
    private static func makeSnapshot(
        pct: Int,
        charging: Bool = true,
        ac: Bool = true,
        full: Bool = false,
        tempC: Double = 30.0,
        powerW: Double? = nil,
        smcBatteryPowerW: Double? = nil,
        notChargingReason: UInt64? = nil
    ) -> BatterySnapshot {
        let effectivePower = powerW ?? (charging ? 31.2 : 0.0)
        return BatterySnapshot(
            percentage: pct,
            isCharging: charging,
            externalConnected: ac,
            fullyCharged: full,
            temperatureC: tempC,
            voltageV: 12.5,
            amperageA: effectivePower / 12.5,
            powerW: effectivePower,
            adapterWatts: ac ? 70 : 0,
            cycleCount: 38,
            healthPercent: 97.3,
            designCapacityMAh: 6249,
            maxCapacityMAh: 6078,
            smcBatteryPowerW: smcBatteryPowerW,
            notChargingReason: notChargingReason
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

        // 6. Top Up 100% + auto-reset on confirmed unplug
        var topUpEngine = BatteryPolicyEngine()
        let topUpT0 = Date(timeIntervalSince1970: 1_800_000_000)
        topUpEngine.startTopUp()
        let t1 = topUpEngine.evaluate(snapshot: makeSnapshot(pct: 85), settings: defaults, capabilities: legacyCaps, now: topUpT0)
        let t2 = topUpEngine.evaluate(snapshot: makeSnapshot(pct: 100, charging: false, full: true), settings: defaults, capabilities: legacyCaps, now: topUpT0.addingTimeInterval(5))
        let t3Brief = topUpEngine.evaluate(snapshot: makeSnapshot(pct: 99, charging: false, ac: false), settings: defaults, capabilities: legacyCaps, now: topUpT0.addingTimeInterval(10))
        let t3 = topUpEngine.evaluate(snapshot: makeSnapshot(pct: 95, charging: false, ac: false), settings: defaults, capabilities: legacyCaps, now: topUpT0.addingTimeInterval(26))
        check(
            t1.phase == .topUpCharging && t2.phase == .topUpFull && t2.topUpActive
                && t3Brief.phase == .onBattery && t3Brief.topUpActive
                && t3.phase == .onBattery && !t3.topUpActive,
            "Top Up 100% charges to full and auto-resets after confirmed unplug"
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
            NativeChargePhase(snapshot: makeSnapshot(pct: 83, charging: false, powerW: -12.0), limit: 80) == .drainingToLimit
                && NativeChargePhase(snapshot: makeSnapshot(pct: 83, charging: false, powerW: 0.0), limit: 80) == .waiting
                && NativeChargePhase(snapshot: makeSnapshot(pct: 80, charging: false), limit: 80) == .holding
                && NativeChargePhase(snapshot: makeSnapshot(pct: 70, charging: false), limit: 80) == .waiting
                && NativeChargePhase(snapshot: makeSnapshot(pct: 70), limit: 80) == .charging
                && NativeChargePhase(snapshot: makeSnapshot(pct: 100, charging: false), limit: 100) == .full
                && NativeChargePhase(snapshot: makeSnapshot(pct: 83, charging: false, ac: false), limit: 80) == .onBattery,
            "macOS limit: display state follows charge, limit, live power direction, and power source"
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

        // 17. v0.3.0 additions (items 1-9)
        checkV030Additions(check)

        // 18. v0.3.1 additions (items 1-8 + backward-compat & edge-case regressions)
        checkV031Additions(check)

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
        for _ in 0..<4 { mac.round(low) }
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
            if let write = snapKeeper.next(desired: 83, current: stuckAt85, now: now.addingTimeInterval(Double(step) * 15)) {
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

    private static func checkV030Additions(_ check: (Bool, String, String) -> Void) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // Item 1a: PowerdChargePolicy plist parsing (active, terminated, multi-policy min, corrupt)
        let innerArchive: [String: Any] = [
            "$version": 100000,
            "$archiver": "NSKeyedArchiver",
            "$objects": [
                "$null",
                ["soclimit": 50, "terminated": true],
                ["soclimit": 80, "terminated": false],
                ["soclimit": 60, "terminated": false]
            ]
        ]
        let innerData = try? PropertyListSerialization.data(fromPropertyList: innerArchive, format: .binary, options: 0)
        let outerPlist: [String: Any] = ["policies": innerData ?? Data()]
        let outerData = try? PropertyListSerialization.data(fromPropertyList: outerPlist, format: .binary, options: 0)
        let parsedLimit = outerData.flatMap { PowerdChargePolicy.enforcedLimit(plistData: $0) }
        let emptyArchive: [String: Any] = ["$objects": ["$null", ["soclimit": 65, "terminated": true]]]
        let emptyOuter = (try? PropertyListSerialization.data(fromPropertyList: emptyArchive, format: .binary, options: 0))
            .flatMap { try? PropertyListSerialization.data(fromPropertyList: ["policies": $0], format: .binary, options: 0) }
        let parsedTerminated = emptyOuter.flatMap { PowerdChargePolicy.enforcedLimit(plistData: $0) }
        let parsedCorrupt = PowerdChargePolicy.enforcedLimit(plistData: Data("not a plist".utf8))
        let parsedMissing = PowerdChargePolicy.enforcedLimit(plistPath: "/nonexistent/path/powerd.plist")
        check(
            parsedLimit == 60 && parsedTerminated == nil && parsedCorrupt == nil && parsedMissing == nil,
            "Item 1: PowerdChargePolicy parses active soclimit from keyed-archive plist and handles invalid/missing safely",
            "\(String(describing: parsedLimit)) \(String(describing: parsedTerminated))"
        )

        // Item 1b: NotChargingReason bit flags + CHNC little-endian decoding
        let chncBytes: [UInt8] = [0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00]
        let decodedCHNC = SMCClient.decodeUInt64LE(chncBytes).map(NotChargingReason.init(rawValue:))
        check(
            decodedCHNC == .systemChargeLimit
                && NotChargingReason.systemChargeLimit.holdsChargeBack
                && NotChargingReason.inhibitedCH0C.holdsChargeBack
                && NotChargingReason.inhibitedCH0BOrCH0K.holdsChargeBack
                && NotChargingReason.adapterDisabledCH0I.holdsChargeBack
                && NotChargingReason.adapterDisabledCH0J.holdsChargeBack
                && !NotChargingReason.batteryFull.holdsChargeBack
                && !NotChargingReason.noCharger.holdsChargeBack
                && !NotChargingReason([.batteryFull, .noCharger]).holdsChargeBack
                && SMCClient.decodeUInt64LE([0x01, 0x02]) == nil,
            "Item 1: NotChargingReason decodes 8-byte LE CHNC and classifies holdsChargeBack accurately",
            "\(String(describing: decodedCHNC?.rawValue))"
        )

        // Item 1c: Frozen hold limit on macOSLimit (snap >=80% to 5% step, integer <80%, no per-tick chasing, unfreeze)
        var freezeEngine = BatteryPolicyEngine()
        var freezeSettings = AppSettings(mode: .manual)
        freezeSettings.manualUpperLimit = 70
        freezeSettings.manualSailingLower = 60
        freezeSettings.extra.drainsToLimit = false
        let f1 = freezeEngine.evaluate(snapshot: makeSnapshot(pct: 83, charging: false), settings: freezeSettings, capabilities: SimulatedMac.caps, now: now)
        let fLimit1 = freezeEngine.macOSLimit(for: f1, percentage: 83, settings: freezeSettings)
        let f2 = freezeEngine.evaluate(snapshot: makeSnapshot(pct: 79, charging: false), settings: freezeSettings, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(5))
        let fLimit2 = freezeEngine.macOSLimit(for: f2, percentage: 79, settings: freezeSettings)
        freezeSettings.extra.drainsToLimit = true
        freezeSettings.manualUpperLimit = 65
        let f3 = freezeEngine.evaluate(snapshot: makeSnapshot(pct: 79, charging: false), settings: freezeSettings, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(10))
        let fLimit3 = freezeEngine.macOSLimit(for: f3, percentage: 79, settings: freezeSettings)
        freezeEngine.hold(at: 74)
        let p1 = freezeEngine.evaluate(snapshot: makeSnapshot(pct: 74, charging: false), settings: freezeSettings, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(15))
        let pLimit1 = freezeEngine.macOSLimit(for: p1, percentage: 74, settings: freezeSettings)
        let p2 = freezeEngine.evaluate(snapshot: makeSnapshot(pct: 72, charging: false), settings: freezeSettings, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(20))
        let pLimit2 = freezeEngine.macOSLimit(for: p2, percentage: 72, settings: freezeSettings)
        check(
            fLimit1 == 80 && fLimit2 == 80 && fLimit3 == 65 && pLimit1 == 74 && pLimit2 == 74,
            "Item 1: macOSLimit freezes hold limit once on entry (5%-snap >=80%, integer <80%) and unfreezes on exit/lower",
            "\(String(describing: fLimit1)) \(String(describing: fLimit2)) \(String(describing: fLimit3)) \(String(describing: pLimit1)) \(String(describing: pLimit2))"
        )

        // Item 1d: ChargeLimitKeeper powerd verification & unplug tolerance
        var powerdKeeper = ChargeLimitKeeper(settleTime: 15)
        let state60 = NativeLimitState(target: 60, isEnforced: true)
        var writesOnMismatch: [Int] = []
        for step in 0..<5 {
            if let w = powerdKeeper.next(
                desired: 60, current: state60, externalConnected: true, enforcedLimit: 80,
                now: now.addingTimeInterval(Double(step) * 15)
            ) {
                writesOnMismatch.append(w)
            }
        }
        var unpluggedKeeper = ChargeLimitKeeper(settleTime: 15)
        for step in 0..<6 {
            _ = unpluggedKeeper.next(
                desired: 60, current: NativeLimitState(target: 80, isEnforced: true),
                externalConnected: false, enforcedLimit: nil,
                now: now.addingTimeInterval(Double(step) * 15)
            )
        }
        check(
            !powerdKeeper.acceptsLowLimits && writesOnMismatch.last == 80
                && unpluggedKeeper.acceptsLowLimits && !unpluggedKeeper.isContested,
            "Item 1: ChargeLimitKeeper verifies powerd enforcedLimit on AC and ignores powerd absence on battery",
            "\(writesOnMismatch) \(powerdKeeper.acceptsLowLimits) \(unpluggedKeeper.acceptsLowLimits)"
        )

        // Item 1e: ChargeHoldDriftMonitor + AlertKind.chargeLimitDrift
        var drift = ChargeHoldDriftMonitor()
        let d0 = drift.update(externalConnected: true, isCharging: true, percentage: 80, limitInForce: 80, holdIsAttributed: false, isExempt: false, now: now)
        let d59 = drift.update(externalConnected: true, isCharging: true, percentage: 81, limitInForce: 80, holdIsAttributed: false, isExempt: false, now: now.addingTimeInterval(59))
        let d60 = drift.update(externalConnected: true, isCharging: true, percentage: 81, limitInForce: 80, holdIsAttributed: false, isExempt: false, now: now.addingTimeInterval(60))
        let d90 = drift.update(externalConnected: true, isCharging: true, percentage: 82, limitInForce: 80, holdIsAttributed: false, isExempt: false, now: now.addingTimeInterval(90))
        let d120 = drift.update(externalConnected: true, isCharging: true, percentage: 82, limitInForce: 80, holdIsAttributed: false, isExempt: false, now: now.addingTimeInterval(120))
        let d600 = drift.update(externalConnected: true, isCharging: true, percentage: 85, limitInForce: 80, holdIsAttributed: false, isExempt: false, now: now.addingTimeInterval(600))
        let d605 = drift.update(externalConnected: true, isCharging: true, percentage: 85, limitInForce: 80, holdIsAttributed: false, isExempt: false, now: now.addingTimeInterval(605))
        let warnedFlag = drift.hasWarned
        let dRecovered = drift.update(externalConnected: true, isCharging: false, percentage: 80, limitInForce: 80, holdIsAttributed: true, isExempt: false, now: now.addingTimeInterval(610))
        let c2Start = drift.update(externalConnected: true, isCharging: false, percentage: 85, limitInForce: 80, holdIsAttributed: false, isExempt: false, now: now.addingTimeInterval(700))
        let c2Reapply = drift.update(externalConnected: true, isCharging: false, percentage: 85, limitInForce: 80, holdIsAttributed: false, isExempt: false, now: now.addingTimeInterval(760))
        var driftAlertTracker = AlertTracker()
        _ = driftAlertTracker.update(snapshot: makeSnapshot(pct: 80), limit: 80, decision: nil, lowLevel: 20, hotC: 40, isSlowCharger: false, chargeHoldDriftWarning: false, calibrationCompletedDate: nil, calibrationSnoozed: false)
        let driftAlerts = driftAlertTracker.update(snapshot: makeSnapshot(pct: 85), limit: 80, decision: nil, lowLevel: 20, hotC: 40, isSlowCharger: false, chargeHoldDriftWarning: true, calibrationCompletedDate: nil, calibrationSnoozed: false)
        check(
            d0 == .none && d59 == .none && d60 == .reapply && d90 == .none && d120 == .reapply
                && d600 == .warnTheUser && d605 == .none && warnedFlag && dRecovered == .none && !drift.hasWarned
                && c2Start == .none && c2Reapply == .reapply && driftAlerts.contains(.chargeLimitDrift),
            "Item 1: ChargeHoldDriftMonitor reapplies at 60s intervals, warns once at 600s, handles unattributed hold, and fires alert",
            "\(d60) \(d120) \(d600) \(c2Reapply) \(driftAlerts)"
        )

        // Item 2: AppThrottleEligibility, AppThrottlePolicy.plan, coalition/audio/grace/PID-reuse safety, ledger persistence
        let finderBlocked = !AppThrottleEligibility.isEligible(bundleID: "com.apple.finder", bundlePath: "/System/Library/CoreServices/Finder.app", isRegularApp: true)
        let spotlightBlocked = !AppThrottleEligibility.isEligible(bundleID: "com.apple.Spotlight", bundlePath: "/Applications/Spotlight.app", isRegularApp: true)
        let ownBlocked = !AppThrottleEligibility.isEligible(bundleID: "com.bunnyloop7.MacBatteryGuard", bundlePath: "/Applications/MacBatteryGuard.app", isRegularApp: true, ownBundleID: "com.bunnyloop7.MacBatteryGuard")
        let sysPathBlocked = !AppThrottleEligibility.isEligible(bundleID: "com.example.sys", bundlePath: "/System/Library/App.app", isRegularApp: true)
        let agentBlocked = !AppThrottleEligibility.isEligible(bundleID: "com.example.agent", bundlePath: "/Applications/Agent.app", isRegularApp: true, isAgentOrBackgroundOnly: true)
        let userAllowed = AppThrottleEligibility.isEligible(bundleID: "com.example.browser", bundlePath: "/Applications/Browser.app", isRegularApp: true, ownBundleID: "com.bunnyloop7.MacBatteryGuard")

        let idA = ProcessIdentity(pid: 100, startSec: 1000, startUsec: 1)
        let idAHelper = ProcessIdentity(pid: 101, startSec: 1001, startUsec: 2)
        let idAudio = ProcessIdentity(pid: 200, startSec: 1002, startUsec: 3)
        let idGrace = ProcessIdentity(pid: 300, startSec: 1003, startUsec: 4)
        let idReused = ProcessIdentity(pid: 400, startSec: 9999, startUsec: 9)
        let idOwn = ProcessIdentity(pid: 900, startSec: 1000, startUsec: 0)
        let idTerm = ProcessIdentity(pid: 500, startSec: 1000, startUsec: 5)
        let idLaunchedFromTerm = ProcessIdentity(pid: 501, startSec: 1001, startUsec: 6)
        let idSpawnedChild = ProcessIdentity(pid: 102, startSec: 1050, startUsec: 7)
        let staleEntry = ThrottleLedgerEntry(identity: ProcessIdentity(pid: 400, startSec: 500, startUsec: 1), bundleID: "com.example.old", coalitionID: 44)
        let procs = [
            ProcessRecord(identity: idOwn, ppid: 1, uid: 501, coalitionID: 90),
            ProcessRecord(identity: idA, ppid: 1, uid: 501, coalitionID: 10),
            ProcessRecord(identity: idAHelper, ppid: 100, uid: 501, coalitionID: 10),
            ProcessRecord(identity: idAudio, ppid: 1, uid: 501, coalitionID: 20),
            ProcessRecord(identity: idGrace, ppid: 1, uid: 501, coalitionID: 30),
            ProcessRecord(identity: idReused, ppid: 1, uid: 501, coalitionID: 40),
            ProcessRecord(identity: idTerm, ppid: 1, uid: 501, coalitionID: 50),
            ProcessRecord(identity: idLaunchedFromTerm, ppid: 500, uid: 501, coalitionID: 50)
        ]
        let runningApps = [
            RunningAppSnapshot(pid: 100, bundleID: "com.example.browser", bundlePath: "/Applications/Browser.app", isRegularApp: true, isActive: false),
            RunningAppSnapshot(pid: 200, bundleID: "com.example.music", bundlePath: "/Applications/Music.app", isRegularApp: true, isActive: false),
            RunningAppSnapshot(pid: 300, bundleID: "com.example.editor", bundlePath: "/Applications/Editor.app", isRegularApp: true, isActive: false),
            RunningAppSnapshot(pid: 500, bundleID: "com.apple.Terminal", bundlePath: "/System/Applications/Utilities/Terminal.app", isRegularApp: true, isActive: false),
            RunningAppSnapshot(pid: 501, bundleID: "com.example.subapp", bundlePath: "/Applications/SubApp.app", isRegularApp: true, isActive: false)
        ]
        let targets = ["com.example.browser", "com.example.music", "com.example.editor", "com.example.subapp"]
        let planPartialTable = AppThrottlePolicy.plan(
            enabled: true, isOnBattery: true, throttledBundleIDs: targets,
            runningApps: runningApps, processes: [],
            audioActivePIDs: [], ledger: [staleEntry],
            ownPID: 900, now: now
        )
        let plan1 = AppThrottlePolicy.plan(
            enabled: true, isOnBattery: true, throttledBundleIDs: targets,
            runningApps: runningApps, processes: procs,
            audioActivePIDs: [200], ledger: [staleEntry],
            deactivatedAt: ["com.example.editor": now.addingTimeInterval(-2)],
            ownPID: 900, now: now
        )
        let procsWithChild = procs + [ProcessRecord(identity: idSpawnedChild, ppid: 100, uid: 501, coalitionID: 10)]
        let planOnAC = AppThrottlePolicy.plan(
            enabled: true, isOnBattery: false, throttledBundleIDs: targets,
            runningApps: runningApps, processes: procsWithChild,
            audioActivePIDs: [], ledger: plan1.demote + [staleEntry],
            ownPID: 900, now: now
        )
        let planQuit = AppThrottlePolicy.plan(
            enabled: true, isOnBattery: true, throttledBundleIDs: targets,
            runningApps: runningApps, processes: procsWithChild,
            audioActivePIDs: [], ledger: plan1.demote,
            quittingBundleIDs: ["com.example.browser"],
            ownPID: 900, now: now
        )
        let ledgerDir = FileManager.default.temporaryDirectory.appendingPathComponent("mbg-ledger-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: ledgerDir) }
        let ledgerStore = ThrottleLedgerStore(fileURL: ledgerDir.appendingPathComponent("throttle-ledger.json"))
        try? ledgerStore.save(plan1.demote)
        let loadedLedger = ledgerStore.load()
        check(
            finderBlocked && spotlightBlocked && ownBlocked && sysPathBlocked && agentBlocked && userAllowed
                && planPartialTable == ThrottlePlan()
                && Set(plan1.demote.map(\.identity)) == Set([idA, idAHelper, idLaunchedFromTerm])
                && !plan1.demote.contains(where: { $0.identity == idTerm })
                && plan1.restore.isEmpty && plan1.forget == [staleEntry]
                && Set(planOnAC.restore.map(\.identity)) == Set([idA, idAHelper, idSpawnedChild, idLaunchedFromTerm])
                && planOnAC.forget == [staleEntry]
                && Set(planQuit.restore.map(\.identity)) == Set([idA, idAHelper, idSpawnedChild])
                && loadedLedger == plan1.demote,
            "Item 2: AppThrottlePolicy enforces eligibility, partial-table guard, shared-coalition narrowing, inherited-child/quit restore, PID-reuse safety, and ledger persistence",
            "\(plan1.demote.map(\.identity.pid)) \(planOnAC.restore.map(\.identity.pid)) \(planQuit.restore.map(\.identity.pid))"
        )

        // Item 3: SBAP sign normalization, 0.0W fallback, ChargeDirection deadband, 3-state above-limit NativeChargePhase, ChargeResumeNudgeMonitor
        let sbapCharging = SMCClient.normalizeBatteryPowerW(rawSBAP: -35.4)
        let sbapDischarging = SMCClient.normalizeBatteryPowerW(rawSBAP: 18.2)
        let sbapZero = SMCClient.normalizeBatteryPowerW(rawSBAP: -0.0)
        let fallbackZeroSnap = BatterySnapshot(
            percentage: 85, isCharging: false, externalConnected: true, fullyCharged: false,
            temperatureC: 30, voltageV: 12.0, amperageA: -1.5, powerW: -18.0, adapterWatts: 70,
            cycleCount: 10, healthPercent: 98, designCapacityMAh: 6000, maxCapacityMAh: 5900,
            smcBatteryPowerW: 0.0
        )
        let dirChargeOverride = ChargeDirection.detect(powerW: 2.5, isCharging: false)
        let dirDrainOverride = ChargeDirection.detect(powerW: -2.5, isCharging: true)
        let dirDeadbandCharging = ChargeDirection.detect(powerW: 0.4, isCharging: true)
        let dirDeadbandIdle = ChargeDirection.detect(powerW: -0.4, isCharging: false)
        let dirUnknown = ChargeDirection.detect(powerW: nil, isCharging: false)
        let phaseOSCal = NativeChargePhase(snapshot: makeSnapshot(pct: 85, charging: false, smcBatteryPowerW: 14.0), limit: 80)
        let phaseDrain = NativeChargePhase(snapshot: makeSnapshot(pct: 85, charging: true, smcBatteryPowerW: -12.0), limit: 80)
        let phaseStandby = NativeChargePhase(snapshot: makeSnapshot(pct: 85, charging: false, smcBatteryPowerW: 0.2), limit: 80)

        var nudger = ChargeResumeNudgeMonitor()
        let nWaitRaise = nudger.update(
            externalConnected: true, isCharging: false, chargeDirection: .idle,
            percentage: 75, limitInForce: 80, notChargingReason: .systemChargeLimit,
            enforcedLimit: 70, isIntentionalHold: false, now: now
        )
        let nStart = nudger.update(
            externalConnected: true, isCharging: false, chargeDirection: .idle,
            percentage: 75, limitInForce: 80, notChargingReason: .systemChargeLimit,
            enforcedLimit: 80, isIntentionalHold: false, now: now
        )
        let nFire = nudger.update(
            externalConnected: true, isCharging: false, chargeDirection: .idle,
            percentage: 75, limitInForce: 80, notChargingReason: .systemChargeLimit,
            enforcedLimit: 80, isIntentionalHold: false, now: now.addingTimeInterval(60)
        )
        let inFlight = nudger.isNudgeInFlight
        let nRestoreByFlow = nudger.update(
            externalConnected: true, isCharging: true, chargeDirection: .intoTheBattery,
            percentage: 75, limitInForce: 80, notChargingReason: nil,
            enforcedLimit: 85, isIntentionalHold: false, now: now.addingTimeInterval(70)
        )
        _ = nudger.update(
            externalConnected: true, isCharging: false, chargeDirection: .idle,
            percentage: 75, limitInForce: 80, notChargingReason: .systemChargeLimit,
            enforcedLimit: 80, isIntentionalHold: false, now: now.addingTimeInterval(80)
        )
        let nBlockedCooldown = nudger.update(
            externalConnected: true, isCharging: false, chargeDirection: .idle,
            percentage: 75, limitInForce: 80, notChargingReason: .systemChargeLimit,
            enforcedLimit: 80, isIntentionalHold: false, now: now.addingTimeInterval(150)
        )
        let nAfterCooldown = nudger.update(
            externalConnected: true, isCharging: false, chargeDirection: .idle,
            percentage: 75, limitInForce: 80, notChargingReason: .systemChargeLimit,
            enforcedLimit: 80, isIntentionalHold: false, now: now.addingTimeInterval(250)
        )
        let nRestoreByTimeout = nudger.update(
            externalConnected: true, isCharging: false, chargeDirection: .idle,
            percentage: 75, limitInForce: 80, notChargingReason: .systemChargeLimit,
            enforcedLimit: 85, isIntentionalHold: false, now: now.addingTimeInterval(286)
        )
        let nudgeSub80 = ChargeResumeNudgeMonitor.nudgeTarget(for: 60)
        let nudgeBoundary79 = ChargeResumeNudgeMonitor.nudgeTarget(for: 79)
        let nudge85 = ChargeResumeNudgeMonitor.nudgeTarget(for: 85)
        check(
            sbapCharging == 35.4 && sbapDischarging == -18.2 && sbapZero == 0.0
                && fallbackZeroSnap.chargeDirection == .outOfTheBattery
                && dirChargeOverride == .intoTheBattery && dirDrainOverride == .outOfTheBattery
                && dirDeadbandCharging == .intoTheBattery && dirDeadbandIdle == .idle && dirUnknown == .unknown
                && phaseOSCal == .chargingPastLimit && phaseDrain == .drainingToLimit && phaseStandby == .waiting
                && nWaitRaise == .none && nStart == .none
                && nFire == .nudge(temporaryLimit: 85, restoreLimit: 80) && inFlight
                && nRestoreByFlow == .restore(limit: 80) && !nudger.isNudgeInFlight
                && nBlockedCooldown == .none
                && nAfterCooldown == .nudge(temporaryLimit: 85, restoreLimit: 80)
                && nRestoreByTimeout == .restore(limit: 80)
                && nudgeSub80 == 63 && nudgeBoundary79 == 80 && nudge85 == 90,
            "Item 3: SBAP sign normalization, 0W fallback, ChargeDirection ±1W deadband, 3-state phase, and ChargeResumeNudgeMonitor work",
            "\(String(describing: sbapCharging)) \(fallbackZeroSnap.chargeDirection) \(nFire) \(String(describing: nudgeSub80))"
        )

        // Item 4: ContextProfileRule & ContextProfileEngine (midnight window, display, adapter watts, priority)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        func makeDate(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
            cal.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
        }
        let overnightMon = TimeWindow(startHour: 23, startMinute: 0, endHour: 7, endMinute: 0, weekdays: [2])
        let ruleDisplay = ContextProfileRule(name: "Desk", requiresExternalDisplay: true, minAdapterWatts: 60, upperLimit: 60, sailingLower: 50)
        let ruleNight = ContextProfileRule(name: "Night", timeWindow: overnightMon, upperLimit: 80, sailingLower: 70)
        let ruleEmpty = ContextProfileRule(name: "Empty", upperLimit: 55)
        let ctxDesk = EvaluationContext(hasExternalDisplay: true, externalConnected: true, adapterWatts: 70, date: makeDate(4, 23, 30))
        let ctxNightEarlyTue = EvaluationContext(hasExternalDisplay: false, externalConnected: true, adapterWatts: 30, date: makeDate(5, 2, 0))
        let ctxUnmatched = EvaluationContext(hasExternalDisplay: false, externalConnected: true, adapterWatts: 30, date: makeDate(5, 12, 0))
        let m1 = ContextProfileEngine.matchingRule(in: [ruleEmpty, ruleDisplay, ruleNight], context: ctxDesk, calendar: cal)
        let m2 = ContextProfileEngine.matchingRule(in: [ruleEmpty, ruleDisplay, ruleNight], context: ctxNightEarlyTue, calendar: cal)
        let m3 = ContextProfileEngine.matchingRule(in: [ruleEmpty, ruleDisplay, ruleNight], context: ctxUnmatched, calendar: cal)
        check(
            overnightMon.matches(makeDate(4, 23, 30), calendar: cal)
                && overnightMon.matches(makeDate(5, 6, 59), calendar: cal)
                && !overnightMon.matches(makeDate(5, 7, 0), calendar: cal)
                && !overnightMon.matches(makeDate(5, 23, 30), calendar: cal)
                && m1?.name == "Desk" && m2?.name == "Night" && m3 == nil,
            "Item 4: ContextProfileEngine matches priority order, external display, charger watts, and midnight-crossing windows",
            "\(String(describing: m1?.name)) \(String(describing: m2?.name)) \(String(describing: m3?.name))"
        )

        // Item 5: One-time target charge (N%) & UnplugDebouncer (15s)
        var targetEngine = BatteryPolicyEngine(unplugDebounceSeconds: 15)
        targetEngine.startTopUp(target: 90)
        let td1 = targetEngine.evaluate(snapshot: makeSnapshot(pct: 82), settings: AppSettings(), capabilities: SimulatedMac.caps, now: now)
        let tdLim1 = targetEngine.macOSLimit(for: td1, percentage: 82, settings: AppSettings())
        let td2 = targetEngine.evaluate(snapshot: makeSnapshot(pct: 90, charging: false), settings: AppSettings(), capabilities: SimulatedMac.caps, now: now.addingTimeInterval(10))
        let tdLim2 = targetEngine.macOSLimit(for: td2, percentage: 90, settings: AppSettings())
        let tdGlitch = targetEngine.evaluate(snapshot: makeSnapshot(pct: 89, charging: false, ac: false), settings: AppSettings(), capabilities: SimulatedMac.caps, now: now.addingTimeInterval(15))
        let tdGlitch2 = targetEngine.evaluate(snapshot: makeSnapshot(pct: 89, charging: false, ac: false), settings: AppSettings(), capabilities: SimulatedMac.caps, now: now.addingTimeInterval(25))
        let tdReplug = targetEngine.evaluate(snapshot: makeSnapshot(pct: 89, charging: false, ac: true), settings: AppSettings(), capabilities: SimulatedMac.caps, now: now.addingTimeInterval(26))
        _ = targetEngine.evaluate(snapshot: makeSnapshot(pct: 89, charging: false, ac: false), settings: AppSettings(), capabilities: SimulatedMac.caps, now: now.addingTimeInterval(30))
        let tdUnplugged = targetEngine.evaluate(snapshot: makeSnapshot(pct: 88, charging: false, ac: false), settings: AppSettings(), capabilities: SimulatedMac.caps, now: now.addingTimeInterval(45))

        let legacyTopUpJSON = #"{"restoreLimit":80,"reachedFull":false}"#
        let decodedLegacyTopUp = try? JSONDecoder().decode(TopUpSession.self, from: Data(legacyTopUpJSON.utf8))
        let native90 = TopUpSession(restoreLimit: 80, targetPercent: 90)
        let n90Step = native90.next(snapshot: makeSnapshot(pct: 90, charging: false), limit: NativeLimitState(target: 90, isEnforced: true))
        var awakeStopUnplug = AgentAwakeSettings()
        awakeStopUnplug.stopsOnBattery = true
        let briefUnplugBlock = awakeStopUnplug.block(percentage: 80, onBattery: true, overheated: false, unplugConfirmed: false)
        let lowBatImmediate = awakeStopUnplug.block(percentage: 15, onBattery: true, overheated: false, unplugConfirmed: false)
        let confirmedUnplugBlock = awakeStopUnplug.block(percentage: 80, onBattery: true, overheated: false, unplugConfirmed: true)
        check(
            td1.phase == .topUpCharging && tdLim1 == 90 && td2.phase == .topUpFull && tdLim2 == 90
                && tdGlitch.topUpActive && tdGlitch2.topUpActive && tdReplug.phase == .topUpFull
                && !tdUnplugged.topUpActive
                && decodedLegacyTopUp?.targetPercent == 100
                && n90Step == .keep(TopUpSession(restoreLimit: 80, targetPercent: 90, reachedFull: true))
                && AutomationAction(url: URL(string: "macbatteryguard://topup/85")!) == .topUpTarget(85)
                && AutomationAction(url: URL(string: "macbatteryguard://topup/54")!) == nil
                && AutomationAction(url: URL(string: "macbatteryguard://topup/101")!) == nil
                && briefUnplugBlock == nil && lowBatImmediate == .lowBattery(20) && confirmedUnplugBlock == .unplugged,
            "Item 5: One-time target charge (N%), legacy TopUpSession decode, topup/<pct> URLs, and 15s UnplugDebouncer work",
            "\(td1.phase) \(td2.phase) \(tdReplug.phase) \(tdUnplugged.topUpActive)"
        )

        // Item 6: Calibration persistence, pause/resume, DarkWake SleepPowerCoordinator, PowerModeOwnershipTracker
        let calDir = FileManager.default.temporaryDirectory.appendingPathComponent("mbg-cal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: calDir) }
        let calStore = CalibrationStateStore(fileURL: calDir.appendingPathComponent("calibration-state.json"))
        let savedCal = CalibrationPersistedState(stage: .dischargingTo15, startedAt: now, isPaused: false, snapshotMode: .manual, snapshotUpperLimit: 60)
        try? calStore.save(savedCal)
        let loadedCal = calStore.load()
        var calPauseEngine = BatteryPolicyEngine()
        calPauseEngine.restoreCalibration(stage: loadedCal?.stage ?? .idle, startedAt: now, isPaused: true)
        let pausedCalDec = calPauseEngine.evaluate(snapshot: makeSnapshot(pct: 64, charging: false), settings: AppSettings(), capabilities: SimulatedMac.caps, now: now)
        let pausedCalLimit = calPauseEngine.macOSLimit(for: pausedCalDec, percentage: 64, settings: AppSettings())
        calPauseEngine.resumeCalibration()
        let resumedCalDec = calPauseEngine.evaluate(snapshot: makeSnapshot(pct: 64, charging: false), settings: AppSettings(), capabilities: SimulatedMac.caps, now: now.addingTimeInterval(5))
        calStore.clear()
        let clearedCal = calStore.load()

        var sleepCoord = SleepPowerCoordinator()
        sleepCoord.onWillSleep()
        let holdAsleep = sleepCoord.shouldHoldChargingForSleep(pausesChargingAsleep: true, now: now)
        sleepCoord.onHasPoweredOn(now: now)
        let holdDarkWake = sleepCoord.shouldHoldChargingForSleep(pausesChargingAsleep: true, now: now.addingTimeInterval(5))
        let releaseAfter12s = !sleepCoord.shouldHoldChargingForSleep(pausesChargingAsleep: true, now: now.addingTimeInterval(13))
        sleepCoord.onHasPoweredOn(now: now)
        sleepCoord.onUserIPCCommand()
        let releaseOnIPC = !sleepCoord.shouldHoldChargingForSleep(pausesChargingAsleep: true, now: now.addingTimeInterval(2))
        let cancelLegacyCal = sleepCoord.shouldCancelIdleSleep(backend: .tahoeCHTE, calibrationStage: .dischargingTo15, isCalibrationPaused: false, keepsAwakeUntilLimit: false, isCharging: false, percentage: 50, upperLimit: 80)
        let allowPausedCal = !sleepCoord.shouldCancelIdleSleep(backend: .tahoeCHTE, calibrationStage: .dischargingTo15, isCalibrationPaused: true, keepsAwakeUntilLimit: false, isCharging: false, percentage: 50, upperLimit: 80)
        let allowMacOS27 = !sleepCoord.shouldCancelIdleSleep(backend: .macOSLimit, calibrationStage: .dischargingTo15, isCalibrationPaused: false, keepsAwakeUntilLimit: true, isCharging: true, percentage: 50, upperLimit: 80)

        var tracker = PowerModeOwnershipTracker()
        tracker.recordChanges([["-b", "lowpowermode", "1"], ["-c", "powermode", "2"]], previous: PowerModeState(battery: 0, adapter: 0))
        let restoreCmds = tracker.restoreCommands(current: PowerModeState(battery: 1, adapter: 0))
        check(
            loadedCal == savedCal && clearedCal == nil
                && pausedCalDec.phase == .calibrating && pausedCalDec.action == .inhibitCharging && pausedCalLimit == 64
                && resumedCalDec.calibrationStage == .dischargingTo15 && resumedCalDec.action == .forceDischarge
                && holdAsleep && holdDarkWake && releaseAfter12s && releaseOnIPC
                && cancelLegacyCal && allowPausedCal && allowMacOS27
                && restoreCmds == [["-b", "lowpowermode", "0"]] && !tracker.hasTrackedChanges,
            "Item 6: Calibration persistence/pause/resume, DarkWake 12s hold + legacy idle-sleep cancel, and PowerModeOwnershipTracker restore work",
            "\(pausedCalDec.action) \(String(describing: pausedCalLimit)) \(restoreCmds)"
        )

        // Item 7: HostCPUSample delta + HostCPUSampler + CPUAwakeTrigger
        let sA = HostCPUSample(user: 100, system: 50, idle: 350, nice: 0)
        let sB = HostCPUSample(user: 160, system: 90, idle: 400, nice: 0)
        let usage = HostCPUSample.usagePercent(from: sA, to: sB)
        let liveTicks = HostCPUSampler().readTicks()
        var cpuTrig = CPUAwakeTrigger()
        let t0 = cpuTrig.update(usagePercent: 65, thresholdPercent: 50, sustainSeconds: 30, now: now)
        let t20 = cpuTrig.update(usagePercent: 70, thresholdPercent: 50, sustainSeconds: 30, now: now.addingTimeInterval(20))
        let t30 = cpuTrig.update(usagePercent: 55, thresholdPercent: 50, sustainSeconds: 30, now: now.addingTimeInterval(30))
        let tDrop = cpuTrig.update(usagePercent: 20, thresholdPercent: 50, sustainSeconds: 30, now: now.addingTimeInterval(35))
        let tOff = cpuTrig.update(usagePercent: 95, thresholdPercent: 0, sustainSeconds: 30, now: now.addingTimeInterval(100))
        check(
            usage == 66.7 && HostCPUSample.usagePercent(from: sA, to: sA) == nil && liveTicks != nil
                && !t0 && !t20 && t30 && !tDrop && !tOff,
            "Item 7: HostCPUSampler & CPUAwakeTrigger compute CPU% delta and sustain 30s threshold accurately",
            "\(String(describing: usage)) \(t0) \(t20) \(t30) \(tDrop)"
        )

        // Item 8: ConflictDetector running additions + 8-tool installed footprints + ContentionScope
        let extraRunning = ConflictDetector.detectRunningConflicts(in: [
            "/Applications/OpenDente.app/Contents/MacOS/OpenDente",
            "/opt/homebrew/bin/bclm",
            "/Library/PrivilegedHelperTools/com.davidwernhart.Helper"
        ])
        let mockHome = URL(fileURLWithPath: "/Users/tester")
        let mockPaths: Set<String> = [
            "/Library/LaunchDaemons/com.apphousekitchen.aldente-pro.helper.plist",
            "/opt/homebrew/bin/batt",
            "/Users/tester/Library/LaunchAgents/battery.plist",
            "/opt/homebrew/bin/bclm"
        ]
        let fp27 = ConflictDetector.detectInstalledFootprints(
            home: mockHome,
            runningConflicts: ["AlDente"],
            usesMacOS27Limit: true,
            fileExists: { mockPaths.contains($0) },
            bundleExists: { _ in false }
        )
        let fpLegacy = ConflictDetector.detectInstalledFootprints(
            home: mockHome,
            runningConflicts: [],
            usesMacOS27Limit: false,
            fileExists: { mockPaths.contains($0) },
            bundleExists: { _ in false }
        )
        let aldenteFP = fp27.first { $0.id == "aldente" }
        let bclmFP27 = fp27.first { $0.id == "bclm" }
        let bclmFPLegacy = fpLegacy.first { $0.id == "bclm" }
        check(
            extraRunning == ["AlDente", "OpenDente", "bclm"]
                && ConflictDetector.knownFootprints.count == 8
                && fp27.count == 4
                && aldenteFP?.isRunning == true && aldenteFP?.scope == .chargeLimit
                && bclmFP27?.isRunning == false && bclmFP27?.scope == .ledAndDischargeOnly
                && bclmFPLegacy?.scope == .chargeLimit
                && fp27.allSatisfy { !$0.removalCommand.isEmpty },
            "Item 8: ConflictDetector detects OpenDente/bclm/davidwernhart, 8 installed footprints, and macOS 27 ContentionScope",
            "\(extraRunning) \(fp27.map(\.id))"
        )

        // Item 9: DaemonCLICommand.parse, protocolVersion == 4, DaemonStatusPayload backward-compatible decode, sanitize new fields
        let cliGood = DaemonCLICommand.parse([]) == .success(.serve)
            && DaemonCLICommand.parse(["status", "--json"]) == .success(.status(json: true))
            && DaemonCLICommand.parse(["limit", "75", "--json"]) == .success(.limit(75, json: true))
            && DaemonCLICommand.parse(["auto"]) == .success(.auto(json: false))
            && DaemonCLICommand.parse(["topup"]) == .success(.topUp(target: 100, json: false))
            && DaemonCLICommand.parse(["topup", "85", "--json"]) == .success(.topUp(target: 85, json: true))
            && DaemonCLICommand.parse(["pause"]) == .success(.pause(json: false))
            && DaemonCLICommand.parse(["discharge", "60"]) == .success(.discharge(60, json: false))
            && DaemonCLICommand.parse(["resume"]) == .success(.resume(json: false))
            && DaemonCLICommand.parse(["calibrate"]) == .success(.calibrate(.start, json: false))
            && DaemonCLICommand.parse(["calibrate", "pause", "--json"]) == .success(.calibrate(.pause, json: true))
            && DaemonCLICommand.parse(["calibrate", "resume"]) == .success(.calibrate(.resume, json: false))
            && DaemonCLICommand.parse(["calibrate", "cancel"]) == .success(.calibrate(.cancel, json: false))
            && DaemonCLICommand.parse(["powermode", "high", "--json"]) == .success(.powerMode(.highPower, json: true))
            && DaemonCLICommand.parse(["--help"]) == .success(.help)
        let cliBad: Bool = {
            let badInputs = [
                ["limit", "49"], ["limit", "101"], ["limit"],
                ["topup", "54"], ["discharge", "10"], ["calibrate", "bogus"],
                ["powermode", "turbo"], ["unknown-cmd"], ["status", "--unknown"]
            ]
            return badInputs.allSatisfy {
                if case .failure = DaemonCLICommand.parse($0) { return true }
                return false
            }
        }()
        let payload = DaemonStatusPayload(
            daemonVersion: "0.3.0", isRunningAsRoot: true, snapshot: makeSnapshot(pct: 70),
            capabilities: SimulatedMac.caps,
            decision: PolicyDecision(phase: .charging, action: .allowCharging, magSafeLED: .orange, reason: "", calibrationStage: .idle, topUpActive: false, calibrationDue: false),
            settings: AppSettings(), conflicts: [], lastHardwareError: nil,
            topUpTarget: 90, isCalibrationPaused: true, chargeHoldDriftWarning: true, settingsRevision: 7,
            daemonEpoch: "epoch-test-1"
        )
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let decodedPayload = (try? enc.encode(payload)).flatMap { try? dec.decode(DaemonStatusPayload.self, from: $0) }
        var sanitizeNew = AppSettings()
        sanitizeNew.extra.throttledAppBundleIDs = [" com.a.app ", "COM.A.APP", ""]
        sanitizeNew.extra.awakeCPUThresholdPercent = 95
        sanitizeNew.extra.awakeCPUSustainSeconds = 2
        sanitizeNew.sanitize()
        check(
            cliGood && cliBad
                && HelperConstants.protocolVersion == 4
                && decodedPayload?.topUpTarget == 90
                && decodedPayload?.isCalibrationPaused == true
                && decodedPayload?.chargeHoldDriftWarning == true
                && decodedPayload?.settingsRevision == 7
                && decodedPayload?.daemonEpoch == "epoch-test-1"
                && sanitizeNew.extra.throttledAppBundleIDs == ["com.a.app"]
                && sanitizeNew.extra.awakeCPUThresholdPercent == 80
                && sanitizeNew.extra.awakeCPUSustainSeconds == 5,
            "Item 9: DaemonCLICommand parses/validates all subcommands, protocol v4 payload round-trips, and sanitize clamps v0.3.0 fields",
            "\(cliGood) \(cliBad) \(String(describing: decodedPayload?.settingsRevision))"
        )
    }

    private static func checkV031Additions(_ check: (Bool, String, String) -> Void) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // v0.3.1-1: PowerdChargePolicy bootSessionUUID validation, pmset -g battlimit parser, cross-checked fullChargeOverride
        let archive60: [String: Any] = [
            "$objects": ["$null", ["soclimit": 60, "terminated": false]]
        ]
        let archiveData = (try? PropertyListSerialization.data(fromPropertyList: archive60, format: .binary, options: 0)) ?? Data()
        let plistWithBoot = (try? PropertyListSerialization.data(
            fromPropertyList: ["bootSessionUUID": "BOOT-AAA", "policies": archiveData],
            format: .binary, options: 0
        )) ?? Data()
        let plistBadBoot = (try? PropertyListSerialization.data(
            fromPropertyList: ["bootSessionUUID": 12345, "policies": archiveData],
            format: .binary, options: 0
        )) ?? Data()
        let bootMatch = PowerdChargePolicy.readPlist(plistData: plistWithBoot, currentBootSessionUUID: "BOOT-AAA")
        let bootMismatch = PowerdChargePolicy.readPlist(plistData: plistWithBoot, currentBootSessionUUID: "BOOT-BBB")
        let bootCorrupt = PowerdChargePolicy.readPlist(plistData: plistBadBoot, currentBootSessionUUID: "BOOT-AAA")

        let pmsetSample = """
        Battery level limits:
        (
                {
                Terminated = 0;
                chargeSocLimitDrain = 1;
                chargeSocLimitOwner = 662;
                chargeSocLimitReason = manualChargeLimit;
                chargeSocLimitSoc = 60;
            },
                {
                Terminated = 1;
                chargeSocLimitReason = manualChargeLimit;
                chargeSocLimitSoc = 50;
            },
                {
                Terminated = 0;
                chargeSocLimitReason = "otherPolicy";
                chargeSocLimitSoc = 45;
            }
        )
        """
        let pmsetEnforced = PowerdChargePolicy.parsePmsetBattLimit(pmsetSample)
        let pmsetNone = PowerdChargePolicy.parsePmsetBattLimit("No battery level limits set\n")
        let pmsetUnknown = PowerdChargePolicy.parsePmsetBattLimit("unexpected output format")

        var ovEngine = BatteryPolicyEngine()
        let ovNotCharging = ovEngine.evaluate(
            snapshot: makeSnapshot(pct: 75, charging: false, powerW: 0.0),
            settings: AppSettings(), capabilities: SimulatedMac.caps,
            observedMacOSLimit: 80, macOSFullChargeOverride: true, now: now
        )
        let ignoredWhenIdle = !ovEngine.isMacOSCalibrating
        let _ = ovEngine.evaluate(
            snapshot: makeSnapshot(pct: 75, charging: true, powerW: 25.0),
            settings: AppSettings(), capabilities: SimulatedMac.caps,
            observedMacOSLimit: 80, macOSFullChargeOverride: true, now: now.addingTimeInterval(5)
        )
        let detectedImmediate = ovEngine.isMacOSCalibrating
        check(
            bootMatch == .enforced(60) && bootMismatch == .unknown && bootCorrupt == .unknown
                && pmsetEnforced == .enforced(60) && pmsetNone == .noneActive && pmsetUnknown == .unknown
                && ovNotCharging.phase != .unsupported && ignoredWhenIdle && detectedImmediate,
            "v0.3.1 #1: PowerdChargePolicy validates bootSessionUUID, parses pmset battlimit safely, and cross-checks fullChargeOverride",
            "\(bootMatch) \(bootMismatch) \(pmsetEnforced) \(pmsetUnknown) \(ignoredWhenIdle) \(detectedImmediate)"
        )

        // v0.3.1-2: Event-driven BatteryEventMonitor lifecycle + anti-oscillation write bound
        let evMonitor = BatteryEventMonitor(label: "com.bunnyloop7.selftest.events", debounceSeconds: 0.05)
        evMonitor.start {}
        evMonitor.stop()
        var stableKeeper = ChargeLimitKeeper(settleTime: 15)
        var writeCount = 0
        for i in 0..<20 {
            if stableKeeper.next(
                desired: 60,
                current: NativeLimitState(target: 60, isEnforced: true),
                externalConnected: true,
                enforcedLimit: 60,
                now: now.addingTimeInterval(Double(i))
            ) != nil {
                writeCount += 1
            }
        }
        check(
            writeCount == 0,
            "v0.3.1 #2: BatteryEventMonitor lifecycle tears down cleanly and matching target/enforced state produces 0 writes",
            "writeCount=\(writeCount)"
        )

        // v0.3.1-3: Daemon idle-sleep assertion policy + idempotent ScheduleExecutionLedger (zero double-fire)
        let coord = SleepPowerCoordinator()
        let holdCal = coord.wantsDaemonIdleSleepAssertion(
            calibrationStage: .dischargingTo15, isCalibrationPaused: false, decisionPhase: .calibrating,
            keepsAwakeUntilLimit: false, keepsAwakeWhileDischarging: false,
            isCharging: false, percentage: 60, upperLimit: 80, externalConnected: true, isOverheated: false
        )
        let noHoldPaused = !coord.wantsDaemonIdleSleepAssertion(
            calibrationStage: .dischargingTo15, isCalibrationPaused: true, decisionPhase: .calibrating,
            keepsAwakeUntilLimit: false, keepsAwakeWhileDischarging: false,
            isCharging: false, percentage: 60, upperLimit: 80, externalConnected: true, isOverheated: false
        )
        let noHoldBattery = !coord.wantsDaemonIdleSleepAssertion(
            calibrationStage: .dischargingTo15, isCalibrationPaused: false, decisionPhase: .calibrating,
            keepsAwakeUntilLimit: true, keepsAwakeWhileDischarging: true,
            isCharging: false, percentage: 60, upperLimit: 80, externalConnected: false, isOverheated: false
        )
        let noHoldOverheat = !coord.wantsDaemonIdleSleepAssertion(
            calibrationStage: .chargingTo100, isCalibrationPaused: false, decisionPhase: .calibrating,
            keepsAwakeUntilLimit: true, keepsAwakeWhileDischarging: true,
            isCharging: true, percentage: 60, upperLimit: 80, externalConnected: true, isOverheated: true
        )
        let holdUntilLimit = coord.wantsDaemonIdleSleepAssertion(
            calibrationStage: .idle, isCalibrationPaused: false, decisionPhase: .charging,
            keepsAwakeUntilLimit: true, keepsAwakeWhileDischarging: false,
            isCharging: true, percentage: 70, upperLimit: 80, externalConnected: true, isOverheated: false
        )

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let tBefore = cal.date(from: DateComponents(year: 2027, month: 2, day: 1, hour: 6, minute: 55))!
        let tAfter = cal.date(from: DateComponents(year: 2027, month: 2, day: 1, hour: 7, minute: 5))!
        let oneTimeRule = ScheduleRule(action: .topUp, hour: 7, minute: 0, weekdays: [])
        let recurringRule = ScheduleRule(action: .setLimit(80), hour: 7, minute: 0, weekdays: Set(1...7))
        let awakeRule = ScheduleRule(action: .keepAwake(hours: 2), hour: 7, minute: 0, weekdays: Set(1...7))
        let allRules = [oneTimeRule, recurringRule, awakeRule]

        // Step A: Daemon runs while app is closed and records execution keys in daemon ledger.
        var daemonLedger = ScheduleExecutionLedger(lastCheckedAt: tBefore)
        for r in allRules where r.action.isDaemonExecutable {
            if let f = r.dueFireDate(since: tBefore, now: tAfter, calendar: cal) {
                daemonLedger.record(ruleID: r.id, scheduledAt: f, at: tAfter)
            }
        }
        // Step B: App launches with stale lastCheckedAt (tBefore) BEFORE first helper status arrives.
        // Daemon-executable rules must be deferred (0 fires), while app-only awake rule still runs.
        var appLedger = ScheduleExecutionLedger(lastCheckedAt: tBefore)
        let evalBeforeSync = appLedger.evaluateAppDueRules(
            rules: allRules, since: tBefore, now: tAfter, awaitingHelperLedgerSync: true, calendar: cal
        )
        let deferredBeforeSync = evalBeforeSync.deferredDaemonRules
            && evalBeforeSync.toExecute.map(\.rule.id) == [awakeRule.id]
            && evalBeforeSync.oneTimeRuleIDsToDisable.isEmpty
        if let awakeItem = evalBeforeSync.toExecute.first {
            appLedger.record(key: awakeItem.key, at: tAfter)
        }
        // Step C: Helper status arrives and app merges executedScheduleKeys, then evaluates again.
        // Neither oneTimeRule nor recurringRule re-executes; oneTimeRule is marked for disable ONCE.
        let merged = appLedger.merge(keys: daemonLedger.activeKeys(now: tAfter), at: tAfter)
        let evalAfterSync = appLedger.evaluateAppDueRules(
            rules: allRules, since: tBefore, now: tAfter, awaitingHelperLedgerSync: false, calendar: cal
        )
        let noDuplicateAfterSync = evalAfterSync.toExecute.isEmpty
            && evalAfterSync.oneTimeRuleIDsToDisable == [oneTimeRule.id]
        var disabledRules = allRules
        disabledRules[0].isOn = false
        let evalSecondPass = appLedger.evaluateAppDueRules(
            rules: disabledRules, since: tBefore, now: tAfter, awaitingHelperLedgerSync: false, calendar: cal
        )
        let disabledOnlyOnce = evalSecondPass.toExecute.isEmpty && evalSecondPass.oneTimeRuleIDsToDisable.isEmpty

        let liveAssertion = DaemonSleepAssertion()
        liveAssertion.setActive(true, reason: "MacBatteryGuard selftest assertion")
        let assertionHeld = liveAssertion.isActive
        liveAssertion.release()
        let assertionReleased = !liveAssertion.isActive

        let ledgerDir = FileManager.default.temporaryDirectory.appendingPathComponent("mbg-sched-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: ledgerDir) }
        let ledgerStore = ScheduleLedgerStore(fileURL: ledgerDir.appendingPathComponent("ledger.json"))
        try? ledgerStore.save(appLedger)
        let reloadedLedger = ledgerStore.load()
        check(
            holdCal && noHoldPaused && noHoldBattery && noHoldOverheat && holdUntilLimit
                && assertionHeld && assertionReleased
                && deferredBeforeSync && merged && noDuplicateAfterSync && disabledOnlyOnce
                && reloadedLedger.hasAnyExecution(for: oneTimeRule.id)
                && AutomationAction.topUp.isDaemonExecutable && !AutomationAction.keepAwake(hours: 1).isDaemonExecutable,
            "v0.3.1 #3: DaemonSleepAssertion lifecycle and daemon->app cold-start schedule handoff prevent double-firing before and after sync",
            "\(assertionHeld) \(assertionReleased) \(deferredBeforeSync) \(noDuplicateAfterSync) \(disabledOnlyOnce)"
        )

        // v0.3.1-3b: Upgrade (missing ledger file) & 5-day offline gap catch-up bounds
        let emptyLedgerStore = ScheduleLedgerStore(
            fileURL: ledgerDir.appendingPathComponent("nonexistent-first-launch.json")
        )
        var freshLedger = emptyLedgerStore.load()
        let firstLaunchNow = cal.date(from: DateComponents(year: 2027, month: 2, day: 1, hour: 7, minute: 10))!
        if freshLedger.lastCheckedAt == nil {
            freshLedger.lastCheckedAt = firstLaunchNow
        }
        let rule10mAgo = ScheduleRule(action: .setLimit(80), hour: 7, minute: 0, weekdays: Set(1...7))
        let oneTime10mAgo = ScheduleRule(action: .topUp, hour: 7, minute: 0, weekdays: [])
        let rule2hAgo = ScheduleRule(action: .setLimit(60), hour: 5, minute: 0, weekdays: Set(1...7))
        let upgradeEval = freshLedger.evaluateAppDueRules(
            rules: [rule10mAgo, oneTime10mAgo, rule2hAgo],
            since: freshLedger.lastCheckedAt!,
            now: firstLaunchNow,
            awaitingHelperLedgerSync: false,
            calendar: cal
        )
        let upgradeRunsNothingPast = upgradeEval.toExecute.isEmpty && upgradeEval.oneTimeRuleIDsToDisable.isEmpty

        let fiveDaysAgo = firstLaunchNow.addingTimeInterval(-5 * 86_400)
        var gapLedger = ScheduleExecutionLedger(lastCheckedAt: fiveDaysAgo)
        let gapEval = gapLedger.evaluateAppDueRules(
            rules: [rule10mAgo, oneTime10mAgo, rule2hAgo],
            since: fiveDaysAgo,
            now: firstLaunchNow,
            awaitingHelperLedgerSync: false,
            calendar: cal
        )
        let gapOnlyRecentOnce = Set(gapEval.toExecute.map(\.rule.id)) == Set([rule10mAgo.id, oneTime10mAgo.id])
            && gapEval.toExecute.count == 2
            && !gapEval.toExecute.contains(where: { $0.rule.id == rule2hAgo.id })
            && gapEval.oneTimeRuleIDsToDisable == [oneTime10mAgo.id]
        for item in gapEval.toExecute { gapLedger.record(key: item.key, at: firstLaunchNow) }
        var postGapRules = [rule10mAgo, oneTime10mAgo, rule2hAgo]
        postGapRules[1].isOn = false
        let gapSecondPass = gapLedger.evaluateAppDueRules(
            rules: postGapRules,
            since: fiveDaysAgo,
            now: firstLaunchNow,
            awaitingHelperLedgerSync: false,
            calendar: cal
        )
        let gapIdempotent = gapSecondPass.toExecute.isEmpty && gapSecondPass.oneTimeRuleIDsToDisable.isEmpty
        check(
            upgradeRunsNothingPast && gapOnlyRecentOnce && gapIdempotent,
            "v0.3.1 #3b: Missing-ledger upgrade skips past rules and 5-day offline gap caps catch-up to 30m grace with 1x execution",
            "\(upgradeRunsNothingPast) \(gapOnlyRecentOnce) \(gapIdempotent)"
        )

        // v0.3.1-4: Network gateway fingerprint (salted hash, normalization, ContextProfile matching)
        let macNorm = NetworkContextReader.normalizeMAC("28:4E:e9:82:5:B4")
        let macRejectMulti = NetworkContextReader.normalizeMAC("01:00:5e:00:00:01")
        let macRejectZero = NetworkContextReader.normalizeMAC("00:00:00:00:00:00")
        let macRejectBcast = NetworkContextReader.normalizeMAC("ff:ff:ff:ff:ff:ff")
        let salt1 = Data(repeating: 0x11, count: 32)
        let salt2 = Data(repeating: 0x22, count: 32)
        let fp1 = macNorm.map { NetworkContextReader.fingerprint(normalizedMAC: $0, salt: salt1) }
        let fp1Again = macNorm.map { NetworkContextReader.fingerprint(normalizedMAC: $0, salt: salt1) }
        let fp2 = macNorm.map { NetworkContextReader.fingerprint(normalizedMAC: $0, salt: salt2) }
        let homeRule = ContextProfileRule(name: "Home", networkFingerprint: fp1, networkLabel: "Home", upperLimit: 60, sailingLower: 50)
        let ctxHome = EvaluationContext(hasExternalDisplay: false, externalConnected: true, adapterWatts: 70, networkFingerprint: fp1, date: now)
        let ctxCafe = EvaluationContext(hasExternalDisplay: false, externalConnected: true, adapterWatts: 70, networkFingerprint: fp2, date: now)
        let ctxNone = EvaluationContext(hasExternalDisplay: false, externalConnected: true, adapterWatts: 70, networkFingerprint: nil, date: now)
        check(
            macNorm == "28:4e:e9:82:05:b4" && macRejectMulti == nil && macRejectZero == nil && macRejectBcast == nil
                && fp1 != nil && fp1 == fp1Again && fp1 != fp2 && fp1?.hasPrefix("gw:") == true
                && ContextProfileEngine.matchingRule(in: [homeRule], context: ctxHome)?.name == "Home"
                && ContextProfileEngine.matchingRule(in: [homeRule], context: ctxCafe) == nil
                && ContextProfileEngine.matchingRule(in: [homeRule], context: ctxNone) == nil,
            "v0.3.1 #4: Salted gateway fingerprint normalization and network-based ContextProfile matching work",
            "\(String(describing: macNorm)) \(String(describing: fp1))"
        )

        // v0.3.1-5: AwakeSession wall-clock nextDate, display-awake option, backward-compat decode
        let baseMorning = cal.date(from: DateComponents(year: 2027, month: 2, day: 1, hour: 10, minute: 0))!
        let nextSameDay = AwakeSession.nextDate(hour: 18, minute: 30, after: baseMorning, calendar: cal)
        let nextTomorrow = AwakeSession.nextDate(hour: 9, minute: 0, after: baseMorning, calendar: cal)
        let sameDayComps = cal.dateComponents([.day, .hour, .minute], from: nextSameDay)
        let tomorrowComps = cal.dateComponents([.day, .hour, .minute], from: nextTomorrow)
        let legacySessionJSON = #"{"includesLid":true}"#
        let decodedLegacySession = try? JSONDecoder().decode(AwakeSession.self, from: Data(legacySessionJSON.utf8))
        let displaySession = AwakeSession(until: nextSameDay, includesLid: true, keepDisplayAwake: true)
        check(
            sameDayComps.day == 1 && sameDayComps.hour == 18 && sameDayComps.minute == 30
                && tomorrowComps.day == 2 && tomorrowComps.hour == 9 && tomorrowComps.minute == 0
                && decodedLegacySession?.keepsDisplayAwake == false
                && displaySession.keepsDisplayAwake == true,
            "v0.3.1 #5: AwakeSession wall-clock nextDate wraps today/tomorrow and keepDisplayAwake decodes cleanly",
            "\(sameDayComps) \(tomorrowComps)"
        )

        // v0.3.1-6: HighEnergyDrainMonitor (sustain, hysteresis, force-discharge exclusion, cooldown)
        var drainMon = HighEnergyDrainMonitor(sustainSeconds: 180, cooldownSeconds: 1800)
        let highBat = makeSnapshot(pct: 70, charging: false, ac: false, powerW: -28.0)
        let hystBat = makeSnapshot(pct: 68, charging: false, ac: false, powerW: -22.5) // >= 25 * 0.85 (21.25)
        let lowBat = makeSnapshot(pct: 66, charging: false, ac: false, powerW: -12.0)
        let hForce = drainMon.update(snapshot: highBat, thresholdWatts: 25, isForceDischarging: true, now: now)
        let hStart = drainMon.update(snapshot: highBat, thresholdWatts: 25, isForceDischarging: false, now: now)
        let hMid = drainMon.update(snapshot: hystBat, thresholdWatts: 25, isForceDischarging: false, now: now.addingTimeInterval(100))
        let hFire = drainMon.update(snapshot: highBat, thresholdWatts: 25, isForceDischarging: false, now: now.addingTimeInterval(180))
        let _ = drainMon.update(snapshot: highBat, thresholdWatts: 25, isForceDischarging: false, now: now.addingTimeInterval(200))
        let hCooldown = drainMon.update(snapshot: highBat, thresholdWatts: 25, isForceDischarging: false, now: now.addingTimeInterval(400))
        let _ = drainMon.update(snapshot: lowBat, thresholdWatts: 25, isForceDischarging: false, now: now.addingTimeInterval(1900))
        let _ = drainMon.update(snapshot: highBat, thresholdWatts: 25, isForceDischarging: false, now: now.addingTimeInterval(2000))
        let hAfterCooldown = drainMon.update(snapshot: highBat, thresholdWatts: 25, isForceDischarging: false, now: now.addingTimeInterval(2180))
        check(
            !hForce && !hStart && !hMid && hFire && !hCooldown && hAfterCooldown,
            "v0.3.1 #6: HighEnergyDrainMonitor enforces 3m sustain, hysteresis, force-discharge exclusion, and 30m cooldown",
            "\(hForce) \(hFire) \(hCooldown) \(hAfterCooldown)"
        )

        // v0.3.1-7: Sailing 1-click charge to 60% limit, smoothed charge/discharge ETA, calibration stall warning
        var sailQuick = BatteryPolicyEngine()
        var desk60 = AppSettings(mode: .manual)
        desk60.manualUpperLimit = 60
        desk60.manualSailingEnabled = true
        desk60.manualSailingLower = 50
        _ = sailQuick.evaluate(snapshot: makeSnapshot(pct: 60, charging: false), settings: desk60, capabilities: SimulatedMac.caps, now: now)
        let resting53 = sailQuick.evaluate(snapshot: makeSnapshot(pct: 53, charging: false), settings: desk60, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(5))
        sailQuick.startTopUp(target: 60)
        let chargeTo60 = sailQuick.evaluate(snapshot: makeSnapshot(pct: 53, charging: true), settings: desk60, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(10))
        let lim60 = sailQuick.macOSLimit(for: chargeTo60, percentage: 53, settings: desk60)
        // Targets below the 55-100 Top Up contract range are clamped cleanly and hidden in UI/CLI/URL.
        var lowTopUpEngine = BatteryPolicyEngine()
        lowTopUpEngine.startTopUp(target: 52)
        let sub55ClampedTo55 = lowTopUpEngine.topUpTarget == 55
            && !AutomationAction.topUpTargetRange.contains(52)
            && AutomationAction.topUpTargetRange.contains(60)

        var avg = PowerRollingAverage()
        let chgSnap = makeSnapshot(pct: 70, charging: true, ac: true, powerW: 30.0)
        avg.record(chgSnap, now: now)
        let etaTo80 = avg.estimatedMinutesToReachLimit(snapshot: chgSnap, targetLimit: 80, minutes: 5, now: now.addingTimeInterval(10))
        let drainSnap = makeSnapshot(pct: 80, charging: false, ac: true, powerW: -15.0)
        var drainAvg = PowerRollingAverage()
        drainAvg.record(drainSnap, now: now)
        let etaDrain60 = drainAvg.estimatedMinutesToDischarge(snapshot: drainSnap, targetPercent: 60, minutes: 5, now: now.addingTimeInterval(10))

        var stallEngine = BatteryPolicyEngine()
        stallEngine.startCalibration(at: now)
        _ = stallEngine.evaluate(snapshot: makeSnapshot(pct: 70, charging: true), settings: desk60, capabilities: SimulatedMac.caps, now: now)
        _ = stallEngine.evaluate(snapshot: makeSnapshot(pct: 70, charging: true), settings: desk60, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(44 * 60))
        let beforeStall = !stallEngine.calibrationStallWarning
        _ = stallEngine.evaluate(snapshot: makeSnapshot(pct: 70, charging: true), settings: desk60, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(46 * 60))
        let atStall = stallEngine.calibrationStallWarning
        _ = stallEngine.evaluate(snapshot: makeSnapshot(pct: 71, charging: true), settings: desk60, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(47 * 60))
        let clearedOnProgress = !stallEngine.calibrationStallWarning
        check(
            resting53.phase == .sailingResting && chargeTo60.phase == .topUpCharging && lim60 == 60
                && sub55ClampedTo55
                && (etaTo80 ?? 0) > 0 && (etaDrain60 ?? 0) > 0
                && beforeStall && atStall && clearedOnProgress,
            "v0.3.1 #7: Sailing 1-click limit charge (60%, 55-100 contract guard), smoothed charge/discharge ETA, and 45m calibration stall guard work",
            "\(resting53.phase) \(chargeTo60.phase) \(sub55ClampedTo55) \(String(describing: etaTo80)) \(String(describing: etaDrain60)) \(atStall)"
        )

        // v0.3.1-8: Cold Protection (including sub-zero vs invalid sensor) + BatteryHealthAnalysis + legacy decode regressions
        var coldSettings = AppSettings(mode: .manual)
        coldSettings.extra.coldGuardEnabled = true
        coldSettings.extra.coldPauseC = 5.0
        coldSettings.extra.coldResumeC = 8.0
        var coldEngine = BatteryPolicyEngine()
        let invalidSensor = BatterySnapshot(
            percentage: 60, isCharging: true, externalConnected: true, fullyCharged: false,
            temperatureC: 0.0, voltageV: 12.0, amperageA: 2.0, powerW: 24.0, adapterWatts: 70,
            cycleCount: 10, healthPercent: 98, designCapacityMAh: 6000, maxCapacityMAh: 5880,
            temperatureValid: false
        )
        let subZeroSensor = BatterySnapshot(
            percentage: 60, isCharging: true, externalConnected: true, fullyCharged: false,
            temperatureC: -3.0, voltageV: 12.0, amperageA: 2.0, powerW: 24.0, adapterWatts: 70,
            cycleCount: 10, healthPercent: 98, designCapacityMAh: 6000, maxCapacityMAh: 5880,
            temperatureValid: true
        )
        let stillCold = BatterySnapshot(
            percentage: 60, isCharging: false, externalConnected: true, fullyCharged: false,
            temperatureC: 6.5, voltageV: 12.0, amperageA: 0.0, powerW: 0.0, adapterWatts: 70,
            cycleCount: 10, healthPercent: 98, designCapacityMAh: 6000, maxCapacityMAh: 5880,
            temperatureValid: true
        )
        let warmed = BatterySnapshot(
            percentage: 60, isCharging: false, externalConnected: true, fullyCharged: false,
            temperatureC: 8.0, voltageV: 12.0, amperageA: 0.0, powerW: 0.0, adapterWatts: 70,
            cycleCount: 10, healthPercent: 98, designCapacityMAh: 6000, maxCapacityMAh: 5880,
            temperatureValid: true
        )
        let dInvalid = coldEngine.evaluate(snapshot: invalidSensor, settings: coldSettings, capabilities: SimulatedMac.caps, now: now)
        let dSubZero = coldEngine.evaluate(snapshot: subZeroSensor, settings: coldSettings, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(5))
        let pausedColdFlag = coldEngine.isColdPaused
        let dStillCold = coldEngine.evaluate(snapshot: stillCold, settings: coldSettings, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(10))
        let stillColdFlag = coldEngine.isColdPaused
        let dWarmed = coldEngine.evaluate(snapshot: warmed, settings: coldSettings, capabilities: SimulatedMac.caps, now: now.addingTimeInterval(15))
        let clearedColdFlag = !coldEngine.isColdPaused

        var hist = BatteryHistory()
        let day1Snap = BatterySnapshot(
            percentage: 80, isCharging: false, externalConnected: true, fullyCharged: false,
            temperatureC: 28, voltageV: 12.0, amperageA: 3.0, powerW: 36.0, adapterWatts: 70,
            cycleCount: 50, healthPercent: 96.0, designCapacityMAh: 6000, maxCapacityMAh: 5760,
            rawMaxCapacityMAh: 5760, temperatureValid: true
        )
        let day31Snap = BatterySnapshot(
            percentage: 80, isCharging: false, externalConnected: false, fullyCharged: false,
            temperatureC: 28, voltageV: 12.0, amperageA: -2.0, powerW: -24.0, adapterWatts: 0,
            cycleCount: 60, healthPercent: 95.0, designCapacityMAh: 6000, maxCapacityMAh: 5700,
            rawMaxCapacityMAh: 5460, temperatureValid: true
        )
        _ = hist.record(day1Snap, now: now)
        _ = hist.record(day31Snap, now: now.addingTimeInterval(30 * 86_400))
        let analysis = BatteryHealthAnalysis.analyze(history: hist, current: day31Snap)

        // Legacy decode regression fixtures (v0.3.0 CalibrationPersistedState, ExtraSettings & DaemonStatusPayload)
        let legacyCalJSON = #"{"stage":"dischargingTo15","startedAt":"2026-01-01T00:00:00Z","isPaused":false,"snapshotMode":"manual","snapshotUpperLimit":60}"#
        let decISO = JSONDecoder(); decISO.dateDecodingStrategy = .iso8601
        let decodedLegacyCal = try? decISO.decode(CalibrationPersistedState.self, from: Data(legacyCalJSON.utf8))
        let legacyExtraJSON = #"{"language":"ko","alerts":["hot","unknownFutureAlert"]}"#
        let decodedLegacyExtra = try? JSONDecoder().decode(ExtraSettings.self, from: Data(legacyExtraJSON.utf8))
        let basePayload = DaemonStatusPayload(
            daemonVersion: "0.3.0", isRunningAsRoot: true, snapshot: day1Snap,
            capabilities: SimulatedMac.caps,
            decision: PolicyDecision(phase: .holdingAtLimit, action: .inhibitCharging, magSafeLED: .green, reason: "", calibrationStage: .idle, topUpActive: false, calibrationDue: false),
            settings: AppSettings(), conflicts: [], lastHardwareError: nil
        )
        let encISO = JSONEncoder(); encISO.dateEncodingStrategy = .iso8601
        let strippedPayload: DaemonStatusPayload? = {
            guard let data = try? encISO.encode(basePayload),
                  var obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            obj.removeValue(forKey: "executedScheduleKeys")
            obj.removeValue(forKey: "calibrationStallWarning")
            obj.removeValue(forKey: "isColdPaused")
            guard let stripped = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
            return try? decISO.decode(DaemonStatusPayload.self, from: stripped)
        }()
        check(
            dInvalid.phase == .charging && !dInvalid.reason.hasPrefix("Cold")
                && dSubZero.phase == .thermalPaused && pausedColdFlag
                && dStillCold.phase == .thermalPaused && stillColdFlag
                && dWarmed.phase == .charging && clearedColdFlag
                && analysis.daysTracked == 2
                && analysis.healthChangePerMonth == -1.0
                && analysis.healthLossPer100Cycles == 10.0
                && analysis.estimatedRemainingCyclesTo80 == 150
                && analysis.recommendsCalibrationForDrift
                && analysis.maxChargePowerW == 36.0 && analysis.maxDischargePowerW == 24.0
                && decodedLegacyCal?.snapshotUpperLimit == 60 && decodedLegacyCal?.snapshotSailingLower == nil
                && decodedLegacyExtra?.coldGuardEnabled == false && decodedLegacyExtra?.highEnergyAlertWatts == 25.0
                && decodedLegacyExtra?.alerts == [.hot]
                && strippedPayload?.executedScheduleKeys == []
                && strippedPayload?.calibrationStallWarning == false
                && strippedPayload?.isColdPaused == false,
            "v0.3.1 #8: Cold Protection (sub-zero & invalid-sensor guard), BatteryHealthAnalysis, and legacy fixture decoding work",
            "\(dInvalid.phase) \(dSubZero.phase) \(dWarmed.phase) \(String(describing: analysis.healthChangePerMonth)) \(String(describing: analysis.estimatedRemainingCyclesTo80))"
        )

        checkAwakeCLIAndSocketAndDimRecovery(check)
    }

    private final class FakeBrightnessDriver: DisplayBrightnessDriver, @unchecked Sendable {
        private let lock = NSLock()
        var brightness: Float?
        var uuid: String?
        var allowSet = true
        var setCalls: [Float] = []

        init(brightness: Float? = 0.65, uuid: String? = "BUILTIN-UUID-1") {
            self.brightness = brightness
            self.uuid = uuid
        }

        func getBrightness(displayID: UInt32) -> Float? {
            lock.lock(); defer { lock.unlock() }
            return brightness
        }

        func setBrightness(displayID: UInt32, value: Float) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard allowSet else { return false }
            setCalls.append(value)
            brightness = value
            return true
        }

        func displayUUID(displayID: UInt32) -> String? {
            lock.lock(); defer { lock.unlock() }
            return uuid
        }
    }

    private static func checkAwakeCLIAndSocketAndDimRecovery(_ check: (Bool, String, String) -> Void) {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // v0.3.1 #9: AwakeSession.mergeEnsure monotonicity, created vs changed ownership, and CLI parsing
        let (s1, cr1, c1) = AwakeSession.mergeEnsure(
            existing: nil,
            requestedMinutes: 60,
            requestedKeepDisplay: false,
            requestedClosedLidDisplay: false,
            now: t0
        )
        let (s2, cr2, c2) = AwakeSession.mergeEnsure(
            existing: s1,
            requestedMinutes: 30, // shorter -> must NOT shorten!
            requestedKeepDisplay: false,
            requestedClosedLidDisplay: false,
            now: t0.addingTimeInterval(60)
        )
        let (s3, cr3, c3) = AwakeSession.mergeEnsure(
            existing: s2,
            requestedMinutes: 120, // longer + upgrade display -> created MUST be false, changed MUST be true!
            requestedKeepDisplay: true,
            requestedClosedLidDisplay: false,
            now: t0.addingTimeInterval(60)
        )
        let (s4, cr4, c4) = AwakeSession.mergeEnsure(
            existing: s3,
            requestedMinutes: 60, // shorter + lower display -> must NOT downgrade either!
            requestedKeepDisplay: false,
            requestedClosedLidDisplay: false,
            now: t0.addingTimeInterval(120)
        )
        let (s5, cr5, c5) = AwakeSession.mergeEnsure(
            existing: s4,
            requestedMinutes: nil, // forever upgrade + closed-lid display upgrade -> created still false!
            requestedKeepDisplay: false,
            requestedClosedLidDisplay: true,
            now: t0.addingTimeInterval(180)
        )
        let (s6, cr6, c6) = AwakeSession.mergeEnsure(
            existing: s5,
            requestedMinutes: 120, // forever must stay forever
            requestedKeepDisplay: false,
            requestedClosedLidDisplay: false,
            now: t0.addingTimeInterval(240)
        )
        let parseStatus = DaemonCLICommand.parse(["awake", "status", "--json"])
        let parseEnsure = DaemonCLICommand.parse(["awake", "ensure", "2h", "--display", "--json"])
        let parseForever = DaemonCLICommand.parse(["awake", "start", "forever", "--closed-lid-display"])
        let parseStopSession = DaemonCLICommand.parse(["awake", "stop", "--session", "abc-123", "--json"])
        let parsePreflight = DaemonCLICommand.parse(["awake", "preflight", "--json"])
        let parseSchema = DaemonCLICommand.parse(["awake", "schema"])
        let parseBadDur: Bool = {
            if case .failure = DaemonCLICommand.parse(["awake", "ensure", "99h"]) { return true }
            return false
        }()
        check(
            cr1 && c1 && s1.id != nil && s1.until == t0.addingTimeInterval(3600)
                && !cr2 && !c2 && s2.id == s1.id && s2.until == s1.until
                && !cr3 && c3 && s3.id == s1.id && s3.keepsDisplayAwake && s3.until == t0.addingTimeInterval(60 + 7200)
                && !cr4 && !c4 && s4.keepsDisplayAwake && s4.until == s3.until
                && !cr5 && c5 && s5.id == s1.id && s5.until == nil && s5.allowsClosedLidDisplay && s5.keepsDisplayAwake
                && !cr6 && !c6 && s6.until == nil && s6.allowsClosedLidDisplay
                && parseStatus == .success(.awake(.status, json: true))
                && parseEnsure == .success(.awake(.ensure(minutes: 120, keepDisplayAwake: true, allowClosedLidDisplay: nil), json: true))
                && parseForever == .success(.awake(.start(minutes: nil, keepDisplayAwake: true, allowClosedLidDisplay: true), json: false))
                && parseStopSession == .success(.awake(.stop(sessionId: "abc-123", force: false), json: true))
                && parsePreflight == .success(.awake(.preflight, json: true))
                && parseSchema == .success(.awake(.schema, json: true))
                && parseBadDur,
            "v0.3.1 #9: AwakeSession.mergeEnsure monotonicity (created vs changed, timer/display/closed-lid) and Awake CLI parser work",
            "cr1=\(cr1) cr3=\(cr3) c3=\(c3) cr5=\(cr5) c5=\(c5)"
        )

        // v0.3.1 #10: AwakePreflightPayload evaluation & AppVersion SemVer comparison
        let readyStatus = AwakeStatusPayload(
            active: true, protected: true, isHoldingLid: true, isKeepingDisplayAwake: false,
            allowsClosedLidDisplay: false, lastDimStatus: .idle, manualSessionActive: true,
            sessionId: "sess-1", endsAt: t0.addingTimeInterval(3600), workingAgents: [],
            customTriggersActive: false, lidClosed: false, hasExternalDisplay: false,
            onACPower: true, batteryPercentage: 80, batteryTemperatureC: 31.0,
            lowBatteryCutoff: 20, safetyAutoStop: true, stopOnUnplug: false,
            safetyBlocker: nil, conflicts: [], appVersion: "0.3.1"
        )
        let blockedStatus = AwakeStatusPayload(
            active: false, protected: false, isHoldingLid: false, isKeepingDisplayAwake: false,
            allowsClosedLidDisplay: false, lastDimStatus: .idle, manualSessionActive: false,
            sessionId: nil, endsAt: nil, workingAgents: [], customTriggersActive: false,
            lidClosed: true, hasExternalDisplay: false, onACPower: false,
            batteryPercentage: 15, batteryTemperatureC: 31.0, lowBatteryCutoff: 20,
            safetyAutoStop: true, stopOnUnplug: false, safetyBlocker: "LOW_BATTERY",
            conflicts: ["AlDente"], appVersion: "0.3.1"
        )
        let preReady = AwakePreflightPayload.evaluate(status: readyStatus)
        let preBlocked = AwakePreflightPayload.evaluate(status: blockedStatus)
        check(
            preReady.readyToCloseLid && preReady.blockers.isEmpty
                && !preBlocked.readyToCloseLid
                && preBlocked.blockers.contains("ALREADY_CLOSED")
                && preBlocked.blockers.contains("LOW_BATTERY")
                && preBlocked.blockers.contains("NOT_PROTECTED")
                && preBlocked.blockers.contains("BATTERY_CONFLICT")
                && AppVersion.compare(current: "0.3.0", latest: "v0.3.1") == .updateAvailable(latest: AppVersion(major: 0, minor: 3, patch: 1))
                && AppVersion.compare(current: "1.0.0-beta.1", latest: "v1.0.0") == .updateAvailable(latest: AppVersion(major: 1, minor: 0, patch: 0))
                && AppVersion.compare(current: "0.3.1", latest: "0.3.1") == .upToDate
                && AppVersion.compare(current: "0.4.0", latest: "v0.3.1") == .aheadOfLatest
                && AppVersion.parse("not-a-version") == nil,
            "v0.3.1 #10: AwakePreflight blockers and AppVersion SemVer comparison work",
            "ready=\(preReady.readyToCloseLid) blockers=\(preBlocked.blockers)"
        )

        // v0.3.1 #11: ClosedLidDimCoordinator recovery state machine (fake display + temp store)
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mbg-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let recoveryStore = DimRecoveryStore(fileURL: tmpDir.appendingPathComponent("dim-recovery.json"))
        let fakeDriver = FakeBrightnessDriver(brightness: 0.72, uuid: "PANEL-A")
        var dimmer = ClosedLidDimCoordinator(driver: fakeDriver, store: recoveryStore)

        let extSkip = dimmer.dimBuiltinIfNeeded(displayID: 1, hasExternalDisplay: true, now: t0)
        let dimConfirmed = dimmer.dimBuiltinIfNeeded(displayID: 1, hasExternalDisplay: false, now: t0)
        let savedRecord = recoveryStore.load()
        // Calling dim again while already at 0.0 must NOT overwrite originalBrightness!
        _ = dimmer.dimBuiltinIfNeeded(displayID: 1, hasExternalDisplay: false, now: t0.addingTimeInterval(10))
        let stillOriginal = recoveryStore.load()?.originalBrightness
        // Simulate crash/reboot and new coordinator restoring while panel is still near zero
        var startupDimmer = ClosedLidDimCoordinator(driver: fakeDriver, store: recoveryStore)
        let restoredAfterCrash = startupDimmer.restoreIfNeeded(displayID: 1)
        let brightnessAfterRestore = fakeDriver.brightness
        let clearedAfterRestore = recoveryStore.load() == nil

        // Second cycle: dim to 0, then user manually raises brightness to 0.5 -> restore must preserve user's 0.5
        _ = startupDimmer.dimBuiltinIfNeeded(displayID: 1, hasExternalDisplay: false, now: t0.addingTimeInterval(20))
        fakeDriver.brightness = 0.50
        let restoredOverUser = startupDimmer.restoreIfNeeded(displayID: 1)
        let userBrightnessPreserved = fakeDriver.brightness == 0.50 && recoveryStore.load() == nil

        check(
            extSkip == .skippedExternalDisplay
                && dimConfirmed == .confirmed
                && savedRecord?.originalBrightness == 0.72
                && stillOriginal == 0.72
                && restoredAfterCrash
                && brightnessAfterRestore == 0.72
                && clearedAfterRestore
                && !restoredOverUser
                && userBrightnessPreserved,
            "v0.3.1 #11: ClosedLidDimCoordinator persists original brightness, recovers after restart, and preserves manual user adjustments",
            "ext=\(extSkip) dim=\(dimConfirmed) orig=\(String(describing: stillOriginal)) restored=\(restoredAfterCrash) user=\(userBrightnessPreserved)"
        )

        // v0.3.1 #12: Real AppControlSocketServer Unix socket round-trip, live protection, stale recovery, oversized & truncated clients
        let sockDir = "/tmp/mbg-st-\(getpid())-\(Int.random(in: 1000...9999))"
        let sockPath = "\(sockDir)/app.sock"
        defer { try? FileManager.default.removeItem(atPath: sockDir) }

        var socketSuiteOK = false
        var socketDetail = ""
        do {
            let server = try AppControlSocketServer(socketPath: sockPath)
            try server.start { cmd, _, reply in
                switch cmd {
                case .awakeStatus:
                    reply(AppControlResponse(ok: true, protected: true, status: readyStatus))
                default:
                    reply(AppControlResponse(ok: true, sessionId: "echo", changed: false, protected: true))
                }
            }
            defer { server.stop() }

            // 1. Normal round-trip
            let client = AppControlIPCClient(socketPath: sockPath)
            let resp = try client.send(.awakeStatus)

            // 2. Second server must NOT clobber a live server's socket
            var refusedLiveClobber = false
            do {
                let server2 = try AppControlSocketServer(socketPath: sockPath)
                try server2.start { _, _, reply in reply(AppControlResponse(ok: false)) }
                server2.stop()
            } catch AppControlError.liveServerExists {
                refusedLiveClobber = true
            }

            // 3. Oversized (>64KB) payload is cleanly rejected with PAYLOAD_TOO_LARGE
            let oversizedResp: AppControlResponse? = {
                let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
                guard fd >= 0 else { return nil }
                defer { Darwin.close(fd) }
                AppControlConstants.setNoSigPipe(fd)
                AppControlConstants.configureTimeouts(fd, seconds: 2)
                var addr = sockaddr_un()
                addr.sun_family = sa_family_t(AF_UNIX)
                let bytes = Array(sockPath.utf8)
                withUnsafeMutableBytes(of: &addr.sun_path) { dest in
                    for (i, b) in bytes.enumerated() { dest[i] = b }
                    dest[bytes.count] = 0
                }
                let rc = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                    }
                }
                guard rc == 0 else { return nil }
                let big = Data(repeating: UInt8(ascii: "A"), count: AppControlConstants.maxRequestBytes + 128)
                _ = big.withUnsafeBytes { raw in
                    Darwin.write(fd, raw.baseAddress!, big.count)
                }
                Darwin.shutdown(fd, SHUT_WR)
                var out = Data()
                var buf = [UInt8](repeating: 0, count: 1024)
                while true {
                    let n = Darwin.read(fd, &buf, buf.count)
                    if n > 0 { out.append(contentsOf: buf.prefix(n)) } else { break }
                }
                return try? JSONDecoder().decode(AppControlResponse.self, from: out)
            }()

            // 4. Abruptly disconnected truncated client does not wedge the server
            do {
                let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
                if fd >= 0 {
                    var addr = sockaddr_un()
                    addr.sun_family = sa_family_t(AF_UNIX)
                    let bytes = Array(sockPath.utf8)
                    withUnsafeMutableBytes(of: &addr.sun_path) { dest in
                        for (i, b) in bytes.enumerated() { dest[i] = b }
                        dest[bytes.count] = 0
                    }
                    let rc = withUnsafePointer(to: &addr) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                        }
                    }
                    if rc == 0 {
                        let partial = Data("{\"awakeStatus\":".utf8)
                        _ = partial.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, partial.count) }
                    }
                    Darwin.close(fd)
                }
            }
            let afterTruncated = try client.send(.awakeStatus)

            // 5. Stop server, create a stale socket file, and verify a new server recovers it cleanly
            server.stop()
            let staleFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            if staleFD >= 0 {
                var addr = sockaddr_un()
                addr.sun_family = sa_family_t(AF_UNIX)
                let bytes = Array(sockPath.utf8)
                withUnsafeMutableBytes(of: &addr.sun_path) { dest in
                    for (i, b) in bytes.enumerated() { dest[i] = b }
                    dest[bytes.count] = 0
                }
                _ = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.bind(staleFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                    }
                }
                Darwin.close(staleFD) // Leaves stale socket file behind (connect -> ECONNREFUSED)
            }
            let recoveredServer = try AppControlSocketServer(socketPath: sockPath)
            try recoveredServer.start { _, _, reply in
                reply(AppControlResponse(ok: true, protected: true, status: readyStatus))
            }
            defer { recoveredServer.stop() }
            let recoveredResp = try client.send(.awakeStatus)

            socketSuiteOK = resp.ok && resp.status?.sessionId == "sess-1"
                && refusedLiveClobber
                && oversizedResp?.errorCode == "PAYLOAD_TOO_LARGE"
                && afterTruncated.ok
                && recoveredResp.ok
            socketDetail = "resp=\(resp.ok) noClobber=\(refusedLiveClobber) big=\(String(describing: oversizedResp?.errorCode)) afterTrunc=\(afterTruncated.ok) recov=\(recoveredResp.ok)"
        } catch {
            socketDetail = "error=\(error.localizedDescription)"
        }
        check(
            socketSuiteOK,
            "v0.3.1 #12: AppControlSocketServer round-trip, live-socket protection, >64KB rejection, truncated-client survival, and stale-socket recovery work",
            socketDetail
        )
    }
}
