import Foundation
import Darwin
import IOKit
import IOKit.pwr_mgt

private let ioMessageCanSystemSleep: UInt32 = 0xe0000270
private let ioMessageSystemWillSleep: UInt32 = 0xe0000280
private let ioMessageSystemWillNotSleep: UInt32 = 0xe0000290
private let ioMessageSystemHasPoweredOn: UInt32 = 0xe0000300

private let systemPowerCallback: IOServiceInterestCallback = { refCon, _, messageType, messageArgument in
    guard let refCon else { return }
    let monitor = Unmanaged<SystemPowerMonitor>.fromOpaque(refCon).takeUnretainedValue()
    monitor.handlePowerMessage(type: messageType, argument: messageArgument)
}

/// Bridges IOKit system sleep/wake notifications into `SharedState` so the
/// control loop releases fans before macOS sleeps and resets filters on wake.
private final class SystemPowerMonitor {
    private let shared: SharedState
    private let stateLock = NSLock()
    private var rootPort: io_connect_t = 0
    private var notifyPort: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var runLoop: CFRunLoop?
    private var active = false
    private let started = DispatchSemaphore(value: 0)
    private let stopped = DispatchSemaphore(value: 0)

    init(shared: SharedState) {
        self.shared = shared
    }

    func start() {
        stateLock.lock()
        guard !active else { stateLock.unlock(); return }
        active = true
        stateLock.unlock()

        let thread = Thread { [weak self] in
            guard let self else { return }
            self.runPowerLoop()
        }
        thread.name = "macfanctl.power"
        thread.qualityOfService = .userInitiated
        thread.start()
        _ = started.wait(timeout: .now() + 1.0)
    }

    func stop() {
        stateLock.lock()
        guard active else { stateLock.unlock(); return }
        active = false
        let rl = runLoop
        stateLock.unlock()
        if let rl { CFRunLoopStop(rl) }
        _ = stopped.wait(timeout: .now() + 1.0)
    }

    private func runPowerLoop() {
        var portRef: IONotificationPortRef?
        var notifierObj: io_object_t = 0
        let refCon = Unmanaged.passUnretained(self).toOpaque()
        let root = IORegisterForSystemPower(refCon, &portRef, systemPowerCallback, &notifierObj)
        let currentRunLoop = CFRunLoopGetCurrent()

        stateLock.lock()
        self.rootPort = root
        self.notifyPort = portRef
        self.notifier = notifierObj
        self.runLoop = currentRunLoop
        stateLock.unlock()

        if root != 0, let portRef {
            CFRunLoopAddSource(currentRunLoop, IONotificationPortGetRunLoopSource(portRef).takeUnretainedValue(), .defaultMode)
        }
        started.signal()

        if root != 0 {
            CFRunLoopRun()
        }

        stateLock.lock()
        self.runLoop = nil
        var n = self.notifier
        let p = self.notifyPort
        let r = self.rootPort
        self.notifier = 0
        self.notifyPort = nil
        self.rootPort = 0
        stateLock.unlock()

        if n != 0 { IODeregisterForSystemPower(&n) }
        if let p { IONotificationPortDestroy(p) }
        if r != 0 { IOServiceClose(r) }
        stopped.signal()
    }

    fileprivate func handlePowerMessage(type: UInt32, argument: UnsafeMutableRawPointer?) {
        stateLock.lock()
        let root = rootPort
        let stillActive = active
        stateLock.unlock()
        guard root != 0 else { return }
        let notificationID = Int(bitPattern: argument)

        switch type {
        case ioMessageCanSystemSleep:
            IOAllowPowerChange(root, notificationID)
        case ioMessageSystemWillSleep:
            if stillActive {
                let done = DispatchSemaphore(value: 0)
                shared.enqueue(.systemWillSleep { done.signal() })
                _ = done.wait(timeout: .now() + 1.5)
            }
            IOAllowPowerChange(root, notificationID)
        case ioMessageSystemWillNotSleep, ioMessageSystemHasPoweredOn:
            if stillActive { shared.enqueue(.systemDidWake) }
        default:
            break
        }
    }
}

private func overrideClockSeconds() -> TimeInterval {
    // Count sleep toward a deadline and ignore wall-clock adjustments.
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
}

enum EngineError: Error, CustomStringConvertible {
    case noFans
    case noSensors
    case unsupportedFan(String)
    case sensorFailure
    case writeFailure(String)
    var description: String {
        switch self {
        case .noFans: return "no controllable fans found"
        case .noSensors: return "no CPU temperature sensors found"
        case .unsupportedFan(let s): return s
        case .sensorFailure: return "temperature sensors unavailable"
        case .writeFailure(let s): return s
        }
    }
}

final class Engine {
    private struct TemporaryOverride {
        let mode: OverrideMode
        let deadline: TimeInterval?
        let label: String?
    }

    private struct ProfileDecision {
        let target: Double
        let holdRemaining: Double?
        let highHeatBypass: Bool
    }

    private let smc: FanHardware
    private(set) var config: RuntimeConfig
    let configPath: String
    let shared: SharedState
    private(set) var fans: [SMCDevice.Fan]
    let cpuKeys: [String]
    let cpuFallbackPrefixes: [String]?
    let gpuKeys: [String]
    let gpuFallbackPrefixes: [String]?

