import Foundation
import Darwin

func socketQuery(_ object: [String: Any], timeout: Double = 2.0) -> [String: Any]? {
    try? DaemonClient().request(object, timeout: Int(timeout))
}

// MARK: - Read-only snapshot

func directSnapshot(configPath: String?) -> StatusSnapshot {
    guard let smc = SMCDevice() else { return .stopped() }
    guard let (raw, path) = try? loadConfig(explicit: configPath) else { return .stopped() }
    let cfg: RuntimeConfig
    do { cfg = try RuntimeConfig.from(raw) } catch { return .stopped() }

    let fans = smc.fans(cfg.fanIndices)
    let cpuKeys = smc.resolveCPUSensors(prefixes: cfg.cpuPrefixes).keys
    let gpuKeys = smc.resolveGPUSensors(prefixes: cfg.gpuPrefixes).keys
    let (_, rawCpuSamples) = smc.temperature(keys: cpuKeys, mode: cfg.sensorMode)
    let (cpu, cpuSamples) = SMCDevice.filterPowerGatedCPU(
        samples: rawCpuSamples, mode: cfg.sensorMode)
    let (_, rawGpuSamples) = smc.temperature(keys: gpuKeys, mode: cfg.sensorMode)
    let (gpuFiltered, gpuSamples) = SMCDevice.filterPowerGatedGPU(
        samples: rawGpuSamples, cpu: cpu, mode: cfg.sensorMode)
    let gpu = gpuKeys.isEmpty ? nil : gpuFiltered
    let overall = [cpu, gpu].compactMap { $0 }.max()

    var mode = "auto"
    var modeLabel = "系统自动"
    var profileName = cfg.activeProfile
    var target: Double?
    var inlineProfile: RuntimeProfile?
    var scheduleText = "无定时规则"

    if let t = overall, t >= cfg.emergencyC {
        mode = "emergency"; modeLabel = "紧急满转"
        target = fans.map { $0.maxRPM }.max()
    } else if let entry = activeSchedule(cfg.schedule, now: minutesOfDay()) {
        func clock(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }
        scheduleText = "\(clock(entry.start))–\(clock(entry.end))"
        switch entry.kind {
        case "auto": mode = "auto"; modeLabel = "系统自动"
        case "fixed": mode = "fixed"; modeLabel = "固定转速"; target = entry.rpm
        case "profile":
            profileName = entry.profile ?? cfg.activeProfile
            mode = "profile"; modeLabel = cfg.strategy == "step" ? "阶梯控制" : "曲线控制"
        case "steps":
            if let steps = entry.steps {
                let p = RuntimeProfile(name: "schedule", label: "定时曲线", steps: steps, autoBelowC: cfg.autoBelowC)
                inlineProfile = p
                profileName = p.name
                target = staticProfileTarget(p, temp: overall ?? 0, strategy: cfg.strategy)
                mode = target == nil ? "auto" : "profile"
                modeLabel = target == nil ? "系统自动" : (cfg.strategy == "step" ? "阶梯控制" : "曲线控制")
            }
        default: break
        }
    } else {
        mode = "profile"; modeLabel = cfg.strategy == "step" ? "阶梯控制" : "曲线控制"
    }

    let profile = inlineProfile ?? cfg.profiles[profileName]
    let control = cfg.control(for: profile)
    if mode == "profile", let t = overall, let profile {
        target = staticProfileTarget(profile, temp: t, strategy: control.strategy)
        if target == nil { mode = "auto"; modeLabel = "系统自动" }
        else { modeLabel = control.strategy == "step" ? "阶梯控制" : "曲线控制" }
    }

    return StatusSnapshot(
        running: false,
        timestamp: Date().timeIntervalSince1970,
        uptime: 0,
        mode: mode,
        modeLabel: modeLabel,
        profile: profileName,
        profileLabel: profile?.label ?? profileName,
        schedule: scheduleText,
        tempCPU: cpu,
        tempGPU: gpu,
        tempOverall: overall,
        targetRPM: target,
        fans: fans.map { smc.fanSnapshot($0) },
        cpuSensorCount: cpuKeys.count,
        gpuSensorCount: gpuKeys.count,
        configPath: path,
        poll: cfg.poll,
        autoOverride: false,
        cpuReadings: cpuSamples.map { SensorReading(key: $0.0, value: $0.1) },
        gpuReadings: gpuSamples.map { SensorReading(key: $0.0, value: $0.1) },
        profileOverride: false,
        activeProfile: cfg.activeProfile,
        effectiveSteps: mode == "profile" ? profile?.steps : nil,
        effectiveStrategy: mode == "profile" ? control.strategy : nil,
        stepIndex: nil)
}

