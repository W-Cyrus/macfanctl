import Foundation
import Darwin

/// Prevent a write to a disconnected client from raising SIGPIPE.
func setNoSIGPIPE(_ fd: Int32) {
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
}

/// Send the whole buffer, tolerating partial sends on a blocking socket.
func sendAll(_ fd: Int32, _ data: Data) {
    data.withUnsafeBytes { raw in
        guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
        var sent = 0
        while sent < data.count {
            let n = Darwin.send(fd, base + sent, data.count - sent, 0)
            if n <= 0 { break }
            sent += n
        }
    }
}

// MARK: - Unix socket control API

private struct OverrideRequest: Decodable {
    let mode: String
    let rpm: Double?
    let profile: String?
    let durationSeconds: Double?
    let label: String?

    func command(profiles: () -> ProfilesSnapshot) throws -> DaemonCommand {
        if let durationSeconds, !durationSeconds.isFinite || !(10...86400).contains(durationSeconds) {
            throw ControlFailure(code: "invalid_request", message: "duration_seconds must be 10..86400")
        }
        if let label, !(1...24).contains(label.count) || containsUnsafeScalars(label) ||
            label.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) ||
                CharacterSet.newlines.contains($0) }) {
            throw ControlFailure(code: "invalid_request", message: "label must be 1..24 characters without control or bidi characters")
        }

        let overrideMode: OverrideMode
        switch mode {
        case "fixed":
            guard let rpm, rpm.isFinite, (0...20000).contains(rpm) else {
                throw ControlFailure(code: "invalid_request", message: "fixed mode requires rpm in 0..20000")
            }
            overrideMode = .fixed(rpm)
        case "profile":
            guard let profile, profiles().profiles.contains(where: { $0.name == profile }) else {
                throw ControlFailure(code: "unknown_profile", message: "unknown profile")
            }
            overrideMode = .profile(profile)
        case "auto":
            overrideMode = .auto
        default:
            throw ControlFailure(code: "invalid_request", message: "mode must be fixed, profile or auto")
        }
        return .setOverride(overrideMode, duration: durationSeconds, label: label)
    }
}

final class UnixSocketServer {
    private let path: String
    private let shared: SharedState
    private let profiles: () -> ProfilesSnapshot
    private let configuration: ([String: Any]) -> [String: Any]
    private var fd: Int32 = -1
    private var _running = true
    private let stateLock = NSLock()
    private let securePermissions: Bool
    private let clientLimit = DispatchSemaphore(value: 16)
    private let acceptQueue = DispatchQueue(label: "macfanctl.socket.accept")
    private let clientQueue = DispatchQueue(label: "macfanctl.socket.clients", attributes: .concurrent)
    private var running: Bool { stateLock.lock(); defer { stateLock.unlock() }; return _running }

    init(path: String, shared: SharedState, profiles: @escaping () -> ProfilesSnapshot,
         securePermissions: Bool = true,
         configuration: @escaping ([String: Any]) -> [String: Any]) {
        self.path = path
        self.shared = shared
        self.profiles = profiles
        self.configuration = configuration
        self.securePermissions = securePermissions
    }

    func start() throws {
        unlink(path)
        let sock = socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else { throw ConfigError("socket() failed: \(errno)") }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard path.utf8.count < maxLen else {
            close(sock)
            throw ConfigError("socket path too long")
        }
        path.withCString { cstr in
            withUnsafeMutablePointer(to: &addr.sun_path) { p in
                let raw = UnsafeMutableRawPointer(p).assumingMemoryBound(to: CChar.self)
                strncpy(raw, cstr, maxLen - 1)
            }
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(sock, $0, size) }
        }
        guard bindResult == 0 else {
            let e = errno
            close(sock)
            throw ConfigError("bind(\(path)) failed: \(e)")
        }
        do {
            if securePermissions {
                guard let group = getgrnam("admin"), chown(path, 0, group.pointee.gr_gid) == 0,
                      chmod(path, 0o660) == 0 else {
                    throw ConfigError("could not restrict control socket ownership or permissions")
                }
            } else if chmod(path, 0o600) != 0 {
                throw ConfigError("could not restrict test socket permissions")
            }
            guard listen(sock, 16) == 0 else { throw ConfigError("listen failed: \(errno)") }
        } catch {
            close(sock)
            unlink(path)
            throw error
        }
        fd = sock
        log("control socket listening at \(path)")

