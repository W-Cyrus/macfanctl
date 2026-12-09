import Foundation

private final class TestFanHardware: FanHardware {
    let fanRanges = [SMCDevice.Fan(index: 0, minRPM: 900, maxRPM: 6500),
                     SMCDevice.Fan(index: 1, minRPM: 2500, maxRPM: 5900)]
    var cpuSamples = [78.0]
    var gpuSamples: [Double] = []
    var modes: [Int: UInt8] = [:]
    var targets: [String: Double] = [:]
    var autoWrites = 0
    var modeWrites = 0
    var targetWrites = 0
    var failRestoreAttempts = 0
    var fanCount: Int { fanRanges.count }

    func read(_ key: String) -> Double? { targets[key] }

    func write(_ key: String, _ value: Double) -> Int32 {
        targets[key] = value
        targetWrites += 1
        return 0
    }

    func fanMode(_ index: Int) -> UInt8? { modes[index] ?? 0 }

    func setFanMode(_ index: Int, _ mode: UInt8) -> Int32 {
        if mode == 0 && failRestoreAttempts > 0 {
            failRestoreAttempts -= 1
            return -1
        }
        modes[index] = mode
        modeWrites += 1
        if mode == 0 { autoWrites += 1 }
        return 0
    }

    func fans(_ indices: [Int]?) -> [SMCDevice.Fan] { fanRanges }
    func discoverSensors(prefixes: [String]) -> [String] {
        prefixes.filter { $0 == "Tp" || $0 == "Te" || $0 == "Tg" }
    }

    func temperature(keys: [String], mode: String) -> (value: Double?, samples: [(String, Double)]) {
        let temperatures = keys.contains("Tg") ? gpuSamples : cpuSamples
        let samples = temperatures.enumerated().map { ("sensor\($0.offset)", $0.element) }
        guard !temperatures.isEmpty else { return (nil, samples) }
        let aggregate = mode == "avg" ? temperatures.reduce(0, +) / Double(temperatures.count) : temperatures.max()
        return (aggregate, samples)
    }

    func fanSnapshot(_ fan: SMCDevice.Fan) -> FanSnapshot {
        FanSnapshot(index: fan.index, actual: 0, target: targets["F\(fan.index)Tg"] ?? 0,
                    minRPM: fan.minRPM, maxRPM: fan.maxRPM, mode: Int(modes[fan.index] ?? 0))
    }

    func power() -> (system: Double?, chip: Double?) { (18.5, nil) }
}

private final class SensorDiscoveryHardware: FanHardware {
    let fanRanges = [SMCDevice.Fan(index: 0, minRPM: 1199, maxRPM: 7199)]
    var sensorReadings: [String: Double]
    var fanCount: Int { fanRanges.count }

    init(sensorReadings: [String: Double]) {
        self.sensorReadings = sensorReadings
    }

    func read(_ key: String) -> Double? { sensorReadings[key] }
    func write(_ key: String, _ value: Double) -> Int32 { 0 }
    func fanMode(_ index: Int) -> UInt8? { 0 }
    func setFanMode(_ index: Int, _ mode: UInt8) -> Int32 { 0 }
    func fans(_ indices: [Int]?) -> [SMCDevice.Fan] { fanRanges }

    func discoverSensors(prefixes: [String]) -> [String] {
        sensorReadings.keys
            .filter { key in prefixes.contains(where: { key.hasPrefix($0) }) }
            .sorted()
    }

    func temperature(keys: [String], mode: String) -> (value: Double?, samples: [(String, Double)]) {
        var values: [Double] = []
        var samples: [(String, Double)] = []
        for key in keys {
            if let v = sensorReadings[key], SMCDevice.isValidTemperature(v) {
                values.append(v)
                samples.append((key, v))
            }
        }
        guard !values.isEmpty else { return (nil, samples) }
        let agg = mode == "avg" ? values.reduce(0, +) / Double(values.count) : values.max()!
        return (agg, samples)
    }

    func fanSnapshot(_ fan: SMCDevice.Fan) -> FanSnapshot {
        FanSnapshot(index: fan.index, actual: 0, target: 0, minRPM: fan.minRPM, maxRPM: fan.maxRPM, mode: 0)
    }

    func power() -> (system: Double?, chip: Double?) { (nil, nil) }
}

/// Deterministic checks for control math and the engine using simulated hardware.

@main
struct ControlTests {
    static var failures = 0

    static func check(_ condition: Bool, _ message: String,
                      file: StaticString = #file, line: UInt = #line) {
        if condition { return }
        failures += 1
        FileHandle.standardError.write(Data("FAIL \(file):\(line): \(message)\n".utf8))
    }

