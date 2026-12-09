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
        precondition(ScheduleTimeline.isOvernight(start: 1320, end: 480))
        precondition(!ScheduleTimeline.isOvernight(start: 480, end: 1080))
        precondition(!ScheduleTimeline.isOvernight(start: 480, end: 0))
        precondition(ScheduleTimeline.duration(start: 1320, end: 480) == 600)
        // Moving bars preserves duration cleanly across midnight and 24:00
        let movedToMidnight = ScheduleTimeline.moved(originStart: 480, originEnd: 1080, deltaMinutes: 360)
        precondition(movedToMidnight.start == 840 && movedToMidnight.end == 1440)
        let movedOvernight = ScheduleTimeline.moved(originStart: 480, originEnd: 1080, deltaMinutes: 420)
        precondition(movedOvernight.start == 900 && movedOvernight.end == 60)
        let movedBackSameDay = ScheduleTimeline.moved(originStart: 1320, originEnd: 480, deltaMinutes: 120)
        precondition(movedBackSameDay.start == 0 && movedBackSameDay.end == 600)
        // Resizing handles supports creating cross-day intervals without collapsing to 0/24h flash
        let crossEnd = ScheduleTimeline.resized(originStart: 1320, originEnd: 1440, draggingStart: false, targetMinute: 480)
        precondition(crossEnd.start == 1320 && crossEnd.end == 480)
        let crossStart = ScheduleTimeline.resized(originStart: 0, originEnd: 480, draggingStart: true, targetMinute: 1320)
        precondition(crossStart.start == 1320 && crossStart.end == 480)
        let nonCollapse = ScheduleTimeline.resized(originStart: 480, originEnd: 1080, draggingStart: false, targetMinute: 480)
        precondition(nonCollapse.start == 480 && nonCollapse.end == 495)
        let fullDay = ScheduleTimeline.resized(originStart: 480, originEnd: 1440, draggingStart: true, targetMinute: 0)
        precondition(fullDay.start == 0 && fullDay.end == 1440)

        // Appearance theme persistence
        let themeSuite = "macfanctl.theme.\(UUID())"
        let themePrefs = UserDefaults(suiteName: themeSuite)!
        defer { themePrefs.removePersistentDomain(forName: themeSuite) }
        let theme = AppTheme(preferences: themePrefs)
        precondition(theme.selection == .system && theme.selection.colorScheme == nil && theme.selection.nsAppearance == nil)
        theme.setAppearance(.dark)
        precondition(theme.selection == .dark && theme.selection.colorScheme == .dark && theme.selection.nsAppearance != nil)
        let reloadedTheme = AppTheme(preferences: themePrefs)
        precondition(reloadedTheme.selection == .dark)
        reloadedTheme.setAppearance(.light)
        precondition(reloadedTheme.selection == .light && reloadedTheme.selection.colorScheme == .light)

        // Chart sanitization, domain bounds, and contiguous segment splitting
        precondition(OverviewChartMath.sanitizedGPUTemp(gpu: 7.5, cpu: 36.0) == nil)
        precondition(OverviewChartMath.sanitizedGPUTemp(gpu: 18.0, cpu: 36.0) == nil)
        precondition(OverviewChartMath.sanitizedGPUTemp(gpu: 40.5, cpu: 36.0) == 40.5)
        var s1 = StatusSnapshot.stopped(); s1.running = true; s1.poll = 2; s1.timestamp = 1000; s1.tempCPU = 22; s1.tempGPU = 8; s1.targetRPM = 3000
        var s2 = StatusSnapshot.stopped(); s2.running = true; s2.poll = 2; s2.timestamp = 1002; s2.tempCPU = 24; s2.tempGPU = 40; s2.targetRPM = nil
        var s3 = StatusSnapshot.stopped(); s3.running = true; s3.poll = 2; s3.timestamp = 1004; s3.tempCPU = 26; s3.tempGPU = 42; s3.targetRPM = 2800
        let dom = OverviewChartMath.temperatureDomain(history: [s1, s2, s3], autoBelow: 52)
        precondition(dom.lowerBound <= 22 && dom.upperBound >= 52, "domain must always contain all plotted points")
        let targetSegs = OverviewChartMath.contiguousSegments(from: [s1, s2, s3], prefix: "Target") { $0.targetRPM }
        precondition(targetSegs.count == 2 && targetSegs[0].segment != targetSegs[1].segment,
                     "nil target gaps must split into separate segments")
        let gpuSegs = OverviewChartMath.contiguousSegments(from: [s1, s2, s3], prefix: "GPU") {
            OverviewChartMath.sanitizedGPUTemp(gpu: $0.tempGPU, cpu: $0.tempCPU)
        }
        precondition(gpuSegs.count == 2 && gpuSegs[0].value == 40 && gpuSegs[1].value == 42)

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

        // Sensor heatmap grouping for M1 (Tp/Te/Tg), legacy (TPD/TRD), Tc, and fallback Other buckets
        let cpuInput = [
            SensorReading(key: "Tp01", value: 52),
            SensorReading(key: "Te00", value: 48),
            SensorReading(key: "Tc0a", value: 50),
            SensorReading(key: "TPD0", value: 41),
            SensorReading(key: "TRD0", value: 40),
            SensorReading(key: "TaLP", value: 33),
        ]
        let gpuInput = [
            SensorReading(key: "Tg05", value: 49),
            SensorReading(key: "Th1a", value: 46),
            SensorReading(key: "Ts1z", value: 55),
            SensorReading(key: "Th0a", value: 34),
        ]
        let grouped = SensorHeatmapGrouping.groups(cpu: cpuInput, gpu: gpuInput)
        let byID = Dictionary(uniqueKeysWithValues: grouped.map { ($0.id, $0) })
        precondition(byID["CPU · Tp"]?.readings.map(\.key) == ["Tp01"])
        precondition(byID["CPU · Te"]?.readings.map(\.key) == ["Te00"])
        precondition(byID["CPU · Tc"]?.readings.map(\.key) == ["Tc0a"])
        precondition(byID["CPU · TPD"]?.readings.map(\.key) == ["TPD0"])
        precondition(byID["CPU · TRD"]?.readings.map(\.key) == ["TRD0"])
        let cpuGroupedCount = grouped.filter(\.isCPU).reduce(0) { $0 + $1.readings.count }
        let gpuGroupedCount = grouped.filter { !$0.isCPU }.reduce(0) { $0 + $1.readings.count }
        precondition(cpuGroupedCount == cpuInput.count && gpuGroupedCount == gpuInput.count)
        precondition(byID["GPU · Tg"]?.readings.map(\.key) == ["Tg05"])
        precondition(byID["GPU · Th1"]?.readings.map(\.key) == ["Th1a"])
        precondition(byID["GPU · Ts1"]?.readings.map(\.key) == ["Ts1z"])
        precondition(grouped.filter { !$0.isCPU && !["GPU · Tg", "GPU · Th1", "GPU · Ts1"].contains($0.id) }.flatMap(\.readings).map(\.key) == ["Th0a"])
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
        precondition(model.effectiveMenubarAnimate == false)
        precondition(model.history.count == 1 && !model.policyDirty)

        // Switching strategy (e.g. from Popover) must immediately sync Console active/selected profile
        // even when temperature is below auto_below_c (mode == "auto").
        model.act("set-profile", profile: "performance")
        precondition(model.effectiveActiveProfileID == "performance" && model.selectedProfileID == "performance")
        wait { shared.hasPending() && !model.busy }
        guard case .setProfile("performance")? = shared.drain().first else { fatalError("set-profile missing from socket") }
        sample.timestamp += 0.25
        sample.mode = "auto"
        sample.profile = "performance"
        sample.activeProfile = "performance"
        sample.profileOverride = true
        sample.autoOverride = false
        sample.effectiveAutoBelowC = 52
        shared.updateSnapshot(sample)
        wait {
            model.refresh()
            return model.message == "已确认切换" && model.effectiveActiveProfileID == "performance"
        }
        precondition(model.selectedProfileID == "performance" && !model.effectiveAutoOverride)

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
