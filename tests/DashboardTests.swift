import Foundation

@main
struct DashboardTests {
    static func main() throws {
        checkDraftHelpers()
        try checkIntegrationPaths()
        try checkSocketModel()
        print("dashboard tests passed")
    }

    private static func checkDraftHelpers() {
        let label = ProfileDraftName.normalizedLabel("  安静编译  ")
        precondition(label == "安静编译")
        let id = ProfileDraftName.uniqueID(for: label!, existing: [])
        let next = ProfileDraftName.uniqueID(for: label!, existing: [id])
        precondition(isValidProfileName(id) && isValidProfileName(next) && next != id)
        let long = ProfileDraftName.uniqueID(for: String(repeating: "持续高负载", count: 8), existing: [])
        let collision = ProfileDraftName.uniqueID(for: String(repeating: "持续高负载", count: 8), existing: [long])
        precondition(isValidProfileName(collision) && collision.count <= 32 && collision != long)
        precondition(ProfileDraftName.normalizedLabel("") == nil)
        precondition(ProfileDraftName.normalizedLabel("假\u{202E}标签") == nil)

        var steps = [StepPoint(temp: 60, rpm: 2000), StepPoint(temp: 70, rpm: 3000), StepPoint(temp: 80, rpm: 4000)]
        CurveDraft.move(1, in: &steps, temperature: 120, rpm: 28000)
        precondition(steps[1] == StepPoint(temp: 79.5, rpm: 20000))
        CurveDraft.move(1, in: &steps, temperature: -25, rpm: -1)
        precondition(steps[1] == StepPoint(temp: 60.5, rpm: 0))
        precondition(ScheduleTimeline.segments(start: 1320, end: 180) == [1320..<1440, 0..<180])
        precondition(ScheduleTimeline.segments(start: 480, end: 480) == [0..<1440])
        precondition(ScheduleTimeline.snapped(1334) == 1335 && ScheduleTimeline.clock(1440) == "24:00")

        let expectedEn: [(String, String)] = [
            ("quiet", "Quiet"),
            ("balanced", "Balanced"),
            ("performance", "Performance"),
            ("sustained", "Sustained"),
            ("max", "Max Cooling"),
        ]
        for (id, english) in expectedEn {
            let zhLabel = builtinFanProfiles[id]?.label
            precondition(zhLabel != nil)
            precondition(L.profileName(id: id, label: zhLabel, language: .zhHans) == zhLabel)
            precondition(L.profileName(id: id, label: zhLabel, language: .en) == english)
        }
    }

    private static func checkIntegrationPaths() throws {
        let local = "/Users/test folder/build"
        let installed = "/Applications/MacFanCtl.app/Contents/Resources/macfanctl-mcp"
        let paths = IntegrationPaths(resources: nil, executable: local + "/MacFanCtlMenuBar",
                                     isExecutable: { $0 == installed || $0.hasPrefix(local + "/") })
        precondition(paths.mcp == installed && paths.cli == local + "/macfanctl")
        let data = Data(paths.configuration.utf8)
        let clients = try JSONSerialization.jsonObject(with: data) as? [String: [String: [String: Any]]]
        precondition(clients?["mcpServers"]?["macfanctl"]?["command"] as? String == installed)
        precondition(clients?["mcpServers"]?["macfanctl"]?["args"] as? [String] == [])
        precondition(paths.commands.contains("'\(local)/macfanctl' control status --json"))
    }