func decodeStatus(_ object: Any) -> StatusSnapshot? {
    guard JSONSerialization.isValidJSONObject(object),
          let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
    return try? JSONDecoder().decode(StatusSnapshot.self, from: data)
}

// MARK: - Commands

/// True when another process currently holds the daemon's single-instance
/// lock. Used on fail-closed paths to avoid resetting a healthy running daemon
/// just because an unrelated command was given a bad config path.
func daemonLockIsHeld() -> Bool {
    let fd = open(lockPath, O_CREAT | O_RDWR, 0o644)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    if flock(fd, LOCK_EX | LOCK_NB) == 0 {
        flock(fd, LOCK_UN)
        return false
    }
    return errno == EWOULDBLOCK
}

/// Restore every fan the SMC reports, without depending on readable min/max
/// ranges. Used on fail-closed paths where guessing a range would be unsafe.
func forceAllFansAuto(_ smc: SMCDevice) -> Int {
    let count = min(max(smc.fanCount, 0), 10)
    var failures = 0
    for i in 0..<count {
        if smc.setFanMode(i, 0) != 0 { failures += 1 }
    }
    return failures
}

func commandRun(explicitConfig: String?, force: Bool, once: Bool) {
    requireRoot()
    umask(0o077)
    if !force && macsFanControlRunning() {
        die("Macs Fan Control is running and will fight over the SMC. Quit it first, or pass --force.")
    }

    let raw: Config
    let path: String
    do {
        (raw, path) = try loadConfig(explicit: explicitConfig)
    } catch {
        // Only fail closed when no healthy daemon is already controlling the
        // fans. A bad ad-hoc `run --config` must not reset a running service.
        if !daemonLockIsHeld(), let smc = SMCDevice() { _ = forceAllFansAuto(smc) }
        die("cannot load config: \(error)")
    }
    let runtime: RuntimeConfig
    do {
        runtime = try RuntimeConfig.from(raw)
    } catch {
        if !daemonLockIsHeld(), let smc = SMCDevice() { _ = forceAllFansAuto(smc) }
        die("invalid config \(path): \(error)")
    }

    guard let smc = SMCDevice() else { die("cannot open AppleSMC (root required)") }
    let shared = SharedState()

    let engine: Engine
    do {
        engine = try Engine(smc: smc, config: runtime, configPath: path, shared: shared)
    } catch {
        if !daemonLockIsHeld() { _ = forceAllFansAuto(smc) }
        die("cannot start engine: \(error)")
    }

    // Take the instance lock before binding the Unix/HTTP sockets. Otherwise a
    // second `run` can unlink the live daemon's socket before noticing the lock.
    guard engine.acquireLock() else {
        die("another macfanctl daemon is already running")
    }
    engine.publishConfigSnapshot()

    // The daemon writes its own log file so the console can change the path
    // without editing launchd plists. Do this only after the instance lock is
    // held so a second `run` cannot rotate the live daemon's log.
    configureLogPath(runtime.logPath)
    rotateLogIfNeeded(runtime.logPath)
    if runtime.logCleanup {
        _ = cleanupOldLogs(runtime.logPath, retentionDays: runtime.logRetentionDays)
    }

    installSignalHandlers(shared)

    if once {
        engine.runOnce()
        return
    }

    let configuration = ConfigurationService(shared: shared, configPath: path,
                                             runningConfiguration: { engine.config },
                                             adopt: engine.adoptConfiguration)
    let socketServer = UnixSocketServer(path: socketPath, shared: shared,
                                        profiles: { engine.profilesPayload },
                                        configuration: configuration.request)
    do {
        try socketServer.start()
    } catch {
        log("warning: control socket unavailable: \(error)")
    }

    engine.run()
    socketServer.stop()
}

