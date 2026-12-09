import Foundation
import Darwin

let defaultCPUSensorPrefixes = ["Tp", "Te"]
let defaultGPUSensorPrefixes = ["Tg"]
let legacyCPUSensorPrefixes = ["TPD", "TRD"]
let fallbackCPUSensorPrefixGroups: [[String]] = [
    ["Tp", "Te"],
    ["Tc"],
    ["TPD", "TRD"],
    ["TCM"],
]
let fallbackGPUSensorPrefixGroups: [[String]] = [
    ["Tg"],
    ["Th1a", "Th1b", "Th1x", "Th1z", "Ts1a", "Ts1b", "Ts1x", "Ts1z"],
]

// MARK: - Raw configuration (decoded from JSON, snake_case)

struct Config: Codable {
    var pollSeconds: Double?
    var sensors: [String]?
    var gpuSensors: [String]?
    var sensorMode: String?
    var hysteresisRpm: Double?
    var stepHysteresisC: Double?
    var downshiftHoldSeconds: Double?
    var autoHysteresisC: Double?
    var downshiftRpmPerSecond: Double?
    var linearSmoothingSeconds: Double?
    var emergencyTempC: Double?
    var autoBelowC: Double?
    var minRpmFloor: Double?
    var fanIndices: [Int]?
    var strategy: String?
    var activeProfile: String?
    var profiles: [String: Profile]?
    var curve: [StepPoint]?
    var schedule: [ScheduleEntry]?
    var menubarIcon: String?
    var menubarDisplay: String?
    var menubarText: String?
    var menubarAnimate: Bool?
    var logPath: String?
    var logRetentionDays: Int?
    var logCleanup: Bool?

    static let defaultProfiles = builtinFanProfiles

    static func defaults() -> Config {
        Config(pollSeconds: 2, sensors: defaultCPUSensorPrefixes, gpuSensors: defaultGPUSensorPrefixes,
               sensorMode: "max", hysteresisRpm: 150, stepHysteresisC: 3.0,
               downshiftHoldSeconds: 30, autoHysteresisC: 2.0,
               downshiftRpmPerSecond: 800, linearSmoothingSeconds: 4.0,
               emergencyTempC: 95, autoBelowC: 58, minRpmFloor: 0,
               fanIndices: [0, 1], strategy: "step", activeProfile: "balanced",
               profiles: defaultProfiles, curve: nil,
               schedule: [
                   ScheduleEntry(start: "00:00", end: "08:00", mode: "auto", rpm: nil, profile: nil, curve: nil),
                   ScheduleEntry(start: "08:00", end: "24:00", mode: "profile", rpm: nil, profile: "balanced", curve: nil),
               ],
               menubarIcon: "fan", menubarDisplay: "icon", menubarText: "temperature", menubarAnimate: false,
               logPath: defaultLogPath, logRetentionDays: 14, logCleanup: true)
    }

    static func defaultJSON() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let data = try! encoder.encode(Config.defaults())
        return String(data: data, encoding: .utf8)!
    }
}

// MARK: - Runtime configuration (validated, non-optional)

struct ConfigError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { self.description = message }
}

struct EffectiveControl: Equatable {
    let strategy: String
    let hysteresisRpm: Double
    let stepHysteresisC: Double
    let downshiftHoldSeconds: Double
    let autoHysteresisC: Double
    let downshiftRpmPerSecond: Double
    let linearSmoothingSeconds: Double
}

struct RuntimeProfile {
    let name: String
    let label: String
    let steps: [StepPoint]
    let autoBelowC: Double
    var control: ProfileControl? = nil
}

struct RuntimeScheduleEntry {
    let start: Int
    let end: Int
    let kind: String            // auto | fixed | profile | steps
    let rpm: Double?
    let profile: String?
    let steps: [StepPoint]?
}

