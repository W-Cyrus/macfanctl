import Foundation
import Darwin

func runControlCLI(_ arguments: [String]) -> Never {
    let usage = """
    macfanctl control status | set-profile ID | follow-schedule | restore-auto | resume
    macfanctl control set-override --rpm RPM [--duration SEC] [--label TEXT]
    macfanctl control set-override --profile ID [--duration SEC] [--label TEXT]
    macfanctl control clear-override
    macfanctl control policy get
    macfanctl control policy validate|save --file PATH
    Add --json for a machine-readable reply. Use --file - to read standard input.
    """
    if arguments == ["--help"] || arguments == ["-h"] { print(usage); exit(0) }
    let jsonFlags = arguments.indices.filter { index in
        arguments[index] == "--json" &&
            !(index > 0 && arguments.first == "set-override" && arguments[index - 1] == "--label")
    }
    let json = !jsonFlags.isEmpty
    let args = arguments.indices.filter { !jsonFlags.contains($0) }.map { arguments[$0] }
    let client = DaemonClient()
    let response: [String: Any]
    do {
        var request: [String: Any]
        switch args.first {
        case "status", "follow-schedule", "restore-auto", "resume", "clear-override":
            guard args.count == 1 else { throw ControlFailure(code: "usage", message: usage) }
            request = ["cmd": args[0]]
        case "set-profile" where args.count == 2:
            request = ["cmd": "set-profile", "name": args[1]]
        case "set-override":
            request = try overrideCLIRequest(Array(args.dropFirst()), usage: usage)
        case "policy" where args == ["policy", "get"]:
            request = ["cmd": "policy-get"]
        case "policy" where args.count == 4 && ["validate", "save"].contains(args[1]) && args[2] == "--file":
            let handle = try args[3] == "-" ? FileHandle.standardInput : FileHandle(forReadingFrom: URL(fileURLWithPath: args[3]))
            defer { if args[3] != "-" { try? handle.close() } }
            var data = Data()
            while data.count <= maximumControlFrame {
                guard let chunk = try handle.read(upToCount: min(8192, maximumControlFrame + 1 - data.count)),
                      !chunk.isEmpty else { break }
                data.append(chunk)
            }
            guard data.count <= maximumControlFrame,
                  let document = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ControlFailure(code: "invalid_request", message: "Expected a policy JSON object up to 256 KiB")
            }
            request = document
            request["cmd"] = "policy-" + args[1]
        default:
            throw ControlFailure(code: "usage", message: usage)
        }
        response = try client.request(request)
    } catch let failure as ControlFailure {
        if json, let data = try? JSONSerialization.data(withJSONObject: failure.response, options: .sortedKeys) {
            print(String(decoding: data, as: UTF8.self))
        } else { fputs(failure.message + "\n", stderr) }
        exit(1)
    } catch {
        let failure = ControlFailure(code: "invalid_request", message: error.localizedDescription)
        if json, let data = try? JSONSerialization.data(withJSONObject: failure.response, options: .sortedKeys) {
            print(String(decoding: data, as: UTF8.self))
        } else { fputs(failure.message + "\n", stderr) }
        exit(1)
    }
    let success = response["ok"] as? Bool == true
    if json || success {
        if let data = try? JSONSerialization.data(withJSONObject: response, options: [.prettyPrinted, .sortedKeys]) {
            print(String(decoding: data, as: UTF8.self))
        }
    } else {
        fputs((response["error"] as? String ?? "Request rejected") + "\n", stderr)
    }
    exit(success ? 0 : 1)
}

private func overrideCLIRequest(_ args: [String], usage: String) throws -> [String: Any] {
    let invalidUsage = ControlFailure(code: "usage", message: usage)
    guard args.count.isMultiple(of: 2) else { throw invalidUsage }
    var request: [String: Any] = ["cmd": "set-override"]
    var seen: Set<String> = []
    for index in stride(from: 0, to: args.count, by: 2) {
        let option = args[index]
        let value = args[index + 1]
        guard seen.insert(option).inserted else { throw invalidUsage }
        switch option {
        case "--rpm", "--duration":
            guard let number = Double(value), number.isFinite else { throw invalidUsage }
            request[option == "--rpm" ? "rpm" : "duration_seconds"] = number
        case "--profile", "--label":
            request[String(option.dropFirst(2))] = value
        default:
            throw invalidUsage
        }
    }
    let fixed = seen.contains("--rpm")
    guard fixed != seen.contains("--profile") else { throw invalidUsage }
    request["mode"] = fixed ? "fixed" : "profile"
    return request
}