func installSignalHandlers(_ shared: SharedState) {
    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    signal(SIGHUP, SIG_IGN)
    let queue = DispatchQueue(label: "macfanctl.signals")
    for sig in [SIGINT, SIGTERM, SIGHUP] {
        signal(sig, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
        source.setEventHandler { shared.requestStop() }
        source.resume()
        signalSources.append(source)
    }
}

var signalSources: [DispatchSourceSignal] = []

func commandWatchdog(explicitConfig: String?) {
    requireRoot()
    let lock = ProcessLock(path: watchdogLockPath)
    guard lock.acquire() else {
        log("watchdog already running; exiting")
        return
    }
    defer { lock.release() }
    // Best-effort: the watchdog should write to the configured log, but a
    // malformed config must never prevent it from restoring the fans.
    if let (raw, _) = try? loadConfig(explicit: explicitConfig),
       let cfg = try? RuntimeConfig.from(raw) {
        configureLogPath(cfg.logPath)
    }
    guard let smc = SMCDevice() else { die("cannot open AppleSMC (root required)") }

    log("watchdog started; heartbeat threshold 30s")
    Thread.sleep(forTimeInterval: 10)
    var lastConfigRefresh = Date()
    while true {
        // Follow a log_path changed by the console without restarting the
        // watchdog. A malformed interim config keeps the previous path.
        if abs(Date().timeIntervalSince(lastConfigRefresh)) > 60 {
            lastConfigRefresh = Date()
            if let (raw, _) = try? loadConfig(explicit: explicitConfig),
               let cfg = try? RuntimeConfig.from(raw) {
                configureLogPath(cfg.logPath)
            }
        }
        let age = heartbeatAge()
        if age == nil || age! > 30 || age! < -30 {
            // Use FNum, not fan ranges: a failed min/max read must not prevent
            // the watchdog from releasing a fan that is still in manual mode.
            let count = min(max(smc.fanCount, 0), 10)
            var needRestore = false
            for i in 0..<count {
                // A failed mode read must not be treated as "already auto".
                if let mode = smc.fanMode(i), mode == 0 { continue }
                needRestore = true
            }
            if needRestore {
                let failures = forceAllFansAuto(smc)
                let ageText = age.map { String(format: "%.0f", $0) } ?? "missing"
                log("watchdog: heartbeat \(ageText)s, restored system auto (\(failures) write failures)")
            }
        }
        Thread.sleep(forTimeInterval: 5)
    }
}

// MARK: - Plists

func mainPlistXML() -> String {
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>Label</key><string>\(daemonLabel)</string>
        <key>ProgramArguments</key>
        <array>
            <string>\(installedBinaryPath)</string>
            <string>run</string>
            <string>--config</string>
            <string>\(daemonConfigPath)</string>
        </array>
        <key>RunAtLoad</key><true/>
        <key>KeepAlive</key><false/>
        <key>ProcessType</key><string>Background</string>
        <key>StandardOutPath</key><string>\(launchdLogPath)</string>
        <key>StandardErrorPath</key><string>\(launchdLogPath)</string>
    </dict>
    </plist>
    """
}

func watchdogPlistXML() -> String {
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>Label</key><string>\(watchdogLabel)</string>
        <key>ProgramArguments</key>
        <array>
            <string>\(installedBinaryPath)</string>
            <string>watchdog</string>
            <string>--config</string>
            <string>\(daemonConfigPath)</string>
        </array>
        <key>RunAtLoad</key><true/>
        <key>KeepAlive</key><true/>
        <key>ThrottleInterval</key><integer>10</integer>
        <key>ProcessType</key><string>Background</string>
        <key>StandardOutPath</key><string>\(launchdLogPath)</string>
        <key>StandardErrorPath</key><string>\(launchdLogPath)</string>
    </dict>
    </plist>
    """
}

/// Wait until no process holds the daemon lock. This closes the upgrade race
/// where the old process's exit cleanup could unlink the new process's socket
/// or heartbeat after launchd has already started the replacement.
func waitForLockRelease(_ path: String, timeout: Double = 8) -> Bool {
    let fd = open(path, O_CREAT | O_RDWR, 0o644)
    guard fd >= 0 else { return true }
    defer { close(fd) }
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            flock(fd, LOCK_UN)
            return true
        }
        Thread.sleep(forTimeInterval: 0.2)
    }
    return false
}