    private(set) var activeProfile: String
    private var overrideAuto = false
    private var profileOverride = false
    private var temporaryOverride: TemporaryOverride?
    /// Last RPM actually written per fan index, used for independent per-fan
    /// slew limiting and SMC write deduplication.
    private var lastAppliedByFan: [Int: Double] = [:]
    /// Monotonic timestamp of the last successful SMC write per fan index.
    private var lastWriteTimeByFan: [Int: TimeInterval] = [:]
    private var lastStepIndex = -1
    private var lastProfile: String?
    /// Set while a step downshift is waiting out `downshift_hold_seconds`.
    private var stepDownshiftSince: Date?
    /// Sticky state for the auto hand-back band (`auto_below_c`).
    private var autoLatched = false
    /// Stateful anti-hunting state used by the continuous curve strategy.
    private var linearState = LinearState()
    private var lastTickMonotonic: TimeInterval?
    private var sensorFailures = 0
    private var writeFailures = 0
    private var emergencyActive = false
    private var systemSleeping = false
    private var rpmMismatchSince: [Int: TimeInterval] = [:]
    private var lastHealthWarning: [Int: TimeInterval] = [:]
    private(set) var healthWarnings = 0
    private var lastLogSignature = ""
    private var lastLogMonotonic: TimeInterval?
    private let startTime = Date()
    private let lock = ProcessLock(path: lockPath)
    private var lockHeld = false
    private var lastFanRefreshMonotonic: TimeInterval?
    private var lastLogCleanup = Date.distantPast
    private var lastHeartbeatErrorMonotonic: TimeInterval?
    private var cpuReadings: [SensorReading] = []
    private var gpuReadings: [SensorReading] = []
    /// Immutable fallback used by IPC threads before the first published
    /// profiles snapshot exists. `config` itself must never be read off the
    /// control thread: hot reload mutates it.
    private let initialProfiles: ProfilesSnapshot

    init(smc: FanHardware, config: RuntimeConfig, configPath: String, shared: SharedState) throws {
        self.smc = smc
        self.config = config
        self.configPath = configPath
        self.shared = shared
        self.activeProfile = config.activeProfile

        let discoveredFans = smc.fans(config.fanIndices)
        guard !discoveredFans.isEmpty else { throw EngineError.noFans }
        for fan in discoveredFans {
            guard fan.maxRPM > 0, fan.maxRPM >= fan.minRPM else {
                throw EngineError.unsupportedFan("fan \(fan.index) reports invalid RPM range \(fan.minRPM)..\(fan.maxRPM)")
            }
        }
        self.fans = discoveredFans

        let cpuResolution = smc.resolveCPUSensors(prefixes: config.cpuPrefixes)
        guard !cpuResolution.keys.isEmpty else { throw EngineError.noSensors }
        self.cpuKeys = cpuResolution.keys
        self.cpuFallbackPrefixes = cpuResolution.fallbackPrefixes
        let gpuResolution = smc.resolveGPUSensors(prefixes: config.gpuPrefixes)
        self.gpuKeys = gpuResolution.keys
        self.gpuFallbackPrefixes = gpuResolution.fallbackPrefixes
        self.initialProfiles = makeProfilesSnapshot(config, active: config.activeProfile)
    }

    // MARK: - Run loop

    /// Take the single-instance lock before binding sockets or touching the SMC.
    func acquireLock() -> Bool {
        if lockHeld { return true }
        if lock.acquire() {
            lockHeld = true
            return true
        }
        return false
    }

    func run() {
        guard acquireLock() else {
            log("another macfanctl daemon is already running; exiting")
            return
        }
        defer { lock.release(); lockHeld = false }

        prepareLogging()
        publishConfigSnapshot()

        // Always start from system auto, even if a previous process crashed while
        // forcing fans. Reset *every* SMC fan, not only the configured subset: a
        // previous config may have forced a fan that this config no longer lists.
        restoreAllFansAuto(reason: "startup safety reset")
        beat()

        let powerMonitor = SystemPowerMonitor(shared: shared)
        powerMonitor.start()
        defer { powerMonitor.stop() }

        if let fallback = cpuFallbackPrefixes {
            log("configured CPU prefixes \(config.cpuPrefixes) unavailable on this Mac; using fallback \(fallback)")
        }
        if let fallback = gpuFallbackPrefixes {
            log("configured GPU prefixes \(config.gpuPrefixes) unavailable on this Mac; using fallback \(fallback)")
        }
        log("started config=\(configPath) fans=\(fans.map { $0.index }) cpuSensors=\(cpuKeys.count) gpuSensors=\(gpuKeys.count) poll=\(config.poll)s profile=\(activeProfile) log=\(config.logPath)")
        updateSnapshot(mode: "auto", modeLabel: "系统自动", target: nil, schedule: "-", cpu: nil, gpu: nil, overall: nil)

        while !shared.isStopRequested {
            do {
                try tick()
            } catch {
                log("control error: \(error). Restoring system auto and stopping.")
                restoreAllFansAuto(reason: "control error")
                cleanupFiles()
                exit(2)
            }

            beat()
            maintainLogsIfNeeded()

            let tickFinishedAt = overrideClockSeconds()
            var lastBeat = tickFinishedAt
            while !shared.isStopRequested && !shared.hasPending() {
                let nowMono = overrideClockSeconds()
                let remainingPoll = config.poll - (nowMono - tickFinishedAt)
                if remainingPoll <= 0 { break }
                // Keep the heartbeat fresh even when poll_seconds is longer than
                // the watchdog's 30s threshold; otherwise the watchdog would
                // mistake a healthy long-poll daemon for a crashed one.
                if nowMono - lastBeat >= 5 {
                    beat()
                    lastBeat = nowMono
                }
                let nextBeatIn = max(0.05, 5.0 - (nowMono - lastBeat))
                var waitSlice = min(remainingPoll, nextBeatIn)
                if let deadline = temporaryOverride?.deadline {
                    let toDeadline = deadline - nowMono
                    if toDeadline <= 0 { break }
                    waitSlice = min(waitSlice, toDeadline)
                }
                if shared.waitForWork(timeout: waitSlice) { break }
            }
        }

        restoreAllFansAuto(reason: "shutdown")
        cleanupFiles()
        log("stopped")
    }

