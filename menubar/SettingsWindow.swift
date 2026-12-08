import AppKit
import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case menuBar, monitoring, control, integration, services

    var id: Self { self }
    var title: String {
        switch self {
        case .menuBar: return tr("外观与菜单栏", "Appearance")
        case .monitoring: return tr("监控模块", "Monitors")
        case .control: return tr("控温默认", "Control")
        case .integration: return tr("CLI 与 MCP", "CLI & MCP")
        case .services: return tr("服务与日志", "Services")
        }
    }
    var icon: String {
        switch self {
        case .menuBar: return "menubar.rectangle"
        case .monitoring: return "waveform.path"
        case .control: return "thermometer.medium"
        case .integration: return "terminal"
        case .services: return "gearshape.2"
        }
    }
}

enum IntegrationClient: String, CaseIterable, Identifiable {
    case claude = "Claude Desktop"
    case cursor = "Cursor"
    case antigravity = "Antigravity"

    var id: Self { self }
    var configLocation: String {
        switch self {
        case .claude: return "~/Library/Application Support/Claude/claude_desktop_config.json"
        case .cursor: return "~/.cursor/mcp.json"
        case .antigravity: return "~/.gemini/config/mcp_config.json"
        }
    }
}

struct IntegrationPaths {
    let cli: String
    let mcp: String

    init(resources: String? = Bundle.main.resourcePath,
         executable: String? = Bundle.main.executablePath,
         isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) {
        let installed = "/Applications/MacFanCtl.app/Contents/Resources"
        let executableDirectory = executable.map { ($0 as NSString).deletingLastPathComponent }
        let local = executableDirectory.flatMap { directory in
            (directory as NSString).lastPathComponent == "build" ? directory : nil
        } ?? URL(fileURLWithPath: "build", isDirectory: true).standardizedFileURL.path
        func bundled(_ name: String) -> String {
            let canonical = installed + "/" + name
            let dev = local + "/" + name
            var choices = [canonical]
            if let resources { choices.append(resources + "/" + name) }
            choices.append(dev)
            if name == "macfanctl" { choices.append("/usr/local/bin/macfanctl") }
            return choices.first(where: isExecutable) ?? canonical
        }
        cli = bundled("macfanctl")
        mcp = bundled("macfanctl-mcp")
    }

