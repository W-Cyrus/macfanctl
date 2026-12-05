import Foundation

@main
struct ControlInterfaceTests {
    static func main() throws {
        let directory = URL(fileURLWithPath: "/tmp/mfc-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configURL = directory.appendingPathComponent("config.json")
        let socket = directory.appendingPathComponent("socket").path

        var original = Config.defaults()
        original.profiles?["balanced"]?.control = ProfileControl(strategy: "linear", hysteresisRpm: 100)
        original.schedule = [
            ScheduleEntry(start: "22:00", end: "03:00", mode: "curve", rpm: nil, profile: nil,
                          curve: [StepPoint(temp: 58, rpm: 2500)]),
            ScheduleEntry(start: "00:00", end: "24:00", mode: "profile", rpm: nil, profile: "quiet", curve: nil)
        ]
        try JSONSerialization.data(withJSONObject: wireObject(original)).write(to: configURL)
        var runtime = try RuntimeConfig.from(original)
        let shared = SharedState()
        let service = ConfigurationService(shared: shared, configPath: configURL.path, writablePath: configURL.path,
                                           runningConfiguration: { runtime },
                                           persist: { raw, _, path in
                                               let data = try JSONSerialization.data(withJSONObject: wireObject(raw),
                                                                                     options: .sortedKeys)
                                               try data.write(to: URL(fileURLWithPath: path), options: .atomic)
                                               return data
                                           }, adopt: { runtime = $0 })
        let server = UnixSocketServer(path: socket, shared: shared,
                                     profiles: { makeProfilesSnapshot(runtime, active: runtime.activeProfile) },
                                     securePermissions: false, configuration: { request in
                                         do { return try service.handle(request) }
                                         catch let error as ControlFailure { return error.response }
                                         catch { return ["ok": false, "code": "invalid_configuration"] }
                                     })
        try server.start()
        defer { server.stop() }
        let client = DaemonClient(path: socket)
        var request = try client.call(["cmd": "policy-get"])
        var document = try wireDecode(PolicyDocument.self, request)
        var policy = document.policy
        precondition(policy.profiles["balanced"]?.control?.strategy == "linear")
        precondition(policy.schedule[0].curve?.first?.rpm == 2500)
        precondition(activeSchedule(runtime.schedule, now: 60)?.kind == "steps")
        precondition(activeSchedule(runtime.schedule, now: 180)?.profile == "quiet")

        policy.profiles["balanced"]?.control = nil
        policy.profiles.removeValue(forKey: "quiet")
        request["cmd"] = "policy-save"
        request["policy"] = try wireObject(policy)
        let invalid = try client.request(request)
        precondition(invalid["code"] as? String == "invalid_configuration")

        policy.schedule[1].profile = "balanced"
        policy.profiles["build"] = Profile(label: "编译", steps: [StepPoint(temp: 55, rpm: 3300)], autoBelowC: 55)
        request["policy"] = try wireObject(policy)
        request["cmd"] = "policy-validate"
        _ = try client.call(request)
        let before = try client.call(["cmd": "policy-get"])
        precondition(before["revision"] as? String == document.revision)

        // Exercise a request larger than the browser-era 8 KiB read limit.
        request["padding"] = String(repeating: "a", count: 16 * 1024)
        request["cmd"] = "policy-save"
        let saved = try client.call(request)
        let new = try wireDecode(PolicyDocument.self, saved)
        precondition(new.revision != document.revision)
        precondition(new.policy.schedule[0].curve?.first?.rpm == 2500)
        precondition(new.policy.profiles["balanced"]?.control?.hysteresisRpm == 100)
        precondition(runtime.profiles["build"] != nil)

        document.policy = policy
        let stale = try client.request(request)
        precondition(stale["code"] as? String == "conflict")
        let fresh = try client.call(["cmd": "policy-get"])
        precondition(fresh["revision"] as? String == new.revision)

        let action = try client.call(["cmd": "set-profile", "name": "build"])
        precondition(action["accepted"] as? Bool == true)
        guard case .setProfile("build")? = shared.drain().first else { fatalError("missing daemon command") }

        let settings = try client.call(["cmd": "settings-get"])
        let menuPreferences = try client.call([
            "cmd": "settings-save", "revision": settings["revision"]!,
            "settings": ["menubar_icon": "gauge", "menubar_display": "stack", "menubar_text": "power"]
        ])
        let menuSettings = menuPreferences["settings"] as? [String: Any]
        precondition(menuSettings?["menubar_icon"] as? String == "ring")
        precondition(menuSettings?["menubar_display"] as? String == "stack")
        precondition(menuSettings?["menubar_text"] as? String == "power")

        try checkOverride(client, shared: shared)
        print("control interface tests passed")
    }

    static func checkOverride(_ client: DaemonClient, shared: SharedState) throws {
        let oldReply = try client.call(["cmd": "status"])
        let oldJSON = try JSONSerialization.data(withJSONObject: oldReply["status"]!)
        let old = try JSONDecoder().decode(StatusSnapshot.self, from: oldJSON)
        precondition(old.powerSystemW == nil && old.overrideKind == nil)

        let accepted = try client.call(["cmd": "set-override", "mode": "fixed", "rpm": 4200.5,
                                        "duration_seconds": 300, "label": "极速散热"])
        precondition(accepted["accepted"] as? Bool == true)
        guard case .setOverride(.fixed(4200.5), duration: 300, label: "极速散热")? = shared.drain().first else {
            fatalError("missing fixed override command")
        }

        _ = try client.call(["cmd": "set-override", "mode": "profile", "profile": "build", "duration_seconds": NSNull()])
        guard case .setOverride(.profile("build"), duration: nil, label: nil)? = shared.drain().first else {
            fatalError("missing indefinite profile override command")
        }
        _ = try client.call(["cmd": "set-override", "mode": "auto", "duration_seconds": 86400])
        guard case .setOverride(.auto, duration: 86400, label: nil)? = shared.drain().first else {
            fatalError("missing auto override command")
        }

        var snapshot = old
        snapshot.powerSystemW = 18.5
        snapshot.thermalState = "warm"
        snapshot.overrideKind = "fixed"
        snapshot.overrideRPM = 4200.5
        snapshot.overrideRemainingSeconds = 300
        shared.updateSnapshot(snapshot)
        let current = try client.call(["cmd": "status"])["status"] as? [String: Any]
        precondition(current?["powerSystemW"] as? Double == 18.5 && current?["powerChipW"] == nil)
        precondition(current?["thermalState"] as? String == "warm" && current?["power_system_w"] == nil)
        precondition(current?["overrideKind"] as? String == "fixed" && current?["overrideRPM"] as? Double == 4200.5)
        precondition(current?["overrideRemainingSeconds"] as? Double == 300)
        let cleared = try client.call(["cmd": "clear-override"])
        precondition(cleared["accepted"] as? Bool == true)
        guard case .clearOverride? = shared.drain().first else { fatalError("missing clear override command") }

        let invalid: [([String: Any], String)] = [
            ([:], "invalid_request"),
            (["mode": "turbo"], "invalid_request"),
            (["mode": "fixed"], "invalid_request"),
            (["mode": "fixed", "rpm": -1], "invalid_request"),
            (["mode": "fixed", "rpm": 20001], "invalid_request"),
            (["mode": "fixed", "rpm": true], "invalid_request"),
            (["mode": "fixed", "rpm": "4200"], "invalid_request"),
            (["mode": "profile"], "unknown_profile"),
            (["mode": "profile", "profile": "absent"], "unknown_profile"),
            (["mode": "auto", "duration_seconds": 9], "invalid_request"),
            (["mode": "auto", "duration_seconds": 86401], "invalid_request"),
            (["mode": "auto", "duration_seconds": true], "invalid_request"),
            (["mode": "auto", "label": ""], "invalid_request"),
            (["mode": "auto", "label": String(repeating: "冷", count: 25)], "invalid_request"),
            (["mode": "auto", "label": "fast\u{202E}"], "invalid_request"),
            (["mode": "auto", "label": "fast\n"], "invalid_request")
        ]
        for (arguments, code) in invalid {
            var request = arguments
            request["cmd"] = "set-override"
            let response = try client.request(request)
            precondition(response["ok"] as? Bool == false && response["code"] as? String == code,
                         "unexpected response \(response) for \(request)")
        }
        precondition(shared.drain().isEmpty)
    }
}
