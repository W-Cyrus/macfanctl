import AppKit
import Combine
import SwiftUI

enum DashboardPage: String, CaseIterable {
    case overview, profiles, schedule, sensors

    var title: String {
        switch self {
        case .overview: return tr("状态", "Status")
        case .profiles: return tr("策略", "Profiles")
        case .schedule: return tr("定时", "Schedule")
        case .sensors: return tr("传感器", "Sensors")
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "waveform.path.ecg"
        case .profiles: return "slider.horizontal.3"
        case .schedule: return "clock"
        case .sensors: return "cpu"
        }
    }
}

final class DashboardWindow {
    private let model: DashboardModel
    private let sampler: SystemMetricsSampler
    private let install: () -> Void
    private let openSettings: () -> Void
    private var controller: NSWindowController?
    private var appearanceObserver: Any?

    init(model: DashboardModel, sampler: SystemMetricsSampler, install: @escaping () -> Void,
         openSettings: @escaping () -> Void) {
        self.model = model
        self.sampler = sampler
        self.install = install
        self.openSettings = openSettings
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: .appAppearanceDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.controller?.window?.appearance = AppTheme.shared.selection.nsAppearance
        }
    }

    deinit {
        if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) }
    }

    func show(_ page: DashboardPage? = nil) {
        if let page { model.page = page }
        if controller == nil {
            let window = NSWindow(
                contentViewController: NSHostingController(
                    rootView: DashboardView(model: model, sampler: sampler, install: install, openSettings: openSettings)
                ))
            window.title = "MacFanCtl"
            window.appearance = AppTheme.shared.selection.nsAppearance
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.setFrame(NSRect(origin: .zero, size: NSSize(width: 900, height: 650)), display: false)
            window.minSize = NSSize(width: 680, height: 500)
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("MacFanCtl.dashboard")
            controller = NSWindowController(window: window)
        }
        controller?.window?.appearance = AppTheme.shared.selection.nsAppearance
        controller?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        controller?.window?.makeKeyAndOrderFront(nil)
    }
}

enum OptimisticControlMode: Equatable {
    case schedule
    case automatic
    case profile(String)
    case override(kind: String, label: String?, rpm: Double?)
    case clearingOverride
}

enum ConnectionKind: Equatable {
    case connecting
    case running
    case stale
    case offline
    case unauthorized
    case invalidResponse
    case waitingSample

    var localizedText: String {
        switch self {
        case .connecting: return tr("正在连接", "Connecting")
        case .running: return tr("运行中", "Running")
        case .stale: return tr("数据过期", "Stale Data")
        case .offline: return tr("服务离线", "Daemon Offline")
        case .unauthorized: return tr("权限不足", "Permission Denied")
        case .invalidResponse: return tr("无法解析服务响应", "Invalid Daemon Response")
        case .waitingSample: return tr("等待服务采样", "Waiting for Telemetry")
        }
    }
}

final class DashboardModel: ObservableObject {
    private static let keyFanStyle = "ui.appearance.fanStyle"
    private static let keyMenubarIcon = "ui.appearance.menubarIcon"
    private static let keyMenubarDisplay = "ui.appearance.menubarDisplay"
    private static let keyMenubarText = "ui.appearance.menubarText"
    private static let keyMenubarAnimate = "ui.appearance.menubarAnimate"

    @Published var profileID = ""
    @Published var page: DashboardPage? {
        didSet {
            if let page {
                preferences.set(page.rawValue, forKey: "ui.lastMainPage")
            }
        }
    }
    @Published var status: StatusSnapshot?
    @Published var profilesSnapshot: ProfilesSnapshot?
    @Published var history: [StatusSnapshot] = []
    @Published var policy: PolicyDocument?
    @Published private(set) var savedPolicy: PolicyDocument?
    @Published var settings: SettingsDocument?
    @Published var connection = ConnectionKind.connecting.localizedText
    @Published private(set) var connectionKind: ConnectionKind = .connecting
    @Published var online = false
    @Published var optimisticMode: OptimisticControlMode?
    @Published var fanStyle: FanVisualStyle
    @Published var localMenubarIcon: String?
    @Published var localMenubarDisplay: String?
    @Published var localMenubarText: String?
    @Published var localMenubarAnimate: Bool?
    @Published var popoverError = ""
    @Published var dashboardBanner = ""
    @Published var settingsNotice = ""
    @Published var settingsNoticeIsError = false
    @Published var daemonOutdated = false
    private var pending: (command: String, profile: String?, timestamp: Double, deadline: Date)?
    var onStatus: ((StatusSnapshot?) -> Void)?

