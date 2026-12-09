import Foundation

/// Deterministic checks for config validation. Like the control tests this
/// target never opens the SMC.

@main
struct ConfigTests {
    static var failures = 0

    static func check(_ condition: Bool, _ message: String,
                      file: StaticString = #file, line: UInt = #line) {
        if condition { return }
        failures += 1
        FileHandle.standardError.write(Data("FAIL \(file):\(line): \(message)\n".utf8))
    }

    static let displays = ["icon", "text", "both", "stack"]
    static let glyphs = ["fan", "fan-classic", "fan-ringed", "fan-tri", "temperature", "ring"]
    static let texts = ["temperature", "rpm", "power"]

    static func menubar(icon: String?, display: String?, text: String?) -> RuntimeConfig? {
        var raw = Config.defaults()
        raw.menubarIcon = icon
        raw.menubarDisplay = display
        raw.menubarText = text
        return try? RuntimeConfig.from(raw)
    }

    static func main() throws {
        // MARK: menu-bar settings vocabulary
        for glyph in glyphs {
            for display in displays {
                for text in texts {
                    let built = menubar(icon: glyph, display: display, text: text)
                    check(built != nil,
                          "menubar_icon=\(glyph) display=\(display) text=\(text) must validate")
                    check(built?.menubarIcon == glyph,
                          "glyph \(glyph) must survive validation")
                    check(built?.menubarDisplay == display,
                          "display \(display) must survive validation")
                    check(built?.menubarText == text,
                          "text \(text) must survive validation")
                }
            }
        }

        // MARK: the pre-0.4 "text" sentinel still folds into the display mode
        let legacy = menubar(icon: "text", display: nil, text: nil)
        check(legacy?.menubarDisplay == "text", "the `text` sentinel must select text-only")
        check(legacy?.menubarIcon == "fan", "`text` is not a glyph and must fold to fan")

        // ...including when a display mode is already stated explicitly, which
        // is the shape an upgraded config file has on disk.
        let upgraded = menubar(icon: "text", display: "both", text: "rpm")
        check(upgraded?.menubarIcon == "fan",
              "a stale `text` glyph must not fail validation once display is explicit")
        check(upgraded?.menubarDisplay == "both" && upgraded?.menubarText == "rpm",
              "an explicit display/text pair must be preserved")

        // MARK: invalid display falls back to icon
        check(menubar(icon: "propeller", display: nil, text: nil) == nil,
              "an unknown glyph must be rejected")
        check(menubar(icon: "fan", display: "inline", text: nil)?.menubarDisplay == "icon",
              "an unknown display mode must fall back to icon")
        check(menubar(icon: "fan", display: nil, text: nil)?.menubarDisplay == "icon",
              "a missing display mode must fall back to icon")
        check(menubar(icon: "fan", display: nil, text: "watts") == nil,
              "an unknown text source must be rejected")

        // MARK: case-insensitivity, matching the daemon's `.lowercased()`
        let shouted = menubar(icon: "GAUGE", display: "BOTH", text: "RPM")
        check(shouted?.menubarIcon == "ring" && shouted?.menubarDisplay == "both"
                && shouted?.menubarText == "rpm",
              "menu-bar values must be normalised to lower case and legacy gauge must map to ring")

        var legacyRaw = Config.defaults()
        legacyRaw.menubarIcon = "text"
        legacyRaw.menubarDisplay = nil
        let editedLegacy = try EditableConfig(logCleanup: false).applying(to: legacyRaw)
        check(editedLegacy.menubarIcon == "fan" && editedLegacy.menubarDisplay == "text",
              "saving an unrelated setting must preserve the legacy text-only display")

        var animation = Config.defaults()
        check(animation.menubarAnimate == false,
              "default configuration keeps menu-bar icon stationary")
        animation.menubarAnimate = nil
        check((try? RuntimeConfig.from(animation))?.menubarAnimate == false,
              "missing menubar_animate defaults to stationary menu-bar icon")
        let enabledAnimation = try EditableConfig(menubarAnimate: true).applying(to: animation)
        check((try? RuntimeConfig.from(enabledAnimation))?.menubarAnimate == true,
              "enabling menu-bar animation survives settings saves")
        let disabledAnimation = try EditableConfig(menubarAnimate: false).applying(to: enabledAnimation)
        check((try? RuntimeConfig.from(disabledAnimation))?.menubarAnimate == false,
              "disabling menu-bar animation survives settings saves")

        try checkPresets()

        var config = Config.defaults()
        var named = config.profiles!
        named["quiet"]?.control = ProfileControl(strategy: "linear", autoHysteresisC: 4, linearSmoothingSeconds: 8)
        named["balanced"]?.control = nil
        config.profiles = named
        let distinct = try? RuntimeConfig.from(config)
        check(distinct?.control(for: distinct?.profiles["quiet"]).strategy == "linear",
              "named strategy must override the global control mode")
        check(distinct?.control(for: distinct?.profiles["quiet"]).autoHysteresisC == 4,
              "named strategy must override the auto hand-back band")
        check(distinct?.control(for: distinct?.profiles["balanced"]).strategy == "step",
              "legacy strategy must inherit the global control mode")
        check(distinct?.control(for: nil).linearSmoothingSeconds == 4,
              "inline schedules must retain global defaults")

        named["quiet"]?.control = nil
        let omitted = try? EditableConfig(profiles: named).applying(to: config)
        check(omitted?.profiles?["quiet"]?.control?.strategy == "linear",
              "legacy write must preserve existing controls")
        named["quiet"]?.control = ProfileControl()
        let cleared = try? EditableConfig(profiles: named).applying(to: config)
        check(cleared?.profiles?["quiet"]?.control == ProfileControl(),
              "an explicit empty override must clear existing controls")
        named["quiet"]?.control = ProfileControl(autoHysteresisC: 6)
        config.profiles = named
        check((try? RuntimeConfig.from(config)) == nil, "per-profile controls obey global validation ranges")

        // MARK: thermal curve monotonicity & threshold safety checks
        var invertedProfile = Config.defaults()
        invertedProfile.profiles?["quiet"]?.steps = [
            StepPoint(temp: 60, rpm: 4500),
            StepPoint(temp: 80, rpm: 2500),
        ]
        check((try? RuntimeConfig.from(invertedProfile)) == nil,
              "non-monotonic inverted profile curve must be rejected")

        var plateauProfile = Config.defaults()
        plateauProfile.profiles?["quiet"]?.steps = [
            StepPoint(temp: 62, rpm: 3200),
            StepPoint(temp: 75, rpm: 3200),
            StepPoint(temp: 90, rpm: 6400),
        ]
        check((try? RuntimeConfig.from(plateauProfile)) != nil,
              "flat non-decreasing plateau steps must be accepted")

        var invertedSchedule = Config.defaults()
        invertedSchedule.schedule = [
            ScheduleEntry(start: "00:00", end: "24:00", mode: "curve",
                          curve: [StepPoint(temp: 55, rpm: 4000), StepPoint(temp: 85, rpm: 2200)])
        ]
        check((try? RuntimeConfig.from(invertedSchedule)) == nil,
              "non-monotonic inline schedule curve must be rejected")

        var unsafeProfileAuto = Config.defaults()
        unsafeProfileAuto.emergencyTempC = 85
        unsafeProfileAuto.autoBelowC = 55
        unsafeProfileAuto.profiles?["quiet"]?.autoBelowC = 85
        check((try? RuntimeConfig.from(unsafeProfileAuto)) == nil,
              "profile auto_below_c >= emergency_temp_c must be rejected")

        var overlappingBand = Config.defaults()
        overlappingBand.emergencyTempC = 80
        overlappingBand.autoBelowC = 78
        overlappingBand.autoHysteresisC = 3
        check((try? RuntimeConfig.from(overlappingBand)) == nil,
              "global auto_below_c + auto_hysteresis_c exceeding emergency_temp_c must be rejected")

        var profileOverlappingBand = Config.defaults()
        profileOverlappingBand.emergencyTempC = 80
        profileOverlappingBand.autoBelowC = 55
        profileOverlappingBand.profiles?["quiet"]?.autoBelowC = 77
        profileOverlappingBand.profiles?["quiet"]?.control = ProfileControl(strategy: "linear", autoHysteresisC: 4)
        check((try? RuntimeConfig.from(profileOverlappingBand)) == nil,
              "per-profile auto_below_c + auto_hysteresis_c exceeding emergency_temp_c must be rejected")

        var duplicateFans = Config.defaults()
        duplicateFans.fanIndices = [0, 0]
        check((try? RuntimeConfig.from(duplicateFans)) == nil,
              "duplicate fan_indices must be rejected")

        check(Config.defaults().sensors == ["Tp", "Te"],
              "default sensors must target Apple Silicon Tp/Te cores")
        var omittedSensors = Config.defaults()
        omittedSensors.sensors = nil
        check((try? RuntimeConfig.from(omittedSensors))?.cpuPrefixes == ["Tp", "Te"],
              "omitted sensors must default to Tp/Te")
        var legacySensors = Config.defaults()
        legacySensors.sensors = ["TPD", "TRD"]
        check((try? RuntimeConfig.from(legacySensors))?.cpuPrefixes == ["TPD", "TRD"],
              "legacy TPD/TRD sensor configuration must still validate")

        if failures == 0 {
            print("config tests passed")
        } else {
            FileHandle.standardError.write(Data("\(failures) config check(s) failed\n".utf8))
            exit(1)
        }
    }

