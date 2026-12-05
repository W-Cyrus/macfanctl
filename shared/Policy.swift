import Foundation

struct Profile: Codable, Equatable {
    var label: String?
    var steps: [StepPoint]
    var autoBelowC: Double?
    var control: ProfileControl? = nil
}

struct ProfileControl: Codable, Equatable {
    var strategy: String?
    var hysteresisRpm: Double?
    var stepHysteresisC: Double?
    var downshiftHoldSeconds: Double?
    var autoHysteresisC: Double?
    var downshiftRpmPerSecond: Double?
    var linearSmoothingSeconds: Double?
}

struct ScheduleEntry: Codable, Equatable {
    var start: String
    var end: String
    var mode: String?
    var rpm: Double?
    var profile: String?
    var curve: [StepPoint]?
}

struct EditableConfig: Codable, Equatable {
    var profiles: [String: Profile]?
    var activeProfile: String?
    var strategy: String?
    var hysteresisRpm: Double?
    var stepHysteresisC: Double?
    var downshiftHoldSeconds: Double?
    var autoHysteresisC: Double?
    var downshiftRpmPerSecond: Double?
    var linearSmoothingSeconds: Double?
    var autoBelowC: Double?
    var emergencyTempC: Double?
    var menubarIcon: String?
    var menubarDisplay: String?
    var menubarText: String?
    var menubarAnimate: Bool?
    var logPath: String?
    var logRetentionDays: Int?
    var logCleanup: Bool?
}

struct FanPolicy: Codable, Equatable {
    var profiles: [String: Profile]
    var activeProfile: String
    var strategy: String
    var schedule: [ScheduleEntry]
}

struct PolicyDocument: Codable {
    var revision: String
    var policy: FanPolicy
}

struct SettingsDocument: Codable {
    var revision: String
    var settings: EditableConfig
}

let builtinFanProfileOrder = ["quiet", "balanced", "performance", "sustained", "max"]

let builtinFanProfiles: [String: Profile] = [
    "quiet": Profile(label: "静音优先", steps: [
        StepPoint(temp: 64, rpm: 2200),
        StepPoint(temp: 75, rpm: 2700),
        StepPoint(temp: 84, rpm: 3700),
        StepPoint(temp: 91, rpm: 5200),
        StepPoint(temp: 95, rpm: 6800),
    ], autoBelowC: 64, control: ProfileControl(
        strategy: "linear",
        hysteresisRpm: 200,
        stepHysteresisC: 4.0,
        downshiftHoldSeconds: 40,
        autoHysteresisC: 3.0,
        downshiftRpmPerSecond: 450,
        linearSmoothingSeconds: 8.0
    )),
    "balanced": Profile(label: "日常均衡", steps: [
        StepPoint(temp: 58, rpm: 2300),
        StepPoint(temp: 68, rpm: 3000),
        StepPoint(temp: 78, rpm: 4200),
        StepPoint(temp: 86, rpm: 5600),
        StepPoint(temp: 92, rpm: 6800),
    ], autoBelowC: 58, control: ProfileControl(
        strategy: "step",
        hysteresisRpm: 160,
        stepHysteresisC: 3.5,
        downshiftHoldSeconds: 30,
        autoHysteresisC: 2.5,
        downshiftRpmPerSecond: 650,
        linearSmoothingSeconds: 5.0
    )),
    "performance": Profile(label: "性能释放", steps: [
        StepPoint(temp: 52, rpm: 2500),
        StepPoint(temp: 62, rpm: 3600),
        StepPoint(temp: 72, rpm: 4900),
        StepPoint(temp: 82, rpm: 6100),
        StepPoint(temp: 89, rpm: 6800),
    ], autoBelowC: 52, control: ProfileControl(
        strategy: "linear",
        hysteresisRpm: 150,
        stepHysteresisC: 3.0,
        downshiftHoldSeconds: 25,
        autoHysteresisC: 2.0,
        downshiftRpmPerSecond: 800,
        linearSmoothingSeconds: 4.0
    )),
    "sustained": Profile(label: "持续高载", steps: [
        StepPoint(temp: 55, rpm: 2800),
        StepPoint(temp: 65, rpm: 3900),
        StepPoint(temp: 75, rpm: 5100),
        StepPoint(temp: 84, rpm: 6200),
        StepPoint(temp: 90, rpm: 6800),
    ], autoBelowC: 55, control: ProfileControl(
        strategy: "step",
        hysteresisRpm: 180,
        stepHysteresisC: 4.0,
        downshiftHoldSeconds: 45,
        autoHysteresisC: 2.5,
        downshiftRpmPerSecond: 600,
        linearSmoothingSeconds: 6.0
    )),
    "max": Profile(label: "全速散热", steps: [
        StepPoint(temp: 0, rpm: 6800),
    ], autoBelowC: 0, control: ProfileControl(
        strategy: "step",
        hysteresisRpm: 150,
        stepHysteresisC: 2.0,
        downshiftHoldSeconds: 15,
        autoHysteresisC: 1.0,
        downshiftRpmPerSecond: 1000,
        linearSmoothingSeconds: 2.0
    )),
]

func isValidProfileName(_ name: String) -> Bool {
    guard name.count >= 2, name.count <= 32 else { return false }
    return name.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) != nil
}

/// Bidi overrides and zero-width characters can spoof a profile label in the
/// menu bar or console even though they are not ASCII control characters.
func containsUnsafeScalars(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
        let v = scalar.value
        // Cf covers ALM, RLO/LRO, word joiner, soft hyphen, etc.; the
        // default-ignorable check also catches rarely used format controls.
        if scalar.properties.generalCategory == .format ||
            scalar.properties.isDefaultIgnorableCodePoint ||
            v == 0x200B || v == 0x200C || v == 0x200D || v == 0x200E || v == 0x200F ||
            (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v) || v == 0xFEFF {
            return true
        }
    }
    return false
}

func parseClock(_ text: String) -> Int? {
    let parts = text.split(separator: ":")
    guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
          h >= 0, h <= 24, m >= 0, m < 60 else { return nil }
    if h == 24 && m != 0 { return nil }
    return h * 60 + m
}

func minutesOfDay(_ date: Date = Date()) -> Int {
    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
    return (c.hour ?? 0) * 60 + (c.minute ?? 0)
}

func timeInRange(_ now: Int, start: Int, end: Int) -> Bool {
    if start == end { return true }
    if end == 1440 { return now >= start }
    if start < end { return now >= start && now < end }
    return now >= start || now < end
}