    private func cleanupFiles() {
        try? FileManager.default.removeItem(atPath: heartbeatPath)
        try? FileManager.default.removeItem(atPath: socketPath)
    }

    // MARK: - Logging / heartbeat maintenance

    private func prepareLogging() {
        configureLogPath(config.logPath)
        rotateLogIfNeeded(config.logPath)
        if config.logCleanup {
            _ = cleanupOldLogs(config.logPath, retentionDays: config.logRetentionDays)
        }
        lastLogCleanup = Date()
    }

    /// The watchdog treats a stale heartbeat as a crashed daemon. Surface a
    /// persistent write failure in the log instead of silently letting the two
    /// processes disagree, but rate-limit it so a full disk cannot flood.
    private func beat() {
        if !writeHeartbeat() {
            let nowMono = overrideClockSeconds()
            if lastHeartbeatErrorMonotonic == nil || nowMono - lastHeartbeatErrorMonotonic! > 60 {
                lastHeartbeatErrorMonotonic = nowMono
                log("warning: cannot write heartbeat \(heartbeatPath); watchdog may restore system auto")
            }
        }
    }

    private func maintainLogsIfNeeded() {
        guard Date().timeIntervalSince(lastLogCleanup) > 21600 else { return }
        lastLogCleanup = Date()
        // Rotation is a size guard, not a retention policy: keep it enabled even
        // when automatic deletion is off, otherwise the live log grows forever.
        rotateLogIfNeeded(config.logPath)
        guard config.logCleanup else { return }
        let removed = cleanupOldLogs(config.logPath, retentionDays: config.logRetentionDays)
        if removed > 0 {
            log("removed \(removed) rotated log file(s) older than \(config.logRetentionDays) days")
        }
    }

    // MARK: - Config reload

    func publishConfigSnapshot() {
        shared.updateConfigSnapshot(makeConfigSnapshot(config, active: activeProfile,
                                                       configPath: configPath))
        shared.updateProfilesSnapshot(makeProfilesSnapshot(config, active: activeProfile))
    }

    func adoptConfiguration(_ next: RuntimeConfig) {
        let previousConfiguredActive = config.activeProfile
        let stillHasActive = next.profiles[activeProfile] != nil
        let usedProfileName = lastProfile
        let previousUsedProfile = usedProfileName.flatMap { config.profiles[$0] }
        let previousControl = config.control(for: previousUsedProfile)
        config = next
        if case .profile(let name)? = temporaryOverride?.mode, next.profiles[name] == nil {
            clearTemporaryOverride(reason: "profile removed")
        }
        // Adopt the settings page's choice when it explicitly changes
        // active_profile, or when the profile currently in use was
        // removed. Otherwise keep a menu-bar manual selection intact.
        if next.activeProfile != previousConfiguredActive || !stillHasActive {
            // Adopt the configured default, but keep the existing manual /
            // schedule / auto override state. Turning a settings edit into
            // an implicit manual override would silently stop the schedule.
            activeProfile = next.activeProfile
        }
        // A settings save that only touches the log path, menu-bar icon or
        // a hold time must not yank the fan back to a lower step. Keep the
        // controller state when the curve that is actually running did not
        // change; reset it for a strategy/profile/threshold edit.
        let nextUsedProfile = usedProfileName.flatMap { config.profiles[$0] }
        let controlSurfaceUnchanged =
            previousControl == config.control(for: nextUsedProfile) &&
            previousUsedProfile != nil && nextUsedProfile != nil &&
            abs(previousUsedProfile!.autoBelowC - nextUsedProfile!.autoBelowC) < 0.0001 &&
            sameSteps(previousUsedProfile!.steps, nextUsedProfile!.steps)
        if !controlSurfaceUnchanged {
            resetControlState()
            autoLatched = false
        }
        writeFailures = 0
        prepareLogging()
        publishConfigSnapshot()
        log("config reloaded from \(configPath); active=\(activeProfile) strategy=\(config.strategy) profiles=\(config.profiles.count)")
    }

    /// One validation cycle: apply the current strategy for five seconds, then
    /// hand the fans back to the system. Used by `run --once`.
    func runOnce() {
        guard acquireLock() else {
            log("another macfanctl daemon is already running; exiting")
            return
        }
        prepareLogging()
        restoreAllFansAuto(reason: "once startup")
        beat()
        do {
            try tick()
        } catch {
            log("once error: \(error)")
            restoreAllFansAuto(reason: "once error")
            try? FileManager.default.removeItem(atPath: heartbeatPath)
            lock.release(); lockHeld = false
            return
        }
        var waited = 0.0
        while !shared.isStopRequested && waited < 5.0 {
            Thread.sleep(forTimeInterval: 0.25)
            waited += 0.25
        }
        for fan in fans {
            let actual = smc.read("F\(fan.index)Ac") ?? -1
            let target = smc.read("F\(fan.index)Tg") ?? -1
            log(String(format: "F%d actual=%.0f target=%.0f", fan.index, actual, target))
        }
        restoreAllFansAuto(reason: "once finished")
        var modesOK = true
        for fan in fans {
            if let mode = smc.fanMode(fan.index), mode != 0 { modesOK = false }
        }
        try? FileManager.default.removeItem(atPath: heartbeatPath)
        lock.release(); lockHeld = false
        log(modesOK ? "--once finished; fans restored to auto"
                    : "--once finished; WARNING: fan mode restore unverified")
        if !modesOK { exit(2) }
    }