    @Published var message = ""
    @Published var busy = false
    @Published private(set) var conflictingCommand: String?
    private var polling = false
    private var profilesGeneration = 0
    private var appearanceSyncNeeded = false
    private let pollingQueue = DispatchQueue(label: "macfanctl.status")
    private let transport = DispatchQueue(label: "macfanctl.dashboard")

    private let client: DaemonClient
    private let preferences: UserDefaults
    private var languageObserver: Any?

    init(client: DaemonClient = DaemonClient(), preferences: UserDefaults = .standard) {
        self.client = client
        self.preferences = preferences
        page = preferences.string(forKey: "ui.lastMainPage").flatMap(DashboardPage.init(rawValue:)) ?? .overview
        fanStyle = preferences.string(forKey: Self.keyFanStyle).flatMap(FanVisualStyle.init(rawValue:)) ?? .turbine
        localMenubarIcon = preferences.string(forKey: Self.keyMenubarIcon)
        localMenubarDisplay = preferences.string(forKey: Self.keyMenubarDisplay)
        localMenubarText = preferences.string(forKey: Self.keyMenubarText)
        localMenubarAnimate = preferences.object(forKey: Self.keyMenubarAnimate) as? Bool
        languageObserver = NotificationCenter.default.addObserver(
            forName: .appLanguageDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.connection = self.connectionKind.localizedText
        }
    }

