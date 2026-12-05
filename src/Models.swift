import Foundation

// Shared Codable models used by the daemon, CLI and menu bar app.

struct StepPoint: Codable, Equatable {
    let temp: Double
    let rpm: Double
}

struct SensorReading: Codable {
    let key: String
    let value: Double
}

struct ScheduleSnapshot: Codable {
    let start: Int
    let end: Int
    let kind: String
    let profile: String?
    let label: String
    let rpm: Double?
}

struct FanSnapshot: Codable {
    let index: Int
    let actual: Double
    let target: Double
    let minRPM: Double
    let maxRPM: Double
    let mode: Int
}

struct StatusSnapshot: Codable {
    var running: Bool
    var timestamp: Double
    var uptime: Double
    var mode: String
    var modeLabel: String
    var profile: String
    var profileLabel: String
    var schedule: String
    var tempCPU: Double?
    var tempGPU: Double?
    var tempOverall: Double?
    var targetRPM: Double?
    var fans: [FanSnapshot]
    var cpuSensorCount: Int
    var gpuSensorCount: Int
    var configPath: String
    var poll: Double
    var autoOverride: Bool
    var cpuReadings: [SensorReading]?
    var gpuReadings: [SensorReading]?
    var profileOverride: Bool
    var activeProfile: String?
    var effectiveSteps: [StepPoint]? = nil
    var effectiveStrategy: String? = nil
    var stepIndex: Int? = nil
    var powerSystemW: Double? = nil
    var powerChipW: Double? = nil
    var thermalState: String? = nil
    var downshiftHoldRemaining: Double? = nil
    var autoLatched: Bool? = nil
    var overrideKind: String? = nil
    var overrideRPM: Double? = nil
    var overrideLabel: String? = nil
    var overrideRemainingSeconds: Double? = nil
    var effectiveAutoBelowC: Double? = nil
    var emergencyTempC: Double? = nil

    static func stopped() -> StatusSnapshot {
        StatusSnapshot(running: false, timestamp: Date().timeIntervalSince1970, uptime: 0,
                       mode: "auto", modeLabel: "系统自动", profile: "-", profileLabel: "-",
                       schedule: "-", tempCPU: nil, tempGPU: nil, tempOverall: nil,
                       targetRPM: nil, fans: [], cpuSensorCount: 0, gpuSensorCount: 0,
                       configPath: "", poll: 0, autoOverride: false,
                       cpuReadings: [], gpuReadings: [], profileOverride: false,
                       activeProfile: nil)
    }
}

struct ProfileSnapshot: Codable {
    let name: String
    let label: String
    let steps: [StepPoint]
    let autoBelowC: Double
    var strategy: String? = nil
}

struct ProfilesSnapshot: Codable {
    let active: String
    let profiles: [ProfileSnapshot]
    let schedule: [ScheduleSnapshot]?
    let autoBelowC: Double?
    let emergencyC: Double?
    let strategy: String?
    /// Menu-bar presentation preference; the menu-bar app polls this snapshot.
    var menubarIcon: String?
    /// icon | text | both | stack — which parts of the status item are drawn.
    var menubarDisplay: String?
    /// temperature | rpm | power — what the text half of the status item shows.
    var menubarText: String?
    var menubarAnimate: Bool? = nil
    let logPath: String?
}

/// Editable configuration surface exposed to the local console settings page.
/// Only values that are safe to change without re-running hardware discovery
/// are included; sensor prefixes and fan indices stay in the root-owned file.
struct ConfigSnapshot: Codable {
    /// Name-keyed to match the settings page save payload and the on-disk
    /// `profiles` object.
    let profiles: [String: ProfileSnapshot]
    let schedule: [ScheduleSnapshot]
    let strategy: String
    let activeProfile: String
    let autoBelowC: Double
    let emergencyC: Double
    let poll: Double
    let stepHysteresisC: Double
    let downshiftHoldSeconds: Double
    let autoHysteresisC: Double
    let downshiftRpmPerSecond: Double
    let linearSmoothingSeconds: Double
    let hysteresisRpm: Double
    let menubarIcon: String
    let menubarDisplay: String
    let menubarText: String
    let menubarAnimate: Bool
    let logPath: String
    let logRetentionDays: Int
    let logCleanup: Bool
    let builtinProfiles: [String]
    let fanIndices: [Int]?
    let cpuSensors: [String]
    let gpuSensors: [String]
    let configPath: String
}