    // MARK: - Commands

    private func clearTemporaryOverride(reason: String) {
        guard let previous = temporaryOverride else { return }
        temporaryOverride = nil
        resetControlState()
        autoLatched = false
        log("temporary \(previous.mode.kind) override cleared (\(reason)); restoring prior control")
    }

    private func handle(_ command: DaemonCommand, overrideTime: TimeInterval) {
        switch command {
        case .setProfile(let name):
            guard config.profiles[name] != nil else {
                log("rejected set-profile: \(name) not found")
                return
            }
            clearTemporaryOverride(reason: "manual profile requested")
            activeProfile = name
            overrideAuto = false
            profileOverride = true
            resetControlState()
            autoLatched = false
            publishConfigSnapshot()
            log("profile switched to \(name) (manual override)")
        case .restoreAuto:
            clearTemporaryOverride(reason: "system auto requested")
            overrideAuto = true
            log("system auto requested")
        case .resume:
            clearTemporaryOverride(reason: "control resumed")
            overrideAuto = false
            resetControlState()
            autoLatched = false
            log("control resumed")
        case .followSchedule:
            clearTemporaryOverride(reason: "follow schedule requested")
            // "Follow schedule" must also leave the restore-auto override;
            // otherwise the engine keeps short-circuiting to system auto and
            // the schedule appears to do nothing until "resume" is pressed.
            overrideAuto = false
            profileOverride = false
            resetControlState()
            autoLatched = false
            log("following schedule again")
        case .setOverride(let mode, let duration, let label):
            if case .profile(let name) = mode, config.profiles[name] == nil {
                log("rejected set-override: \(name) not found")
                return
            }
            temporaryOverride = TemporaryOverride(mode: mode, deadline: duration.map { overrideTime + $0 }, label: label)
            resetControlState()
            autoLatched = false
            log("temporary \(mode.kind) override requested")
        case .clearOverride:
            clearTemporaryOverride(reason: "requested by client")
        case .systemWillSleep(let completion):
            systemSleeping = true
            restoreAllFansAuto(reason: "system sleep")
            log("system sleeping; fans handed back to macOS")
            completion()
        case .systemDidWake:
            systemSleeping = false
            resetControlState()
            autoLatched = false
            lastTickMonotonic = overrideTime
            log("system awake; cleared stale fan filters")
        case .configuration(let operation):
            operation()
        }
    }

    // MARK: - One control tick

