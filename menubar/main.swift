import AppKit
import Foundation
import SwiftUI
import Darwin

signal(SIGPIPE, SIG_IGN)

let daemonPlist = "/Library/LaunchDaemons/com.local.macfanctl.plist"
let menuConfigPath = "/Library/Application Support/macfanctl/config.json"
let menuLogPath = "/var/log/macfanctl.log"

// MARK: - Socket client

func menuSocketQuery(_ object: [String: Any], timeout: Double = 2) -> [String: Any]? {
    try? DaemonClient().request(object, timeout: Int(timeout))
}

func decodeJSON<T: Decodable>(_ type: T.Type, from object: Any) -> T? {
    guard JSONSerialization.isValidJSONObject(object),
          let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
    return try? JSONDecoder().decode(type, from: data)
}

// MARK: - CLI check mode

if CommandLine.arguments.contains("--check") {
    if let response = menuSocketQuery(["cmd": "status"]),
       let status = response["status"],
       let data = try? JSONSerialization.data(withJSONObject: status, options: [.prettyPrinted, .sortedKeys]),
       let text = String(data: data, encoding: .utf8) {
        print(text)
    } else {
        print("{\"running\": false}")
    }
    exit(0)
}

// MARK: - Admin helpers

func shQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

func runAdminScript(_ body: String, completion: @escaping (Bool, String) -> Void) {
    // Pass the command directly to osascript. Writing a temporary shell script
    // into a user-writable directory would create a TOCTOU window in which
    // another process running as this user could alter root-bound commands
    // between the write and the administrator prompt.
    DispatchQueue.global().async {
        let escaped = body
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "do shell script \"\(escaped)\" with administrator privileges"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        var outData = Data()
        let readQueue = DispatchQueue(label: "macfanctl.admin.read")
        readQueue.async { outData = pipe.fileHandleForReading.readDataToEndOfFile() }
        do {
            try p.run()
        } catch {
            DispatchQueue.main.async { completion(false, String(describing: error)) }
            return
        }
        // Never block the app's main thread on the password dialog.
        let deadline = Date().addingTimeInterval(180)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        if p.isRunning { p.terminate() }
        p.waitUntilExit()
        readQueue.sync {}
        let out = String(data: outData, encoding: .utf8) ?? ""
        DispatchQueue.main.async { completion(p.terminationStatus == 0, out) }
    }
}

// Glyph drawing and the status-image builder live in menubar/StatusImage.swift
// so the offline renderer (menubar/preview.swift) can compile them without the
// app. Run `make preview` to render a contact sheet of every glyph and mode.