struct RuntimeConfig {
    let poll: Double
    let cpuPrefixes: [String]
    let gpuPrefixes: [String]
    let sensorMode: String
    let hysteresisRpm: Double
    let stepHysteresisC: Double
    let downshiftHoldSeconds: Double
    let autoHysteresisC: Double
    let downshiftRpmPerSecond: Double
    let linearSmoothingSeconds: Double
    let emergencyC: Double
    let autoBelowC: Double
    let minRpmFloor: Double
    let fanIndices: [Int]?
    let strategy: String
    let activeProfile: String
    let profiles: [String: RuntimeProfile]
    let schedule: [RuntimeScheduleEntry]
    let menubarIcon: String
    let menubarDisplay: String
    let menubarText: String
    let menubarAnimate: Bool
    let logPath: String
    let logRetentionDays: Int
    let logCleanup: Bool

    func profile(named name: String) -> RuntimeProfile? { profiles[name] }
    var activeRuntimeProfile: RuntimeProfile? { profiles[activeProfile] }

    func control(for profile: RuntimeProfile?) -> EffectiveControl {
        let overrides = profile?.control
        return EffectiveControl(strategy: overrides?.strategy ?? strategy,
                                hysteresisRpm: overrides?.hysteresisRpm ?? hysteresisRpm,
                                stepHysteresisC: overrides?.stepHysteresisC ?? stepHysteresisC,
                                downshiftHoldSeconds: overrides?.downshiftHoldSeconds ?? downshiftHoldSeconds,
                                autoHysteresisC: overrides?.autoHysteresisC ?? autoHysteresisC,
                                downshiftRpmPerSecond: overrides?.downshiftRpmPerSecond ?? downshiftRpmPerSecond,
                                linearSmoothingSeconds: overrides?.linearSmoothingSeconds ?? linearSmoothingSeconds)
    }

    private static func validateControl(_ control: ProfileControl?, context: String) throws {
        guard let control else { return }
        if let strategy = control.strategy, !["step", "linear"].contains(strategy) {
            throw ConfigError("\(context) control.strategy must be step or linear")
        }
        let limits: [(String, Double?, ClosedRange<Double>)] = [
            ("hysteresisRpm", control.hysteresisRpm, 0...2000),
            ("stepHysteresisC", control.stepHysteresisC, 0...10),
            ("downshiftHoldSeconds", control.downshiftHoldSeconds, 0...300),
            ("autoHysteresisC", control.autoHysteresisC, 0...5),
            ("downshiftRpmPerSecond", control.downshiftRpmPerSecond, 100...5000),
            ("linearSmoothingSeconds", control.linearSmoothingSeconds, 0...30)
        ]
        for (name, value, range) in limits {
            if let value, !range.contains(value) {
                throw ConfigError("\(context) control.\(name) must be in \(range)")
            }
        }
    }

    private static func validateSteps(_ steps: [StepPoint], context: String) throws -> [StepPoint] {
        guard !steps.isEmpty else { throw ConfigError("\(context) has no steps") }
        let sorted = steps.sorted { $0.temp < $1.temp }
        for (i, s) in sorted.enumerated() {
            guard s.temp.isFinite, s.temp >= -20, s.temp <= 120 else {
                throw ConfigError("\(context) step \(i) temp out of range")
            }
            guard s.rpm.isFinite, s.rpm >= 0, s.rpm <= 20000 else {
                throw ConfigError("\(context) step \(i) rpm out of range")
            }
            if i > 0, abs(sorted[i].temp - sorted[i - 1].temp) < 0.01 {
                throw ConfigError("\(context) has duplicate temp steps")
            }
            if i > 0, sorted[i].rpm < sorted[i - 1].rpm {
                throw ConfigError("\(context) steps must have non-decreasing rpm as temperature rises")
            }
        }
        return sorted
    }