        acceptQueue.async { [weak self] in
            guard let self = self else { return }
            let listenFD = sock
            while self.running {
                var clientAddr = sockaddr_un()
                var len = socklen_t(MemoryLayout<sockaddr_un>.size)
                let client = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(listenFD, $0, &len) }
                }
                if client < 0 {
                    if errno == EINTR { continue }
                    if !self.running { break }
                    // A transient descriptor shortage (EMFILE/ENFILE) must not
                    // permanently stop the control socket.
                    log("socket accept failed (\(errno)); retrying")
                    Thread.sleep(forTimeInterval: 0.2)
                    continue
                }
                if self.clientLimit.wait(timeout: .now()) == .success {
                    self.clientQueue.async {
                        defer { self.clientLimit.signal() }
                        self.handleClient(client)
                    }
                } else {
                    close(client) // shed load instead of exhausting descriptors
                }
            }
        }
    }

    func stop() {
        stateLock.lock(); _running = false; stateLock.unlock()
        if fd >= 0 { shutdown(fd, SHUT_RDWR); close(fd); fd = -1 }
        unlink(path)
    }

    private func handleClient(_ client: Int32) {
        defer { close(client) }
        setNoSIGPIPE(client)
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        guard let data = readSocketFrame(client),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cmd = obj["cmd"] as? String else {
            sendJSON(client, ["ok": false, "code": "invalid_request", "error": "Invalid or oversized request"])
            return
        }

        switch cmd {
        case "status":
            sendJSON(client, observedStatus())
        case "profiles":
            sendJSON(client, ["ok": true, "profiles": encodeObject(profiles())])
        case "set-profile":
            guard let name = obj["name"] as? String,
                  profiles().profiles.contains(where: { $0.name == name }) else {
                sendJSON(client, ["ok": false, "code": "unknown_profile", "error": "unknown profile"])
                return
            }
            shared.enqueue(.setProfile(name))
            sendAccepted(client)
        case "set-override":
            do {
                let request = try wireDecode(OverrideRequest.self, obj)
                shared.enqueue(try request.command(profiles: profiles))
                sendAccepted(client)
            } catch let failure as ControlFailure {
                sendJSON(client, failure.response)
            } catch {
                sendJSON(client, ["ok": false, "code": "invalid_request", "error": "Invalid override arguments"])
            }
        case "clear-override":
            shared.enqueue(.clearOverride)
            sendAccepted(client)
        case "restore-auto":
            shared.enqueue(.restoreAuto)
            sendAccepted(client)
        case "resume":
            shared.enqueue(.resume)
            sendAccepted(client)
        case "follow-schedule":
            shared.enqueue(.followSchedule)
            sendAccepted(client)
        case "policy-get", "policy-validate", "policy-save", "settings-get", "settings-save":
            sendJSON(client, configuration(obj))
        default:
            sendJSON(client, ["ok": false, "error": "unknown command"])
        }
    }

    private func observedStatus() -> [String: Any] {
        let status = shared.currentSnapshot()
        let stale = Date().timeIntervalSince1970 - status.timestamp >= max(6, status.poll * 3)
        let availability = status.running ? (stale ? "stale" : "online") : "offline"
        return ["ok": true, "availability": availability, "status": encodeObject(status)]
    }

    private func sendAccepted(_ client: Int32) {
        var reply = observedStatus()
        reply["accepted"] = true
        sendJSON(client, reply)
    }

    private func encodeObject<T: Encodable>(_ value: T) -> Any {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(value),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        return obj
    }

    private func sendJSON(_ client: Int32, _ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(0x0A)
        sendAll(client, data)
    }
}
