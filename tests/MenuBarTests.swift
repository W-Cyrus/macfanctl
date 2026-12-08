import AppKit
import Foundation

@main
struct MenuBarTests {
    static func main() throws {
        _ = NSApplication.shared
        checkStatusImage()
        checkSampler()
        checkMemoryBreakdown()
        checkGPUSamplerAndHistory()
        checkLocalization()
        checkPopoverReanchor()
        print("menu bar tests passed")
    }

    static func checkStatusImage() {
        var status = StatusSnapshot.stopped()
        status.running = true
        status.tempOverall = 68
        status.fans = [FanSnapshot(index: 0, actual: 3200, target: 3400, minRPM: 2000, maxRPM: 6500, mode: 1)]
        func spec(_ display: String, glyph: String = "fan", source: String = "power",
                  status: StatusSnapshot?) -> MenuBarStatusSpec {
            MenuBarStatusSpec(display: display, glyph: glyph, source: source, status: status)
        }
        let fallback = spec("stack", glyph: "gauge", status: status)
        precondition(fallback.display == .stack && fallback.glyph == .ring)
        precondition(fallback.primary == "68°" && fallback.secondary == "3.2k")
        status.powerSystemW = 18
        let power = spec("stack", status: status)
        precondition(power.primary == "18W" && power.secondary == "68°")
        let rpm = spec("stack", source: "rpm", status: status)
        precondition(rpm.primary == "3.2k" && rpm.secondary == "68°")
        precondition(MenuBarStatusSpec.frameInterval(status: status, glyph: .fan, display: .both,
                                                     animate: true, reduceMotion: false) == 0.15)
        precondition(MenuBarStatusSpec.frameInterval(status: status, glyph: .fan, display: .both,
                                                     animate: true, reduceMotion: true) == nil)
        let plain = spec("both", status: status)
        status.overrideKind = "fixed"
        let marked = spec("both", status: status)
        precondition(marked.marked && !spec("text", status: status).marked)
        let image = makeStatusImage(marked)
        precondition(image.isTemplate && image.size.height == 18)
        precondition(image === makeStatusImage(marked))
        precondition(image.tiffRepresentation != makeStatusImage(plain).tiffRepresentation)
        var spin = marked
        spin.phase = 1
        precondition(makeStatusImage(spin).tiffRepresentation != image.tiffRepresentation)
        status.mode = "emergency"
        status.tempOverall = 96
        let emergency = spec("icon", source: "temperature", status: status)
        precondition(emergency.display == .both && emergency.primary == "96°!")
        let offline = spec("icon", status: nil)
        precondition(offline.display == .both && offline.primary == "—" && !offline.marked)

        status.mode = "profile"
        status.tempOverall = 68
        status.overrideKind = nil
        var fanBitmaps: [Data] = []
        for glyph in ["fan", "fan-classic", "fan-ringed", "fan-tri"] {
            let fanSpec = spec("both", glyph: glyph, source: "temperature", status: status)
            precondition(fanSpec.glyph.isAnimatedFan)
            precondition(MenuBarStatusSpec.frameInterval(status: status, glyph: fanSpec.glyph, display: .both,
                                                         animate: true, reduceMotion: false) == 0.15)
            precondition(MenuBarStatusSpec.frameInterval(status: status, glyph: fanSpec.glyph, display: .both,
                                                         animate: false, reduceMotion: false) == nil)
            let img = makeStatusImage(fanSpec)
            precondition(img.isTemplate && img.size.height == 18)
            var nextPhase = fanSpec
            nextPhase.phase = 1
            precondition(makeStatusImage(nextPhase).tiffRepresentation != img.tiffRepresentation)
            if let data = img.tiffRepresentation { fanBitmaps.append(data) }
        }
        precondition(Set(fanBitmaps).count == 4, "all four fan glyphs must render distinct icons")

        // Context menu summary formatting (Chinese and English)
        precondition(menuBarContextSummary(status: nil, connection: "服务离线", overrideRemaining: nil, language: .zhHans) == "服务离线")
        precondition(menuBarContextSummary(status: nil, connection: "Daemon Offline", overrideRemaining: nil, language: .en) == "Daemon Offline")

        var stoppedFans = StatusSnapshot.stopped()
        stoppedFans.running = true
        stoppedFans.profile = "balanced"
        stoppedFans.profileLabel = "日常均衡"
        stoppedFans.tempOverall = 42.5
        stoppedFans.fans = [
            FanSnapshot(index: 0, actual: 0, target: 0, minRPM: 1000, maxRPM: 6500, mode: 0),
            FanSnapshot(index: 1, actual: 0, target: 0, minRPM: 1000, maxRPM: 5900, mode: 0)
        ]
        precondition(menuBarContextSummary(status: stoppedFans, connection: "运行中", overrideRemaining: nil, language: .zhHans)
                     == "日常均衡 · 42.5°C · 风扇停转")
        precondition(menuBarContextSummary(status: stoppedFans, connection: "Running", overrideRemaining: nil, language: .en)
                     == "Balanced · 42.5°C · Fans Off")

        var activeFans = stoppedFans
        activeFans.fans = [
            FanSnapshot(index: 0, actual: 3180, target: 3200, minRPM: 1000, maxRPM: 6500, mode: 1),
            FanSnapshot(index: 1, actual: 3240, target: 3200, minRPM: 1000, maxRPM: 5900, mode: 1)
        ]
        precondition(menuBarContextSummary(status: activeFans, connection: "运行中", overrideRemaining: nil, language: .zhHans)
                     == "日常均衡 · 42.5°C · 3180 / 3240 RPM")
        precondition(menuBarContextSummary(status: activeFans, connection: "Running", overrideRemaining: nil, language: .en)
                     == "Balanced · 42.5°C · 3180 / 3240 RPM")

        var overrideStatus = activeFans
        overrideStatus.overrideKind = "fixed"
        overrideStatus.overrideLabel = "极速散热"
        precondition(menuBarContextSummary(status: overrideStatus, connection: "运行中", overrideRemaining: 252, language: .zhHans)
                     == "极速散热 4:12 · 42.5°C · 3180 / 3240 RPM")
        precondition(menuBarContextSummary(status: overrideStatus, connection: "Running", overrideRemaining: 252, language: .en)
                     == "Max Boost 4:12 · 42.5°C · 3180 / 3240 RPM")
        precondition(menuBarContextSummary(status: overrideStatus, connection: "运行中", overrideRemaining: 3900, language: .zhHans)
                     == "极速散热 1h05m · 42.5°C · 3180 / 3240 RPM")

        var autoStatus = activeFans
        autoStatus.autoOverride = true
        precondition(menuBarContextSummary(status: autoStatus, connection: "运行中", overrideRemaining: nil, language: .zhHans)
                     == "系统自动 · 42.5°C · 3180 / 3240 RPM")
        precondition(menuBarContextSummary(status: autoStatus, connection: "Running", overrideRemaining: nil, language: .en)
                     == "System Auto · 42.5°C · 3180 / 3240 RPM")

        var emergencyStatus = activeFans
        emergencyStatus.mode = "emergency"
        emergencyStatus.tempOverall = 96.2
        precondition(menuBarContextSummary(status: emergencyStatus, connection: "运行中", overrideRemaining: nil, language: .zhHans)
                     == "紧急满转 · 96.2°C · 3180 / 3240 RPM")
        precondition(menuBarContextSummary(status: emergencyStatus, connection: "Running", overrideRemaining: nil, language: .en)
                     == "Emergency · 96.2°C · 3180 / 3240 RPM")
    }