func bootstrapWithRetry(_ label: String, plist: String, waitLock path: String? = nil) -> Bool {
    shell("/bin/launchctl", ["bootout", "system/\(label)"])
    if let path = path {
        _ = waitForLockRelease(path)
    }
    for _ in 0..<8 {
        Thread.sleep(forTimeInterval: 0.75)
        let rc = shell("/bin/launchctl", ["bootstrap", "system", plist])
        if rc == 0 {
            shell("/bin/launchctl", ["enable", "system/\(label)"])
            return true
        }
    }
    return false
}

/// Ask any running daemon (including one started manually from a terminal) to
/// hand the fans back before we replace its files.
func requestRunningDaemonAuto() {
    if let response = socketQuery(["cmd": "restore-auto"]), (response["ok"] as? Bool) == true {
        Thread.sleep(forTimeInterval: 0.3)
    }
}

/// Stop a manually started daemon (not managed by launchd) before uninstalling.
/// The PID file alone is not trusted: verify the executable path first so a
/// recycled PID can never cause us to signal an unrelated process.
func stopManualDaemonIfNeeded() {
    guard let text = try? String(contentsOfFile: lockPath, encoding: .utf8),
          let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 else { return }
    var buffer = [CChar](repeating: 0, count: 4096)
    let length = buffer.withUnsafeMutableBytes { raw -> Int32 in
        proc_pidpath(pid, raw.baseAddress, UInt32(raw.count))
    }
    guard length > 0 else { return }
    let path = String(cString: buffer)
    guard path == installedBinaryPath || path.hasSuffix("/build/macfanctl") else { return }
    kill(pid, SIGTERM)
    for _ in 0..<30 {
        if kill(pid, 0) != 0 { break }
        Thread.sleep(forTimeInterval: 0.1)
    }
}

func preflightHardware(_ cfg: RuntimeConfig, smc: SMCDevice, configPath: String) {
    guard !smc.fans(cfg.fanIndices).isEmpty else {
        die("no controllable fans for fan_indices \(cfg.fanIndices ?? []); this Mac may be fanless")
    }
    let resolution = smc.resolveCPUSensors(prefixes: cfg.cpuPrefixes)
    guard !resolution.keys.isEmpty,
          smc.temperature(keys: resolution.keys, mode: "max").value != nil else {
        die("no CPU temperature sensors matched \(cfg.cpuPrefixes). Run \"macfanctl probe\" and edit \"sensors\" in \(configPath) for this Mac model.")
    }
    if let fallback = resolution.fallbackPrefixes {
        print("note: configured CPU sensors \(cfg.cpuPrefixes) not found; using fallback \(fallback)")
    }
    let gpuResolution = smc.resolveGPUSensors(prefixes: cfg.gpuPrefixes)
    if let fallback = gpuResolution.fallbackPrefixes {
        print("note: configured GPU sensors \(cfg.gpuPrefixes) not found; using fallback \(fallback)")
    }
}