    private static func checkSocketModel() throws {
        let folder = URL(fileURLWithPath: "/tmp/mfc-ui-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "macfanctl.dashboard.\(UUID())"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let configPath = folder.appendingPathComponent("config.json").path
        let socketPath = folder.appendingPathComponent("socket").path
        var raw = Config.defaults()
        raw.menubarAnimate = false
        try JSONSerialization.data(withJSONObject: wireObject(raw), options: .sortedKeys)
            .write(to: URL(fileURLWithPath: configPath))
        let runtime = try RuntimeConfig.from(raw)
        let shared = SharedState()
        shared.updateProfilesSnapshot(makeProfilesSnapshot(runtime, active: runtime.activeProfile))
        let config = ConfigurationService(shared: shared, configPath: configPath, writablePath: configPath,
            runningConfiguration: { runtime },
            persist: { raw, _, path in
                let data = try JSONSerialization.data(withJSONObject: wireObject(raw), options: .sortedKeys)
                try data.write(to: URL(fileURLWithPath: path), options: .atomic)
                return data
            }, adopt: { next in
                shared.updateProfilesSnapshot(makeProfilesSnapshot(next, active: next.activeProfile))
            })
        let server = UnixSocketServer(path: socketPath, shared: shared, profiles: {
            shared.currentProfilesSnapshot()!
        }, securePermissions: false, configuration: { request in
            do { return try config.handle(request) }
            catch let failure as ControlFailure { return failure.response }
            catch { return ["ok": false, "code": "invalid_configuration", "error": String(describing: error)] }
        })
        try server.start()
        defer { server.stop() }

        let priorLanguage = AppLocale.shared.selection
        AppLocale.shared.setLanguage(.zhHans)
        defer { AppLocale.shared.setLanguage(priorLanguage) }

        let model = DashboardModel(client: DaemonClient(path: socketPath), preferences: preferences)
        var sample = StatusSnapshot.stopped()
        sample.running = true
        sample.poll = 2
        sample.timestamp = Date().timeIntervalSince1970 - 0.5
        sample.profile = "balanced"
        sample.activeProfile = "balanced"
        sample.tempOverall = 62
        sample.powerSystemW = 18.3
        shared.updateSnapshot(sample)
        model.refresh()
        wait { model.online && model.savedPolicy != nil && model.settings != nil && !model.busy }
        precondition(model.status?.powerSystemW == 18.3 && model.profilesSnapshot?.menubarAnimate == false)
        precondition(model.history.count == 1 && !model.policyDirty)
        model.page = .sensors
        precondition(DashboardModel(preferences: preferences).page == .sensors)

        model.setOverride("fixed", rpm: 3900, duration: 300, label: "手动定速")
        wait { shared.hasPending() && !model.busy }
        guard case .setOverride(.fixed(3900), duration: 300, label: "手动定速")? = shared.drain().first else {
            fatalError("temporary override request missing from socket")
        }
        sample.timestamp += 0.25
        sample.overrideKind = "fixed"
        sample.overrideRPM = 3900
        sample.overrideRemainingSeconds = 300
        shared.updateSnapshot(sample)
        wait {
            model.refresh()
            return model.message == "已确认切换" && model.status?.overrideKind == "fixed"
        }
        precondition(model.overrideRemaining(at: Date(timeIntervalSince1970: sample.timestamp + 28)) == 272)
        precondition(model.overrideRemaining(at: Date(timeIntervalSince1970: sample.timestamp + 301)) == 0)
        model.act("clear-override")
        wait { shared.hasPending() && !model.busy }
        guard case .clearOverride? = shared.drain().first else { fatalError("clear-override missing from socket") }
        sample.timestamp = Date().timeIntervalSince1970
        sample.overrideKind = nil
        sample.overrideRemainingSeconds = nil
        shared.updateSnapshot(sample)
        wait { model.refresh(); return model.message == "已确认切换" && model.status?.overrideKind == nil }
        precondition(model.overrideRemaining() == nil)

        model.policy?.policy.profiles["quiet"]?.label = "编译静音"
        precondition(model.policyDirty)
        model.discardPolicyChanges()
        precondition(!model.policyDirty && model.policy?.policy.profiles["quiet"]?.label == "静音优先")
        model.policy?.policy.profiles["quiet"]?.label = "编译静音"
        model.savePolicy(activate: "quiet")
        wait { !model.busy && !model.policyDirty && shared.hasPending() }
        guard case .setProfile("quiet")? = shared.drain().first else { fatalError("save then activate ordering failed") }
        let saved = try wireDecode(Config.self, JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: configPath))))
        precondition(saved.profiles?["quiet"]?.label == "编译静音")
        precondition(model.settings?.revision == model.savedPolicy?.revision)

        model.policy?.policy.profiles["quiet"]?.label = "未提交的改动"
        var appearanceSaved = false
        model.saveSettings(EditableConfig(menubarDisplay: "stack", menubarText: "power", menubarAnimate: true)) {
            appearanceSaved = true
        }
        wait { appearanceSaved && !model.busy }
        precondition(model.dashboardBanner.isEmpty)
        precondition(model.profilesSnapshot?.menubarDisplay == "stack" && model.profilesSnapshot?.menubarAnimate == true)
        precondition(model.policyDirty && model.settings?.revision == model.savedPolicy?.revision)
        precondition(model.policy?.policy.profiles["quiet"]?.label == "未提交的改动")

        model.policy?.policy.profiles["quiet"]?.label = "需要保留的草稿"
        try Data((Config.defaultJSON() + "\n").utf8).write(to: URL(fileURLWithPath: configPath))
        model.savePolicy(activate: "quiet")
        wait { !model.busy && model.message.contains("草稿已保留") }
        precondition(model.policyDirty && !shared.hasPending() && model.policy?.policy.profiles["quiet"]?.label == "需要保留的草稿")

        sample.timestamp -= 120
        shared.updateSnapshot(sample)
        wait { model.refresh(); return !model.online && model.connection == "数据过期" && model.connectionKind == .stale }
        precondition(model.overrideRemaining() == nil)

        AppLocale.shared.setLanguage(.en)
        wait { model.connection == "Stale Data" }
        AppLocale.shared.setLanguage(.zhHans)
        wait { model.connection == "数据过期" }

        // Fan style & menu bar local appearance overrides must work immediately even offline
        // and never pollute dashboardBanner.
        model.dashboardBanner = ""
        precondition(model.fanStyle == .turbine)
        model.setFanStyle(.glass)
        precondition(model.fanStyle == .glass && preferences.string(forKey: "ui.appearance.fanStyle") == "glass")
        model.setMenuBarAppearance(icon: "fan-ringed", display: "both", text: "rpm", animate: false)
        precondition(model.effectiveMenubarIcon == "fan-ringed"
                     && model.effectiveMenubarDisplay == "both"
                     && model.effectiveMenubarText == "rpm"
                     && model.effectiveMenubarAnimate == false)
        precondition(model.profilesSnapshot?.menubarIcon == "fan-ringed"
                     && model.profilesSnapshot?.menubarAnimate == false)
        precondition(model.dashboardBanner.isEmpty)
        let reloadedModel = DashboardModel(client: DaemonClient(path: socketPath), preferences: preferences)
        precondition(reloadedModel.fanStyle == .glass && reloadedModel.effectiveMenubarIcon == "fan-ringed"
                     && reloadedModel.effectiveMenubarAnimate == false)
    }

    private static func wait(until condition: () -> Bool, file: StaticString = #file, line: UInt = #line) {
        let limit = Date(timeIntervalSinceNow: 5)
        while !condition() && Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        precondition(condition(), "Timed out waiting for dashboard state", file: file, line: line)
    }
}