    static func checkSampler() {
        let priorLanguage = AppLocale.shared.selection
        defer { AppLocale.shared.setLanguage(priorLanguage) }

        precondition(MonitorModule.defaults == [.cpu, .gpu, .memory, .power])
        precondition(!MonitorModule.defaults.contains(.disk) && !MonitorModule.defaults.contains(.network))
        precondition(MonitorModule.gpu.symbol == "square.3.layers.3d")
        AppLocale.shared.setLanguage(.zhHans)
        precondition(MonitorModule.gpu.title == "GPU 负载")
        AppLocale.shared.setLanguage(.en)
        precondition(MonitorModule.gpu.title == "GPU Load")

        let suite = "macfanctl.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let sampler = SystemMetricsSampler(preferences: defaults) { modules in
            precondition(modules.contains(.memory) && modules.contains(.gpu) && !modules.contains(.disk))
            return .init(cpu: [20, 10, 70, 0], gpu: 0.36, memory: (used: 4, total: 10), time: 2)
        }
        precondition(!sampler.isSampling && sampler.modules == MonitorModule.defaults)
        sampler.setActive(.popover, true)
        sampler.setActive(.popover, true)
        sampler.setActive(.overview, true)
        precondition(sampler.isSampling && sampler.activeConsumers.count == 2)
        wait { sampler.metrics.usedMemory == 4 && sampler.metrics.gpu == 0.36 }
        sampler.setActive(.popover, false)
        precondition(sampler.isSampling && sampler.activeConsumers == [.overview])
        sampler.setActive(.overview, false)
        precondition(!sampler.isSampling && sampler.metrics.usedMemory == nil && sampler.metrics.gpu == nil)
        sampler.setActive(.popover, true)
        sampler.setActive(.popover, false)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
        precondition(!sampler.isSampling && sampler.metrics.usedMemory == nil && sampler.metrics.gpu == nil)
        sampler.setModule(.network, enabled: true)
        precondition(defaults.bool(forKey: "ui.modules.network"))