    static func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.001) -> Bool {
        abs(a - b) <= tolerance
    }

    static func main() throws {
        let steps = [
            StepPoint(temp: 50, rpm: 3200),
            StepPoint(temp: 60, rpm: 4600),
            StepPoint(temp: 70, rpm: 5600),
            StepPoint(temp: 80, rpm: 6400),
            StepPoint(temp: 90, rpm: 6800),
        ]

        // MARK: linear curve
        check(near(ControlMath.linearTarget(steps: steps, temp: 65), 5100),
              "linear midpoint must interpolate")
        check(near(ControlMath.linearTarget(steps: steps, temp: 49), 3200),
              "below first point must be flat")
        check(near(ControlMath.linearTarget(steps: steps, temp: 91), 6800),
              "above last point must be flat")
        check(near(ControlMath.smoothLinearTarget(raw: 4000, previous: nil, tau: 4, dt: 2), 4000),
              "first linear sample must be immediate")
        check(near(ControlMath.smoothLinearTarget(raw: 5000, previous: 4000, tau: 4, dt: 2), 5000),
              "rising linear target must be immediate")
        let smoothed = ControlMath.smoothLinearTarget(raw: 4000, previous: 5000, tau: 4, dt: 2)
        check(smoothed > 4000 && smoothed < 5000, "falling linear target must be smoothed")
        check(near(ControlMath.smoothLinearTarget(raw: 4000, previous: 5000, tau: 0, dt: 2), 4000),
              "zero smoothing must pass through")

        // MARK: step upshift
        var d = ControlMath.stepDecision(steps: steps, temp: 69, now: Date(),
                                         lastIndex: -1, downshiftSince: nil,
                                         hysteresisC: 3, holdSeconds: 30)
        check(d.index == 1 && near(d.rpm, 4600), "69 C must select the 60 C step")
        d = ControlMath.stepDecision(steps: steps, temp: 70.5, now: Date(),
                                     lastIndex: d.index, downshiftSince: d.downshiftSince,
                                     hysteresisC: 3, holdSeconds: 30)
        check(d.index == 2 && near(d.rpm, 5600), "upshift at the boundary must be immediate")

        // MARK: no downshift above boundary - hysteresis
        d = ControlMath.stepDecision(steps: steps, temp: 68.5, now: Date(),
                                     lastIndex: 2, downshiftSince: nil,
                                     hysteresisC: 3, holdSeconds: 30)
        check(d.index == 2 && d.downshiftSince == nil,
              "68.5 C is inside the 3 C deadband and must not downshift")

        // MARK: hold starts, survives, then drops
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        d = ControlMath.stepDecision(steps: steps, temp: 66.5, now: t0,
                                     lastIndex: 2, downshiftSince: nil,
                                     hysteresisC: 3, holdSeconds: 30)
        check(d.index == 2 && d.downshiftSince == t0 && d.startedHold,
              "below the deadband must start a hold, not drop immediately")
        let heldSince = d.downshiftSince
        d = ControlMath.stepDecision(steps: steps, temp: 66.5, now: t0.addingTimeInterval(10),
                                     lastIndex: 2, downshiftSince: heldSince,
                                     hysteresisC: 3, holdSeconds: 30)
        check(d.index == 2 && d.downshiftSince == t0 && !d.startedHold,
              "hold must survive a ten-second dip")
        d = ControlMath.stepDecision(steps: steps, temp: 66.5, now: t0.addingTimeInterval(30),
                                     lastIndex: 2, downshiftSince: heldSince,
                                     hysteresisC: 3, holdSeconds: 30)
        check(d.index == 1 && near(d.rpm, 4600) && d.downshiftSince == nil,
              "30 seconds below the deadband must downshift")

        // MARK: dip resets the hold
        d = ControlMath.stepDecision(steps: steps, temp: 66.5, now: t0,
                                     lastIndex: 2, downshiftSince: nil,
                                     hysteresisC: 3, holdSeconds: 30)
        d = ControlMath.stepDecision(steps: steps, temp: 68, now: t0.addingTimeInterval(10),
                                     lastIndex: 2, downshiftSince: d.downshiftSince,
                                     hysteresisC: 3, holdSeconds: 30)
        check(d.index == 2 && d.downshiftSince == nil,
              "temperature recovering above boundary - hysteresis must reset the hold")
        d = ControlMath.stepDecision(steps: steps, temp: 66.5, now: t0.addingTimeInterval(20),
                                     lastIndex: 2, downshiftSince: d.downshiftSince,
                                     hysteresisC: 3, holdSeconds: 30)
        check(d.index == 2 && d.downshiftSince == t0.addingTimeInterval(20) && d.startedHold,
              "a new dip must start a new hold")
        let newSince = d.downshiftSince
        d = ControlMath.stepDecision(steps: steps, temp: 66.5, now: t0.addingTimeInterval(45),
                                     lastIndex: 2, downshiftSince: newSince,
                                     hysteresisC: 3, holdSeconds: 30)
        check(d.index == 2, "25 seconds after the new dip must still hold")
        d = ControlMath.stepDecision(steps: steps, temp: 66.5, now: t0.addingTimeInterval(50),
                                     lastIndex: 2, downshiftSince: newSince,
                                     hysteresisC: 3, holdSeconds: 30)
        check(d.index == 1, "30 seconds after the new dip must downshift")

        // MARK: zero hold is an immediate downshift
        d = ControlMath.stepDecision(steps: steps, temp: 66.5, now: t0,
                                     lastIndex: 2, downshiftSince: nil,
                                     hysteresisC: 3, holdSeconds: 0)
        check(d.index == 1 && d.downshiftSince == nil,
              "zero hold must downshift on the same tick")

        // MARK: multi-step drop after the hold
        d = ControlMath.stepDecision(steps: steps, temp: 55, now: t0,
                                     lastIndex: 3, downshiftSince: nil,
                                     hysteresisC: 3, holdSeconds: 30)
        check(d.index == 3 && d.downshiftSince == t0, "far-below drop must still honor the hold")
        d = ControlMath.stepDecision(steps: steps, temp: 55, now: t0.addingTimeInterval(30),
                                     lastIndex: 3, downshiftSince: d.downshiftSince,
                                     hysteresisC: 3, holdSeconds: 30)
        check(d.index == 0 && near(d.rpm, 3200), "after the hold a far-below drop may skip steps")

        // MARK: auto hand-back hysteresis
        var a = ControlMath.autoDecision(temp: 51, autoBelowC: 52, hysteresisC: 2, latched: false)
        check(a.isAuto && a.latched, "below auto_below must hand back to macOS")
        a = ControlMath.autoDecision(temp: 53, autoBelowC: 52, hysteresisC: 2, latched: true)
        check(a.isAuto && a.latched, "inside the recovery band must stay in auto")
        a = ControlMath.autoDecision(temp: 53, autoBelowC: 52, hysteresisC: 2, latched: false)
        check(!a.isAuto && !a.latched, "inside the band without a latch must stay in profile")
        a = ControlMath.autoDecision(temp: 54, autoBelowC: 52, hysteresisC: 2, latched: true)
        check(!a.isAuto && !a.latched, "above the recovery band must re-enter profile control")
        a = ControlMath.autoDecision(temp: 51.9, autoBelowC: 52, hysteresisC: 0, latched: false)
        check(a.isAuto, "zero auto hysteresis must still hand back below the threshold")

        // MARK: downshift slew
        check(near(ControlMath.slewLimit(requested: 2317, previous: 6800,
                                         downshiftRpmPerSecond: 800, dt: 2), 5200),
              "slew limiter must cap a large drop")
        check(near(ControlMath.slewLimit(requested: 5600, previous: 4600,
                                         downshiftRpmPerSecond: 800, dt: 2), 5600),
              "upshift must bypass the slew limiter")
        check(near(ControlMath.slewLimit(requested: 2317, previous: -1,
                                         downshiftRpmPerSecond: 800, dt: 2), 2317),
              "first manual target must not be ramped")
        check(near(ControlMath.slewLimit(requested: 2317, previous: 6800,
                                         downshiftRpmPerSecond: 0, dt: 2), 2317),
              "zero rate must not block a downshift")
        check(near(ControlMath.slewLimit(requested: 6000, previous: 6800,
                                         downshiftRpmPerSecond: 800, dt: 2), 6000),
              "a drop inside the per-tick budget must pass through")

        checkPowerKeys()
        try checkTemporaryOverride()
        checkLinearAntiHuntingMath()
        try checkEngineSafetyAndWearProtection()
        try checkCPUSensorDiscoveryAndFiltering()
        try checkGPUSensorDiscovery()
        try checkCPUSensorDiscoveryAndFiltering()

        if failures == 0 {
            print("control tests passed")
        } else {
            FileHandle.standardError.write(Data("\(failures) control test(s) failed\n".utf8))
            exit(1)
        }
    }

    static func checkPowerKeys() {
        var readings: [String: Double] = ["PSTR": 18.5, "PDTR": .infinity, "PHPC": 11, "PCPC": 10]
        var visited: [String] = []
        let keys = SMCPowerKeys { key in
            visited.append(key)
            return readings[key]
        }
        check(visited == ["PSTR", "PDTR", "PHPC"], "probe power keys in order and stop at the first valid key")
        readings["PDTR"] = 12
        let valid = keys.sample { readings[$0] }
        check(valid.system == 18.5 && valid.chip == 11, "a valid fallback key is cached")
        visited.removeAll()
        readings["PSTR"] = 300
        readings["PHPC"] = .nan
        let invalid = keys.sample { key in
            visited.append(key)
            return readings[key]
        }
        check(invalid.system == nil && invalid.chip == nil && visited == ["PSTR", "PHPC"],
              "invalid live samples must be omitted without rediscovery")
        let missing = SMCPowerKeys { $0 == "PHPC" ? 0.1 : nil }.sample { _ in 20 }
        check(missing.system == nil && missing.chip == nil, "cache absence when no power key is valid")
    }

    static func checkTemporaryOverride() throws {
        let hardware = TestFanHardware()
        var raw = Config.defaults()
        raw.sensorMode = "avg"
        raw.minRpmFloor = 2000
        raw.schedule = [ScheduleEntry(start: "00:00", end: "24:00", mode: "fixed", rpm: 3500)]
        let shared = SharedState()
        let engine = try Engine(smc: hardware, config: RuntimeConfig.from(raw), configPath: "test", shared: shared)
        let now = Date()
        func tick(_ seconds: Double, _ command: DaemonCommand? = nil, wallOffset: Double = 0) throws -> StatusSnapshot {
            if let command { shared.enqueue(command) }
            try engine.tick(now: now.addingTimeInterval(seconds + wallOffset), overrideTime: 1000 + seconds)
            return shared.currentSnapshot()
        }

        var status = try tick(0)
        check(status.targetRPM == 3500 && status.overrideKind == nil, "the schedule supplies the prior control mode")
        check(status.powerSystemW == 18.5 && status.powerChipW == nil && status.thermalState == "warm",
              "publish optional power data and thermal state")

        status = try tick(1, .setOverride(.fixed(0), duration: 10, label: "手动定速"))
        check(status.overrideKind == "fixed" && status.overrideRPM == 0 && status.overrideLabel == "手动定速"
              && status.overrideRemainingSeconds == 10, "publish the fixed override and its countdown")
        check(status.fans.map(\.target) == [2000, 2500], "fixed override must respect configured and hardware floors")
        status = try tick(10)
        check(status.overrideRemainingSeconds == 1, "override must remain active up to its deadline")
        status = try tick(11, wallOffset: -5)
        check(status.overrideKind == nil && status.targetRPM == 3500,
              "expired override must restore the schedule even if the wall clock moved backwards")

        status = try tick(12, .setProfile("balanced"))
        check(status.profileOverride && status.effectiveAutoBelowC == 58 && status.emergencyTempC == 95,
              "manual profile publishes its effective threshold and the emergency threshold")
        status = try tick(13, .setOverride(.profile("quiet"), duration: nil, label: nil))
        check(status.overrideKind == "profile" && status.profile == "quiet" && status.activeProfile == "balanced"
              && status.effectiveStrategy == "linear" && status.overrideRemainingSeconds == nil,
              "an indefinite profile override must preserve the prior manual profile")
        status = try tick(14, .clearOverride)
        check(status.overrideKind == nil && status.profile == "balanced" && status.profileOverride,
              "clearing the override must restore the manual profile")

        _ = try tick(15, .restoreAuto)
        status = try tick(16, .setOverride(.fixed(20000), duration: 10, label: nil))
        check(status.mode == "fixed" && status.autoOverride && status.fans.map(\.target) == [6500, 5900],
              "temporary fixed mode outranks explicit auto and still clamps to each fan maximum")
        status = try tick(26)
        check(status.mode == "auto" && status.overrideKind == nil && status.autoOverride,
              "expiry must restore explicit auto when it was previously set")

        _ = try tick(27, .setOverride(.fixed(2600), duration: nil, label: nil))
        hardware.cpuSamples = [64, 96]
        status = try tick(28)
        check(status.tempOverall == 80 && status.mode == "emergency" && status.thermalState == "emergency"
              && status.overrideKind == "fixed" && status.fans.map(\.target) == [6500, 5900],
              "a hot individual sensor must preempt a fixed override even below the mean threshold")
        let priorAutoWrites = hardware.autoWrites
        status = try tick(29, .setOverride(.auto, duration: 10, label: nil))
        check(status.mode == "emergency" && status.overrideKind == "auto" && hardware.autoWrites == priorAutoWrites,
              "a temporary auto request must not hand back fans during emergency")
        status = try tick(39)
        check(status.mode == "emergency" && status.overrideKind == nil,
              "an override must still expire during emergency")
        _ = try tick(40, .setOverride(.profile("quiet"), duration: nil, label: nil))
        status = try tick(41, .restoreAuto)
        check(status.mode == "emergency" && status.overrideKind == nil && hardware.autoWrites == priorAutoWrites,
              "explicit restore-auto clears the override but must wait for emergency to end before writing")
        hardware.cpuSamples = []
        hardware.gpuSamples = [96]
        status = try tick(42)
        check(status.mode == "emergency" && status.fans.map(\.target) == [6500, 5900],
              "an emergency GPU reading must preempt overrides even when CPU samples are unavailable")
        hardware.cpuSamples = [88]
        hardware.gpuSamples = []
        status = try tick(43)
        check(status.mode == "auto" && status.fans.map(\.mode) == [0, 0],
              "explicit auto is applied after temperatures leave emergency")

        _ = try tick(44, .setOverride(.auto, duration: nil, label: nil))
        status = try tick(45, .resume)
        check(status.profile == "balanced" && status.overrideKind == nil && status.mode == "profile",
              "resume clears temporary auto and restores the existing manual profile")
        hardware.cpuSamples = [80]
        status = try tick(46)
        check(status.downshiftHoldRemaining == 30, "a step downshift publishes the hold duration")
        status = try tick(51)
        check(status.downshiftHoldRemaining == 25, "the step hold countdown decreases as time passes")
        hardware.cpuSamples = [54]
        status = try tick(52)
        check(status.mode == "auto" && status.autoLatched == true && status.thermalState == "cool"
              && status.downshiftHoldRemaining == nil, "publish the auto latch and clear any hold below the threshold")

        _ = try tick(53, .setOverride(.fixed(2600), duration: nil, label: nil))
        status = try tick(54, .setProfile("max"))
        check(status.profile == "max" && status.overrideKind == nil, "set-profile clears a temporary override")
        _ = try tick(55, .setOverride(.auto, duration: nil, label: nil))
        status = try tick(56, .followSchedule)
        check(!status.profileOverride && status.targetRPM == 3500 && status.overrideKind == nil,
              "follow-schedule clears manual and temporary overrides")
    }

    static func checkLinearAntiHuntingMath() {
        let curve = builtinFanProfiles["performance"]!.steps
        // Rapid +-2.5C sawtooth around 65..67.5C must not oscillate up and down.
        var state = LinearState()
        var targets: [Double] = []
        var t = 100.0
        for i in 0..<20 {
            let temp = (i % 2 == 0) ? 65.0 : 67.5
            let decision = ControlMath.linearDecision(steps: curve, temp: temp, dt: 2, now: t,
                                                      state: state, tau: 4, hysteresisRpm: 150,
                                                      downshiftHoldSeconds: 30, emergencyC: 95)
            state = decision.state
            targets.append(decision.target)
            t += 2
        }
        var reversals = 0
        var lastDir = 0
        for i in 1..<targets.count {
            let delta = targets[i] - targets[i - 1]
            let dir = delta > 0.5 ? 1 : (delta < -0.5 ? -1 : 0)
            if dir != 0 {
                if lastDir != 0 && dir != lastDir { reversals += 1 }
                lastDir = dir
            }
        }
        check(reversals == 0, "sawtooth +-2.5C oscillation must cause zero linear RPM direction reversals (got \(reversals), targets=\(targets))")

        // Burst workload: hot -> brief 4s dip -> hot again must hold and avoid dip bounce.
        var burst = LinearState()
        var d = ControlMath.linearDecision(steps: curve, temp: 72, dt: 2, now: 200,
                                           state: burst, tau: 4, hysteresisRpm: 150,
                                           downshiftHoldSeconds: 30, emergencyC: 95)
        burst = d.state
        let peakRPM = d.target
        check(near(peakRPM, 4900), "72C on performance curve starts at 4900 RPM")
        for step in 1...4 {
            d = ControlMath.linearDecision(steps: curve, temp: 62, dt: 2, now: 200 + Double(step * 2),
                                           state: burst, tau: 4, hysteresisRpm: 150,
                                           downshiftHoldSeconds: 30, emergencyC: 95)
            burst = d.state
        }
        check(near(d.target, peakRPM) && d.holdRemaining != nil,
              "8s dip below linear deadband must remain held within 10s linear hold")
        d = ControlMath.linearDecision(steps: curve, temp: 72, dt: 2, now: 210,
                                       state: burst, tau: 4, hysteresisRpm: 150,
                                       downshiftHoldSeconds: 30, emergencyC: 95)
        check(near(d.target, peakRPM) && d.holdRemaining == nil && !d.state.isCoolingDown,
              "returning to hot workload cancels the pending linear downshift hold cleanly")

        // Sustained cooldown: hold starts, counts down, then glides smoothly to floor without restarting hold.
        var cool = LinearState()
        d = ControlMath.linearDecision(steps: curve, temp: 72, dt: 2, now: 300,
                                       state: cool, tau: 4, hysteresisRpm: 150,
                                       downshiftHoldSeconds: 30, emergencyC: 95)
        cool = d.state
        var holdTime: Double?
        var sawCooldownGlide = false
        for sec in stride(from: 302.0, through: 340.0, by: 2.0) {
            d = ControlMath.linearDecision(steps: curve, temp: 52, dt: 2, now: sec,
                                           state: cool, tau: 4, hysteresisRpm: 150,
                                           downshiftHoldSeconds: 30, emergencyC: 95)
            cool = d.state
            if d.startedHold { holdTime = sec }
            if d.state.isCoolingDown { sawCooldownGlide = true }
            if let rem = d.holdRemaining {
                check(rem > 0 && rem <= 10.0, "linear hold countdown must stay bounded within 0..10s")
            }
        }
        check(holdTime != nil && sawCooldownGlide && near(d.target, 2500),
              "sustained cooldown must complete hold and glide smoothly down to curve floor")

        // High-heat bypass near emergency/ceiling escalates immediately without smoothing delay.
        var hotState = LinearState()
        d = ControlMath.linearDecision(steps: curve, temp: 52, dt: 2, now: 400,
                                       state: hotState, tau: 10, hysteresisRpm: 300,
                                       downshiftHoldSeconds: 30, emergencyC: 95)
        hotState = d.state
        d = ControlMath.linearDecision(steps: curve, temp: 90, dt: 2, now: 402,
                                       state: hotState, tau: 10, hysteresisRpm: 300,
                                       downshiftHoldSeconds: 30, emergencyC: 95)
        check(d.highHeatBypass && near(d.target, 6800),
              "high-heat rise near emergency must bypass linear damping immediately")

        // Zero smoothing, zero hysteresis, zero hold must track raw immediately.
        var rawState = LinearState()
        d = ControlMath.linearDecision(steps: curve, temp: 65, dt: 2, now: 500,
                                       state: rawState, tau: 0, hysteresisRpm: 0,
                                       downshiftHoldSeconds: 0, emergencyC: 95)
        rawState = d.state
        d = ControlMath.linearDecision(steps: curve, temp: 66, dt: 2, now: 502,
                                       state: rawState, tau: 0, hysteresisRpm: 0,
                                       downshiftHoldSeconds: 0, emergencyC: 95)
        check(near(d.target, ControlMath.linearTarget(steps: curve, temp: 66)),
              "zero smoothing/hysteresis must pass raw linear target through immediately")

        // Upward slew limiter checks.
        check(near(ControlMath.upwardSlewLimit(requested: 5000, previous: -1, upshiftRpmPerSecond: 1500, dt: 2), 5000),
              "first manual target bypasses upward slew limiter")
        check(near(ControlMath.upwardSlewLimit(requested: 6000, previous: 2500, upshiftRpmPerSecond: 1500, dt: 1), 4000),
              "normal upward jump is bounded by upshift rate * dt")
        check(near(ControlMath.upwardSlewLimit(requested: 3000, previous: 4000, upshiftRpmPerSecond: 1500, dt: 1), 3000),
              "downshift passes through upward slew limiter unchanged")

        // Sensor sanity bounds.
        check(!SMCDevice.isValidTemperature(0.1) && !SMCDevice.isValidTemperature(4.9),
              "near-zero bogus sensor values must be rejected")
        check(SMCDevice.isValidTemperature(5.0) && SMCDevice.isValidTemperature(65.0) && SMCDevice.isValidTemperature(120.0),
              "realistic die sensor range 5..120C must be accepted")
        check(!SMCDevice.isValidTemperature(120.1) && !SMCDevice.isValidTemperature(128.0)
              && !SMCDevice.isValidTemperature(.nan) && !SMCDevice.isValidTemperature(.infinity),
              "out-of-range and non-finite sensor spikes must be rejected")
    }

    static func checkEngineSafetyAndWearProtection() throws {
        // 1. Multi-fan asymmetric bounds + independent slew + no cross-fan floor bleed.
        do {
            let hardware = TestFanHardware()
            hardware.cpuSamples = [96]
            var raw = Config.defaults()
            raw.activeProfile = "performance"
            raw.schedule = []
            let shared = SharedState()
            let engine = try Engine(smc: hardware, config: RuntimeConfig.from(raw), configPath: "test", shared: shared)
            let baseDate = Date(timeIntervalSince1970: 2_000_000)
            func tick(_ sec: Double, _ cmd: DaemonCommand? = nil) throws -> StatusSnapshot {
                if let cmd { shared.enqueue(cmd) }
                try engine.tick(now: baseDate.addingTimeInterval(sec), overrideTime: 2000 + sec)
                return shared.currentSnapshot()
            }

            // Emergency on quiet sets each fan to its independent hardware maximum.
            var status = try tick(0, .setProfile("quiet"))
            check(status.mode == "emergency" && status.fans.map(\.target) == [6500, 5900],
                  "emergency drives each fan to its own max")

            // Early wakeup (dt = 0.25s) while exiting emergency onto quiet uses real dt = 0.25s
            // with quiet's tuned 450 RPM/s downshift rate (drop = 112.5 RPM per fan).
            hardware.cpuSamples = [65]
            status = try tick(0.25)
            check(status.mode == "profile" && status.fans.map(\.target) == [6387.5, 5787.5],
                  "real 0.25s dt caps post-emergency downshift per fan independently to 112.5 RPM (got \(status.fans.map(\.target)))")

            // Low fixed target then slight increase: Fan 1's 2500 floor must never pull Fan 0 up.
            status = try tick(4, .setOverride(.fixed(2200), duration: nil, label: nil))
            check(status.fans.map(\.target) == [2200, 2500],
                  "each fan clamps independently without losing Fan 0 below Fan 1 floor")
            status = try tick(6, .setOverride(.fixed(2400), duration: nil, label: nil))
            check(status.fans.map(\.target) == [2400, 2500],
                  "raising fixed target to 2400 must drive Fan 0 to 2400, not skip")
        }

        // 2. End-to-end linear oscillation, SMC write deduplication, 30s lease, and external reset recovery.
        do {
            let hardware = TestFanHardware()
            hardware.cpuSamples = [65]
            var raw = Config.defaults()
            raw.activeProfile = "performance"
            raw.schedule = []
            let shared = SharedState()
            let engine = try Engine(smc: hardware, config: RuntimeConfig.from(raw), configPath: "test", shared: shared)
            let baseDate = Date(timeIntervalSince1970: 3_000_000)
            func tick(_ sec: Double, _ cmd: DaemonCommand? = nil) throws -> StatusSnapshot {
                if let cmd { shared.enqueue(cmd) }
                try engine.tick(now: baseDate.addingTimeInterval(sec), overrideTime: 3000 + sec)
                return shared.currentSnapshot()
            }

            _ = try tick(0)
            let writesAfterInitial = hardware.targetWrites
            check(writesAfterInitial == 2 && hardware.modeWrites == 2, "initial manual transition writes mode+target once per fan")

            // Steady temperature for 10 ticks (20s < 30s lease) must issue zero extra SMC writes.
            for sec in stride(from: 2.0, through: 20.0, by: 2.0) {
                _ = try tick(sec)
            }
            check(hardware.targetWrites == writesAfterInitial && hardware.modeWrites == 2,
                  "steady target within 30s lease must deduplicate redundant SMC writes")

            // External mode reset (simulating sleep/wake or external tool) must immediately re-assert manual mode.
            hardware.modes[0] = 0
            _ = try tick(22)
            check(hardware.modes[0] == 1 && hardware.modeWrites == 3 && hardware.targetWrites == writesAfterInitial + 1,
                  "external mode reset must re-assert manual mode and target immediately")

            // Crossing the 30s lease triggers one periodic safety refresh.
            let preLeaseTargets = hardware.targetWrites
            let preLeaseModes = hardware.modeWrites
            _ = try tick(54) // +32s from write at 22s (> 30s lease, also triggers sleep gap recovery)
            check(hardware.targetWrites > preLeaseTargets && hardware.modeWrites > preLeaseModes,
                  "30s safety lease / gap must refresh SMC writes")

            // 20 ticks of 65C <-> 67.5C sawtooth must stay quiet with minimal writes and zero reversals.
            let sawStartTargets = hardware.targetWrites
            var observedTargets: [Double] = []
            for i in 0..<20 {
                hardware.cpuSamples = (i % 2 == 0) ? [65.0] : [67.5]
                let snap = try tick(56 + Double(i * 2))
                if let rpm = snap.targetRPM { observedTargets.append(rpm) }
            }
            let sawWrites = hardware.targetWrites - sawStartTargets
            check(sawWrites <= 4, "20 sawtooth ticks must emit minimal target writes (got \(sawWrites), targets=\(observedTargets))")
        }

        // 3. Emergency transient sensor dropout holds maxRPM until 3rd failure, then fails safe to auto.
        do {
            let hardware = TestFanHardware()
            hardware.cpuSamples = [96]
            var raw = Config.defaults()
            raw.activeProfile = "balanced"
            raw.schedule = []
            let shared = SharedState()
            let engine = try Engine(smc: hardware, config: RuntimeConfig.from(raw), configPath: "test", shared: shared)
            let baseDate = Date(timeIntervalSince1970: 4_000_000)

            try engine.tick(now: baseDate, overrideTime: 4000)
            check(shared.currentSnapshot().mode == "emergency" && shared.currentSnapshot().fans.map(\.target) == [6500, 5900],
                  "emergency enters max speed")

            hardware.cpuSamples = []
            try engine.tick(now: baseDate.addingTimeInterval(2), overrideTime: 4002)
            check(shared.currentSnapshot().mode == "emergency" && hardware.modes[0] == 1 && hardware.modes[1] == 1,
                  "1st transient sensor failure during emergency must keep fans at max RPM")
            try engine.tick(now: baseDate.addingTimeInterval(4), overrideTime: 4004)
            check(shared.currentSnapshot().mode == "emergency" && hardware.modes[0] == 1 && hardware.modes[1] == 1,
                  "2nd transient sensor failure during emergency must keep fans at max RPM")

            var threwSensorFailure = false
            do {
                try engine.tick(now: baseDate.addingTimeInterval(6), overrideTime: 4006)
            } catch EngineError.sensorFailure {
                threwSensorFailure = true
            }
            check(threwSensorFailure && hardware.modes[0] == 0 && hardware.modes[1] == 0,
                  "3rd consecutive sensor failure during emergency must fail safe to system auto")
        }

        // 4. SharedState instant wakeup, sleep/wake lifecycle, retry restore, and runtime fan health alerts.
        do {
            let shared = SharedState()
            let done = DispatchSemaphore(value: 0)
            let start = DispatchTime.now().uptimeNanoseconds
            DispatchQueue.global().async {
                let woke = shared.waitForWork(timeout: 2.0)
                if woke { done.signal() }
            }
            Thread.sleep(forTimeInterval: 0.02)
            shared.enqueue(.resume)
            let result = done.wait(timeout: .now() + 0.3)
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0
            check(result == .success && elapsedMs < 250,
                  "SharedState.waitForWork must wake promptly on command enqueue (got \(elapsedMs)ms)")
            _ = shared.drain()

            let hardware = TestFanHardware()
            hardware.cpuSamples = [72]
            var raw = Config.defaults()
            raw.activeProfile = "performance"
            raw.schedule = []
            let engineShared = SharedState()
            let engine = try Engine(smc: hardware, config: RuntimeConfig.from(raw), configPath: "test", shared: engineShared)
            let baseDate = Date(timeIntervalSince1970: 5_000_000)

            try engine.tick(now: baseDate, overrideTime: 5000)
            check(hardware.modes[0] == 1 && hardware.modes[1] == 1, "active before sleep")

            // Retry-once recovery when restoreAllFansAuto hits a transient SMC write failure.
            hardware.failRestoreAttempts = 1
            let sleepDone = DispatchSemaphore(value: 0)
            engineShared.enqueue(.systemWillSleep { sleepDone.signal() })
            try engine.tick(now: baseDate.addingTimeInterval(2), overrideTime: 5002)
            check(sleepDone.wait(timeout: .now() + 0.5) == .success && hardware.modes[0] == 0 && hardware.modes[1] == 0,
                  "systemWillSleep must release all fans to system auto even after a transient write failure")

            // Ticks while sleeping must not re-assert manual fan control.
            let autoCountBefore = hardware.targetWrites
            try engine.tick(now: baseDate.addingTimeInterval(4), overrideTime: 5004)
            check(hardware.modes[0] == 0 && hardware.targetWrites == autoCountBefore,
                  "engine must stay paused in system auto while systemSleeping is active")

            // Wake resumes control cleanly.
            engineShared.enqueue(.systemDidWake)
            try engine.tick(now: baseDate.addingTimeInterval(6), overrideTime: 5006)
            check(hardware.modes[0] == 1 && hardware.targetWrites > autoCountBefore,
                  "systemDidWake must cleanly resume fan control")

            // Simulate sustained actual-vs-target RPM mismatch (>=20s after 4s settle) and external target tamper.
            hardware.targets["F0Ac"] = 1800
            for offset in stride(from: 10.0, through: 36.0, by: 2.0) {
                try engine.tick(now: baseDate.addingTimeInterval(offset), overrideTime: 5000 + offset)
            }
            check(engine.healthWarnings >= 1, "sustained >1500 RPM mismatch for >=20s must raise health warning")
            let beforeTamperWrites = hardware.targetWrites
            hardware.targets["F1Tg"] = 1200 // external process overwrote Fan 1 target
            try engine.tick(now: baseDate.addingTimeInterval(38), overrideTime: 5038)
            try engine.tick(now: baseDate.addingTimeInterval(40), overrideTime: 5040)
            try engine.tick(now: baseDate.addingTimeInterval(42), overrideTime: 5042)
            check(hardware.targetWrites > beforeTamperWrites && hardware.targets["F1Tg"] == 4900,
                  "external target tamper must trigger warning and immediate re-assertion")
        }

        // 5. Power-gated GPU thermal diode dropouts are filtered cleanly without affecting valid or cold-room temps.
        do {
            let gated = SMCDevice.filterPowerGatedGPU(
                samples: [("Tg0f", 7.2), ("Tg0j", 8.5)], cpu: 36.0, mode: "max")
            check(gated.value == nil && gated.samples.isEmpty,
                  "power-gated GPU readings (<15C while CPU is warm) must be filtered out")

            let mixed = SMCDevice.filterPowerGatedGPU(
                samples: [("Tg0f", 7.2), ("Tg0j", 41.5)], cpu: 36.0, mode: "avg")
            check(near(mixed.value ?? 0, 41.5) && mixed.samples.count == 1,
                  "mixed GPU samples must discard power-gated diodes before averaging")

            let coldRoom = SMCDevice.filterPowerGatedGPU(
                samples: [("Tg0f", 14.0)], cpu: 18.0, mode: "max")
            check(near(coldRoom.value ?? 0, 14.0),
                  "genuine cold-room GPU readings must be preserved when CPU is also cold")
        }
    }

    static func checkCPUSensorDiscoveryAndFiltering() throws {
        // 1. M1-like hardware (Tp/Te/Tg only, no TPD/TRD): default ["Tp", "Te"] resolves directly.
        let m1Hardware = SensorDiscoveryHardware(sensorReadings: [
            "Tp01": 52.0, "Tp09": 58.0, "Te00": 48.0, "Tg05": 50.0,
        ])
        let directM1 = m1Hardware.resolveCPUSensors(prefixes: defaultCPUSensorPrefixes)
        check(directM1.keys == ["Te00", "Tp01", "Tp09"]
              && directM1.matchedPrefixes == ["Tp", "Te"]
              && directM1.fallbackPrefixes == nil,
              "M1 hardware must match default Tp/Te prefixes without fallback")

        // 2. Legacy ["TPD", "TRD"] on M1-like hardware falls back to ["Tp", "Te"] and ticks cleanly.
        let legacyFallback = m1Hardware.resolveCPUSensors(prefixes: legacyCPUSensorPrefixes)
        check(legacyFallback.keys == ["Te00", "Tp01", "Tp09"]
              && legacyFallback.matchedPrefixes == ["Tp", "Te"]
              && legacyFallback.fallbackPrefixes == ["Tp", "Te"],
              "legacy TPD/TRD config on M1 must fall back to Tp/Te")
        var legacyRaw = Config.defaults()
        legacyRaw.sensors = ["TPD", "TRD"]
        legacyRaw.schedule = []
        let m1Shared = SharedState()
        let m1Engine = try Engine(smc: m1Hardware, config: RuntimeConfig.from(legacyRaw),
                                  configPath: "test", shared: m1Shared)
        check(m1Engine.cpuKeys == ["Te00", "Tp01", "Tp09"] && m1Engine.cpuFallbackPrefixes == ["Tp", "Te"],
              "Engine must adopt Tp/Te fallback keys on M1")
        try m1Engine.tick(now: Date(timeIntervalSince1970: 6_000_000), overrideTime: 6000)
        let m1Status = m1Shared.currentSnapshot()
        check(near(m1Status.tempCPU ?? 0, 58.0) && near(m1Status.tempGPU ?? 0, 50.0)
              && m1Status.cpuSensorCount == 3,
              "Engine tick on M1 fallback sensors must read CPU and GPU temperatures cleanly")

        // 3. Legacy ["TPD", "TRD"] on hardware that exposes TPD/TRD stays on TPD/TRD without fallback.
        let m5Hardware = SensorDiscoveryHardware(sensorReadings: [
            "TPD0": 42.0, "TRD0": 41.0, "Tp00": 45.0, "Tg08": 43.0,
        ])
        let legacyDirect = m5Hardware.resolveCPUSensors(prefixes: legacyCPUSensorPrefixes)
        check(legacyDirect.keys == ["TPD0", "TRD0"]
              && legacyDirect.matchedPrefixes == ["TPD", "TRD"]
              && legacyDirect.fallbackPrefixes == nil,
              "explicit legacy TPD/TRD must remain untouched when those sensors exist")

        // 4. Fallback chain order: Tp/Te -> Tc -> TPD/TRD -> TCM (including when Tp/Te exist but are unreadable).
        let tcFallbackHW = SensorDiscoveryHardware(sensorReadings: [
            "Tp00": 0.0, "Tc0a": 49.0, "TPD0": 40.0, "TCMb": 42.0,
        ])
        let tcResolution = tcFallbackHW.resolveCPUSensors(prefixes: defaultCPUSensorPrefixes)
        check(tcResolution.keys == ["Tc0a"] && tcResolution.fallbackPrefixes == ["Tc"],
              "unreadable Tp/Te must fall back to Tc first")

        let tpdFallbackHW = SensorDiscoveryHardware(sensorReadings: [
            "TPD0": 40.0, "TCMb": 42.0,
        ])
        let tpdResolution = tpdFallbackHW.resolveCPUSensors(prefixes: defaultCPUSensorPrefixes)
        check(tpdResolution.keys == ["TPD0"] && tpdResolution.fallbackPrefixes == ["TPD", "TRD"],
              "missing Tp/Te and Tc must fall back to TPD/TRD")

        let tcmFallbackHW = SensorDiscoveryHardware(sensorReadings: ["TCMb": 42.0])
        let tcmResolution = tcmFallbackHW.resolveCPUSensors(prefixes: defaultCPUSensorPrefixes)
        check(tcmResolution.keys == ["TCMb"] && tcmResolution.fallbackPrefixes == ["TCM"],
              "missing Tp/Te, Tc, and TPD/TRD must fall back to TCM")

        // 5. Explicit custom prefixes remain fail-closed without fallback.
        let customResolution = m1Hardware.resolveCPUSensors(prefixes: ["CUSTOM"])
        check(customResolution.keys.isEmpty && customResolution.fallbackPrefixes == nil,
              "explicit custom prefixes must not fall back")
        var customRaw = Config.defaults()
        customRaw.sensors = ["CUSTOM"]
        var threwNoSensors = false
        do {
            _ = try Engine(smc: m1Hardware, config: RuntimeConfig.from(customRaw),
                           configPath: "test", shared: SharedState())
        } catch EngineError.noSensors {
            threwNoSensors = true
        }
        check(threwNoSensors, "Engine must still throw EngineError.noSensors for unmatched custom prefixes")

        // 6. Power-gated CPU diode dropout filtering (parked cores at 5..14C while active cores >= 25C).
        let gatedCPU = SMCDevice.filterPowerGatedCPU(
            samples: [("Tp00", 62.0), ("Tp1k", 5.2), ("Tp1i", 14.0), ("Tp1j", 18.0)],
            mode: "avg"
        )
        check(near(gatedCPU.value ?? 0, 62.0) && gatedCPU.samples.count == 1,
              "parked CPU diodes (<15C or far-below <20C) must be filtered when active cores are warm")

        let coldRoomCPU = SMCDevice.filterPowerGatedCPU(
            samples: [("Tp00", 18.0), ("Tp01", 14.0)],
            mode: "max"
        )
        check(near(coldRoomCPU.value ?? 0, 18.0) && coldRoomCPU.samples.count == 2,
              "genuine cold-room CPU readings (<25C) must be preserved")

        let emptyCPU = SMCDevice.filterPowerGatedCPU(samples: [], mode: "max")
        check(emptyCPU.value == nil && emptyCPU.samples.isEmpty,
              "empty CPU samples must return nil without crashing")

        // End-to-end Engine.tick ignores parked Tp diodes when averaging CPU temperature.
        let m4ProHW = SensorDiscoveryHardware(sensorReadings: [
            "Tp00": 65.0, "Tp2Q": 5.2, "Tg04": 48.0,
        ])
        var avgRaw = Config.defaults()
        avgRaw.sensorMode = "avg"
        avgRaw.schedule = []
        let avgShared = SharedState()
        let avgEngine = try Engine(smc: m4ProHW, config: RuntimeConfig.from(avgRaw),
                                   configPath: "test", shared: avgShared)
        try avgEngine.tick(now: Date(timeIntervalSince1970: 7_000_000), overrideTime: 7000)
        check(near(avgShared.currentSnapshot().tempCPU ?? 0, 65.0),
              "Engine.tick must filter parked CPU diodes before computing avg CPU temperature")
    }

    static func checkGPUSensorDiscovery() throws {
        // 1. Base M1 (MacBookPro17,1): Tg1b/Tg4b permanently read 0.0; active GPU sensors are Th1a..z and Ts1a..z.
        // Th1H (heatsink) and Ts1P (SSD controller) must NOT be matched.
        let baseM1 = SensorDiscoveryHardware(sensorReadings: [
            "Tg1b": 0.0, "Tg4b": 0.0,
            "Th1H": 23.1, "Th1a": 35.4, "Th1b": 44.4, "Th1x": 35.6, "Th1z": 44.6,
            "Ts1P": 22.0, "Ts1a": 38.1, "Ts1b": 43.1, "Ts1x": 39.2, "Ts1z": 44.2,
            "Tp4z": 46.0,
        ])
        let expectedM1GPUKeys = ["Th1a", "Th1b", "Th1x", "Th1z", "Ts1a", "Ts1b", "Ts1x", "Ts1z"]
        let m1GPU = baseM1.resolveGPUSensors(prefixes: defaultGPUSensorPrefixes)
        check(m1GPU.keys == expectedM1GPUKeys
              && m1GPU.matchedPrefixes == expectedM1GPUKeys
              && m1GPU.fallbackPrefixes == expectedM1GPUKeys,
              "base M1 with stub 0C Tg keys must fall back to exact 8 Th1/Ts1 GPU keys (got \(m1GPU.keys))")
        check(!m1GPU.keys.contains("Th1H") && !m1GPU.keys.contains("Ts1P"),
              "GPU fallback must not include Th1H heatsink or Ts1P SSD controller keys")

        var m1Raw = Config.defaults()
        m1Raw.schedule = []
        let m1Shared = SharedState()
        let m1Engine = try Engine(smc: baseM1, config: RuntimeConfig.from(m1Raw),
                                  configPath: "test", shared: m1Shared)
        check(m1Engine.gpuKeys == expectedM1GPUKeys && m1Engine.gpuFallbackPrefixes == expectedM1GPUKeys,
              "Engine must adopt base M1 GPU fallback keys")
        try m1Engine.tick(now: Date(timeIntervalSince1970: 8_000_000), overrideTime: 8000)
        let snap = m1Shared.currentSnapshot()
        check(near(snap.tempGPU ?? 0, 44.6) && snap.gpuSensorCount == 8,
              "Engine.tick on base M1 must report GPU temp 44.6C across 8 sensors (got \(String(describing: snap.tempGPU)), count=\(snap.gpuSensorCount))")

        // 2. M1 Pro / M5 hardware with readable Tg* resolves directly without fallback.
        let m5HW = SensorDiscoveryHardware(sensorReadings: ["Tg08": 43.0, "Tp00": 45.0])
        let m5GPU = m5HW.resolveGPUSensors(prefixes: defaultGPUSensorPrefixes)
        check(m5GPU.keys == ["Tg08"] && m5GPU.matchedPrefixes == ["Tg"] && m5GPU.fallbackPrefixes == nil,
              "readable Tg* sensors must resolve directly without fallback")

        // 3. Power-gated Tg08 (0.0) on M2-M6 without Th1a..Ts1z preserves Tg08 with no fallback.
        let powerGatedHW = SensorDiscoveryHardware(sensorReadings: ["Tg08": 0.0, "Tp00": 45.0, "Ts1P": 30.0])
        let gatedGPU = powerGatedHW.resolveGPUSensors(prefixes: defaultGPUSensorPrefixes)
        check(gatedGPU.keys == ["Tg08"] && gatedGPU.matchedPrefixes == ["Tg"] && gatedGPU.fallbackPrefixes == nil,
              "transiently power-gated Tg* without M1 fallback keys must preserve Tg keys")

        // 4. Empty or custom gpu_sensors must not trigger fallback.
        let emptyGPU = baseM1.resolveGPUSensors(prefixes: [])
        check(emptyGPU.keys.isEmpty && emptyGPU.fallbackPrefixes == nil,
              "empty gpu_sensors must stay empty without fallback")
        let customGPU = baseM1.resolveGPUSensors(prefixes: ["CUSTOM"])
        check(customGPU.keys.isEmpty && customGPU.fallbackPrefixes == nil,
              "custom gpu_sensors must stay fail-closed without fallback")
    }
}