func commandInstall(explicitConfig: String?) {
    requireRoot()
    let fm = FileManager.default
    try? fm.createDirectory(atPath: "/usr/local/bin", withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: (daemonConfigPath as NSString).deletingLastPathComponent,
                             withIntermediateDirectories: true)

    if let src = explicitConfig, src != daemonConfigPath {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: src)) else {
            die("cannot read config \(src)")
        }
        do {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let raw = try decoder.decode(Config.self, from: data)
            let cfg = try RuntimeConfig.from(raw)
            guard let smc = SMCDevice() else { die("cannot open AppleSMC (root required)") }
            // Validate against this Mac *before* overwriting a working config.
            preflightHardware(cfg, smc: smc, configPath: src)
        } catch {
            die("refusing to install invalid config \(src): \(error)")
        }
        do {
            try data.write(to: URL(fileURLWithPath: daemonConfigPath), options: .atomic)
            try secureRootFile(daemonConfigPath, mode: 0o644)
        } catch { die("cannot write \(daemonConfigPath): \(error)") }
        print("copied config \(src) -> \(daemonConfigPath)")
    } else if fm.fileExists(atPath: daemonConfigPath) {
        // Do not replace a user-customized config, but refuse to install a
        // daemon that would immediately fail closed on an invalid one.
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: daemonConfigPath))
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let raw = try decoder.decode(Config.self, from: data)
            _ = try RuntimeConfig.from(raw)
            try secureRootFile(daemonConfigPath, mode: 0o644)
        } catch {
            die("existing config \(daemonConfigPath) is invalid or not writable: \(error). Fix it or run uninstall --purge.")
        }
    } else {
        do {
            try Config.defaultJSON().write(toFile: daemonConfigPath, atomically: true, encoding: .utf8)
            try secureRootFile(daemonConfigPath, mode: 0o644)
        } catch { die("cannot write default config: \(error)") }
        print("wrote default config -> \(daemonConfigPath)")
    }

    // Hardware preflight after the final config is known. Refuse to install a
    // daemon that would immediately fail closed because this Mac has no
    // controllable fans or none of the configured sensor keys match.
    guard let smc = SMCDevice() else { die("cannot open AppleSMC (root required)") }
    let installedRaw: Config
    do { (installedRaw, _) = try loadConfig(explicit: daemonConfigPath) }
    catch { die("cannot load \(daemonConfigPath): \(error)") }
    let installedCfg: RuntimeConfig
    do { installedCfg = try RuntimeConfig.from(installedRaw) }
    catch { die("invalid config \(daemonConfigPath): \(error)") }
    preflightHardware(installedCfg, smc: smc, configPath: daemonConfigPath)

    // Only hand the fans back once the install is known to be viable.
    requestRunningDaemonAuto()

    // Use the process's own executable. Bundle.main.executablePath would point at
    // the enclosing menu bar app when this CLI lives in Contents/Resources, which
    // would install the wrong binary as the root daemon.
    let invokedBinary = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
    let sourceBinary = FileManager.default.isExecutableFile(atPath: invokedBinary)
        ? invokedBinary
        : (Bundle.main.executablePath ?? invokedBinary)
    if sourceBinary != installedBinaryPath {
        do {
            try installFile(from: sourceBinary, to: installedBinaryPath, mode: 0o755)
        } catch {
            die("cannot install binary to \(installedBinaryPath): \(error)")
        }
    }
    print("binary -> \(installedBinaryPath)")

    do {
        try mainPlistXML().write(toFile: daemonPlistPath, atomically: true, encoding: .utf8)
        try watchdogPlistXML().write(toFile: watchdogPlistPath, atomically: true, encoding: .utf8)
        for path in [daemonPlistPath, watchdogPlistPath] {
            try fm.setAttributes([.posixPermissions: NSNumber(value: 0o644),
                                  .ownerAccountID: 0, .groupOwnerAccountID: 0],
                                 ofItemAtPath: path)
        }
    } catch {
        die("cannot write launchd plists: \(error)")
    }

    // Bring the watchdog up first: if the main bootstrap fails, the watchdog
    // remains available to restore system auto when the old heartbeat goes stale.
    // A manually started daemon is not affected by launchctl bootout.
    stopManualDaemonIfNeeded()
    let watchdogOK = bootstrapWithRetry(watchdogLabel, plist: watchdogPlistPath, waitLock: watchdogLockPath)
    if !watchdogOK { log("warning: watchdog failed to start") }
    let mainOK = bootstrapWithRetry(daemonLabel, plist: daemonPlistPath, waitLock: lockPath)
    if !mainOK { die("launchctl bootstrap failed for \(daemonLabel)") }

    print("daemon:    \(daemonPlistPath)")
    print("watchdog:  \(watchdogPlistPath)")
    print("logs:      \(installedCfg.logPath)")
    for obsolete in [consoleInstallPath, controlTokenPath] { try? fm.removeItem(atPath: obsolete) }
}