    deinit {
        if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) }
    }

    private func setConnection(_ kind: ConnectionKind) {
        connectionKind = kind
        connection = kind.localizedText
    }

    var effectiveMenubarIcon: String {
        localMenubarIcon ?? settings?.settings.menubarIcon ?? profilesSnapshot?.menubarIcon ?? "fan"
    }

    var effectiveMenubarDisplay: String {
        localMenubarDisplay ?? settings?.settings.menubarDisplay ?? profilesSnapshot?.menubarDisplay ?? "icon"
    }

    var effectiveMenubarText: String {
        localMenubarText ?? settings?.settings.menubarText ?? profilesSnapshot?.menubarText ?? "temperature"
    }

    var effectiveMenubarAnimate: Bool {
        localMenubarAnimate ?? settings?.settings.menubarAnimate ?? profilesSnapshot?.menubarAnimate ?? false
    }

    var effectiveAutoOverride: Bool {
        if let optimisticMode {
            switch optimisticMode {
            case .automatic: return true
            case .schedule, .profile, .clearingOverride: return false
            case .override(let kind, _, _): return kind == "auto"
            }
        }
        return status?.autoOverride == true
    }

    /// The profile currently governing control (including when temporarily handed
    /// back to macOS below `auto_below_c`), synchronized across Popover and Console.
    var effectiveActiveProfileID: String? {
        if let optimisticMode {
            switch optimisticMode {
            case .profile(let id): return id
            case .automatic: return nil
            case .override(let kind, _, _):
                return kind == "profile" ? status?.profile : nil
            case .schedule, .clearingOverride:
                break
            }
        }
        guard online, let status else { return nil }
        if status.autoOverride { return nil }
        if let overrideKind = status.overrideKind, overrideKind != "profile" { return nil }
        if status.mode == "fixed" { return nil }
        if status.mode == "auto" && !status.profileOverride && status.effectiveAutoBelowC == nil {
            return nil
        }
        let candidate = status.profile
        return candidate.isEmpty || candidate == "-" ? nil : candidate
    }

    func setFanStyle(_ style: FanVisualStyle) {
        fanStyle = style
        preferences.set(style.rawValue, forKey: Self.keyFanStyle)
        settingsNotice = ""
        settingsNoticeIsError = false
    }

    func setMenuBarAppearance(icon: String? = nil, display: String? = nil, text: String? = nil, animate: Bool? = nil) {
        if let icon {
            localMenubarIcon = icon
            preferences.set(icon, forKey: Self.keyMenubarIcon)
        }
        if let display {
            localMenubarDisplay = display
            preferences.set(display, forKey: Self.keyMenubarDisplay)
        }
        if let text {
            localMenubarText = text
            preferences.set(text, forKey: Self.keyMenubarText)
        }
        if let animate {
            localMenubarAnimate = animate
            preferences.set(animate, forKey: Self.keyMenubarAnimate)
        }
        profilesGeneration += 1
        if profilesSnapshot != nil {
            profilesSnapshot?.menubarIcon = effectiveMenubarIcon
            profilesSnapshot?.menubarDisplay = effectiveMenubarDisplay
            profilesSnapshot?.menubarText = effectiveMenubarText
            profilesSnapshot?.menubarAnimate = effectiveMenubarAnimate
        }
        settingsNotice = ""
        settingsNoticeIsError = false
        onStatus?(online ? status : nil)

        guard online, settings != nil else { return }
        if busy {
            appearanceSyncNeeded = true
            return
        }
        syncAppearanceToDaemon()
    }

    private func syncAppearanceToDaemon() {
        appearanceSyncNeeded = false
        guard online, settings != nil else { return }
        let requestedIcon = effectiveMenubarIcon
        let requestedDisplay = effectiveMenubarDisplay
        let requestedText = effectiveMenubarText
        let requestedAnimate = effectiveMenubarAnimate
        let edit = EditableConfig(
            menubarIcon: requestedIcon,
            menubarDisplay: requestedDisplay,
            menubarText: requestedText,
            menubarAnimate: requestedAnimate
        )
        saveSettings(edit, silent: true) { [weak self] in
            guard let self else { return }
            let server = self.settings?.settings
            let mismatch = server?.menubarAnimate == nil ||
                (server?.menubarIcon != requestedIcon) ||
                (server?.menubarDisplay != requestedDisplay) ||
                (server?.menubarText != requestedText) ||
                (server?.menubarAnimate != requestedAnimate)
            if mismatch {
                self.daemonOutdated = true
            }
        }
    }

    private func request(_ payload: [String: Any], completion: @escaping (Result<[String: Any], Error>) -> Void) {
        transport.async { [client] in
            let result = Result { try client.call(payload) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func refresh() {
        guard !polling else { return }
        polling = true
        let profilesGeneration = profilesGeneration
        pollingQueue.async { [client] in
            let result = Result { try client.call(["cmd": "status"], timeout: 2) }
            let profiles = try? client.call(["cmd": "profiles"], timeout: 2)
            DispatchQueue.main.async {
                if profilesGeneration == self.profilesGeneration, let raw = profiles?["profiles"],
                   let data = try? JSONSerialization.data(withJSONObject: raw),
                   let snapshot = try? JSONDecoder().decode(ProfilesSnapshot.self, from: data) {
                    self.profilesSnapshot = snapshot
                }
                self.acceptStatus(result)
            }
        }
    }

    private func acceptStatus(_ result: Result<[String: Any], Error>) {
        polling = false
        defer {
            onStatus?(online ? status : nil)
            if let pending, Date() >= pending.deadline {
                self.pending = nil
                self.optimisticMode = nil
                let timeoutMsg = tr("尚未确认切换，请查看当前控制状态。", "Action confirmation timed out; check current state.")
                message = timeoutMsg
                popoverError = tr("切换超时，已恢复当前状态", "Timed out; restored current state")
                dashboardBanner = timeoutMsg
            }
        }
        let response: [String: Any]
        do {
            response = try result.get()
        } catch {
            online = false
            let code = (error as? ControlFailure)?.code
            setConnection(code == "permission_denied" ? .unauthorized : .offline)
            return
        }
        guard let object = response["status"], JSONSerialization.isValidJSONObject(object),
            let data = try? JSONSerialization.data(withJSONObject: object),
            let sample = try? JSONDecoder().decode(StatusSnapshot.self, from: data)
        else {
            setConnection(.invalidResponse)
            online = false
            return
        }
        guard sample.running else {
            setConnection(.waitingSample)
            online = false
            return
        }
        online = Date().timeIntervalSince1970 - sample.timestamp < max(6, 3 * sample.poll)
        setConnection(online ? .running : .stale)
        guard online else { return }
        let previousRuntimeProfile = status?.profile
        let previousProfileOverride = status?.profileOverride
        status = sample
        if !policyDirty,
           (sample.profile != previousRuntimeProfile || sample.profileOverride != previousProfileOverride),
           let synced = effectiveActiveProfileID,
           policy?.policy.profiles[synced] != nil {
            profileID = synced
        }
        if history.last?.timestamp != sample.timestamp {
            history.append(sample)
            history.removeAll { $0.timestamp < sample.timestamp - 120 }
        }
        if let pending, sample.timestamp > pending.timestamp {
            let done: Bool
            switch pending.command {
            case "set-profile": done = sample.profileOverride && sample.activeProfile == pending.profile && sample.overrideKind == nil
            case "restore-auto": done = sample.autoOverride && sample.overrideKind == nil
            case "follow-schedule": done = !sample.autoOverride && !sample.profileOverride && sample.overrideKind == nil
            case "resume": done = !sample.autoOverride && sample.overrideKind == nil
            case "set-override": done = sample.overrideKind == pending.profile
            case "clear-override": done = sample.overrideKind == nil
            default: done = false
            }
            if done {
                self.pending = nil
                self.optimisticMode = nil
                self.popoverError = ""
                message = tr("已确认切换", "Switched")
            }
        }
        if !busy {
            if policy == nil {
                load("policy-get", report: false)
            } else if settings == nil {
                load("settings-get", report: false)
            }
        }
    }

    func load(_ command: String, report: Bool = true) {
        perform(["cmd": command], report: report)
    }

    func act(_ command: String, profile: String? = nil) {
        guard !busy else { return }
        switch command {
        case "follow-schedule": optimisticMode = .schedule
        case "restore-auto": optimisticMode = .automatic
        case "set-profile":
            if let profile {
                optimisticMode = .profile(profile)
                if !policyDirty, policy == nil || policy?.policy.profiles[profile] != nil {
                    profileID = profile
                }
            }
        case "resume":
            optimisticMode = (status?.profileOverride == true && status?.activeProfile != nil)
                ? .profile(status!.activeProfile!) : .schedule
        case "clear-override": optimisticMode = .clearingOverride
        default: break
        }
        popoverError = ""
        var payload = ["cmd": command]
        payload["name"] = profile
        perform(payload)
    }

    func setOverride(_ mode: String, rpm: Double? = nil, profile: String? = nil,
                     duration: Double? = nil, label: String? = nil) {
        guard !busy else { return }
        optimisticMode = .override(kind: mode, label: label, rpm: rpm)
        popoverError = ""
        var request: [String: Any] = ["cmd": "set-override", "mode": mode]
        request["rpm"] = rpm
        request["profile"] = profile
        request["duration_seconds"] = duration
        request["label"] = label
        perform(request)
    }

    func overrideRemaining(at date: Date = Date()) -> Double? {
        guard online, let status, status.overrideKind != nil, let remaining = status.overrideRemainingSeconds else {
            return nil
        }
        return max(0, remaining - max(0, date.timeIntervalSince1970 - status.timestamp))
    }

    var selectedProfileID: String? {
        guard let policy = policy?.policy else { return nil }
        if policy.profiles[profileID] != nil { return profileID }
        if let active = effectiveActiveProfileID, policy.profiles[active] != nil { return active }
        return policy.activeProfile
    }

    var policyDirty: Bool {
        guard let policy, let savedPolicy else { return false }
        return policy.policy != savedPolicy.policy
    }

    func adoptPolicy(_ document: PolicyDocument) {
        savedPolicy = document
        policy = document
    }

    func discardPolicyChanges() {
        policy = savedPolicy
        message = ""
    }

    func savePolicy(activate profile: String? = nil) {
        guard policyDirty, let policy else { return }
        save(policy, command: "policy-save", thenActivate: profile)
    }

    func saveSettings(_ edits: EditableConfig, silent: Bool = false, onSaved: (() -> Void)? = nil) {
        guard let settings else { return }
        let document = SettingsDocument(revision: settings.revision, settings: edits)
        save(document, command: "settings-save", report: !silent, onSaved: onSaved)
    }

    private func save<T: Encodable>(_ document: T, command: String, report: Bool = true,
                                    thenActivate: String? = nil, onSaved: (() -> Void)? = nil) {
        guard var payload = (try? wireObject(document)) as? [String: Any] else {
            let encodeErr = tr("无法编码配置", "Failed to encode configuration")
            message = encodeErr
            if command == "settings-save" {
                settingsNotice = encodeErr
                settingsNoticeIsError = true
            } else {
                dashboardBanner = encodeErr
            }
            return
        }
        payload["cmd"] = command
        perform(payload, report: report, thenActivate: thenActivate, onSaved: onSaved)
    }

    private func perform(_ payload: [String: Any], report: Bool = true, thenActivate: String? = nil,
                         onSaved: (() -> Void)? = nil) {
        guard !busy else { return }
        busy = true
        let cmd = payload["cmd"] as? String
        if report {
            message = ""
            conflictingCommand = nil
            if cmd == "settings-save" || cmd == "settings-get" {
                settingsNotice = ""
                settingsNoticeIsError = false
            } else {
                dashboardBanner = ""
            }
        }
        request(payload) { [weak self] result in
            guard let self else { return }
            self.busy = false
            do {
                let response = try result.get()
                if response["policy"] != nil {
                    let document = try wireDecode(PolicyDocument.self, response)
                    self.adoptPolicy(document)
                    if self.settings?.revision == payload["revision"] as? String {
                        self.settings?.revision = document.revision
                    }
                } else if response["settings"] != nil {
                    let document = try wireDecode(SettingsDocument.self, response)
                    self.settings = document
                    self.daemonOutdated = (document.settings.menubarAnimate == nil)
                    self.profilesGeneration += 1
                    self.profilesSnapshot?.menubarIcon = self.localMenubarIcon ?? document.settings.menubarIcon
                    self.profilesSnapshot?.menubarDisplay = self.localMenubarDisplay ?? document.settings.menubarDisplay
                    self.profilesSnapshot?.menubarText = self.localMenubarText ?? document.settings.menubarText
                    self.profilesSnapshot?.menubarAnimate = self.localMenubarAnimate ?? document.settings.menubarAnimate
                    self.onStatus?(self.online ? self.status : nil)
                    if self.savedPolicy?.revision == payload["revision"] as? String {
                        self.savedPolicy?.revision = document.revision
                        self.policy?.revision = document.revision
                    }
                }
                if cmd == "policy-save" {
                    self.message = tr("已保存", "Saved")
                    self.dashboardBanner = ""
                    onSaved?()
                    if let thenActivate {
                        self.act("set-profile", profile: thenActivate)
                        return
                    }
                } else if cmd == "settings-save" {
                    self.message = tr("已保存", "Saved")
                    if report {
                        self.settingsNotice = tr("已保存", "Saved")
                        self.settingsNoticeIsError = false
                    }
                    onSaved?()
                } else if response["accepted"] as? Bool == true {
                    self.message = tr("正在等待后台确认", "Waiting for daemon")
                    if let command = cmd {
                        self.pending = (
                            command, (payload["name"] ?? payload["mode"]) as? String,
                            self.status?.timestamp ?? 0,
                            Date().addingTimeInterval(max(6, 2 * (self.status?.poll ?? 2)))
                        )
                        // Fast confirmation polls since daemon wakes via NSCondition in <5ms.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                            if self?.pending != nil { self?.refresh() }
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                            if self?.pending != nil { self?.refresh() }
                        }
                    }
                }
                self.refresh()
                if self.appearanceSyncNeeded, cmd != "settings-save" {
                    self.syncAppearanceToDaemon()
                }
            } catch {
                self.optimisticMode = nil
                if report {
                    if (error as? ControlFailure)?.code == "conflict" {
                        self.conflictingCommand = cmd
                        let conflictMsg = tr("已有更新的配置，草稿已保留。", "Newer configuration exists; draft kept.")
                        self.message = conflictMsg
                        if cmd == "settings-save" {
                            self.settingsNotice = tr("已有更新的配置，请重新读取后再保存。", "Newer configuration exists; reload before saving.")
                            self.settingsNoticeIsError = true
                        } else {
                            self.dashboardBanner = conflictMsg
                        }
                    } else {
                        let text = error.localizedDescription
                        self.message = text
                        if cmd == "settings-save" || cmd == "settings-get" {
                            self.settingsNotice = text
                            self.settingsNoticeIsError = true
                        } else if cmd == "set-profile" || cmd == "restore-auto" || cmd == "follow-schedule"
                                    || cmd == "resume" || cmd == "set-override" || cmd == "clear-override" {
                            self.popoverError = text
                        } else {
                            self.dashboardBanner = text
                        }
                    }
                }
            }
        }
    }
}

struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var sampler: SystemMetricsSampler
    let install: () -> Void
    let openSettings: () -> Void
    @ObservedObject private var locale = AppLocale.shared
    @ObservedObject private var theme = AppTheme.shared
    @ViewState private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var activePageBinding: Binding<DashboardPage> {
        Binding(
            get: { model.page ?? .overview },
            set: { model.page = $0 }
        )
    }

    var body: some View {
        ZStack {
            DashboardCanvas()
            GeometryReader { geometry in
                let compact = geometry.size.width < 740
                VStack(spacing: 0) {
                    integratedTitlebar(compact: compact)
                    Divider().opacity(contrast == .increased ? 0.65 : 0.35)
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 13) {
                                if !model.dashboardBanner.isEmpty ||
                                    (model.conflictingCommand == "policy-save" && (model.page == .profiles || model.page == .schedule)) {
                                    HStack(spacing: 8) {
                                        Text(model.dashboardBanner.isEmpty ? model.message : model.dashboardBanner)
                                            .font(DesignType.control)
                                            .foregroundStyle(ThermalBand.hot.color(scheme))
                                            .textSelection(.enabled)
                                        if model.conflictingCommand == "policy-save",
                                           model.page == .profiles || model.page == .schedule {
                                            Button(tr("放弃草稿并重新读取", "Discard Draft & Reload")) { model.load("policy-get") }
                                                .buttonStyle(.bordered).controlSize(.small)
                                        }
                                    }
                                    .padding(.horizontal, 4)
                                }

                                pageContent(compact: compact) { scroll.scrollTo($0, anchor: .center) }
                                    .id(model.page ?? .overview)
                                    .transition(reduceMotion ? .identity : .opacity)
                            }
                            .padding(.horizontal, compact ? 14 : 20)
                            .padding(.top, 12)
                            .padding(.bottom, 22)
                            .frame(maxWidth: 1080)
                            .frame(maxWidth: .infinity)
                        }
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.page)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            if model.policyDirty && (model.page == .profiles || model.page == .schedule) {
                                PolicySaveBar(model: model, activate: model.page == .profiles ? model.selectedProfileID : nil)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
            }
            .id(locale.resolved)
        }
        .ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(theme.selection.colorScheme)
        .font(.system(size: 13))
        .onAppear { setVisible(true); model.refresh() }
        .onDisappear { setVisible(false) }
        .onChange(of: model.page) { page in
            sampler.setActive(.overview, visible && page == .overview)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if dashboardWindow(note) != nil { setVisible(false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            if let window = dashboardWindow(note) {
                setVisible(window.isVisible && !window.isMiniaturized)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if dashboardWindow(note) != nil { setVisible(true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { note in
            if dashboardWindow(note) != nil { setVisible(false) }
        }
    }

    private func integratedTitlebar(compact: Bool) -> some View {
        ZStack {
            if compact {
                HStack(spacing: 6) {
                    Spacer().frame(width: 72)
                    SpringSegmentedTabs(
                        options: DashboardPage.allCases.map {
                            .init(value: $0, title: $0.title, symbol: $0.symbol)
                        },
                        selection: activePageBinding,
                        height: 32,
                        horizontalPadding: 8
                    )
                    Spacer(minLength: 6)
                    toolbarRightControls(compact: true)
                }
            } else {
                HStack(spacing: 8) {
                    Text("MacFanCtl")
                        .font(DesignType.brand)
                        .tracking(-0.02)
                        .foregroundStyle(.primary)
                        .padding(.leading, 78)
                    Spacer(minLength: 8)
                    toolbarRightControls(compact: false)
                }

                SpringSegmentedTabs(
                    options: DashboardPage.allCases.map {
                        .init(value: $0, title: $0.title, symbol: $0.symbol)
                    },
                    selection: activePageBinding,
                    height: 34,
                    horizontalPadding: 12
                )
            }
        }
        .frame(height: 52)
    }

    private func toolbarRightControls(compact: Bool) -> some View {
        HStack(spacing: compact ? 7 : 10) {
            ConnectionIndicator(model: model)
                .padding(.trailing, compact ? 0 : 2)
            PearlActionPill(
                title: model.effectiveAutoOverride ? tr("恢复控温", "Resume") : tr("恢复自动", "Auto"),
                symbol: "arrow.triangle.2.circlepath",
                highlighted: model.effectiveAutoOverride,
                disabled: !model.online || model.busy
            ) {
                model.act(model.effectiveAutoOverride ? "resume" : "restore-auto")
            }
            CircularIconButton(symbol: "gearshape", label: tr("设置", "Settings"), size: 30, action: openSettings)
        }
        .padding(.trailing, 18)
    }

    @ViewBuilder
    private func pageContent(compact: Bool, scrollToRule: @escaping (Int) -> Void) -> some View {
        switch model.page ?? .overview {
        case .overview:
            OverviewView(model: model, sampler: sampler, install: install, compact: compact)
        case .sensors:
            SensorHeatmapView(status: model.online ? model.status : nil)
        case .profiles:
            if let policy = Binding($model.policy) {
                ProfilesView(model: model, document: policy, compact: compact)
                    .disabled(model.busy)
            } else { unavailable }
        case .schedule:
            if let policy = Binding($model.policy) {
                ScheduleTimelineView(document: policy, compact: compact, focusRule: scrollToRule)
                    .disabled(model.busy)
            } else { unavailable }
        }
    }

    private func dashboardWindow(_ note: Notification) -> NSWindow? {
        guard let window = note.object as? NSWindow, window.frameAutosaveName == "MacFanCtl.dashboard" else {
            return nil
        }
        return window
    }

    private func setVisible(_ value: Bool) {
        visible = value
        sampler.setActive(.overview, value && model.page == .overview)
    }

    private var unavailable: some View {
        VStack(spacing: 12) {
            Text(model.online ? tr("正在读取配置", "Loading Configuration") : tr("等待后台服务", "Waiting for Daemon")).font(.headline)
            if !model.online {
                Button(tr("安装或修复后台服务", "Install or Repair Daemon"), action: install).buttonStyle(.borderedProminent)
            }
        }.frame(maxWidth: .infinity, minHeight: 165).instrumentPanel()
    }
}
