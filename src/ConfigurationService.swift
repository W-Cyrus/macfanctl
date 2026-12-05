import CryptoKit
import Foundation

final class ConfigurationService {
    private let shared: SharedState
    private let configPath: String
    private let writablePath: String
    private let runningConfiguration: () -> RuntimeConfig
    private let persist: (Config, RuntimeConfig, String) throws -> Data
    private let adopt: (RuntimeConfig) -> Void

    init(shared: SharedState, configPath: String, writablePath: String = daemonConfigPath,
         runningConfiguration: @escaping () -> RuntimeConfig,
         persist: @escaping (Config, RuntimeConfig, String) throws -> Data = { raw, runtime, path in
             try verifyLogFileWritable(runtime.logPath)
             return try writeConfigFile(raw, to: path)
         },
         adopt: @escaping (RuntimeConfig) -> Void) {
        self.shared = shared
        self.configPath = configPath
        self.writablePath = writablePath
        self.runningConfiguration = runningConfiguration
        self.persist = persist
        self.adopt = adopt
    }

    func request(_ object: [String: Any]) -> [String: Any] {
        let response = DispatchSemaphore(value: 0)
        var result = [String: Any]()
        shared.enqueue(.configuration {
            defer { response.signal() }
            do {
                result = try self.handle(object)
            } catch let failure as ControlFailure {
                result = failure.response
            } catch {
                result = ControlFailure(code: "invalid_configuration", message: String(describing: error)).response
            }
        })
        guard response.wait(timeout: .now() + 4) == .success else {
            return ControlFailure(code: "timeout", message: "Read the current configuration before retrying").response
        }
        return result
    }

    // Called only on the engine command queue.
    func handle(_ request: [String: Any]) throws -> [String: Any] {
        let command = request["cmd"] as? String
        let path = configPath
        let data: Data
        if path == "built-in defaults" {
            data = Data(Config.defaultJSON().utf8)
        } else {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        }
        let revision = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let base = try wireDecode(Config.self, JSONSerialization.jsonObject(with: data))
        let runtime = try RuntimeConfig.from(base)
        if command == "policy-get" { return try policyResponse(base, runtime, revision: revision) }
        if command == "settings-get" { return try settingsResponse(runtime, revision: revision) }
        guard path == writablePath else {
            throw ControlFailure(code: "unsupported_config", message: "Edits require the installed configuration")
        }
        guard request["revision"] as? String == revision else {
            throw ControlFailure(code: "conflict", message: "Configuration changed. Reload before saving.")
        }
        var next: Config
        if command == "settings-save" {
            let document = try wireDecode(SettingsDocument.self, request)
            var edit = document.settings
            edit.profiles = nil
            edit.activeProfile = nil
            next = try edit.applying(to: base)
        } else {
            let document = try wireDecode(PolicyDocument.self, request)
            let policy = document.policy
            let edit = EditableConfig(profiles: policy.profiles, activeProfile: policy.activeProfile,
                                      strategy: policy.strategy)
            next = try edit.applying(to: base)
            next.schedule = policy.schedule
        }
        let validated = try RuntimeConfig.from(next)
        let running = runningConfiguration()
        guard validated.fanIndices == running.fanIndices,
              validated.cpuPrefixes == running.cpuPrefixes,
              validated.gpuPrefixes == running.gpuPrefixes else {
            throw ControlFailure(code: "restart_required", message: "Restart the service to apply pending hardware configuration changes")
        }
        if command == "policy-validate" { return try policyResponse(next, validated, revision: revision) }
        guard try Data(contentsOf: URL(fileURLWithPath: path)) == data else {
            throw ControlFailure(code: "conflict", message: "Configuration changed. Reload before saving.")
        }
        let saved = try persist(next, validated, path)
        adopt(validated)
        let newRevision = SHA256.hash(data: saved).map { String(format: "%02x", $0) }.joined()
        if command == "settings-save" { return try settingsResponse(validated, revision: newRevision) }
        return try policyResponse(next, validated, revision: newRevision)
    }

    private func policyResponse(_ raw: Config, _ runtime: RuntimeConfig, revision: String) throws -> [String: Any] {
        let profiles = Dictionary(uniqueKeysWithValues: runtime.profiles.map { name, profile in
            let threshold = raw.profiles?.isEmpty == false
                ? raw.profiles?[name]?.autoBelowC
                : (raw.curve?.isEmpty == false ? nil : profile.autoBelowC)
            return (name, Profile(label: profile.label, steps: profile.steps, autoBelowC: threshold, control: profile.control))
        })
        let policy = FanPolicy(profiles: profiles, activeProfile: runtime.activeProfile,
                               strategy: runtime.strategy, schedule: raw.schedule ?? [])
        return ["ok": true, "revision": revision, "policy": try wireObject(policy)]
    }

    private func settingsResponse(_ runtime: RuntimeConfig, revision: String) throws -> [String: Any] {
        let settings = EditableConfig(strategy: runtime.strategy, hysteresisRpm: runtime.hysteresisRpm,
                                      stepHysteresisC: runtime.stepHysteresisC,
                                      downshiftHoldSeconds: runtime.downshiftHoldSeconds,
                                      autoHysteresisC: runtime.autoHysteresisC,
                                      downshiftRpmPerSecond: runtime.downshiftRpmPerSecond,
                                      linearSmoothingSeconds: runtime.linearSmoothingSeconds,
                                      autoBelowC: runtime.autoBelowC, emergencyTempC: runtime.emergencyC,
                                      menubarIcon: runtime.menubarIcon, menubarDisplay: runtime.menubarDisplay,
                                      menubarText: runtime.menubarText, menubarAnimate: runtime.menubarAnimate,
                                      logPath: runtime.logPath,
                                      logRetentionDays: runtime.logRetentionDays, logCleanup: runtime.logCleanup)
        return ["ok": true, "revision": revision, "settings": try wireObject(settings)]
    }
}