        // Visibility & master module controls pause background sampling when hidden or empty
        sampler.setActive(.popover, true)
        precondition(sampler.isSampling)
        sampler.setShowInPopover(false)
        precondition(!sampler.isSampling && !sampler.isVisible(for: .popover))
        sampler.setActive(.overview, true)
        precondition(sampler.isSampling && sampler.isVisible(for: .overview))
        sampler.setShowInOverview(false)
        precondition(!sampler.isSampling)
        sampler.setShowInOverview(true)
        precondition(sampler.isSampling)
        sampler.setAllModules(enabled: false)
        precondition(sampler.modules.isEmpty && !sampler.isSampling)
        sampler.resetDefaultModules()
        precondition(sampler.modules == MonitorModule.defaults && sampler.showInPopover && sampler.showInOverview && sampler.isSampling)
        sampler.setActive(.popover, false)
        sampler.setActive(.overview, false)
        precondition(!sampler.isSampling)
    }

    static func checkMemoryBreakdown() {
        var info = vm_statistics64()
        info.active_count = 1_000_000          // includes file-backed active pages (old buggy formula)
        info.inactive_count = 900_000
        info.internal_page_count = 1_500_000   // anonymous pages
        info.purgeable_count = 100_000         // purgeable anonymous pages
        info.external_page_count = 800_000     // file-backed pages
        info.wire_count = 250_000              // wired pages
        info.compressor_page_count = 150_000   // pages occupied by compressor

        let pageSize: UInt64 = 16_384
        let total: UInt64 = 48 * 1_073_741_824
        let breakdown = SystemMetricsSampler.memoryBreakdown(from: info, pageSize: pageSize, total: total)

        let expectedApp: UInt64 = (1_500_000 - 100_000) * pageSize
        let expectedWired: UInt64 = 250_000 * pageSize
        let expectedCompressed: UInt64 = 150_000 * pageSize
        let expectedCached: UInt64 = (800_000 + 100_000) * pageSize
        let expectedUsed = expectedApp + expectedWired + expectedCompressed
        precondition(breakdown.app == expectedApp)
        precondition(breakdown.wired == expectedWired)
        precondition(breakdown.compressed == expectedCompressed)
        precondition(breakdown.cached == expectedCached)
        precondition(breakdown.used == expectedUsed)
        precondition(breakdown.total == total)

        // Guard against purgeable > internal underflow
        info.internal_page_count = 10
        info.purgeable_count = 50
        let safe = SystemMetricsSampler.memoryBreakdown(from: info, pageSize: pageSize, total: total)
        precondition(safe.app == 0 && safe.used == expectedWired + expectedCompressed)
    }

    static func checkGPUSamplerAndHistory() {
        let suite = "macfanctl.gpu.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var tick = 0
        let sampler = SystemMetricsSampler(preferences: defaults) { modules in
            tick += 1
            let activeTicks = UInt32(tick * 25)
            let idleTicks = UInt32(tick * 75)
            let gpuValue: Double
            if tick == 1 { gpuValue = 1.4 }
            else if tick == 2 { gpuValue = -0.2 }
            else { gpuValue = Double(tick % 10) / 10.0 }
            return .init(
                cpu: modules.contains(.cpu) ? [activeTicks, 0, idleTicks, 0] : nil,
                gpu: modules.contains(.gpu) ? gpuValue : nil,
                memory: (used: UInt64(tick), total: 16),
                time: Double(tick)
            )
        }

        // First active sample populates GPU (clamped 0...1) immediately and warm-up populates CPU ~0.30s later
        sampler.setActive(.popover, true)
        wait { sampler.metrics.gpu == 1.0 }
        wait { sampler.metrics.cpu != nil && sampler.metrics.gpu == 0.0 }

        // Stopping clears metrics cleanly and cancels warm-up
        sampler.setModule(.gpu, enabled: false)
        precondition(!sampler.modules.contains(.gpu))
        precondition(defaults.object(forKey: "ui.modules.gpu") as? Bool == false)
        sampler.setActive(.popover, false)
        precondition(!sampler.isSampling && sampler.metrics.gpu == nil && sampler.metrics.cpu == nil)
    }

    static func checkLocalization() {
        let suite = "macfanctl.locale.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        precondition(AppLocale.resolve(.system, preferredLanguages: ["en-US"]) == .en)
        precondition(AppLocale.resolve(.system, preferredLanguages: ["zh-Hans-CN"]) == .zhHans)
        precondition(AppLocale.resolve(.en, preferredLanguages: ["zh-Hans-CN"]) == .en)
        precondition(AppLocale.resolve(.zhHans, preferredLanguages: ["en-US"]) == .zhHans)

        let locale = AppLocale(preferences: defaults)
        precondition(locale.selection == .system)
        locale.setLanguage(.en)
        precondition(locale.resolved == .en && defaults.string(forKey: AppLocale.storageKey) == "en")
        let reloaded = AppLocale(preferences: defaults)
        precondition(reloaded.selection == .en && reloaded.resolved == .en)

        // Built-in profiles translate cleanly; custom profile names remain verbatim
        precondition(L.profileName(id: "quiet", label: "静音优先", language: .en) == "Quiet")
        precondition(L.profileName(id: "quiet", label: "Quiet", language: .zhHans) == "静音优先")
        precondition(L.profileName(id: "custom-gaming", label: "Gaming", language: .zhHans) == "Gaming")
        precondition(L.profileName(id: "custom-gaming", label: "游戏", language: .en) == "游戏")

        // Overrides and mode labels translate cleanly
        precondition(L.overrideLabel("专注静音", language: .en) == "Quiet Focus")
        precondition(L.overrideLabel("手动定速", language: .en) == "Manual RPM")
        var linearStatus = StatusSnapshot.stopped()
        linearStatus.mode = "profile"
        linearStatus.effectiveStrategy = "linear"
        precondition(L.modeLabel(status: linearStatus, language: .en) == "Linear Curve")
        linearStatus.effectiveStrategy = "step"
        precondition(L.modeLabel(status: linearStatus, language: .en) == "Stepped")
    }

    static func checkPopoverReanchor() {
        let externalVisible = CGRect(x: 1728, y: 0, width: 2560, height: 1415)
        let centeredButton = CGRect(x: 2980, y: 1415, width: 40, height: 24)
        precondition(!popoverNeedsReanchor(
            popoverFrame: CGRect(x: 2832, y: 965, width: 336, height: 450),
            buttonScreenFrame: centeredButton,
            visibleFrame: externalVisible,
            sameScreen: true
        ))
        precondition(popoverNeedsReanchor(
            popoverFrame: CGRect(x: 3944, y: 965, width: 336, height: 450),
            buttonScreenFrame: centeredButton,
            visibleFrame: externalVisible,
            sameScreen: true
        ))
        precondition(popoverNeedsReanchor(
            popoverFrame: CGRect(x: 2832, y: 965, width: 336, height: 450),
            buttonScreenFrame: centeredButton,
            visibleFrame: externalVisible,
            sameScreen: false
        ))
        precondition(popoverNeedsReanchor(
            popoverFrame: CGRect(x: 2832, y: 700, width: 336, height: 450),
            buttonScreenFrame: centeredButton,
            visibleFrame: externalVisible,
            sameScreen: true
        ))

        let rightEdgeButton = CGRect(x: 4160, y: 1415, width: 40, height: 24)
        precondition(!popoverNeedsReanchor(
            popoverFrame: CGRect(x: 3944, y: 965, width: 336, height: 450),
            buttonScreenFrame: rightEdgeButton,
            visibleFrame: externalVisible,
            sameScreen: true
        ))
    }

    static func wait(until condition: () -> Bool, file: StaticString = #file, line: UInt = #line) {
        let deadline = Date(timeIntervalSinceNow: 4)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        precondition(condition(), "Timed out waiting for change", file: file, line: line)
    }
}
