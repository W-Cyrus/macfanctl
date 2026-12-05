import Foundation
import Darwin

// MARK: - Installed paths and labels

let daemonLabel = "com.local.macfanctl"
let watchdogLabel = "com.local.macfanctl.watchdog"
let daemonPlistPath = "/Library/LaunchDaemons/\(daemonLabel).plist"
let watchdogPlistPath = "/Library/LaunchDaemons/\(watchdogLabel).plist"
let daemonConfigPath = "/Library/Application Support/macfanctl/config.json"
let installedBinaryPath = "/usr/local/bin/macfanctl"
let consoleInstallPath = "/usr/local/share/macfanctl/console.html"
let socketPath = "/var/run/macfanctl.sock"
let heartbeatPath = "/var/run/macfanctl.heartbeat"
let controlTokenPath = "/var/run/macfanctl.token"
let lockPath = "/var/run/macfanctl.pid"
let watchdogLockPath = "/var/run/macfanctl.watchdog.pid"
let emergencyExitHysteresis = 2.0
let defaultLogPath = "/var/log/macfanctl.log"
let launchdLogPath = "/var/log/macfanctl.launchd.log"

// MARK: - Logging and process helpers

private let logPathLock = NSLock()
private var activeLogPath = defaultLogPath

/// Switch the application log file. The daemon writes this file itself instead
/// of relying on launchd's StandardOutPath so the path can change at runtime
/// and old rotations can be cleaned up.
func configureLogPath(_ path: String) {
    logPathLock.lock()
    activeLogPath = path
    logPathLock.unlock()
    ensureLogFile(path)
}

func currentLogPath() -> String {
    logPathLock.lock(); defer { logPathLock.unlock() }
    return activeLogPath
}

/// Only a regular, root-owned, singly-linked file may receive daemon output.
/// O_NONBLOCK keeps a FIFO from blocking the control thread before fstat can
/// reject it; it has no effect on regular files.
private func isSafeLogFD(_ fd: Int32) -> Bool {
    var st = stat()
    guard fstat(fd, &st) == 0 else { return false }
    return (st.st_mode & S_IFMT) == S_IFREG && st.st_uid == 0 && st.st_nlink == 1
}

private func ensureLogFile(_ path: String) {
    let fd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK, 0o644)
    guard fd >= 0 else { return }
    defer { close(fd) }
    guard isSafeLogFD(fd) else { return }
    fchmod(fd, 0o644)
}

/// Validate that the configured log file can actually be opened before the
/// console commits the settings. `O_NOFOLLOW` prevents a symlink swap, and the
/// fstat check rejects hardlinks, FIFOs and files not owned by root.
func verifyLogFileWritable(_ path: String) throws {
    let fd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK, 0o644)
    guard fd >= 0 else {
        throw ConfigError("log_path is not writable (errno \(errno)): \(path)")
    }
    defer { close(fd) }
    guard isSafeLogFD(fd) else {
        throw ConfigError("log_path must be a root-owned regular file with no hardlinks: \(path)")
    }
    fchmod(fd, 0o644)
}

private func appendLogLine(_ line: String, to path: String) {
    guard let data = line.data(using: .utf8) else { return }
    let fd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK, 0o644)
    guard fd >= 0 else { return }
    defer { close(fd) }
    guard isSafeLogFD(fd) else { return }
    _ = data.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return 0 }
        return write(fd, base, data.count)
    }
}

func log(_ message: String) {
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let line = "[\(df.string(from: Date()))] [\(getpid())] \(message)\n"
    appendLogLine(line, to: currentLogPath())
    // launchd captures stdout in a crash log; only echo to an interactive
    // terminal so `sudo macfanctl run` remains observable without duplicating
    // every line into the launchd file.
    if isatty(STDOUT_FILENO) != 0 {
        line.withCString { _ = fputs($0, stdout) }
    }
}

/// Rotate a log that grew past `maxBytes`. Rotation is only performed by the
/// process that owns the log file; launchd does not open this path anymore.
func rotateLogIfNeeded(_ path: String, maxBytes: Int = 8 * 1024 * 1024) {
    // Re-check the directory and file shape at rotation time; a path that was
    // safe at startup must not be rotated after its parent changed ownership.
    guard let safePath = try? validateLogPath(path) else { return }
    let fm = FileManager.default
    guard let attrs = try? fm.attributesOfItem(atPath: safePath),
          let size = attrs[.size] as? NSNumber,
          size.intValue > maxBytes else { return }
    let df = DateFormatter()
    df.dateFormat = "yyyyMMdd-HHmmss"
    let suffix = df.string(from: Date())
    let rotated = safePath + "." + suffix
    guard !fm.fileExists(atPath: rotated) else { return }
    do {
        try fm.moveItem(atPath: safePath, toPath: rotated)
        ensureLogFile(safePath)
        log("rotated log to \(rotated)")
    } catch {
        // Keep logging to the existing file if rotation fails.
    }
}