    static func from(_ raw: Config) throws -> RuntimeConfig {
        let poll = raw.pollSeconds ?? 2
        guard poll.isFinite, poll >= 1, poll <= 60 else { throw ConfigError("poll_seconds must be 1..60") }

        let cpuPrefixes = (raw.sensors ?? defaultCPUSensorPrefixes).filter { !$0.isEmpty }
        guard !cpuPrefixes.isEmpty else { throw ConfigError("sensors must not be empty") }
        let gpuPrefixes = (raw.gpuSensors ?? defaultGPUSensorPrefixes).filter { !$0.isEmpty }

        let sensorMode = (raw.sensorMode ?? "max").lowercased()
        guard sensorMode == "max" || sensorMode == "avg" else {
            throw ConfigError("sensor_mode must be max or avg")
        }

        let strategy = (raw.strategy ?? "step").lowercased()
        guard strategy == "step" || strategy == "linear" else {
            throw ConfigError("strategy must be step or linear")
        }

        let emergency = raw.emergencyTempC ?? 95
        guard emergency.isFinite, emergency >= 60, emergency <= 110 else {
            throw ConfigError("emergency_temp_c must be 60..110")
        }
        let autoBelow = raw.autoBelowC ?? 58
        guard autoBelow.isFinite, autoBelow >= 0, autoBelow <= 100 else {
            throw ConfigError("auto_below_c must be 0..100")
        }
        guard emergency > autoBelow else {
            throw ConfigError("emergency_temp_c must be greater than auto_below_c")
        }
        let hysteresis = raw.hysteresisRpm ?? 150
        guard hysteresis.isFinite, hysteresis >= 0, hysteresis <= 2000 else {
            throw ConfigError("hysteresis_rpm must be 0..2000")
        }
        let stepHysteresis = raw.stepHysteresisC ?? 3.0
        guard stepHysteresis.isFinite, stepHysteresis >= 0, stepHysteresis <= 10 else {
            throw ConfigError("step_hysteresis_c must be 0..10")
        }
        let downshiftHold = raw.downshiftHoldSeconds ?? 30
        guard downshiftHold.isFinite, downshiftHold >= 0, downshiftHold <= 300 else {
            throw ConfigError("downshift_hold_seconds must be 0..300")
        }
        let autoHysteresis = raw.autoHysteresisC ?? 2.0
        guard autoHysteresis.isFinite, autoHysteresis >= 0, autoHysteresis <= 5 else {
            throw ConfigError("auto_hysteresis_c must be 0..5")
        }
        guard autoBelow + autoHysteresis <= emergency else {
            throw ConfigError("auto_below_c + auto_hysteresis_c must not exceed emergency_temp_c")
        }
        let downshiftRate = raw.downshiftRpmPerSecond ?? 800
        guard downshiftRate.isFinite, downshiftRate >= 100, downshiftRate <= 5000 else {
            throw ConfigError("downshift_rpm_per_second must be 100..5000")
        }
        let linearSmoothing = raw.linearSmoothingSeconds ?? 4.0
        guard linearSmoothing.isFinite, linearSmoothing >= 0, linearSmoothing <= 30 else {
            throw ConfigError("linear_smoothing_seconds must be 0..30")
        }
        let minFloor = raw.minRpmFloor ?? 0
        guard minFloor.isFinite, minFloor >= 0, minFloor <= 20000 else {
            throw ConfigError("min_rpm_floor must be 0..20000")
        }
        let fanIndices = raw.fanIndices
        if let idx = fanIndices {
            guard !idx.isEmpty, idx.allSatisfy({ $0 >= 0 && $0 <= 9 }) else {
                throw ConfigError("fan_indices must be non-empty and 0..9 (SMC keys are 4 chars)")
            }
            guard Set(idx).count == idx.count else {
                throw ConfigError("fan_indices must not contain duplicate fan indices")
            }
        }

        // Profiles: explicit profiles win; otherwise a legacy `curve` becomes "custom";
        // otherwise built-in profiles.
        var sourceProfiles: [String: Profile]
        if let explicit = raw.profiles, !explicit.isEmpty {
            sourceProfiles = explicit
        } else if let legacyCurve = raw.curve, !legacyCurve.isEmpty {
            sourceProfiles = ["custom": Profile(label: "自定义", steps: legacyCurve, autoBelowC: nil)]
        } else {
            sourceProfiles = Config.defaultProfiles
            let legacyProfiles: [String: Profile] = [
                "light-load": Profile(label: "轻负载", steps: [
                    StepPoint(temp: 62, rpm: 2317),
                    StepPoint(temp: 74, rpm: 2800),
                    StepPoint(temp: 83, rpm: 3900),
                    StepPoint(temp: 90, rpm: 5400),
                    StepPoint(temp: 94, rpm: 6800),
                ], autoBelowC: 62),
            ]
            for (id, profile) in legacyProfiles {
                let referenced = raw.activeProfile == id || (raw.schedule ?? []).contains { entry in
                    let mode = (entry.mode ?? "curve").lowercased()
                    return mode == id ||
                        ((mode == "profile" || mode == "curve") && entry.curve == nil && entry.profile == id)
                }
                if referenced { sourceProfiles[id] = profile }
            }
        }

        var profiles: [String: RuntimeProfile] = [:]
        for (name, p) in sourceProfiles {
            guard isValidProfileName(name) else {
                throw ConfigError("profile name \"\(name)\" must match ^[a-z][a-z0-9-]{1,31}$")
            }
            let label = (p.label ?? name).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, label.count <= 24 else {
                throw ConfigError("profile \(name) label must be 1..24 characters")
            }
            guard label.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }),
                  !containsUnsafeScalars(label) else {
                throw ConfigError("profile \(name) label must not contain control or bidi characters")
            }
            let steps = try validateSteps(p.steps, context: "profile \(name)")
            let profileAuto = p.autoBelowC ?? autoBelow
            guard profileAuto.isFinite, profileAuto >= 0, profileAuto <= 100 else {
                throw ConfigError("profile \(name) auto_below_c out of range")
            }
            try validateControl(p.control, context: "profile \(name)")
            let effectiveAutoHysteresis = p.control?.autoHysteresisC ?? autoHysteresis
            guard profileAuto < emergency else {
                throw ConfigError("profile \(name) auto_below_c must be below emergency_temp_c")
            }
            guard profileAuto + effectiveAutoHysteresis <= emergency else {
                throw ConfigError("profile \(name) auto_below_c + auto_hysteresis_c must not exceed emergency_temp_c")
            }
            profiles[name] = RuntimeProfile(name: name, label: label, steps: steps, autoBelowC: profileAuto, control: p.control)
        }

        let active = raw.activeProfile ?? (profiles["balanced"] != nil ? "balanced" : profiles.keys.sorted().first!)
        guard profiles[active] != nil else { throw ConfigError("active_profile \(active) not found") }

        var schedule: [RuntimeScheduleEntry] = []
        for (i, e) in (raw.schedule ?? []).enumerated() {
            guard let s = parseClock(e.start), let en = parseClock(e.end) else {
                throw ConfigError("schedule[\(i)] has invalid start/end")
            }
            let rawMode = e.mode ?? "curve"
            let mode = rawMode.lowercased()
            var kind = "profile"
            var profileName: String? = e.profile
            var steps: [StepPoint]? = e.curve
            let rpm = e.rpm

            if mode == "auto" {
                kind = "auto"
            } else if mode == "fixed" {
                kind = "fixed"
                guard let r = rpm, r.isFinite, r >= 0, r <= 20000 else {
                    throw ConfigError("schedule[\(i)] fixed mode needs rpm 0..20000")
                }
            } else if mode == "curve" || mode == "profile" {
                if profileName == nil { profileName = active }
            } else if profiles[rawMode] != nil {
                profileName = rawMode
            } else if profiles[mode] != nil {
                profileName = mode
            } else {
                throw ConfigError("schedule[\(i)] unknown mode \(rawMode)")
            }

            if kind == "profile" {
                if let st = steps {
                    steps = try validateSteps(st, context: "schedule[\(i)] curve")
                    kind = "steps"
                } else {
                    guard let pn = profileName, profiles[pn] != nil else {
                        throw ConfigError("schedule[\(i)] profile \(profileName ?? "?") not found")
                    }
                }
            }
            schedule.append(RuntimeScheduleEntry(start: s, end: en, kind: kind,
                                                 rpm: rpm, profile: profileName, steps: steps))
        }

        let icon = (raw.menubarIcon ?? "fan").lowercased()
        let glyph: String
        switch icon {
        case "fan", "fan-classic", "fan-ringed", "fan-tri", "temperature", "ring": glyph = icon
        case "gauge": glyph = "ring"
        case "text": glyph = "fan"
        default: throw ConfigError("menubar_icon must be fan, fan-classic, fan-ringed, fan-tri, temperature or ring")
        }
        let requestedDisplay = (raw.menubarDisplay ?? "").lowercased()
        let display: String
        if ["icon", "text", "both", "stack"].contains(requestedDisplay) {
            display = requestedDisplay
        } else {
            display = requestedDisplay.isEmpty && icon == "text" ? "text" : "icon"
        }
        let textSource = (raw.menubarText ?? "temperature").lowercased()
        guard ["temperature", "rpm", "power"].contains(textSource) else {
            throw ConfigError("menubar_text must be temperature, rpm or power")
        }
        let safeLogPath = try validateLogPath(raw.logPath ?? defaultLogPath)
        let retention = raw.logRetentionDays ?? 14
        guard retention >= 1, retention <= 365 else {
            throw ConfigError("log_retention_days must be 1..365")
        }

        return RuntimeConfig(poll: poll,
                             cpuPrefixes: cpuPrefixes,
                             gpuPrefixes: gpuPrefixes,
                             sensorMode: sensorMode,
                             hysteresisRpm: hysteresis,
                             stepHysteresisC: stepHysteresis,
                             downshiftHoldSeconds: downshiftHold,
                             autoHysteresisC: autoHysteresis,
                             downshiftRpmPerSecond: downshiftRate,
                             linearSmoothingSeconds: linearSmoothing,
                             emergencyC: emergency,
                             autoBelowC: autoBelow,
                             minRpmFloor: minFloor,
                             fanIndices: fanIndices,
                             strategy: strategy,
                             activeProfile: active,
                             profiles: profiles,
                             schedule: schedule,
                             menubarIcon: glyph,
                             menubarDisplay: display,
                             menubarText: textSource,
                             menubarAnimate: raw.menubarAnimate ?? false,
                             logPath: safeLogPath,
                             logRetentionDays: retention,
                             logCleanup: raw.logCleanup ?? true)
    }
}