    func tick(now: Date = Date(), overrideTime: TimeInterval = overrideClockSeconds()) throws {
        for command in shared.drain() { handle(command, overrideTime: overrideTime) }
        guard !systemSleeping else { return }
        if let deadline = temporaryOverride?.deadline, overrideTime >= deadline {
            clearTemporaryOverride(reason: "expired")
        }

        let rawElapsed = lastTickMonotonic.map { overrideTime - $0 }
        lastTickMonotonic = overrideTime
        let sleepGapThreshold = max(20.0, config.poll * 5.0)
        if let rawElapsed, rawElapsed > sleepGapThreshold {
            log(String(format: "control gap %.1fs detected (sleep/stall); resetting filters and refreshing SMC", rawElapsed))
            resetControlState()
            autoLatched = false
        }
        let dt: Double
        if let rawElapsed, rawElapsed > 0 {
            dt = min(max(rawElapsed, 0.05), max(config.poll * 2.0, 2.0))
        } else {
            dt = config.poll
        }

        refreshFanRangeIfNeeded(overrideTime: overrideTime)

        let (_, rawCpuSamples) = smc.temperature(keys: cpuKeys, mode: config.sensorMode)
        let (cpu, cpuSamples) = SMCDevice.filterPowerGatedCPU(
            samples: rawCpuSamples, mode: config.sensorMode)
        let (_, rawGpuSamples) = smc.temperature(keys: gpuKeys, mode: config.sensorMode)
        let (gpuFiltered, gpuSamples) = SMCDevice.filterPowerGatedGPU(
            samples: rawGpuSamples, cpu: cpu, mode: config.sensorMode)
        let gpu = gpuKeys.isEmpty ? nil : gpuFiltered
        cpuReadings = cpuSamples.map { SensorReading(key: $0.0, value: $0.1) }
        gpuReadings = gpuSamples.map { SensorReading(key: $0.0, value: $0.1) }

        // Emergency must react to the hottest individual sensor even when the
        // configured aggregate mode is "avg"; an average can hide one core
        // sitting at the emergency threshold. A hot GPU also takes priority
        // when the CPU read failed, but cannot by itself clear the latch.
        let overall = [cpu, gpu].compactMap { $0 }.max()
        let hottestSample = [cpuSamples.map { $0.1 }.max(), gpuSamples.map { $0.1 }.max()]
            .compactMap { $0 }.max() ?? overall
        let exitTemperature = config.emergencyC - emergencyExitHysteresis
        if let hottestSample, hottestSample >= config.emergencyC {
            emergencyActive = true
        } else if cpu != nil, let hottestSample, hottestSample <= exitTemperature {
            emergencyActive = false
        }

        if emergencyActive {
            // Clear linear/step holds and idle auto latch while keeping lastAppliedByFan
            // so cooling down after emergency uses controlled slew limiting rather than dropping.
            linearState = LinearState()
            stepDownshiftSince = nil
            lastStepIndex = -1
            autoLatched = false
            let maxRPM = fans.map { $0.maxRPM }.max() ?? 7000
            if hottestSample == nil {
                sensorFailures += 1
                log("temperature read failed during emergency (\(sensorFailures)/3)")
                if sensorFailures >= 3 {
                    restoreAllFansAuto(reason: "sensor failure during emergency")
                    throw EngineError.sensorFailure
                }
                try applyRPM(maxRPM, dt: dt, overrideTime: overrideTime, urgent: true)
                updateSnapshot(mode: "emergency", modeLabel: "紧急满转", target: maxRPM,
                               schedule: "-", cpu: cpu, gpu: gpu, overall: overall,
                               now: now, overrideTime: overrideTime)
                return
            }
            sensorFailures = 0
            // Emergency must never wait for the downshift slew limiter.
            try applyRPM(maxRPM, dt: dt, overrideTime: overrideTime, urgent: true)
            updateSnapshot(mode: "emergency", modeLabel: "紧急满转", target: maxRPM,
                           schedule: "-", cpu: cpu, gpu: gpu, overall: overall, now: now, overrideTime: overrideTime)
            logState(mode: "emergency", target: maxRPM, cpu: cpu, gpu: gpu, overall: overall, overrideTime: overrideTime)
            return
        }

        // Normal control needs a valid CPU aggregate even if the GPU is readable.
        guard cpu != nil, let overall else {
            sensorFailures += 1
            log("temperature read failed (\(sensorFailures)/3)")
            if sensorFailures >= 3 {
                restoreAllFansAuto(reason: "sensor failure")
                throw EngineError.sensorFailure
            }
            return
        }
        sensorFailures = 0

        var mode = "profile"
        var modeLabel = config.strategy == "step" ? "阶梯控制" : "曲线控制"
        var target: Double?
        var profileDecision: ProfileDecision?
        var selectedProfile: RuntimeProfile? = config.profiles[activeProfile]
        var forceAuto = false

        var scheduleText = scheduleDescription(at: now)
        if let temporaryOverride {
            scheduleText = temporaryOverride.label ?? "临时接管"
            switch temporaryOverride.mode {
            case .auto:
                forceAuto = true
            case .fixed(let rpm):
                mode = "fixed"
                modeLabel = "固定转速"
                target = rpm
            case .profile(let name):
                selectedProfile = config.profiles[name]
            }
        } else if overrideAuto {
            forceAuto = true
        } else if profileOverride {
            scheduleText = "手动 · \(config.profiles[activeProfile]?.label ?? activeProfile)"
        } else if let entry = activeSchedule(config.schedule, now: minutesOfDay(now)) {
            switch entry.kind {
            case "auto":
                forceAuto = true
            case "fixed":
                mode = "fixed"; modeLabel = "固定转速"; target = entry.rpm
                lastProfile = nil; lastStepIndex = -1
            case "profile":
                selectedProfile = config.profiles[entry.profile ?? activeProfile]
            case "steps":
                if let steps = entry.steps {
                    selectedProfile = RuntimeProfile(name: "schedule-\(entry.start)-\(entry.end)",
                                                     label: "定时曲线", steps: steps,
                                                     autoBelowC: config.autoBelowC)
                }
            default:
                break
            }
        }

        let control = config.control(for: mode == "fixed" ? nil : selectedProfile)
        if mode == "profile" { modeLabel = control.strategy == "step" ? "阶梯控制" : "曲线控制" }

        if forceAuto {
            mode = "auto"; modeLabel = "系统自动"
        } else if mode != "fixed", let p = selectedProfile {
            profileDecision = targetForProfile(p, control: control, temp: overall, dt: dt, overrideTime: overrideTime)
            target = profileDecision?.target
            if target == nil { mode = "auto"; modeLabel = "系统自动" }
        }

        if mode == "auto" || target == nil {
            restoreAuto(reason: "auto mode")
            if !forceAuto { lastProfile = selectedProfile?.name }
            else { autoLatched = false }
            updateSnapshot(mode: mode, modeLabel: modeLabel, target: nil,
                           schedule: scheduleText, cpu: cpu, gpu: gpu, overall: overall,
                           displayProfile: forceAuto ? nil : selectedProfile,
                           effectiveAutoBelowC: forceAuto ? nil : selectedProfile?.autoBelowC,
                           now: now, overrideTime: overrideTime)
            logState(mode: mode, target: nil, cpu: cpu, gpu: gpu, overall: overall,
                     profile: mode == "fixed" ? "fixed" : selectedProfile?.name, overrideTime: overrideTime)
            return
        }

        let effective = target!
        let upwardRate: Double? = (mode == "profile" && control.strategy == "linear" &&
                                   !(profileDecision?.highHeatBypass ?? false))
            ? max(control.downshiftRpmPerSecond * 2.0, 1500.0)
            : nil

        try applyRPM(effective, dt: dt, overrideTime: overrideTime,
                     downshiftRate: control.downshiftRpmPerSecond, upwardRate: upwardRate)
        checkFanHealth(overrideTime: overrideTime)
        updateSnapshot(mode: mode, modeLabel: modeLabel, target: effective,
                       schedule: scheduleText, cpu: cpu, gpu: gpu, overall: overall,
                       displayProfile: selectedProfile,
                       effectiveSteps: mode == "profile" ? selectedProfile?.steps : nil,
                       effectiveStrategy: mode == "profile" ? control.strategy : nil,
                       stepIndex: mode == "profile" && control.strategy == "step" ? lastStepIndex : nil,
                       effectiveAutoBelowC: mode == "profile" ? selectedProfile?.autoBelowC : nil,
                       downshiftHoldRemaining: profileDecision?.holdRemaining,
                       now: now, overrideTime: overrideTime)
        logState(mode: mode, target: effective, cpu: cpu, gpu: gpu, overall: overall,
                 profile: mode == "fixed" ? "fixed" : selectedProfile?.name, overrideTime: overrideTime)
    }