/// Delete rotated logs older than the retention window. Only files that match
/// exactly `<base>.<suffix>` are considered, and only regular files are
/// removed — the current log and symlinks are never touched.
@discardableResult
func cleanupOldLogs(_ path: String, retentionDays: Int) -> Int {
    guard retentionDays >= 1 else { return 0 }
    guard let safePath = try? validateLogPath(path) else { return 0 }
    let fm = FileManager.default
    let dir = (safePath as NSString).deletingLastPathComponent
    let base = (safePath as NSString).lastPathComponent
    guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return 0 }
    let cutoff = Date().addingTimeInterval(-Double(retentionDays) * 86400)
    var removed = 0
    for name in names where name.hasPrefix(base + ".") && name != base {
        // Only our own rotation shape is eligible: macfanctl.log.YYYYMMDD-HHMMSS.
        // A loose prefix match could delete an unrelated system log such as
        // system.log.0.gz that happens to share the prefix.
        let suffix = String(name.dropFirst(base.count + 1))
        guard suffix.range(of: "^[0-9]{8}-[0-9]{6}$", options: .regularExpression) != nil else {
            continue
        }
        let full = dir + "/" + name
        guard let attrs = try? fm.attributesOfItem(atPath: full),
              attrs[.type] as? FileAttributeType == .typeRegular,
              let modified = attrs[.modificationDate] as? Date,
              modified < cutoff else { continue }
        if (try? fm.removeItem(atPath: full)) != nil { removed += 1 }
    }
    return removed
}

func die(_ message: String, code: Int32 = 1) -> Never {
    // A failed write to a closed stderr must never raise an Objective-C
    // exception in the daemon; fputs is best-effort and never throws.
    "error: \(message)\n".withCString { _ = fputs($0, stderr) }
    exit(code)
}

func requireRoot() {
    if geteuid() != 0 {
        die("this command must run as root. Try: sudo macfanctl \(CommandLine.arguments.dropFirst().first ?? "run")")
    }
}

@discardableResult
func shell(_ path: String, _ args: [String]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run(); p.waitUntilExit(); return p.terminationStatus } catch { return -1 }
}

func shellCapture(_ path: String, _ args: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do {
        try p.run()
        p.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    } catch {
        return (-1, String(describing: error))
    }
}

func macsFanControlRunning() -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    p.arguments = ["-f", "Macs Fan Control.app/Contents/MacOS"]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run(); p.waitUntilExit(); return p.terminationStatus == 0 } catch { return false }
}

/// Copy a file into place with a same-directory temp + rename, so a failed
/// upgrade never leaves the installed path missing. The installed target is
/// explicitly owned by root:wheel: a root LaunchDaemon must never execute or
/// serve a file that the invoking user can rewrite.
func installFile(from source: String, to target: String, mode: Int = 0o755) throws {
    let fm = FileManager.default
    if let attrs = try? fm.attributesOfItem(atPath: target),
       attrs[.type] as? FileAttributeType == .typeSymbolicLink {
        throw ConfigError("refusing to replace symlink at \(target)")
    }
    let tmp = target + ".new-\(getpid())"
    try? fm.removeItem(atPath: tmp)
    do {
        try fm.copyItem(atPath: source, toPath: tmp)
        try fm.setAttributes([.posixPermissions: NSNumber(value: mode),
                              .ownerAccountID: 0,
                              .groupOwnerAccountID: 0],
                             ofItemAtPath: tmp)
        if fm.fileExists(atPath: target) {
            _ = try fm.replaceItemAt(URL(fileURLWithPath: target),
                                     withItemAt: URL(fileURLWithPath: tmp))
        } else {
            try fm.moveItem(atPath: tmp, toPath: target)
        }
        // replaceItemAt can preserve the old target's ownership/mode; enforce
        // the security attributes on the final path as well.
        try fm.setAttributes([.posixPermissions: NSNumber(value: mode),
                              .ownerAccountID: 0,
                              .groupOwnerAccountID: 0],
                             ofItemAtPath: target)
    } catch {
        try? fm.removeItem(atPath: tmp)
        throw error
    }
}

/// Enforce root:wheel ownership and an explicit mode on an installed file.
func secureRootFile(_ path: String, mode: Int) throws {
    try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: mode),
                                           .ownerAccountID: 0,
                                           .groupOwnerAccountID: 0],
                                          ofItemAtPath: path)
}

func heartbeatAge() -> Double? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: heartbeatPath),
          let date = attrs[.modificationDate] as? Date else { return nil }
    return Date().timeIntervalSince(date)
}

@discardableResult
func writeHeartbeat() -> Bool {
    let payload = "\(getpid()) \(Date().timeIntervalSince1970)\n"
    do {
        try payload.write(toFile: heartbeatPath, atomically: true, encoding: .utf8)
        return true
    } catch {
        return false
    }
}

// MARK: - Single-instance lock

final class ProcessLock {
    private var fd: Int32 = -1
    private let path: String

    init(path: String) { self.path = path }

    func acquire() -> Bool {
        fd = open(path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return false }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd); fd = -1
            return false
        }
        ftruncate(fd, 0)
        let pid = "\(getpid())\n"
        _ = pid.withCString { write(fd, $0, strlen($0)) }
        return true
    }

    func release() {
        if fd >= 0 {
            flock(fd, LOCK_UN)
            close(fd)
            fd = -1
        }
        // Keep the lock file: flock ownership is kernel-owned, and unlinking it
        // opens a close/unlink window where two processes can both "hold" a lock.
    }
}