// MARK: - Editable configuration (console settings page)

/// The console only edits a safe subset of the config. Everything else
/// (sensor prefixes, fan indices, min RPM floor) is preserved from the file.
/// Every directory from the whitelist root down to the log directory must be
/// root-owned and not writable by group/other. A writable subdirectory would
/// let an admin-group user replace it after validation (symlink rename) or
/// hardlink a system file into it before the root daemon opens the log.
private func requireRootOwnedDirectory(_ path: String) throws {
    var st = stat()
    guard lstat(path, &st) == 0 else {
        throw ConfigError("log_path directory is not accessible: \(path)")
    }
    guard (st.st_mode & S_IFMT) == S_IFDIR else {
        throw ConfigError("log_path component is not a directory: \(path)")
    }
    guard st.st_uid == 0, (st.st_mode & 0o022) == 0 else {
        throw ConfigError("log_path directory must be root-owned and not group/other writable: \(path)")
    }
}

/// Accept only absolute `.log` files under the two system log directories.
/// The daemon runs as root, so an unconstrained path would let a local process
/// use the console API to append data to arbitrary files. Resolving the parent
/// also rejects symlinked directories that escape the whitelist.
func validateLogPath(_ path: String) throws -> String {
    guard path.hasPrefix("/"), !path.contains("\0"), !path.contains("..") else {
        throw ConfigError("log_path must be an absolute path without ..")
    }
    guard path.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }),
          !containsUnsafeScalars(path) else {
        throw ConfigError("log_path must not contain control or bidi characters")
    }
    let url = URL(fileURLWithPath: path).standardizedFileURL
    let name = url.lastPathComponent
    // Never adopt an unrelated system log (e.g. /var/log/system.log): the
    // daemon would chmod, rotate and delete a file it does not own.
    guard name.hasPrefix("macfanctl"), name.hasSuffix(".log"), name.count > 11 else {
        throw ConfigError("log_path file name must be macfanctl*.log")
    }
    let parent = url.deletingLastPathComponent()
    // The *unresolved* parent must already be inside a root-owned log
    // directory. This rejects a user-controlled prefix such as
    // /tmp/evil/logs even when it currently resolves to /var/log; without this
    // check the symlink could be repointed to /etc after validation.
    let parentPath = parent.path
    let userRoots = ["/var/log", "/private/var/log", "/Library/Logs"]
    guard userRoots.contains(where: {
        parentPath == $0 || parentPath.hasPrefix($0 + "/")
    }) else {
        throw ConfigError("log_path must be under /var/log or /Library/Logs")
    }
    let parentResolved = parent.resolvingSymlinksInPath().path
    let allowedRoots = ["/var/log", "/private/var/log", "/Library/Logs"]
    guard let root = allowedRoots.first(where: {
        parentResolved == $0 || parentResolved.hasPrefix($0 + "/")
    }) else {
        throw ConfigError("log_path must be under /var/log or /Library/Logs")
    }
    // Check every component beneath the whitelist root. /Library/Logs has
    // writable descendants (e.g. DiagnosticReports is 0770), and those must
    // never be used for a root-written log.
    var prefix = root
    try requireRootOwnedDirectory(prefix)
    for component in parentResolved.dropFirst(root.count).split(separator: "/") {
        prefix += "/\(component)"
        try requireRootOwnedDirectory(prefix)
    }
    let finalPath = parentResolved + "/" + name
    var fileStat = stat()
    if lstat(finalPath, &fileStat) == 0 {
        let type = fileStat.st_mode & S_IFMT
        guard type != S_IFLNK else {
            throw ConfigError("log_path must not be a symlink")
        }
        guard type == S_IFREG else {
            throw ConfigError("log_path must be a regular file")
        }
        // Hardlinks to root-owned databases/sudoers must not be adopted.
        guard fileStat.st_uid == 0, fileStat.st_nlink == 1 else {
            throw ConfigError("log_path must be a root-owned file with no hardlinks")
        }
    }
    // Persist the resolved parent rather than the user-supplied path. Even if a
    // root-owned intermediate symlink is later repointed, the daemon keeps
    // writing to the directory that was validated here.
    return finalPath
}

