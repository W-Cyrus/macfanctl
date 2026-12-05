import Foundation
import Darwin

let controlSocketPath = "/var/run/macfanctl.sock"
let maximumControlFrame = 256 * 1024

public struct ControlFailure: LocalizedError {
    let code: String
    let message: String
    public var errorDescription: String? { message }

    public var response: [String: Any] { ["ok": false, "code": code, "error": message] }
}

func wireObject<T: Encodable>(_ value: T) throws -> Any {
    let encoder = JSONEncoder()
    encoder.keyEncodingStrategy = .convertToSnakeCase
    return try JSONSerialization.jsonObject(with: encoder.encode(value))
}

func wireDecode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode(type, from: JSONSerialization.data(withJSONObject: object))
}

func readSocketFrame(_ fd: Int32) -> Data? {
    var frame = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while frame.count <= maximumControlFrame {
        let count = recv(fd, &buffer, buffer.count, 0)
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { return nil }
        let chunk = buffer.prefix(count)
        let line = chunk.prefix(while: { $0 != 10 })
        guard frame.count + line.count <= maximumControlFrame else { return nil }
        frame.append(contentsOf: line)
        if line.count != chunk.count { return frame }
    }
    return nil
}

public struct DaemonClient {
    let path: String

    public init() { path = controlSocketPath }
    init(path: String) { self.path = path }

    public func request(_ object: [String: Any], timeout: Int = 5) throws -> [String: Any] {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlFailure(code: "socket_error", message: "Could not open control socket") }
        defer { close(fd) }
        var timeoutValue = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeoutValue, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeoutValue, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { throw ControlFailure(code: "socket_error", message: "Socket path too long") }
        path.withCString { source in
            withUnsafeMutableBytes(of: &address.sun_path) { bytes in
                _ = strncpy(bytes.baseAddress!.assumingMemoryBound(to: CChar.self), source, capacity - 1)
            }
        }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let denied = errno == EACCES || errno == EPERM
            throw ControlFailure(code: denied ? "permission_denied" : "offline",
                                 message: denied ? "Control requires a local administrator account" : "Background service is unavailable")
        }

        var data = try JSONSerialization.data(withJSONObject: object)
        guard data.count <= maximumControlFrame else {
            throw ControlFailure(code: "invalid_request", message: "Control request exceeds 256 KiB")
        }
        data.append(10)
        let sent = data.withUnsafeBytes { bytes -> Bool in
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.send(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
        guard sent, let reply = readSocketFrame(fd),
              let response = try? JSONSerialization.jsonObject(with: reply) as? [String: Any] else {
            throw ControlFailure(code: "no_response", message: "No valid reply. Read the current state before retrying.")
        }
        return response
    }

    func call(_ object: [String: Any], timeout: Int = 5) throws -> [String: Any] {
        let response = try request(object, timeout: timeout)
        guard response["ok"] as? Bool == true else {
            throw ControlFailure(code: response["code"] as? String ?? "rejected",
                                 message: response["error"] as? String ?? "The daemon rejected the request")
        }
        return response
    }
}