    var configuration: String {
        let servers: [String: Any] = ["mcpServers": ["macfanctl": ["command": mcp, "args": [String]()]]]
        let data = try! JSONSerialization.data(withJSONObject: servers, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    var commands: String {
        let path = "'" + cli.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        \(path) control status --json
        \(path) control set-override --rpm 4200 --duration 300 --json
        \(path) control clear-override --json
        """
    }
}

final class SettingsWindow {
    private let model: DashboardModel
    private let sampler: SystemMetricsSampler
    private let install: () -> Void
    private var controller: NSWindowController?
    private var languageObserver: Any?
    private var appearanceObserver: Any?

    init(model: DashboardModel, sampler: SystemMetricsSampler, install: @escaping () -> Void) {
        self.model = model
        self.sampler = sampler
        self.install = install
        languageObserver = NotificationCenter.default.addObserver(
            forName: .appLanguageDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.controller?.window?.title = tr("MacFanCtl 设置", "MacFanCtl Settings")
        }
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: .appAppearanceDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.controller?.window?.appearance = AppTheme.shared.selection.nsAppearance
        }
    }

    deinit {
        if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) }
        if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) }
    }

    func show() {
        if controller == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(
                model: model, sampler: sampler, install: install)))
            window.title = tr("MacFanCtl 设置", "MacFanCtl Settings")
            window.appearance = AppTheme.shared.selection.nsAppearance
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.setFrame(NSRect(origin: .zero, size: NSSize(width: 560, height: 625)), display: false)
            window.minSize = NSSize(width: 540, height: 490)
            window.isReleasedWhenClosed = false
            window.center()
            controller = NSWindowController(window: window)
        }
        controller?.window?.appearance = AppTheme.shared.selection.nsAppearance
        if !model.busy { model.load("settings-get", report: false) }
        controller?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        controller?.window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var sampler: SystemMetricsSampler
    let install: () -> Void
    var paths = IntegrationPaths()
    @ObservedObject private var locale = AppLocale.shared
    @ObservedObject private var theme = AppTheme.shared
    @ViewState var tab: SettingsTab = .menuBar
    @ViewState private var integration: IntegrationClient = .claude
    @ViewState private var controlDraft = EditableConfig()
    @ViewState private var logDraft = EditableConfig()
    @ViewState private var copied = ""
    @ViewState private var serviceError = ""
    @ViewState private var loginStatus = SMAppService.mainApp.status
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            DashboardCanvas()
            VStack(spacing: 0) {
                VStack(spacing: 10) {
                    Text(tr("MacFanCtl 设置", "MacFanCtl Settings"))
                        .font(DesignType.brand)
                        .tracking(-0.02)
                        .foregroundStyle(.primary)
                        .padding(.top, 14)

                    SpringSegmentedTabs(
                        options: SettingsTab.allCases.map {
                            .init(value: $0, title: $0.title, symbol: $0.icon)
                        },
                        selection: $tab,
                        height: 32,
                        horizontalPadding: 10
                    )
                    .padding(.bottom, 10)
                }
                .frame(maxWidth: .infinity)

                Divider().opacity(contrast == .increased ? 0.65 : 0.35)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Group {
                            switch tab {
                            case .menuBar: menuBarSettings
                            case .monitoring: monitoringSettings
                            case .control: controlSettings
                            case .integration: integrationSettings
                            case .services: serviceSettings
                            }
                        }
                        .id(tab)
                        .transition(reduceMotion ? .identity : .opacity)

                        if (tab == .menuBar || tab == .control || tab == .services), !model.settingsNotice.isEmpty {
                            HStack {
                                Text(model.settingsNotice)
                                    .font(.system(size: 11))
                                    .foregroundStyle(model.settingsNoticeIsError ? ThermalBand.hot.color(scheme) : .secondary)
                                    .textSelection(.enabled)
                                if model.conflictingCommand == "settings-save" {
                                    Button(tr("重新读取配置", "Reload Config")) { model.load("settings-get") }
                                }
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: tab)
            }
            .id(locale.resolved)
        }
        .ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(theme.selection.colorScheme)
        .font(.system(size: 13))
        .onChange(of: tab) { _ in copied = "" }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
    }

    private var menuBarSettings: some View {
        let displayBinding = Binding<String>(
            get: { model.effectiveMenubarDisplay },
            set: { model.setMenuBarAppearance(display: $0) }
        )
        let iconBinding = Binding<String>(
            get: { model.effectiveMenubarIcon },
            set: { model.setMenuBarAppearance(icon: $0) }
        )
        let textBinding = Binding<String>(
            get: { model.effectiveMenubarText },
            set: { model.setMenuBarAppearance(text: $0) }
        )
        let animateBinding = Binding<Bool>(
            get: { model.effectiveMenubarAnimate },
            set: { model.setMenuBarAppearance(animate: $0) }
        )
        let languageBinding = Binding<AppLanguage>(
            get: { locale.selection },
            set: { locale.setLanguage($0) }
        )
        let appearanceBinding = Binding<AppAppearance>(
            get: { theme.selection },
            set: { theme.setAppearance($0) }
        )

        return VStack(alignment: .leading, spacing: 12) {
            settingsGroup {
                settingsRow(tr("显示风格", "Appearance"), icon: "circle.lefthalf.filled") {
                    SpringSegmentedTabs(
                        options: AppAppearance.allCases.map {
                            .init(value: $0, title: $0.displayTitle(in: locale.resolved), symbol: $0.symbol)
                        },
                        selection: appearanceBinding,
                        height: 30,
                        horizontalPadding: 10
                    )
                }
                Divider().opacity(0.55)
                settingsRow(tr("界面语言", "Language"), icon: "globe") {
                    Picker(tr("界面语言", "Language"), selection: languageBinding) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.displayTitle(in: locale.resolved)).tag(option)
                        }
                    }.labelsHidden().pickerStyle(.menu).frame(width: 156, alignment: .trailing)
                }
            }

            if model.daemonOutdated {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(ThermalBand.warm.color(scheme))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("检测到旧版后台服务", "Older Daemon Detected"))
                            .font(.system(size: 12, weight: .semibold))
                        Text(tr("菜单栏选项已本地即时生效，升级后台服务后将完全同步到系统配置。",
                                "Appearance preferences apply locally now; upgrade the daemon to sync system config."))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Button(tr("升级后台服务", "Upgrade Daemon"), action: install)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .modifier(PanelSurface(padding: 12, radius: 14, tint: ThermalBand.warm.color(scheme)))
            }

            HStack(spacing: 10) {
                menuPreview(dark: false)
                menuPreview(dark: true)
            }

            settingsGroup {
                settingsRow(tr("显示方式", "Display Mode")) {
                    Picker(tr("显示方式", "Display Mode"), selection: displayBinding) {
                        Text(tr("仅图标", "Icon Only")).tag("icon")
                        Text(tr("图标 + 单值", "Icon + Value")).tag("both")
                        Text(tr("紧凑双行", "Compact Stack")).tag("stack")
                        Text(tr("仅文字", "Text Only")).tag("text")
                    }.labelsHidden().pickerStyle(.menu).frame(width: 156, alignment: .trailing)
                }
                Divider().opacity(0.55)
                settingsRow(tr("图标样式", "Icon Style")) {
                    Picker(tr("图标样式", "Icon Style"), selection: iconBinding) {
                        Text(tr("精工六叶", "6-Blade Turbine")).tag("fan")
                        Text(tr("四叶轻风", "4-Blade Classic")).tag("fan-classic")
                        Text(tr("护环涡轮", "Ringed Impeller")).tag("fan-ringed")
                        Text(tr("三叶旋翼", "3-Blade Rotor")).tag("fan-tri")
                        Text(tr("动态温控环", "Thermal Ring")).tag("ring")
                        Text(tr("极简温度计", "Minimal Gauge")).tag("temperature")
                    }.labelsHidden().pickerStyle(.menu).frame(width: 156, alignment: .trailing)
                }
                Divider().opacity(0.55)
                settingsRow(tr("文字数据源", "Text Metric")) {
                    Picker(tr("文字数据源", "Text Metric"), selection: textBinding) {
                        Text(tr("综合温度", "Temperature")).tag("temperature")
                        Text(tr("风扇转速", "Fan RPM")).tag("rpm")
                        Text(tr("实时功耗", "Power")).tag("power")
                    }.labelsHidden().pickerStyle(.menu).frame(width: 156, alignment: .trailing)
                }
                Divider().opacity(0.55)
                settingsRow(tr("开启动态旋转", "Animate Fan Icon")) {
                    Toggle(tr("开启动态旋转", "Animate Fan Icon"), isOn: animateBinding)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(tr("面板风扇样式", "Dashboard Fan Style"))
                    .font(DesignType.control)
                    .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                HStack(spacing: 10) {
                    ForEach(FanVisualStyle.allCases) { style in
                        FanStyleOptionCard(
                            style: style,
                            selected: model.fanStyle == style,
                            animate: model.effectiveMenubarAnimate
                        ) {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                model.setFanStyle(style)
                            }
                        }
                    }
                }
            }
        }
    }

    private func menuPreview(dark: Bool) -> some View {
        var preview = StatusSnapshot.stopped()
        preview.running = true
        preview.tempOverall = 68
        preview.powerSystemW = 18.4
        preview.fans = [FanSnapshot(index: 0, actual: 3200, target: 3600, minRPM: 2300, maxRPM: 6800, mode: 1)]
        let spec = MenuBarStatusSpec(display: model.effectiveMenubarDisplay,
                                     glyph: model.effectiveMenubarIcon,
                                     source: model.effectiveMenubarText, status: preview)
        let image = makeStatusImage(spec, lightInk: dark)
        return VStack(alignment: .leading, spacing: 6) {
            Text(dark ? tr("深色菜单栏", "Dark Menu Bar") : tr("浅色菜单栏", "Light Menu Bar"))
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            HStack {
                Image(systemName: "apple.logo").accessibilityHidden(true)
                Spacer()
                Image(nsImage: image).renderingMode(.original)
                Image(systemName: "wifi")
            }
            .padding(.horizontal, 12).frame(height: 36)
            .foregroundStyle(dark ? Color.white : Color.black)
            .background(dark ? InterfaceTint.rgb(0x1C232B) : InterfaceTint.rgb(0xE8EFF5),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.primary.opacity(contrast == .increased ? 0.65 : 0.10), lineWidth: 0.75)
            }
            .accessibilityLabel(spec.primary + (spec.secondary.map { "，" + $0 } ?? ""))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var monitoringSettings: some View {
        let allEnabled = sampler.modules.count == MonitorModule.allCases.count
        let noneEnabled = sampler.modules.isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            Text(tr("按需开关 CPU、GPU、内存等系统遥测项；全部关闭或隐藏时将自动暂停后台采样。",
                    "Show or hide CPU, GPU, memory, and I/O telemetry on demand; sampling stops automatically when hidden."))
                .font(.system(size: 11.5)).foregroundStyle(.secondary)

            settingsGroup {
                settingsRow(tr("在菜单栏面板显示", "Show in Menu Bar Popover"), icon: "menubar.rectangle") {
                    Toggle(tr("在菜单栏面板显示", "Show in Menu Bar Popover"), isOn: Binding(
                        get: { sampler.showInPopover },
                        set: { sampler.setShowInPopover($0) }
                    ))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                Divider().opacity(0.55)
                settingsRow(tr("在控制台状态页显示", "Show in Console Overview"), icon: "macwindow") {
                    Toggle(tr("在控制台状态页显示", "Show in Console Overview"), isOn: Binding(
                        get: { sampler.showInOverview },
                        set: { sampler.setShowInOverview($0) }
                    ))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Text(tr("显示项目", "Telemetry Items"))
                    .font(DesignType.control)
                    .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                Spacer()
                Button(tr("全部开启", "Show All")) { sampler.setAllModules(enabled: true) }
                    .buttonStyle(.bordered).controlSize(.mini).disabled(allEnabled)
                Button(tr("默认核心", "Defaults")) { sampler.resetDefaultModules() }
                    .buttonStyle(.bordered).controlSize(.mini)
                Button(tr("全部隐藏", "Hide All")) { sampler.setAllModules(enabled: false) }
                    .buttonStyle(.bordered).controlSize(.mini).disabled(noneEnabled)
            }
            .padding(.horizontal, 2)

            settingsGroup {
                ForEach(MonitorModule.allCases) { module in
                    if module != MonitorModule.allCases.first { Divider().opacity(0.55) }
                    settingsRow(module.title, icon: module.symbol) {
                        Toggle(module.title, isOn: Binding(get: { sampler.modules.contains(module) },
                                                          set: { sampler.setModule(module, enabled: $0) }))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }.padding(.vertical, 2)
                }
            }
            .opacity((sampler.showInPopover || sampler.showInOverview) ? 1 : 0.55)
        }
    }

    private var controlSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsGroup(spacing: 10) {
                field(tr("交还 macOS 温度", "Auto Hand-Back Temp"),
                      tr("低于此温度时交回系统控扇。", "Return fan control to macOS below this temperature."),
                      "°C", \.autoBelowC, 58)
                Divider().opacity(0.45)
                field(tr("紧急满转温度", "Emergency Full Speed"),
                      tr("任一温度传感器到线即满转。", "Run all fans at max RPM when any sensor hits this threshold."),
                      "°C", \.emergencyTempC, 95)
                Divider().opacity(0.45)
                field(tr("阶梯降档回差", "Stepped Hysteresis"),
                      tr("比上档边界再低多少才考虑降档。", "Degrees below a step boundary before considering downshift."),
                      "°C", \.stepHysteresisC, 3)
                Divider().opacity(0.45)
                field(tr("降档确认时间", "Downshift Hold"),
                      tr("持续降温多久才进入低档。", "Seconds sustained below threshold before stepping down."),
                      tr("秒", "s"), \.downshiftHoldSeconds, 30)
                Divider().opacity(0.45)
                field(tr("回升接管滞回", "Re-Engage Hysteresis"),
                      tr("交还后需再升高多少才接回。", "Margin above hand-back temperature before taking over again."),
                      "°C", \.autoHysteresisC, 2)
                Divider().opacity(0.45)
                field(tr("曲线平滑时间", "Linear Smoothing"),
                      tr("降温时缓和曲线目标变化。", "Smoothing window for gradual target changes on cooldown."),
                      tr("秒", "s"), \.linearSmoothingSeconds, 4)
                Divider().opacity(0.45)
                field(tr("每秒降速上限", "Max Downshift Rate"),
                      tr("限制风扇每秒下降的转速。", "Maximum RPM reduction per second during deceleration."),
                      "RPM/s", \.downshiftRpmPerSecond, 800)
            }.disabled(!model.online || model.busy || model.settings == nil)
            saveButton(controlDraft) { controlDraft = EditableConfig() }
        }
    }

    private func field(_ title: String, _ detail: String, _ unit: String, _ key: WritableKeyPath<EditableConfig, Double?>,
                       _ fallback: Double) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            TextField(title, value: draftValue($controlDraft, key, fallback), format: .number.grouping(.never))
                .labelsHidden().precisionInput(width: 72)
            Text(unit).font(DesignType.caption).foregroundStyle(InterfaceTint.mutedLabel(scheme)).frame(width: 40, alignment: .leading)
        }
    }

    private var integrationSettings: some View {
        VStack(spacing: 10) {
            InstrumentSection("CLI", "terminal") {
                binaryStatus(paths.cli)
                Button(copied == "CLI" ? tr("已复制命令", "Copied Commands") : tr("复制常用 JSON 命令", "Copy JSON Commands")) {
                    copy(paths.commands, label: "CLI")
                }.buttonStyle(.bordered).controlSize(.small)
            }
            InstrumentSection("MCP", "point.3.connected.trianglepath.dotted") {
                binaryStatus(paths.mcp)
                SpringSegmentedTabs(
                    options: IntegrationClient.allCases.map { .init(value: $0, title: $0.rawValue) },
                    selection: $integration,
                    height: 30,
                    horizontalPadding: 11
                )
                Text(integration.configLocation).font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Text(tr("将 macfanctl 条目合并到现有配置。", "Merge the macfanctl server entry into your config."))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer(minLength: 5)
                    Button(copied == "MCP" ? tr("已复制 JSON", "Copied JSON") : tr("复制 JSON", "Copy JSON")) {
                        copy(paths.configuration, label: "MCP")
                    }.buttonStyle(.borderedProminent).controlSize(.small)
                }
            }
        }
    }

    private func binaryStatus(_ path: String) -> some View {
        let exists = FileManager.default.isExecutableFile(atPath: path)
        return VStack(alignment: .leading, spacing: 3) {
            Label(exists ? tr("可执行文件可用", "Executable Available") : tr("未找到可执行文件", "Executable Not Found"),
                  systemImage: exists ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(exists ? InterfaceTint.emerald(scheme) : ThermalBand.warm.color(scheme))
            Text(path).font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var serviceSettings: some View {
        VStack(spacing: 10) {
            InstrumentSection(tr("后台服务", "Background Daemon"), "gearshape.2") {
                HStack {
                    ConnectionIndicator(model: model)
                    Spacer()
                    TimelineView(.periodic(from: .now, by: 2)) { context in
                        let url = URL(fileURLWithPath: "/var/run/macfanctl.heartbeat")
                        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                        let age = modified.map { max(0, context.date.timeIntervalSince($0)) }
                        let healthy = age.map { $0 <= 30 } ?? false
                        Text(age.map {
                            healthy
                                ? tr("Watchdog · 心跳 \(Int($0))s", "Watchdog · Heartbeat \(Int($0))s")
                                : tr("Watchdog · 心跳过期", "Watchdog · Stale")
                        } ?? tr("Watchdog · 暂无心跳", "Watchdog · No Heartbeat"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(healthy ? InterfaceTint.emerald(scheme) : ThermalBand.warm.color(scheme))
                    }
                }
                HStack {
                    Toggle(tr("登录时启动", "Launch at Login"), isOn: Binding(get: { loginStatus == .enabled }, set: changeLoginItem))
                    Spacer(minLength: 8)
                    Button(tr("安装或修复后台服务", "Install or Repair Daemon"), action: install)
                        .buttonStyle(.bordered).controlSize(.small)
                }
                if loginStatus == .requiresApproval {
                    Button(tr("在系统设置中允许登录项", "Allow Login Item in System Settings")) {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
                if !serviceError.isEmpty { Text(serviceError).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            InstrumentSection(tr("日志", "Logging"), "doc.text") {
                LabeledContent(tr("日志路径", "Log Path")) {
                    TextField(tr("日志路径", "Log Path"), text: draftValue($logDraft, \.logPath, "/var/log/macfanctl.log"))
                        .labelsHidden().precisionInput(alignment: .leading)
                }
                LabeledContent(tr("保留天数", "Retention (Days)")) {
                    TextField(tr("保留天数", "Retention (Days)"), value: draftValue($logDraft, \.logRetentionDays, 14), format: .number)
                        .labelsHidden().precisionInput(width: 72)
                }
                Toggle(tr("自动清理过期日志", "Auto-prune Old Logs"), isOn: draftValue($logDraft, \.logCleanup, true))
            }.disabled(!model.online || model.busy || model.settings == nil)
            saveButton(logDraft) { logDraft = EditableConfig() }
        }
    }

    private func settingsRow<Content: View>(
        _ title: String, icon: String? = nil, @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 10) {
            Group {
                if let icon {
                    Label {
                        Text(title)
                    } icon: {
                        Image(systemName: icon).foregroundStyle(.secondary).frame(width: 18)
                    }
                } else {
                    Text(title)
                }
            }.accessibilityHidden(true)
            Spacer(minLength: 12)
            content()
        }
    }

    private func settingsGroup<Content: View>(
        spacing: CGFloat = 10, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: spacing, content: content)
            .modifier(PanelSurface(padding: 14, radius: 16))
    }

    private func draftValue<T: Equatable>(_ draft: Binding<EditableConfig>, _ key: WritableKeyPath<EditableConfig, T?>,
                                           _ fallback: T) -> Binding<T> {
        Binding(get: { draft.wrappedValue[keyPath: key] ?? model.settings?.settings[keyPath: key] ?? fallback },
                set: { value in
                    let baseline = model.settings?.settings[keyPath: key] ?? fallback
                    draft.wrappedValue[keyPath: key] = value == baseline ? nil : value
                })
    }

    private func saveButton(_ edits: EditableConfig, onSaved: @escaping () -> Void) -> some View {
        HStack {
            Spacer()
            Button(tr("保存设置", "Save Settings")) { model.saveSettings(edits, onSaved: onSaved) }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .disabled(!model.online || model.busy || edits == EditableConfig())
        }
    }

    private func copy(_ text: String, label: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(text, forType: .string) { copied = label }
    }

    private func changeLoginItem(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            serviceError = ""
        } catch {
            serviceError = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
    }
}

private struct FanStyleOptionCard: View {
    let style: FanVisualStyle
    let selected: Bool
    let animate: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var hovered = false
    @ViewState private var cursorPushed = false

    var body: some View {
        let accent = InterfaceTint.accent(scheme)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: action) {
            VStack(spacing: 6) {
                SkeuomorphicTurbineView(
                    rpm: 2800,
                    maxRPM: 6800,
                    temperature: 64,
                    showProgressRing: true,
                    animate: animate,
                    style: style
                )
                .frame(width: 48, height: 48)
                Text(style.title)
                    .font(DesignType.control)
                    .foregroundStyle(selected ? accent : .primary)
                Text(style.subtitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 6)
            .background {
                shape.fill(selected
                    ? accent.opacity(scheme == .dark ? (hovered ? 0.19 : 0.14) : (hovered ? 0.12 : 0.08))
                    : InterfaceTint.cardSurface(scheme).opacity(hovered ? 1 : (scheme == .dark ? 0.86 : 0.92)))
            }
            .overlay {
                shape.strokeBorder(
                    selected ? accent.opacity(hovered ? 0.85 : 0.65)
                        : (contrast == .increased ? Color.primary.opacity(0.45)
                            : (hovered
                                ? (scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12))
                                : (scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)))),
                    lineWidth: selected ? 1.25 : 0.75
                )
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(accent)
                        .padding(7)
                }
            }
            .scaleEffect(hovered ? 1.015 : 1.0)
            .animation(.easeOut(duration: 0.15), value: hovered)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { isHovering in
            hovered = isHovering
            setCursor(isHovering)
        }
        .onDisappear { setCursor(false) }
    }

    private func setCursor(_ active: Bool) {
        guard cursorPushed != active else { return }
        cursorPushed = active
        if active { NSCursor.pointingHand.push() } else { NSCursor.pop() }
    }
}