    static func checkPresets() throws {
        let expected: [(id: String, label: String, control: ProfileControl, autoBelow: Double, steps: [[Double]])] = [
            ("quiet", "静音优先",
             ProfileControl(strategy: "linear", hysteresisRpm: 200, stepHysteresisC: 4.0,
                            downshiftHoldSeconds: 40, autoHysteresisC: 3.0,
                            downshiftRpmPerSecond: 450, linearSmoothingSeconds: 8.0),
             64, [[64, 2200], [75, 2700], [84, 3700], [91, 5200], [95, 6800]]),
            ("balanced", "日常均衡",
             ProfileControl(strategy: "step", hysteresisRpm: 160, stepHysteresisC: 3.5,
                            downshiftHoldSeconds: 30, autoHysteresisC: 2.5,
                            downshiftRpmPerSecond: 650, linearSmoothingSeconds: 5.0),
             58, [[58, 2300], [68, 3000], [78, 4200], [86, 5600], [92, 6800]]),
            ("performance", "性能释放",
             ProfileControl(strategy: "linear", hysteresisRpm: 150, stepHysteresisC: 3.0,
                            downshiftHoldSeconds: 25, autoHysteresisC: 2.0,
                            downshiftRpmPerSecond: 800, linearSmoothingSeconds: 4.0),
             52, [[52, 2500], [62, 3600], [72, 4900], [82, 6100], [89, 6800]]),
            ("sustained", "持续高载",
             ProfileControl(strategy: "step", hysteresisRpm: 180, stepHysteresisC: 4.0,
                            downshiftHoldSeconds: 45, autoHysteresisC: 2.5,
                            downshiftRpmPerSecond: 600, linearSmoothingSeconds: 6.0),
             55, [[55, 2800], [65, 3900], [75, 5100], [84, 6200], [90, 6800]]),
            ("max", "全速散热",
             ProfileControl(strategy: "step", hysteresisRpm: 150, stepHysteresisC: 2.0,
                            downshiftHoldSeconds: 15, autoHysteresisC: 1.0,
                            downshiftRpmPerSecond: 1000, linearSmoothingSeconds: 2.0),
             0, [[0, 6800]])
        ]
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let exampleData = try Data(contentsOf: URL(fileURLWithPath: "config.example.json"))
        let example = try decoder.decode(Config.self, from: exampleData)
        check(example.sensors == ["Tp", "Te"], "config.example.json must default sensors to Tp/Te")
        check(builtinFanProfileOrder == expected.map(\.id), "the default profile list has five presets in design order")
        for raw in [Config.defaults(), example] {
            let config = try RuntimeConfig.from(raw)
            check(Set(config.profiles.keys) == Set(expected.map(\.id)), "defaults and example include the same five profiles")
            for preset in expected {
                let profile = config.profiles[preset.id]
                check(profile?.label == preset.label && profile?.autoBelowC == preset.autoBelow
                      && profile?.control == preset.control,
                      "preset \(preset.id) must match its label, threshold, and tuned control parameters")
                check(profile?.steps.map { [$0.temp, $0.rpm] } == preset.steps,
                      "preset \(preset.id) must match its control points")
            }
        }

        for (id, expectedRPM) in [("light-load", 2317.0), ("sustained", 2800.0)] {
            var legacy = Config.defaults()
            legacy.profiles?[id] = Profile(label: "旧版自定义", steps: [StepPoint(temp: 62, rpm: 2700)], autoBelowC: 62)
            legacy.activeProfile = id
            legacy.schedule = [ScheduleEntry(start: "00:00", end: "24:00", mode: "profile", profile: id)]
            let restored = try RuntimeConfig.from(legacy)
            check(restored.activeProfile == id && restored.profiles[id]?.steps.first?.rpm == 2700
                  && restored.schedule.first?.profile == id,
                  "existing \(id) profile edits and schedule references must still load")

            legacy.profiles = nil
            let implicit = try RuntimeConfig.from(legacy)
            check(implicit.activeProfile == id && implicit.profiles[id]?.steps.first?.rpm == expectedRPM
                  && implicit.schedule.first?.profile == id,
                  "implicit \(id) references must still resolve to their historical preset")

            legacy.activeProfile = nil
            legacy.schedule?[0].mode = id
            legacy.schedule?[0].profile = nil
            let scheduleOnly = try RuntimeConfig.from(legacy)
            check(scheduleOnly.profiles[id]?.steps.first?.rpm == expectedRPM && scheduleOnly.schedule.first?.profile == id,
                  "legacy schedule mode \(id) must still load")
        }
    }
}
