import Foundation
import MacBatteryGuardCore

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

        print("Summary: \(passed) passed, \(failed) failed")
        return failed == 0 ? 0 : 1
    }
}