func commandUninstall(purge: Bool) {
    requireRoot()
    // A manually started daemon is not managed by launchd; ask it to hand the
    // fans back before we remove its files, otherwise it would re-apply its
    // last target after the direct restore below.
    requestRunningDaemonAuto()
    shell("/bin/launchctl", ["bootout", "system/\(daemonLabel)"])
    shell("/bin/launchctl", ["bootout", "system/\(watchdogLabel)"])
    stopManualDaemonIfNeeded()
    _ = waitForLockRelease(lockPath, timeout: 5)
    for path in [daemonPlistPath, watchdogPlistPath, installedBinaryPath,
                 consoleInstallPath, socketPath, heartbeatPath, lockPath, watchdogLockPath,
                 controlTokenPath] {
        try? FileManager.default.removeItem(atPath: path)
    }
    var restoreFailures = -1
    if let smc = SMCDevice() {
        restoreFailures = forceAllFansAuto(smc)
        if restoreFailures > 0 { log("uninstall restore had \(restoreFailures) failed write(s)") }
    }
    if purge {
        try? FileManager.default.removeItem(atPath: daemonConfigPath)
        print("purged config")
    }
    if restoreFailures == 0 {
        print("uninstalled; fans restored to system auto")
    } else if restoreFailures > 0 {
        print("uninstalled; WARNING: \(restoreFailures) fan restore write(s) failed")
        exit(2)
    } else {
        print("uninstalled; WARNING: could not open AppleSMC to verify fan restore")
        exit(2)
    }
}

func commandRestore() {
    requireRoot()
    if let response = socketQuery(["cmd": "restore-auto"]), (response["ok"] as? Bool) == true {
        print("asked the running daemon to restore system auto")
        return
    }
    guard let smc = SMCDevice() else { die("cannot open AppleSMC") }
    let failures = forceAllFansAuto(smc)
    print(failures == 0 ? "fans restored to system auto" : "restore had \(failures) failed write(s)")
    if failures > 0 { exit(2) }
}