extension EditableConfig {
    /// Merge the edit into the on-disk config. Validation happens after the
    /// merge so cross-field rules (emergency > auto, schedule references,
    /// active profile) are enforced exactly as the daemon will enforce them.
    func applying(to base: Config) throws -> Config {
        var out = base
        if let profiles = profiles {
            guard !profiles.isEmpty, profiles.count <= 20 else {
                throw ConfigError("profiles must contain 1..20 entries")
            }
            var normalized: [String: Profile] = [:]
            for (name, profile) in profiles {
                guard isValidProfileName(name) else {
                    throw ConfigError("profile name \"\(name)\" must match ^[a-z][a-z0-9-]{1,31}$")
                }
                guard !profile.steps.isEmpty, profile.steps.count <= 12 else {
                    throw ConfigError("profile \(name) must have 1..12 steps")
                }
                let steps = profile.steps.sorted { $0.temp < $1.temp }
                normalized[name] = Profile(label: profile.label, steps: steps,
                                           autoBelowC: profile.autoBelowC,
                                           control: profile.control ?? base.profiles?[name]?.control)
            }
            out.profiles = normalized
            // A legacy curve would otherwise be promoted back over the edit.
            out.curve = nil
        }
        if let active = activeProfile { out.activeProfile = active }
        if let strategy = strategy { out.strategy = strategy }
        if let hysteresisRpm { out.hysteresisRpm = hysteresisRpm }
        if let value = stepHysteresisC { out.stepHysteresisC = value }
        if let value = downshiftHoldSeconds { out.downshiftHoldSeconds = value }
        if let value = autoHysteresisC { out.autoHysteresisC = value }
        if let value = downshiftRpmPerSecond { out.downshiftRpmPerSecond = value }
        if let value = linearSmoothingSeconds { out.linearSmoothingSeconds = value }
        if let autoBelow = autoBelowC { out.autoBelowC = autoBelow }
        if let emergency = emergencyTempC { out.emergencyTempC = emergency }
        if let icon = menubarIcon { out.menubarIcon = icon }
        if let display = menubarDisplay { out.menubarDisplay = display }
        if let text = menubarText { out.menubarText = text }
        if let menubarAnimate { out.menubarAnimate = menubarAnimate }
        if out.menubarIcon?.lowercased() == "text" {
            out.menubarIcon = "fan"
            if out.menubarDisplay?.isEmpty ?? true { out.menubarDisplay = "text" }
        }
        if let logPath = logPath { out.logPath = logPath }
        if let days = logRetentionDays { out.logRetentionDays = days }
        if let cleanup = logCleanup { out.logCleanup = cleanup }
        return out
    }
}

