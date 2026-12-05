import Foundation

enum OverrideMode {
    case fixed(Double)
    case profile(String)
    case auto

    var kind: String {
        switch self {
        case .fixed: return "fixed"
        case .profile: return "profile"
        case .auto: return "auto"
        }
    }

    var rpm: Double? {
        if case .fixed(let rpm) = self { return rpm }
        return nil
    }
}

enum DaemonCommand {
    case setProfile(String)
    case setOverride(OverrideMode, duration: Double?, label: String?)
    case clearOverride
    case restoreAuto
    case resume
    case followSchedule
    case systemWillSleep(() -> Void)
    case systemDidWake
    case configuration(() -> Void)
}

func makeProfilesSnapshot(_ config: RuntimeConfig, active: String) -> ProfilesSnapshot {
    let order = Dictionary(uniqueKeysWithValues: builtinFanProfileOrder.enumerated().map { ($0.element, $0.offset) })
    let items = config.profiles.values.sorted {
        let a = order[$0.name] ?? 99
        let b = order[$1.name] ?? 99
        return a == b ? $0.name < $1.name : a < b
    }.map {
        ProfileSnapshot(name: $0.name, label: $0.label, steps: $0.steps, autoBelowC: $0.autoBelowC,
                        strategy: config.control(for: $0).strategy)
    }
    let schedule = config.schedule.map { entry -> ScheduleSnapshot in
        let label: String
        switch entry.kind {
        case "auto": label = "自动"
        case "fixed": label = "固定 \(Int(entry.rpm ?? 0))"
        case "profile": label = config.profiles[entry.profile ?? ""]?.label ?? (entry.profile ?? "策略")
        case "steps": label = "定时曲线"
        default: label = entry.kind
        }
        return ScheduleSnapshot(start: entry.start, end: entry.end, kind: entry.kind,
                                profile: entry.profile, label: label, rpm: entry.rpm)
    }
    return ProfilesSnapshot(active: active, profiles: items, schedule: schedule,
                            autoBelowC: config.autoBelowC, emergencyC: config.emergencyC,
                            strategy: config.strategy, menubarIcon: config.menubarIcon,
                            menubarDisplay: config.menubarDisplay,
                            menubarText: config.menubarText,
                            menubarAnimate: config.menubarAnimate,
                            logPath: config.logPath)
}

func makeConfigSnapshot(_ config: RuntimeConfig, active: String, configPath: String) -> ConfigSnapshot {
    let profiles = makeProfilesSnapshot(config, active: active)
    var profileMap: [String: ProfileSnapshot] = [:]
    for profile in profiles.profiles { profileMap[profile.name] = profile }
    return ConfigSnapshot(profiles: profileMap,
                          schedule: profiles.schedule ?? [],
                          strategy: config.strategy,
                          activeProfile: active,
                          autoBelowC: config.autoBelowC,
                          emergencyC: config.emergencyC,
                          poll: config.poll,
                          stepHysteresisC: config.stepHysteresisC,
                          downshiftHoldSeconds: config.downshiftHoldSeconds,
                          autoHysteresisC: config.autoHysteresisC,
                          downshiftRpmPerSecond: config.downshiftRpmPerSecond,
                          linearSmoothingSeconds: config.linearSmoothingSeconds,
                          hysteresisRpm: config.hysteresisRpm,
                          menubarIcon: config.menubarIcon,
                          menubarDisplay: config.menubarDisplay,
                          menubarText: config.menubarText,
                          menubarAnimate: config.menubarAnimate,
                          logPath: config.logPath,
                          logRetentionDays: config.logRetentionDays,
                          logCleanup: config.logCleanup,
                          builtinProfiles: builtinFanProfileOrder,
                          fanIndices: config.fanIndices,
                          cpuSensors: config.cpuPrefixes,
                          gpuSensors: config.gpuPrefixes,
                          configPath: configPath)
}

/// Thread-safe mailbox + status board shared by the control loop, the Unix socket
/// server. The control loop is the only SMC writer.
final class SharedState {
    private let condition = NSCondition()
    private var snapshot = StatusSnapshot.stopped()
    private var configSnapshot: ConfigSnapshot?
    private var profilesSnapshot: ProfilesSnapshot?
    private var commands: [DaemonCommand] = []
    private var stopRequested = false

    func updateSnapshot(_ value: StatusSnapshot) {
        condition.lock(); snapshot = value; condition.unlock()
    }

    func currentSnapshot() -> StatusSnapshot {
        condition.lock(); defer { condition.unlock() }
        return snapshot
    }

    func updateConfigSnapshot(_ value: ConfigSnapshot) {
        condition.lock(); configSnapshot = value; condition.unlock()
    }

    func currentConfigSnapshot() -> ConfigSnapshot? {
        condition.lock(); defer { condition.unlock() }
        return configSnapshot
    }

    func updateProfilesSnapshot(_ value: ProfilesSnapshot) {
        condition.lock(); profilesSnapshot = value; condition.unlock()
    }

    func currentProfilesSnapshot() -> ProfilesSnapshot? {
        condition.lock(); defer { condition.unlock() }
        return profilesSnapshot
    }

    func enqueue(_ command: DaemonCommand) {
        condition.lock()
        commands.append(command)
        condition.broadcast()
        condition.unlock()
    }

    func drain() -> [DaemonCommand] {
        condition.lock(); defer { condition.unlock() }
        let out = commands
        commands.removeAll()
        return out
    }

    func hasPending() -> Bool {
        condition.lock(); defer { condition.unlock() }
        return !commands.isEmpty
    }

    func requestStop() {
        condition.lock()
        stopRequested = true
        condition.broadcast()
        condition.unlock()
    }

    var isStopRequested: Bool {
        condition.lock(); defer { condition.unlock() }
        return stopRequested
    }

    /// Block until a command arrives, stop is requested, or `timeout` elapses.
    @discardableResult
    func waitForWork(timeout: TimeInterval) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        if !commands.isEmpty || stopRequested { return true }
        guard timeout > 0 else { return false }
        _ = condition.wait(until: Date().addingTimeInterval(timeout))
        return !commands.isEmpty || stopRequested
    }
}
