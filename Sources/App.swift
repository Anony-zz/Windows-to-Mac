import AppKit
import ApplicationServices
import SwiftUI

@main
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    private let files = LoginFiles()
    private let pref = UserDefaults.standard
    private let switcher = Switcher()
    private let wheel = WheelZoom()
    private let display = DisplayOptions()
    private let cut = FinderCut()
    private let sides = FinderButtons()
    private let region = RegionCapture()
    private var previousState = ""
    private func refreshStatus(force: Bool = false) {
        let keys = active && switcher.keys.registered
        let state = [
            ready, keys, wheel.zooming, wheel.smoothing, wheel.smooth.mos, extras.shotReady, files.enabled,
            input.running, keepAwake.running, taking,
            switcher.keys.sameEnabled, wasEnabled, cut.pending, cut.ready, cut.conflict, cut.registered,
            sides.running,
        ].map { $0 ? "1" : "0" }.joined()
        guard force || state != previousState else { return }
        previousState = state
        pref.set(
            [
                "permission": ready, "switching": keys, "same": switcher.keys.sameEnabled, "zoom": wheel.zooming,
                "smooth": wheel.smoothing, "mos": wheel.smooth.mos, "screenshot": extras.shotReady,
                "screenshotMode": extras.screenshot.rawValue,
                "finderButtons": sides.running, "finderCut": cut.ready, "finderCutKey": cut.registered, "movePending": cut.pending,
                "login": files.enabled, "input": input.running, "awake": keepAwake.running, "pid": Int(getpid()),
            ], forKey: "serviceState")
        vm.finderButtons = sides.running
        vm.finderCut = cut.ready
        vm.movePending = cut.pending
        vm.keys = keys
        vm.access = ready
        vm.login = files.enabled
        vm.zoom = wheel.zooming
        vm.smooth = wheel.smoothing
        vm.mos = wheel.smooth.mos
        vm.shotMode = extras.screenshot
        vm.shotReady = extras.shotReady
        vm.exclusive = pref.bool(forKey: "exclusiveCapture")
        vm.input = input.running
        vm.awake = keepAwake.running
        vm.busy = taking
        vm.same = switcher.keys.sameEnabled
        vm.profile = Profile(pref)
        vm.previews = previews
        vm.canRestore =
            (wasEnabled || files.hasBackup) && FileManager.default.fileExists(atPath: LoginFiles.legacyApp.path)
        vm.conflicts =
            (extras.conflicts + (cut.conflict ? ["访达剪切"] : [])
            + (keys && preferSame && !switcher.keys.sameEnabled ? ["Alt + 1"] : []))
            .joined(separator: "、")
        if !ready {
            statusText("窗口与滚轮待授权")
        } else if keys {
            statusText(wheel.zooming ? "窗口切换和滚轮缩放已启用" : "窗口切换已启用")
        } else {
            statusText(wheel.zooming ? "滚轮缩放已启用" : "窗口切换未启用")
        }
    }
    private var status: NSStatusItem!
    private let menu = NSMenu()
    private var welcome: NSWindow?
    private let vm = PreferencesModel()
    private let input = InputSwitch()
    private let keepAwake = Awake()
    private let extras = ExtraKeys()
    private var hasSwap = false
    private var lastFinder = false
    private var inputObserver: NSObjectProtocol?
    private var lastKeyboardCheck = 0.0
    private var watch: Timer?
    private var refreshWork: DispatchWorkItem?
    private var taking = false
    private var waitingForAX = false
    private var active = false
    private var prompted = false
    private var lastStatus = ""
    private var installed: Bool {
        let folder = Bundle.main.bundleURL.standardizedFileURL.deletingLastPathComponent()
            .resolvingSymlinksInPath()
        return [
            URL(fileURLWithPath: "/Applications"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ].contains { $0.resolvingSymlinksInPath().path == folder.path }
    }
    private var executable: URL { Bundle.main.executableURL! }
    private var wasEnabled: Bool { pref.bool(forKey: "wasEnabled") }
    private var oldApps: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: LoginFiles.oldID).filter {
            !$0.isTerminated
        }
    }
    private var preferSame: Bool { !pref.bool(forKey: "withoutSame") }
    private var previews: Bool { pref.bool(forKey: "allowPreview") && CGPreflightScreenCaptureAccess() }
    private var ready: Bool { AXIsProcessTrusted() }
    private func statusText(_ text: String) {
        lastStatus = text
        status.button?.toolTip = "顺手 · " + text
        let symbol = cut.pending ? "scissors" : "hand.tap.fill"
        status.button?.image =
            (cut.pending ? nil : NSImage(named: "GestureTemplate")) ?? NSImage(
                systemSymbolName: symbol, accessibilityDescription: "顺手")
            ?? NSImage(systemSymbolName: "hand.point.up.left.fill", accessibilityDescription: "顺手")
        status.button?.image?.isTemplate = true
        status.button?.setAccessibilityLabel("顺手")
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let isLogin = CommandLine.arguments.contains("--login")
        guard
            NSRunningApplication.runningApplications(withBundleIdentifier: LoginFiles.id).filter({
                $0.processIdentifier != getpid() && !$0.isTerminated
            }).isEmpty
        else {
            NSApp.terminate(nil)
            return
        }
        if isLogin && !files.enabled {
            NSApp.terminate(nil)
            return
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.menu = menu
        menu.delegate = self
        menu.autoenablesItems = false
        statusText("尚未启用")
        region.onIssue = { [weak self] text in self?.alert("截图未完成", text) }
        extras.direct = { [weak self] in self?.beginDirect() }
        cut.suspended = { [weak self] in (self?.switcher.active ?? true) || (self?.region.active ?? false) }
        sides.suspended = cut.suspended
        cut.changed = { [weak self] in self?.refreshStatus(force: true) }
        extras.suspended = { [weak self] in (self?.switcher.active ?? true) || (self?.region.active ?? false) }
        wheel.smooth.suspended = { [weak self] in
            (self?.switcher.active ?? true) || (self?.region.active ?? false)
        }
        wheel.suspended = { [weak self] in (self?.switcher.active ?? true) || (self?.region.active ?? false) }
        NSWorkspace.shared.notificationCenter.addObserver(
            wheel, selector: #selector(WheelZoom.focusChanged),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        switcher.onLostAccess = { [weak self] in self?.lostAccess() }
        switcher.showThumbnails = { [weak self] in self?.previews ?? false }
        let center = NSWorkspace.shared.notificationCenter
        for event in [
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification,
        ] {
            center.addObserver(self, selector: #selector(rescan), name: event, object: nil)
        }
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(cancel), name: event, object: nil)
        }
        guard installed else {
            alert("请先安装顺手", "将“顺手.app”放到“应用程序”文件夹后再打开。")
            NSApp.terminate(nil)
            return
        }
        configureSettings()
        watch = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.wheel.checkMos()
            let changedAccess = self.vm.access != self.ready
            if self.waitingForAX && self.ready && !self.taking {
                self.takeover()
            } else if self.active && !self.ready {
                self.lostAccess()
            }
            if self.ready { self.wheel.check() } else if self.wheel.port != nil { self.wheel.stop() }
            if changedAccess { self.updateExtras() }
            self.cut.sync()
            if !changedAccess && self.ready && !self.sides.running && self.vm.profile.finderButtons != false {
                self.sides.configure(true, reversed: self.vm.profile.reverseButtons ?? false)
            }
            let now = ProcessInfo.processInfo.systemUptime
            if now - self.lastKeyboardCheck > 8 {
                self.lastKeyboardCheck = now
                if self.hasSwap != HardwareKey.devices().contains(where: { $0.state == "swapped" })
                    || ScreenshotMode.current()
                        != self.extras.screenshot
                {
                    self.updateExtras()
                    self.refreshStatus(force: true)
                }
            }
            self.refreshStatus()
        }
        if !isLogin && !pref.bool(forKey: "manualLoginOff") {
            do { try files.startAtLogin(true, executable: executable) } catch {
                vm.message = error.localizedDescription
            }
        }
        refreshStatus(force: true)
        if ready {
            takeover()
        } else {
            waitingForAX = true
            if !isLogin || !pref.bool(forKey: "introducedV21") {
                pref.set(true, forKey: "introducedV21")
                setup()
                promptAX()
            }
        }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === welcome else { return }
        vm.refreshSettings()
        if ScreenshotMode.current() != extras.screenshot {
            updateExtras()
        }
        refreshStatus(force: true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        setup()
        return false
    }
    func applicationWillTerminate(_ notification: Notification) {
        watch?.invalidate()
        region.cancel()
        keepAwake.set(false)
        input.stop()
        cut.stop()
        sides.stop()
        extras.remove()
        if let observer = inputObserver { NotificationCenter.default.removeObserver(observer) }
        wheel.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(wheel)
        refreshWork?.cancel()
        switcher.finish(false)
        switcher.keys.remove()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if taking { return false }
        if !active { waitingForAX = !ready }
        return true
    }
    @objc private func rescan() {
        cut.sync()
        refreshStatus()
        if pref.bool(forKey: "rename")
            && lastFinder != (NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder")
        {
            updateExtras()
        }
        guard active else { return }
        refreshWork?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.active else { return }
            if !self.oldApps.isEmpty {
                self.stop()
                self.statusText("AltTab 正在运行，已暂停顺手")
                self.setup()
            } else {
                self.switcher.catalog.refresh()
            }
        }
        refreshWork = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.19, execute: task)
    }
    @objc private func cancel() {
        switcher.finish(false)
        sides.reset()
        cut.cancel()
        region.cancel()
    }
    private func configureSettings() {
        vm.action = { [weak self] name in self?.handleSetting(name) }
        vm.importProfile = { [weak self] profile in
            guard let self else { return }
            let changed = profile.same != self.preferSame
            profile.save(self.pref)
            if self.active && changed { self.toggleSame() }
            self.applyRuntime()
        }
        input.failed = { [weak self] text in self?.vm.message = text }
        inputObserver = NotificationCenter.default.addObserver(
            forName: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.input.remember()
        }
        if pref.bool(forKey: "keepAwake") && !keepAwake.set(true) { vm.message = "无法启用防睡眠。" }
        applyRuntime()
    }
    private func updateExtras() {
        let profile = Profile(pref)
        hasSwap = HardwareKey.devices().contains { $0.state == "swapped" }
        lastFinder = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
        cut.configure(ready && profile.finderCut != false)
        sides.configure(ready && profile.finderButtons != false, reversed: profile.reverseButtons ?? false)
        extras.update(
            profile, access: ready,
            swapped: profile.modifier == "command" || (profile.modifier == "auto" && hasSwap))
        vm.conflicts = extras.conflicts.joined(separator: "、")
    }
    private func applyRuntime() {
        let config = Profile(pref)
        if config.input { input.start() } else { input.stop() }
        wheel.smooth.enabled = config.smooth ?? true
        wheel.smooth.step = config.step ?? 64
        wheel.smooth.duration = config.duration ?? 175
        wheel.checkMos()
        wheel.modifier = config.modifier
        wheel.reversed = config.reverse
        wheel.paused = !config.wheel
        if ready { wheel.check() } else { wheel.stop() }
        updateExtras()
        refreshStatus(force: true)
    }
    private func handleSetting(_ name: String) {
        guard !taking else { return }
        if name.hasPrefix("ime:") {
            let id = String(name.dropFirst(4))
            pref.set(id, forKey: "preferredIME")
            vm.preferred = id
            return
        }
        if name.hasPrefix("modifier:") {
            pref.set(String(name.dropFirst(9)), forKey: "modifier")
            applyRuntime()
            return
        }
        if name.hasPrefix("size:"), let w = Int(name.dropFirst(5)) {
            if !display.change(w, on: CGMainDisplayID()) { vm.message = "当前显示器没有匹配的高清档位。" }
            vm.refreshSettings()
            return
        }
        if name.hasPrefix("step:"), let step = Int(name.dropFirst(5)), (24...120).contains(step) {
            pref.set(step, forKey: "smoothStep")
            wheel.smooth.step = step
            vm.profile = Profile(pref)
            return
        }
        if name.hasPrefix("duration:"), let duration = Int(name.dropFirst(9)), (80...360).contains(duration) {
            pref.set(duration, forKey: "smoothDuration")
            wheel.smooth.duration = duration
            vm.profile = Profile(pref)
            return
        }
        switch name {
        case "finderButtons":
            pref.set(!pref.bool(forKey: "finderButtonsOff"), forKey: "finderButtonsOff")
            updateExtras()
        case "reverseButtons":
            pref.set(!pref.bool(forKey: "reverseButtons"), forKey: "reverseButtons")
            updateExtras()
        case "finderCut":
            pref.set(!pref.bool(forKey: "finderCutOff"), forKey: "finderCutOff")
            updateExtras()
        case "cancelMove": cut.cancel()
        case "direct": toggleDirect()
        case "testRegion": trialCapture()
        case "screenPrivacy": settings("ScreenCapture")
        case "screenshot":
            pref.set(!pref.bool(forKey: "screenshotOff"), forKey: "screenshotOff")
            updateExtras()
        case "smooth":
            pref.set(!pref.bool(forKey: "smoothOff"), forKey: "smoothOff")
            applyRuntime()
        case "stopMos":
            guard ready && wheel.smooth.mos && wheel.smooth.enabled else { return }
            WheelZoom.mosApps.forEach { _ = $0.terminate() }
        case "resetScroll":
            pref.removeObject(forKey: "smoothStep")
            pref.removeObject(forKey: "smoothDuration")
            applyRuntime()
        case "keyboard": updateExtras()
        case "input":
            pref.set(input.enabled, forKey: "inputOff")
            applyRuntime()
        case "explorer", "close", "rename":
            pref.set(!pref.bool(forKey: name), forKey: name)
            updateExtras()
        case "awake":
            if keepAwake.set(!keepAwake.running) {
                pref.set(keepAwake.running, forKey: "keepAwake")
            } else {
                vm.message = "无法更改防睡眠选项。"
            }
        case "login": toggleLogin()
        case "access": ask()
        case "preview": togglePreview()
        case "wheel": toggleWheel()
        case "reverse": flipWheel()
        case "same": if active { toggleSame() } else { pref.set(preferSame, forKey: "withoutSame") }
        case "restore":
            if vm.confirm("切回 AltTab", "将停用顺手的登录项并退出。Ctrl + Shift、滚轮缩放和顺手的防睡眠也会暂停。", "切换") { restore() }
        case "search":
            welcome?.orderOut(nil)
            search()
        case "systemKeyboard":
            if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        case "display":
            if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        default: break
        }
        refreshStatus(force: true)
    }
    @objc private func setup() {
        if welcome == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 866, height: 660),
                styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "顺手"
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentView = NSHostingView(rootView: SettingsView(vm: vm))
            w.contentMinSize = NSSize(width: 820, height: 610)
            w.center()
            w.setFrameAutosaveName("ShunShouSettings")
            welcome = w
        }
        vm.refreshSettings()
        refreshStatus(force: true)
        NSApp.activate()
        welcome?.makeKeyAndOrderFront(nil)
    }
    private func promptAX() {
        guard !prompted else { return }
        prompted = true
        let option = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([option: true] as CFDictionary)
    }
    private func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func ask() {
        if ready {
            takeover()
            return
        }
        waitingForAX = true
        promptAX()
        settings("Accessibility")
    }
    private func stop() {
        active = false
        switcher.finish(false)
        switcher.keys.remove()
        switcher.catalog.reset()
    }
    private func lostAccess() {
        stop()
        statusText("请重新允许辅助功能")
        waitingForAX = true
        setup()
    }
    private func alert(_ heading: String, _ body: String) {
        let a = NSAlert()
        a.messageText = heading
        a.informativeText = body
        a.addButton(withTitle: "好")
        NSApp.activate()
        a.runModal()
    }
    private func openOld() {
        guard oldApps.isEmpty else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: LoginFiles.legacyApp, configuration: config) {
            [weak self] _, error in
            DispatchQueue.main.async {
                if let error { self?.alert("未能打开 AltTab", error.localizedDescription) }
                if self?.active == false && self?.wasEnabled == false && self?.welcome?.isVisible != true
                    && self?.files.enabled == false
                {
                    NSApp.terminate(nil)
                }
            }
        }
    }
    private func takeover() {
        guard !taking, ready, installed else { return }
        waitingForAX = false
        taking = true
        wheel.check()
        let hadOld = !oldApps.isEmpty
        let alreadyLogin = files.enabled
        let starting = Date()
        refreshStatus(force: true)
        // Only send a normal quit request to AltTab. Never force quit it.
        oldApps.forEach { _ = $0.terminate() }
        func begin() {
            if !oldApps.isEmpty && Date().timeIntervalSince(starting) < 4.0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: begin)
                return
            }
            defer { taking = false }
            guard ready, oldApps.isEmpty, switcher.keys.install(same: preferSame) else {
                statusText("快捷键未接管")
                setup()
                if hadOld && oldApps.isEmpty { openOld() }
                alert("未能启用顺手", "请确认 AltTab 已退出、辅助功能已允许，且 Alt + Tab 没有被其他工具占用。")
                return
            }
            do {
                if !wasEnabled && !pref.bool(forKey: "manualLoginOff") {
                    try files.startAtLogin(true, executable: executable)
                }
                try files.pauseLegacy()
            } catch {
                stop()
                if !alreadyLogin && files.enabled { try? files.startAtLogin(false, executable: executable) }
                if hadOld { openOld() }
                setup()
                alert("登录项未能切换", error.localizedDescription)
                return
            }
            pref.set(true, forKey: "wasEnabled")
            active = true
            statusText("Alt + Tab 已启用")
            switcher.catalog.refresh()
        }
        begin()
    }
    @objc private func restore() {
        guard !taking else { return }
        guard FileManager.default.fileExists(atPath: LoginFiles.legacyApp.path) else {
            alert("找不到 AltTab", "原应用应位于 /Applications/AltTab.app。顺手仍保留当前设置。")
            return
        }
        let started = files.enabled
        do {
            try files.startAtLogin(false, executable: executable)
            try files.restoreLegacy()
        } catch {
            if started { try? files.startAtLogin(true, executable: executable) }
            alert("暂时无法还原登录项", error.localizedDescription)
            return
        }
        stop()
        pref.set(false, forKey: "wasEnabled")
        waitingForAX = false
        welcome?.orderOut(nil)
        if oldApps.isEmpty { openOld() } else { NSApp.terminate(nil) }
    }
    @objc private func toggleSame() {
        defer { refreshStatus(force: true) }
        let enabled = !switcher.keys.sameEnabled
        if !switcher.keys.install(same: enabled) {
            stop()
            statusText("快捷键冲突，请重新启用")
            setup()
        } else if enabled && !switcher.keys.sameEnabled {
            alert("同一应用快捷键不可用", "Alt + 1 已被其他应用占用。Alt + Tab 仍可使用。")
        }
        pref.set(!switcher.keys.sameEnabled, forKey: "withoutSame")
    }
    @objc private func toggleLogin() {
        defer { refreshStatus(force: true) }
        do {
            try files.startAtLogin(!files.enabled, executable: executable)
            pref.set(!files.enabled, forKey: "manualLoginOff")
        } catch { alert("无法更改登录项", error.localizedDescription) }
    }
    private func beginDirect() {
        guard !region.active, !switcher.active else { return }
        cut.cancel()
        wheel.smooth.cancel()
        region.capture()
    }
    private func toggleDirect() {
        let enabling = !pref.bool(forKey: "exclusiveCapture")
        if enabling {
            guard
                vm.confirm(
                    "由顺手单独处理 Alt + Q", "开启后会向系统申请屏幕录制权限。仅在主动截屏时取图，松开鼠标后将所选部分复制到剪贴板。这会优先占用 Alt + Q，关闭后恢复原方式。",
                    "开启")
            else { return }
            if !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() { settings("ScreenCapture") }
        } else {
            region.cancel()
        }
        pref.set(enabling, forKey: "exclusiveCapture")
        updateExtras()
    }
    @objc private func trialCapture() {
        guard !region.active else { return }
        if !CGPreflightScreenCaptureAccess() {
            guard vm.confirm("试用顺手框选", "这项功能需要屏幕录制权限。试用只截取一次，原来的 Alt + Q 设置保持不变。", "继续") else { return }
            guard CGRequestScreenCaptureAccess() else {
                settings("ScreenCapture")
                return
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.19) { [weak self] in self?.beginDirect() }
    }
    @objc private func togglePreview() {
        defer { refreshStatus(force: true) }
        if previews {
            pref.set(false, forKey: "allowPreview")
            return
        }
        pref.set(true, forKey: "allowPreview")
        if !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() { settings("ScreenCapture") }
    }
    @objc private func search() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.switcher.search() }
    }
    @objc private func toggleWheel() {
        wheel.paused.toggle()
        pref.set(wheel.paused, forKey: "wheelOff")
        if ready { wheel.check() } else { wheel.stop() }
        refreshStatus(force: true)
    }
    @objc private func flipWheel() {
        defer { refreshStatus(force: true) }
        wheel.reversed.toggle()
        pref.set(wheel.reversed, forKey: "reverse")
    }
    @objc private func cancelMove() { cut.cancel() }
    @objc private func sideMenu() { handleSetting("finderButtons") }
    @objc private func smoothMenu() { handleSetting("smooth") }
    @objc private func inputMenu() { handleSetting("input") }
    @objc private func restoreMenu() { handleSetting("restore") }
    @objc private func quit() { if !taking { NSApp.terminate(nil) } }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ action: Selector? = nil, _ checked: Bool = false) {
            let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
            it.target = self
            it.state = checked ? .on : .off
            it.isEnabled = action != nil && !taking
            menu.addItem(it)
        }
        item("顺手    " + lastStatus)
        item("打开设置…", #selector(setup))
        display.add(to: menu)
        if cut.pending { item("取消待移动的文件", #selector(cancelMove)) }
        item(
            "框选截图    Alt + Q"
                + (extras.shotReady ? (extras.screenshot == .nativeFile ? "    存文件" : "    到剪贴板") : ""), nil,
            extras.shotReady)
        item("试用顺手框选…", #selector(trialCapture))
        item("中英文切换    Ctrl + Shift", #selector(inputMenu), input.running)
        menu.addItem(.separator())
        if active {
            item("搜索窗口…", #selector(search))
            item("仅切换当前应用的窗口    Alt + 1", #selector(toggleSame), switcher.keys.sameEnabled)
            item(
                previews ? "显示窗口缩略图" : (CGPreflightScreenCaptureAccess() ? "显示窗口缩略图" : "允许录屏以显示缩略图…"),
                #selector(togglePreview), previews)
        } else {
            item(ready ? "启用 Alt + Tab…" : "设置权限…", #selector(ask))
        }
        menu.addItem(.separator())
        item("访达前进和后退    鼠标侧键", #selector(sideMenu), !pref.bool(forKey: "finderButtonsOff"))
        item("缩放当前应用    Ctrl + 滚轮", #selector(toggleWheel), !wheel.paused)
        item(
            "平滑滚动" + (wheel.smooth.mos && wheel.smooth.enabled ? "    Mos 正在运行" : ""), #selector(smoothMenu),
            wheel.smooth.enabled)
        item("反转缩放方向", #selector(flipWheel), wheel.reversed)
        if !ready { item("授权后启用窗口切换和滚轮缩放") } else if !wheel.paused && !wheel.running { item("未能启用滚轮，请检查系统权限") }
        menu.addItem(.separator())
        item("登录时启动", #selector(toggleLogin), files.enabled)
        menu.addItem(.separator())
        if vm.canRestore { item("停用顺手并切回 AltTab…", #selector(restoreMenu)) }
        item("退出顺手", #selector(quit))
    }
}