func commandStatus(explicitConfig: String?, json: Bool) {
    var snapshot: StatusSnapshot
    var served = false
    if let response = socketQuery(["cmd": "status"]),
       let statusObj = response["status"],
       let decoded = decodeStatus(statusObj) {
        snapshot = decoded
        served = true
    } else {
        snapshot = directSnapshot(configPath: explicitConfig)
    }

    if json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(snapshot) {
            print(String(data: data, encoding: .utf8)!)
        }
        return
    }

    print("Config: \(snapshot.configPath)")
    print("Daemon: \(served ? "running" : "not running")")
    if served {
        print("Mode:   \(snapshot.modeLabel)  profile=\(snapshot.profileLabel) (\(snapshot.profile))")
        print("Schedule: \(snapshot.schedule)")
    }
    let cpuText = snapshot.tempCPU.map { String(format: "%.1f °C", $0) } ?? "-"
    let gpuText = snapshot.tempGPU.map { String(format: "%.1f °C", $0) } ?? "-"
    let overallText = snapshot.tempOverall.map { String(format: "%.1f °C", $0) } ?? "-"
    print("Temp:   CPU \(cpuText)  GPU \(gpuText)  overall \(overallText)")
    if let target = snapshot.targetRPM {
        print(String(format: "Target: %.0f RPM%@", target, served ? "" : " (preview)"))
    }
    print("Fans:")
    for fan in snapshot.fans {
        print(String(format: "  F%d  actual=%5.0f  target=%5.0f  min=%5.0f  max=%5.0f  mode=%@",
                     fan.index, fan.actual, fan.target, fan.minRPM, fan.maxRPM,
                     fan.mode == 1 ? "manual" : "auto"))
    }
    print("Sensors: \(snapshot.cpuSensorCount) CPU, \(snapshot.gpuSensorCount) GPU")
}

func commandProfiles(explicitConfig: String?, json: Bool) {
    let raw: Config
    do { (raw, _) = try loadConfig(explicit: explicitConfig) }
    catch { die("cannot load config: \(error)") }
    let cfg: RuntimeConfig
    do { cfg = try RuntimeConfig.from(raw) } catch { die("invalid config: \(error)") }
    let payload = makeProfilesSnapshot(cfg, active: cfg.activeProfile)
    if json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(payload) {
            print(String(data: data, encoding: .utf8)!)
        }
        return
    }
    print("Active: \(cfg.activeProfile)")
    for p in payload.profiles {
        print("\(p.name)  \(p.label)  auto_below=\(p.autoBelowC)°C")
        for s in p.steps {
            print(String(format: "  >= %5.1f °C -> %5.0f RPM", s.temp, s.rpm))
        }
    }
}

func commandProbe() {
    guard let smc = SMCDevice() else { die("cannot open AppleSMC") }
    let fans = smc.fans(nil)
    print("fans=\(fans.count)")
    for fan in fans {
        print(String(format: "F%d min=%.0f max=%.0f actual=%.0f target=%.0f mode=%d",
                     fan.index, fan.minRPM, fan.maxRPM,
                     smc.read("F\(fan.index)Ac") ?? -1,
                     smc.read("F\(fan.index)Tg") ?? -1,
                     Int(smc.fanMode(fan.index) ?? 255)))
    }
    let cpuResolution = smc.resolveCPUSensors(prefixes: defaultCPUSensorPrefixes)
    let gpuResolution = smc.resolveGPUSensors(prefixes: defaultGPUSensorPrefixes)
    let gpu = gpuResolution.keys
    print("cpu prefixes=\(cpuResolution.matchedPrefixes) sensors=\(cpuResolution.keys.count) gpu prefixes=\(gpuResolution.matchedPrefixes) sensors=\(gpu.count)")
    let (_, rawCpuSamples) = smc.temperature(keys: cpuResolution.keys, mode: "max")
    let (cpuTemp, cpuSamples) = SMCDevice.filterPowerGatedCPU(samples: rawCpuSamples, mode: "max")
    let (_, rawGpuSamples) = smc.temperature(keys: gpu, mode: "max")
    let (gpuTemp, gpuSamples) = SMCDevice.filterPowerGatedGPU(samples: rawGpuSamples, cpu: cpuTemp, mode: "max")
    print(String(format: "cpu max=%.2f  gpu max=%.2f", cpuTemp ?? -1, gpuTemp ?? -1))
    for (k, v) in cpuSamples.sorted(by: { $0.1 > $1.1 }).prefix(4) {
        print(String(format: "  %@ = %.2f", k, v))
    }
    for (k, v) in gpuSamples.sorted(by: { $0.1 > $1.1 }).prefix(4) {
        print(String(format: "  %@ = %.2f", k, v))
    }
}

func commandVersion() {
    print("macfanctl 0.8.1")
    print("Author: W-Cyrus")
}