    /// Returns nil when the profile wants system auto at this temperature.
    ///
    /// The auto threshold has its own two-threshold latch. It is deliberately
    /// distinct from `overrideAuto` (the user's "system auto" command): this
    /// latch only prevents temperature noise from flapping the hand-back.
    private func targetForProfile(_ profile: RuntimeProfile, control: EffectiveControl, temp: Double,
                                  dt: Double, overrideTime: TimeInterval) -> ProfileDecision? {
        if lastProfile != profile.name {
            lastProfile = profile.name
            autoLatched = false
            lastStepIndex = -1
            stepDownshiftSince = nil
            linearState = LinearState()
        }

        let auto = ControlMath.autoDecision(temp: temp, autoBelowC: profile.autoBelowC,
                                            hysteresisC: control.autoHysteresisC,
                                            latched: autoLatched)
        autoLatched = auto.latched
        guard !auto.isAuto else {
            lastStepIndex = -1
            stepDownshiftSince = nil
            linearState = LinearState()
            return nil
        }

        if control.strategy == "linear" {
            let decision = ControlMath.linearDecision(steps: profile.steps,
                                                      temp: temp,
                                                      dt: dt,
                                                      now: overrideTime,
                                                      state: linearState,
                                                      tau: control.linearSmoothingSeconds,
                                                      hysteresisRpm: control.hysteresisRpm,
                                                      downshiftHoldSeconds: control.downshiftHoldSeconds,
                                                      emergencyC: config.emergencyC)
            linearState = decision.state
            if decision.startedHold {
                let hold = ControlMath.linearDownshiftHoldSeconds(from: control.downshiftHoldSeconds)
                log(String(format: "linear downshift held: temp=%.1fC target=%.0f hold=%.0fs",
                           temp, decision.target, hold))
            }
            return ProfileDecision(target: decision.target,
                                   holdRemaining: decision.holdRemaining,
                                   highHeatBypass: decision.highHeatBypass)
        }

        let monotonicNow = Date(timeIntervalSinceReferenceDate: overrideTime)
        let decision = ControlMath.stepDecision(steps: profile.steps, temp: temp, now: monotonicNow,
                                                lastIndex: lastStepIndex,
                                                downshiftSince: stepDownshiftSince,
                                                hysteresisC: control.stepHysteresisC,
                                                holdSeconds: control.downshiftHoldSeconds)
        lastStepIndex = decision.index
        stepDownshiftSince = decision.downshiftSince
        if decision.startedHold {
            log(String(format: "step downshift held: temp=%.1fC step=%d hold=%.0fs",
                       temp, decision.index, control.downshiftHoldSeconds))
        }
        let holdRemaining = decision.downshiftSince.flatMap { started in
            let remaining = control.downshiftHoldSeconds - monotonicNow.timeIntervalSince(started)
            return remaining > 0 ? remaining : nil
        }
        return ProfileDecision(target: decision.rpm, holdRemaining: holdRemaining, highHeatBypass: false)
    }

    // MARK: - SMC writes

    private func applyRPM(_ requested: Double, dt: Double, overrideTime: TimeInterval,
                          urgent: Bool = false, downshiftRate: Double? = nil,
                          upwardRate: Double? = nil) throws {
        guard requested.isFinite else {
            throw EngineError.writeFailure("refusing non-finite fan target")
        }
        var firstError: String?
        var wroteAny = false
        for fan in fans {
            // Hard safety envelope: never below the hardware minimum, never above max.
            let hardFloor = max(fan.minRPM, 1000.0)
            let lower = min(max(hardFloor, config.minRpmFloor), fan.maxRPM)
            var value = min(max(requested, lower), fan.maxRPM)
            let previous = lastAppliedByFan[fan.index] ?? -1.0
            if !urgent {
                // Downshifts are ramped; linear non-urgent upshifts also respect upwardRate.
                value = ControlMath.slewLimit(requested: value,
                                              previous: previous,
                                              downshiftRpmPerSecond: downshiftRate ?? config.downshiftRpmPerSecond,
                                              dt: dt)
                if let upwardRate, upwardRate > 0 {
                    value = ControlMath.upwardSlewLimit(requested: value,
                                                        previous: previous,
                                                        upshiftRpmPerSecond: upwardRate,
                                                        dt: dt)
                }
                value = min(max(value, lower), fan.maxRPM)
                guard value.isFinite else {
                    throw EngineError.writeFailure("refusing non-finite fan target")
                }
            }

            let currentMode = smc.fanMode(fan.index)
            let leaseFresh = lastWriteTimeByFan[fan.index].map {
                let age = overrideTime - $0
                return age >= 0 && age < 30.0
            } ?? false
            let sameTarget = previous >= 0 && abs(value - previous) < 1.0

            // Skip redundant SMC writes when already in manual mode at the same
            // target and within the 30s safety lease.
            if !urgent && currentMode == 1 && sameTarget && leaseFresh {
                continue
            }

            if urgent || currentMode != 1 || !leaseFresh {
                let modeResult = smc.setFanMode(fan.index, 1)
                if modeResult != 0 {
                    firstError = "fan \(fan.index) mode write failed (\(modeResult))"
                    continue
                }
            }
            // The SMC result code is authoritative. Mode and target readback can
            // lag by hundreds of milliseconds; the snapshot exposes the observed
            // mode and actual RPM so a silent failure is visible without turning
            // normal settling into a false control failure.
            let targetResult = smc.write("F\(fan.index)Tg", value)
            if targetResult != 0 {
                firstError = "fan \(fan.index) target write failed (\(targetResult))"
                continue
            }
            lastAppliedByFan[fan.index] = value
            lastWriteTimeByFan[fan.index] = overrideTime
            wroteAny = true
        }

        if let error = firstError {
            writeFailures += 1
            log("write failure (\(writeFailures)/3): \(error)")
            if writeFailures >= 3 {
                restoreAllFansAuto(reason: "repeated write failures")
                throw EngineError.writeFailure(error)
            }
            return
        }
        writeFailures = 0
        // Let the SMC publish the new mode/target before the snapshot is read.
        if wroteAny { Thread.sleep(forTimeInterval: 0.05) }
    }