// MARK: - App delegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let contextMenu = NSMenu()
    private var popover: NSPopover?
    private var popoverGeneration = 0
    private var lastPopoverHeight: CGFloat = 445
    private let dashboardModel = DashboardModel()
    private let sampler = SystemMetricsSampler()
    private lazy var dashboard = DashboardWindow(
        model: dashboardModel, sampler: sampler, install: { [weak self] in self?.installDaemon() },
        openSettings: { [weak self] in self?.openSettings() })
    private lazy var settingsWindow = SettingsWindow(
        model: dashboardModel, sampler: sampler, install: { [weak self] in self?.installDaemon() })
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var timer: Timer?
    private var fanTimer: Timer?
    private var frameInterval: TimeInterval?
    private var phase = 0
    private var imageSpec: MenuBarStatusSpec?
    private var languageObserver: Any?
    private var appearanceObserver: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "com.local.macfanctl.menubar.status"
        statusItem.menu = nil
        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        contextMenu.delegate = self
        rebuildContextMenu()
        buildMainMenu()

        dashboardModel.onStatus = { [weak self] _ in self?.apply() }
        languageObserver = NotificationCenter.default.addObserver(
            forName: .appLanguageDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.rebuildContextMenu()
            self?.buildMainMenu()
        }
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: .appAppearanceDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.popover?.appearance = AppTheme.shared.selection.nsAppearance
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        apply()
        refresh()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 0.15
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)

        if !FileManager.default.fileExists(atPath: daemonPlist) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.offerInstallIfNeeded()
            }
        }
    }

    private func menuSymbol(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }

    private func item(_ title: String, _ action: Selector, key: String = "",
                      symbol: String? = nil, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target ?? self
        item.image = symbol.flatMap(menuSymbol)
        return item
    }

    private func rebuildContextMenu() {
        contextMenu.removeAllItems()
        let liveStatus = dashboardModel.online ? dashboardModel.status : nil

        let summary = NSMenuItem(
            title: menuBarContextSummary(
                status: liveStatus,
                connection: dashboardModel.connection,
                overrideRemaining: dashboardModel.overrideRemaining()
            ),
            action: nil,
            keyEquivalent: ""
        )
        summary.isEnabled = false
        contextMenu.addItem(summary)
        contextMenu.addItem(.separator())

        contextMenu.addItem(item(tr("打开控制台", "Open Console"), #selector(openDashboard), symbol: "macwindow"))
        contextMenu.addItem(item(tr("设置…", "Settings…"), #selector(openSettings), key: ",", symbol: "gearshape"))
        contextMenu.addItem(.separator())

        if let liveStatus {
            if liveStatus.overrideKind != nil {
                contextMenu.addItem(item(tr("还原临时接管", "Reset Override"), #selector(clearOverrideAction), symbol: "arrow.uturn.backward"))
            } else if liveStatus.autoOverride {
                contextMenu.addItem(item(tr("恢复控温", "Resume Fan Control"), #selector(toggleRestore), symbol: "arrow.triangle.2.circlepath"))
            } else {
                contextMenu.addItem(item(tr("恢复系统自动", "Switch to System Auto"), #selector(toggleRestore), symbol: "arrow.triangle.2.circlepath"))
            }
        }

        contextMenu.addItem(item(tr("查看运行日志", "View Daemon Log"), #selector(openLogFile), symbol: "doc.text"))

        let serviceItem: NSMenuItem
        if liveStatus == nil {
            serviceItem = item(tr("安装或启动后台服务…", "Install or Start Daemon…"), #selector(repairOrInstallDaemon), symbol: "wrench.and.screwdriver")
        } else if dashboardModel.daemonOutdated {
            serviceItem = item(tr("升级后台服务…", "Upgrade Daemon…"), #selector(repairOrInstallDaemon), symbol: "arrow.up.circle")
        } else {
            serviceItem = item(tr("重启 / 修复后台服务…", "Restart / Repair Daemon…"), #selector(repairOrInstallDaemon), symbol: "arrow.clockwise")
        }
        contextMenu.addItem(serviceItem)

        contextMenu.addItem(.separator())
        let quitItem = item(tr("退出菜单栏", "Quit Menu Bar App"), #selector(NSApplication.terminate(_:)), key: "q", symbol: "power", target: NSApp)
        quitItem.toolTip = tr("后台控温服务继续运行", "Background fan control daemon continues running")
        contextMenu.addItem(quitItem)
    }

    private func buildMainMenu() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            root.submenu = menu
            main.addItem(root)
            return menu
        }
        let application = submenu("MacFanCtl")
        application.addItem(item(tr("设置…", "Settings…"), #selector(openSettings), key: ","))
        application.addItem(.separator())
        application.addItem(item(tr("退出菜单栏", "Quit MacFanCtl"), #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))
        let file = submenu(tr("文件", "File"))
        file.addItem(withTitle: tr("关闭窗口", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = submenu(tr("编辑", "Edit"))
        edit.addItem(withTitle: tr("撤销", "Undo"), action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: tr("重做", "Redo"), action: NSSelectorFromString("redo:"), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: tr("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: tr("复制", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("粘贴", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: tr("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = main
    }

    @objc private func statusClicked() {
        guard statusItem.menu == nil, let button = statusItem.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            closePopover()
            rebuildContextMenu()
            statusItem.menu = contextMenu
            button.performClick(nil)
        } else if popover?.isShown == true {
            closePopover()
        } else {
            showPopover(relativeTo: button)
        }
    }

    private func showPopover(relativeTo button: NSStatusBarButton) {
        closePopover()
        popoverGeneration += 1
        let generation = popoverGeneration
        let clickPoint = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(clickPoint, $0.frame, false) })
            ?? button.window?.screen
            ?? NSScreen.main
        presentPopover(
            relativeTo: button,
            targetScreen: targetScreen,
            generation: generation,
            attempt: 0,
            allowReanchor: true
        )
    }

    private func presentPopover(
        relativeTo button: NSStatusBarButton,
        targetScreen: NSScreen?,
        generation: Int,
        attempt: Int,
        allowReanchor: Bool
    ) {
        guard generation == popoverGeneration else { return }

        // On multi-display Spaces setups, AppKit migrates NSStatusBarWindow to the
        // clicked external display asynchronously. Wait briefly if still on another screen.
        if let targetScreen, button.window?.screen != targetScreen, attempt < 3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self, weak button] in
                guard let self, let button else { return }
                self.presentPopover(
                    relativeTo: button,
                    targetScreen: targetScreen,
                    generation: generation,
                    attempt: attempt + 1,
                    allowReanchor: allowReanchor
                )
            }
            return
        }

        let activeScreen = button.window?.screen ?? targetScreen ?? NSScreen.main
        let limit = min(560, (activeScreen?.visibleFrame.height ?? 620) - 52)
        let next = NSPopover()
        next.behavior = .applicationDefined
        next.delegate = self
        next.appearance = AppTheme.shared.selection.nsAppearance
        next.animates = allowReanchor && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        let hosting = NSHostingController(rootView: PopoverView(
            model: dashboardModel, sampler: sampler,
            openDashboard: { [weak self] in self?.openDashboard() },
            openSettings: { [weak self] in self?.openSettings() },
            maximumHeight: limit,
            onHeightChange: { [weak self, weak next] height in
                guard let self, let next, self.popover === next else { return }
                let clamped = min(limit, max(200, height))
                self.lastPopoverHeight = clamped
                guard abs(next.contentSize.height - clamped) > 1.0 else { return }
                next.contentSize = NSSize(width: 336, height: clamped)
            }))

        let initialHeight = min(limit, max(260, lastPopoverHeight))
        hosting.view.frame = NSRect(x: 0, y: 0, width: 336, height: initialHeight)
        hosting.view.layoutSubtreeIfNeeded()
        let measured = hosting.view.fittingSize.height
        let resolvedHeight = (measured > 120 && measured.isFinite) ? min(limit, measured) : initialHeight
        lastPopoverHeight = resolvedHeight
        next.contentSize = NSSize(width: 336, height: resolvedHeight)
        next.contentViewController = hosting

        self.popover = next
        button.window?.layoutIfNeeded()
        next.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Ensure macOS 13-15 immediately paints SwiftUI controls inside non-key popovers.
        hosting.view.needsLayout = true
        hosting.view.layoutSubtreeIfNeeded()
        hosting.view.needsDisplay = true
        sampler.setActive(.popover, true)
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard !PopoverMenuCoordinator.isMenuOpen else { return }
            self?.closePopover()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if PopoverMenuCoordinator.isMenuOpen { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { self.closePopover(); return nil }
            } else if event.window !== self.popover?.contentViewController?.view.window,
                      event.window !== self.statusItem.button?.window {
                self.closePopover()
            }
            return event
        }
        refresh()

        if allowReanchor {
            DispatchQueue.main.async { [weak self, weak next, weak button] in
                guard let self, let next, let button,
                      self.popover === next,
                      self.popoverGeneration == generation,
                      next.isShown,
                      let popWin = next.contentViewController?.view.window,
                      let btnWin = button.window,
                      let screen = btnWin.screen ?? targetScreen else { return }
                let buttonRect = btnWin.convertToScreen(button.convert(button.bounds, to: nil))
                if popoverNeedsReanchor(
                    popoverFrame: popWin.frame,
                    buttonScreenFrame: buttonRect,
                    visibleFrame: screen.visibleFrame,
                    sameScreen: popWin.screen == screen
                ) {
                    next.animates = false
                    self.popover = nil
                    next.performClose(nil)
                    self.releasePopoverMonitors()
                    self.presentPopover(
                        relativeTo: button,
                        targetScreen: screen,
                        generation: generation,
                        attempt: 3,
                        allowReanchor: false
                    )
                }
            }
        }
    }

    private func closePopover() {
        popoverGeneration += 1
        releasePopoverMonitors()
        let current = popover
        popover = nil
        if let current, current.isShown { current.performClose(nil) }
    }

    private func releasePopoverMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor); self.globalMonitor = nil }
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        sampler.setActive(.popover, false)
    }

    func popoverDidClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === popover else { return }
        popover = nil
        releasePopoverMonitors()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === contextMenu { rebuildContextMenu() }
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu === contextMenu { statusItem.menu = nil }
    }

    private func refresh() { dashboardModel.refresh() }

    @objc private func accessibilityChanged(_ notification: Notification) { apply() }

    private func apply() {
        let status = dashboardModel.online ? dashboardModel.status : nil
        let display = dashboardModel.effectiveMenubarDisplay
        let glyphRaw = dashboardModel.effectiveMenubarIcon
        let textSource = dashboardModel.effectiveMenubarText
        let animate = dashboardModel.effectiveMenubarAnimate
        let spec = MenuBarStatusSpec(display: display, glyph: glyphRaw,
                                     source: textSource, status: status, phase: phase)
        let interval = MenuBarStatusSpec.frameInterval(status: status, glyph: spec.glyph, display: spec.display,
            animate: animate, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if frameInterval != interval {
            fanTimer?.invalidate()
            fanTimer = nil
            frameInterval = interval
            if let interval {
                let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                    guard let self, var spec = self.imageSpec else { return }
                    self.phase = (self.phase + 1) % 6
                    spec.phase = self.phase
                    self.drawStatus(spec)
                }
                timer.tolerance = 0.01
                fanTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            } else { phase = 0 }
        }
        var updated = spec
        updated.phase = interval == nil ? 0 : phase
        drawStatus(updated)
        statusItem.button?.setAccessibilityLabel("MacFanCtl \(updated.primary)")
    }

    private func drawStatus(_ spec: MenuBarStatusSpec) {
        guard imageSpec != spec else { return }
        imageSpec = spec
        let image = makeStatusImage(spec)
        statusItem.button?.image = image
        let targetLength = ceil(image.size.width) + 4
        if popover?.isShown != true || abs(statusItem.length - targetLength) >= 2 {
            statusItem.length = targetLength
        }
    }

    @objc private func toggleRestore() {
        if dashboardModel.online {
            dashboardModel.act(dashboardModel.status?.autoOverride == true ? "resume" : "restore-auto")
        } else { installDaemon() }
    }

    @objc private func clearOverrideAction() {
        dashboardModel.act("clear-override")
    }

    @objc private func repairOrInstallDaemon() {
        installDaemon()
    }

    @objc private func openLogFile() {
        let path = configuredLogPath()
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            if !NSWorkspace.shared.open(url) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } else {
            let folder = url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: folder.path) {
                NSWorkspace.shared.open(folder)
            } else {
                showError(tr("暂无日志文件", "No Log File Found"), tr("未找到 \(path)。", "Could not find \(path)."))
            }
        }
    }

    @objc private func openDashboard() { closePopover(); dashboard.show() }
    @objc private func openSettings() { closePopover(); settingsWindow.show() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openDashboard()
        return false
    }

    private func installDaemon() {
        guard let resources = Bundle.main.resourcePath else {
            showError(tr("无法安装", "Cannot Install"),
                      tr("应用资源目录不可用。请把 MacFanCtl 拖到「应用程序」后再试。",
                         "App resources unavailable. Move MacFanCtl to Applications and retry."))
            return
        }
        let cli = resources + "/macfanctl"
        let config = resources + "/config.default.json"
        guard FileManager.default.fileExists(atPath: cli) else {
            showError(tr("无法安装", "Cannot Install"),
                      tr("安装包缺少 macfanctl 可执行文件。", "Bundle is missing the macfanctl executable."))
            return
        }
        // Reuse the CLI installer: it retries bootstrap, brings the watchdog up
        // first, and replaces files atomically. Preserve an existing config.
        let configExists = FileManager.default.fileExists(atPath: menuConfigPath)
        let body = configExists
            ? "\(shQuote(cli)) install"
            : "\(shQuote(cli)) install --config \(shQuote(config))"
        runAdminScript(body) { [weak self] ok, out in
            guard let self = self else { return }
            if !ok {
                self.showError(tr("安装后台服务失败", "Daemon Installation Failed"), out)
                return
            }
            self.verifyDaemonStarted(attempt: 0)
        }
    }

    private func verifyDaemonStarted(attempt: Int) {
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self else { return }
            if self.dashboardModel.online { return }
            if attempt < 3 {
                self.verifyDaemonStarted(attempt: attempt + 1)
            } else {
                self.showError(tr("后台服务未启动", "Daemon Failed to Start"), self.tailLog())
            }
        }
    }

    /// Settings can move the log at runtime; read the configured path rather
    /// than assuming the install-time default.
    private func configuredLogPath() -> String {
        guard let data = FileManager.default.contents(atPath: menuConfigPath),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let path = object["log_path"] as? String,
              path.hasPrefix("/") else { return menuLogPath }
        return path
    }

    private func tailLog() -> String {
        let path = configuredLogPath()
        guard let handle = FileHandle(forReadingAtPath: path) else {
            return tr("无法读取 \(path)", "Unable to read \(path)")
        }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return tr("无法读取 \(path)", "Unable to read \(path)") }
        let offset = end > 8192 ? end - 8192 : 0
        do { try handle.seek(toOffset: offset) } catch { return tr("无法读取 \(path)", "Unable to read \(path)") }
        let data = handle.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.components(separatedBy: "\n").suffix(20).joined(separator: "\n")
    }

    private func offerInstallIfNeeded() {
        guard !FileManager.default.fileExists(atPath: daemonPlist) else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = tr("安装后台服务？", "Install Background Daemon?")
        alert.informativeText = tr(
            "MacFanCtl 需要安装一个 LaunchDaemon 才能读写风扇转速。安装时需要管理员授权。",
            "MacFanCtl needs a privileged LaunchDaemon to read and control fan speeds. Admin approval is required."
        )
        alert.addButton(withTitle: tr("安装", "Install"))
        alert.addButton(withTitle: tr("稍后", "Later"))
        if alert.runModal() == .alertFirstButtonReturn {
            installDaemon()
        }
    }

    private func showError(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message.isEmpty ? tr("未知错误", "Unknown error") : message
        alert.alertStyle = .warning
        alert.addButton(withTitle: tr("好", "OK"))
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