/// Atomically replace the root-owned config. A partially written config would
/// make the daemon fail closed on its next start, so the new file is written
/// to a same-directory temp path, validated by the caller, and then renamed.
func writeConfigFile(_ raw: Config, to path: String) throws -> Data {
    let fm = FileManager.default
    if let attrs = try? fm.attributesOfItem(atPath: path),
       attrs[.type] as? FileAttributeType == .typeSymbolicLink {
        throw ConfigError("refusing to replace symlink at \(path)")
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.keyEncodingStrategy = .convertToSnakeCase
    let data = try encoder.encode(raw)
    let tmp = path + ".new-\(getpid())-\(UUID().uuidString)"
    try? fm.removeItem(atPath: tmp)
    do {
        try data.write(to: URL(fileURLWithPath: tmp), options: .atomic)
        try secureRootFile(tmp, mode: 0o644)
        guard rename(tmp, path) == 0 else {
            throw ConfigError("cannot replace configuration: \(String(cString: strerror(errno)))")
        }
        return data
    } catch {
        try? fm.removeItem(atPath: tmp)
        throw error
    }
}

// MARK: - Time helpers

func activeSchedule(_ schedule: [RuntimeScheduleEntry], now: Int) -> RuntimeScheduleEntry? {
    for entry in schedule {
        if timeInRange(now, start: entry.start, end: entry.end) { return entry }
    }
    return nil
}

/// Stateless target used by status/read-only paths. Returns nil for system auto.
func staticProfileTarget(_ profile: RuntimeProfile, temp: Double, strategy: String) -> Double? {
    guard temp >= profile.autoBelowC else { return nil }
    let steps = profile.steps
    guard !steps.isEmpty else { return nil }
    if strategy == "linear" {
        return ControlMath.linearTarget(steps: steps, temp: temp)
    }
    var rpm = steps[0].rpm
    for s in steps where temp >= s.temp { rpm = s.rpm }
    return rpm
}

func loadConfig(explicit: String?) throws -> (Config, String) {
    var path = explicit
    if path == nil {
        if FileManager.default.fileExists(atPath: daemonConfigPath) { path = daemonConfigPath }
        else {
            let home = NSHomeDirectory() + "/.config/macfanctl/config.json"
            if FileManager.default.fileExists(atPath: home) { path = home }
        }
    }
    guard let p = path else { return (Config.defaults(), "built-in defaults") }
    guard let data = FileManager.default.contents(atPath: p) else {
        throw ConfigError("cannot read config: \(p)")
    }
    do {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let config = try decoder.decode(Config.self, from: data)
        return (config, p)
    } catch {
        throw ConfigError("invalid config \(p): \(error)")
    }
}