    /// Every stateful controller input belongs to one profile/session. Reset
    /// them together so a profile switch cannot inherit a stale downshift timer
    /// or a stale auto-hand-back latch.
    private func sameSteps(_ a: [StepPoint], _ b: [StepPoint]) -> Bool {
        guard a.count == b.count else { return false }
        for (x, y) in zip(a, b) {
            if abs(x.temp - y.temp) > 0.0001 || abs(x.rpm - y.rpm) > 0.0001 {
                return false
            }
        }
        return true
    }

    private func emitHealthWarning(fanIndex: Int, overrideTime: TimeInterval, message: String) {
        if let last = lastHealthWarning[fanIndex], overrideTime >= last, overrideTime - last < 60.0 {
            return
        }
        lastHealthWarning[fanIndex] = overrideTime
        healthWarnings += 1
        log(message)
    }

    /// Detect external SMC contention (e.g. another app overwriting F*Tg) or
    /// sustained large deviation between actual fan speed and commanded target.
    private func checkFanHealth(overrideTime: TimeInterval) {
        for fan in fans {
            guard let expected = lastAppliedByFan[fan.index],
                  let writeTime = lastWriteTimeByFan[fan.index] else {
                rpmMismatchSince.removeValue(forKey: fan.index)
                continue
            }
            let settleElapsed = overrideTime - writeTime
            guard settleElapsed >= 4.0 else { continue }

            if let observedTarget = smc.read("F\(fan.index)Tg"),
               observedTarget.isFinite,
               abs(observedTarget - expected) > 200.0 {
                // Force next poll to re-assert our commanded target and mode.
                lastWriteTimeByFan.removeValue(forKey: fan.index)
                emitHealthWarning(
                    fanIndex: fan.index,
                    overrideTime: overrideTime,
                    message: String(format: "warning: fan %d target drifted externally (observed=%.0f expected=%.0f); re-asserting",
                                    fan.index, observedTarget, expected)
                )
            }

            if let actual = smc.read("F\(fan.index)Ac"), actual.isFinite, actual >= 0 {
                if abs(actual - expected) > 1500.0 {
                    if rpmMismatchSince[fan.index] == nil {
                        rpmMismatchSince[fan.index] = overrideTime
                    } else if let started = rpmMismatchSince[fan.index], overrideTime - started >= 20.0 {
                        emitHealthWarning(
                            fanIndex: fan.index,
                            overrideTime: overrideTime,
                            message: String(format: "warning: fan %d actual RPM (%.0f) deviates from target (%.0f) for >=20s",
                                            fan.index, actual, expected)
                        )
                    }
                } else {
                    rpmMismatchSince.removeValue(forKey: fan.index)
                }
            } else {
                rpmMismatchSince.removeValue(forKey: fan.index)
            }
        }
    }

    private func resetControlState() {
        lastAppliedByFan.removeAll()
        lastWriteTimeByFan.removeAll()
        rpmMismatchSince.removeAll()
        lastStepIndex = -1
        lastProfile = nil
        stepDownshiftSince = nil
        linearState = LinearState()
        // `autoLatched` is intentionally preserved: the per-tick auto branch
        // calls restoreAuto() and would otherwise erase the hand-back band,
        // making the temperature flap across auto_below_c again. Explicit
        // user actions and config reloads clear it below.
    }

    /// Reset every fan the SMC reports, including fans outside `fan_indices`.
    /// Retries once after a brief delay if an SMC write fails, then verifies mode.
    private func restoreAllFansAuto(reason: String) {
        let count = min(max(smc.fanCount, 0), 10)
        var failedIndices: [Int] = []
        for i in 0..<count {
            if smc.setFanMode(i, 0) != 0 { failedIndices.append(i) }
        }
        if !failedIndices.isEmpty {
            Thread.sleep(forTimeInterval: 0.1)
            var remaining: [Int] = []
            for i in failedIndices {
                if smc.setFanMode(i, 0) != 0 { remaining.append(i) }
            }
            if !remaining.isEmpty {
                log("restore all fans auto failed on fan(s) \(remaining) after retry (\(reason))")
            }
        }
        Thread.sleep(forTimeInterval: 0.05)
        for i in 0..<count {
            if let mode = smc.fanMode(i), mode != 0 {
                log("warning: fan \(i) still reports mode=\(mode) after restore auto (\(reason))")
            }
        }
        resetControlState()
        autoLatched = false
        writeFailures = 0
    }

    func restoreAuto(reason: String) {
        var failures = 0
        var wrote = false
        for fan in fans {
            // Skip the write when the fan is already in system auto; this keeps
            // the idle loop from touching the SMC twice per poll.
            if let current = smc.fanMode(fan.index), current == 0 { continue }
            if smc.setFanMode(fan.index, 0) != 0 { failures += 1 } else { wrote = true }
        }
        if wrote { Thread.sleep(forTimeInterval: 0.05) }
        resetControlState()
        // A successful hand-back clears the write-failure streak; otherwise
        // sporadic failures accumulated over hours could eventually stop a
        // healthy daemon.
        writeFailures = 0
        if failures > 0 {
            log("restore auto had \(failures) failed write(s) (\(reason))")
        }
    }

    private func refreshFanRangeIfNeeded(overrideTime: TimeInterval) {
        if let last = lastFanRefreshMonotonic, overrideTime >= last, overrideTime - last <= 60 {
            return
        }
        lastFanRefreshMonotonic = overrideTime
        let fresh = smc.fans(config.fanIndices)
        guard !fresh.isEmpty else { return }
        var valid = fresh.count == fans.count
        for fan in fresh {
            if !fan.minRPM.isFinite || !fan.maxRPM.isFinite || fan.maxRPM <= fan.minRPM {
                valid = false
            }
        }
        // Keep last-known-good ranges if a refresh read was incomplete.
        if valid { fans = fresh }
    }

    // MARK: - Snapshot / logging

    private func updateSnapshot(mode: String, modeLabel: String, target: Double?,
                                schedule: String, cpu: Double?, gpu: Double?, overall: Double?,
                                displayProfile: RuntimeProfile? = nil,
                                effectiveSteps: [StepPoint]? = nil,
                                effectiveStrategy: String? = nil,
                                stepIndex: Int? = nil,
                                effectiveAutoBelowC: Double? = nil,
                                downshiftHoldRemaining: Double? = nil,
                                now: Date = Date(),
                                overrideTime: TimeInterval = overrideClockSeconds()) {
        let profile = displayProfile ?? config.profiles[activeProfile]
        let power = smc.power()
        let thermalState = overall.map { temperature in
            if emergencyActive { return "emergency" }
            if temperature >= 85 { return "hot" }
            if temperature >= 72 { return "warm" }
            if temperature >= 55 { return "normal" }
            return "cool"
        }
        let snapshot = StatusSnapshot(
            running: true,
            timestamp: now.timeIntervalSince1970,
            uptime: now.timeIntervalSince(startTime),
            mode: mode,
            modeLabel: modeLabel,
            profile: profile?.name ?? activeProfile,
            profileLabel: profile?.label ?? activeProfile,
            schedule: schedule,
            tempCPU: cpu,
            tempGPU: gpu,
            tempOverall: overall,
            targetRPM: target,
            fans: fans.map { smc.fanSnapshot($0) },
            cpuSensorCount: cpuKeys.count,
            gpuSensorCount: gpuKeys.count,
            configPath: configPath,
            poll: config.poll,
            autoOverride: overrideAuto,
            cpuReadings: cpuReadings,
            gpuReadings: gpuReadings,
            profileOverride: profileOverride,
            activeProfile: activeProfile,
            effectiveSteps: effectiveSteps,
            effectiveStrategy: effectiveStrategy,
            stepIndex: stepIndex,
            powerSystemW: power.system,
            powerChipW: power.chip,
            thermalState: thermalState,
            downshiftHoldRemaining: downshiftHoldRemaining,
            autoLatched: effectiveAutoBelowC != nil && autoLatched,
            overrideKind: temporaryOverride?.mode.kind,
            overrideRPM: temporaryOverride?.mode.rpm,
            overrideLabel: temporaryOverride?.label,
            overrideRemainingSeconds: temporaryOverride?.deadline.map { max(0, $0 - overrideTime) },
            effectiveAutoBelowC: effectiveAutoBelowC,
            emergencyTempC: config.emergencyC)
        shared.updateSnapshot(snapshot)
    }

    private func logState(mode: String, target: Double?, cpu: Double?, gpu: Double?, overall: Double?,
                          profile: String? = nil, overrideTime: TimeInterval = overrideClockSeconds()) {
        let name = profile ?? activeProfile
        let signature = "\(mode)|\(name)|\(lastStepIndex)|\(Int(target ?? -1))"
        let elapsed = lastLogMonotonic.map { overrideTime - $0 }
        guard signature != lastLogSignature || elapsed == nil || elapsed! >= 60 || elapsed! < 0 else { return }
        lastLogSignature = signature
        lastLogMonotonic = overrideTime
        let cpuText = cpu.map { String(format: "%.1f", $0) } ?? "-"
        let gpuText = gpu.map { String(format: "%.1f", $0) } ?? "-"
        let targetText = target.map { String(format: "%.0f", $0) } ?? "auto"
        log("mode=\(mode) profile=\(name) cpu=\(cpuText)C gpu=\(gpuText)C overall=\(String(format: "%.1f", overall ?? 0))C target=\(targetText)")
    }

    private func scheduleDescription(at date: Date) -> String {
        guard let entry = activeSchedule(config.schedule, now: minutesOfDay(date)) else {
            return "无定时规则"
        }
        let label: String
        switch entry.kind {
        case "auto": label = "系统自动"
        case "fixed": label = "固定 \(Int(entry.rpm ?? 0)) RPM"
        case "profile": label = config.profiles[entry.profile ?? ""]?.label ?? (entry.profile ?? "-")
        case "steps": label = "定时曲线"
        default: label = entry.kind
        }
        func clock(_ m: Int) -> String {
            String(format: "%02d:%02d", m / 60, m % 60)
        }
        return "\(clock(entry.start))–\(clock(entry.end)) \(label)"
    }

    var profilesPayload: ProfilesSnapshot {
        // IPC threads must not read `config`: hot reload mutates it on the
        // control thread. The snapshot is published under SharedState's lock.
        shared.currentProfilesSnapshot() ?? initialProfiles
    }
}
