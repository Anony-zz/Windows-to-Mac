import AppKit
import Carbon
import ScreenCaptureKit

private func spin(_ d: TimeInterval) {
    let limit = Date().addingTimeInterval(d)
    while Date() < limit {
        if let e = NSApp.nextEvent(matching: .any, until: limit, inMode: .default, dequeue: true) {
            NSApp.sendEvent(e)
        }
    }
}
private func send(_ code: Int, _ down: Bool, _ flags: CGEventFlags) {
    guard let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down) else { return }
    e.flags = flags
    e.post(tap: .cghidEventTap)
}
private func front() -> pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
private func drawTest(_ view: SwitchView, file: String) {
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(file)
            .standardizedFileURL)
}

@main
struct Integration {
    static func main() throws {
        let exact = CommandLine.arguments.contains("--exact")
        if exact && !NSRunningApplication.runningApplications(withBundleIdentifier: LoginFiles.oldID).isEmpty {
            print("AltTab still running")
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let original = NSWorkspace.shared.frontmostApplication
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .deletingLastPathComponent().appendingPathComponent("Fixture")
        try proc.run()
        let pid = proc.processIdentifier
        let sw = Switcher()
        var failures = [String]()
        func verify(_ ok: Bool, _ name: String) {
            print(ok ? "PASS" : "FAIL", name)
            if !ok { failures.append(name) }
        }
        func cleanup() {
            sw.finish(false)
            sw.keys.remove()
            proc.terminate()
            _ = original?.activate()
        }
        func refresh() {
            var complete = false
            sw.catalog.refresh { complete = true }
            for _ in 0..<40 where !complete { spin(0.01) }
        }
        func top() -> UInt32 { Surface.visible().first { $0.pid == pid }?.id ?? 0 }
        spin(1.1)
        refresh()
        let rows = sw.catalog.ordered(only: pid)
        verify(rows.count == 3 && rows.filter(\.minimized).count == 1, "3 test windows, 1 minimized")
        guard rows.count == 3, let mini = rows.first(where: \.minimized) else {
            cleanup()
            exit(1)
        }
        let a = rows.filter { !$0.minimized }[0]
        let b = rows.filter { !$0.minimized }[1]
        print(rows.map { ($0.number, $0.title, $0.visible, $0.minimized) }, pid, "top", top(), front() ?? 0)
        sw.keys.onFire = { key in
            print("FIRED", key, CGEventSource.flagsState(.combinedSessionState).rawValue)
            sw.handle(key)
        }
        verify(filteredWindows(rows, query: "丙").first?.id == mini.id, "Chinese title filter")
        _ = activateWindow(b)
        spin(0.2)
        print("b", b.number, top(), front() ?? 0)
        verify(top() == b.number && front() == pid, "select second document")
        _ = activateWindow(a)
        spin(0.2)
        print("a", a.number, top(), front() ?? 0)
        verify(top() == a.number && front() == pid, "return to first document")
        _ = activateWindow(mini)
        spin(0.65)
        refresh()
        verify(
            top() == mini.number && sw.catalog.ordered(only: pid).filter(\.minimized).isEmpty,
            "unminimize selected document")
        let testApp = NSRunningApplication(processIdentifier: pid)!
        testApp.hide()
        spin(0.35)
        refresh()
        verify(sw.catalog.ordered(only: pid).filter(\.hidden).count == 3, "hidden windows listed")
        _ = activateWindow(a)
        spin(0.35)
        verify(!testApp.isHidden && front() == pid && top() == a.number, "activate hidden document")
        refresh()
        sw.keys.optionMask = exact ? UInt32(optionKey) : UInt32(optionKey | controlKey)
        verify(sw.keys.install(same: true) && sw.keys.sameEnabled, "register test hotkeys")
        if CGPreflightScreenCaptureAccess() {
            sw.showThumbnails = { true }
            sw.start(direction: 0, same: true, searching: true)
            spin(0.75)
            verify(sw.isShowing && sw.view.rows.count == 3, "open search panel")
            verify(sw.view.images.count >= 2, "ScreenCaptureKit thumbnails")
            if sw.view.rows.allSatisfy({ $0.pid == pid }) && sw.isShowing {
                drawTest(sw.view, file: "../test-thumbnails.png")
            }
            sw.view.search.stringValue = "乙"
            sw.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            verify(
                sw.view.rows.count == 1 && sw.view.rows.first?.title.contains("乙") == true, "search panel filter")
            let desired = sw.view.rows.first?.number
            sw.finish(true)
            spin(0.2)
            verify(top() == desired, "confirm search result")
        }
        sw.showThumbnails = { false }
        sw.start(direction: 0, same: true, searching: true)
        spin(0.2)
        if sw.view.rows.allSatisfy({ $0.pid == pid }) && sw.isShowing {
            drawTest(sw.view, file: "../test-titles.png")
        }
        sw.finish(false)
        spin(0.25)
        refresh()
        let flags: CGEventFlags = exact ? [.maskAlternate] : [.maskAlternate, .maskControl]
        func press(_ key: Int, _ flags: CGEventFlags) {
            send(key, true, flags)
            spin(0.035)
            send(key, false, flags)
            spin(0.085)
        }
        func releaseKeys() {
            send(kVK_Option, false, exact ? [] : .maskControl)
            if !exact { send(kVK_Control, false, []) }
            spin(0.21)
        }
        if front() == pid && sw.keys.registered && CGPreflightPostEventAccess() {
            let expected = sw.catalog.ordered(only: pid)[1].number
            if !exact { send(kVK_Control, true, .maskControl) }
            send(kVK_Option, true, flags)
            spin(0.10)
            print("before Alt+1", CGEventSource.flagsState(.combinedSessionState).rawValue, front() ?? 0)
            press(kVK_ANSI_1, flags)
            spin(0.14)
            print(
                "active", sw.active, sw.isShowing, sw.view.chosen,
                CGEventSource.flagsState(.combinedSessionState).rawValue)
            verify(sw.active && sw.isShowing && sw.view.chosen == 1, "hotkey held, first advance")
            if sw.active && sw.view.rows.allSatisfy({ $0.pid == pid }) {
                drawTest(sw.view, file: "../test-panel.png")
            }
            if sw.active {
                press(kVK_ANSI_1, flags)
                verify(sw.active && sw.view.chosen == 2, "cycle again")
                send(kVK_Shift, true, flags.union(.maskShift))
                press(kVK_ANSI_1, flags.union(.maskShift))
                send(kVK_Shift, false, flags)
                verify(sw.active && sw.view.chosen == 1, "reverse")
            }
            releaseKeys()
            verify(!sw.active && top() == expected, "release to focus")
            guard front() == pid else {
                cleanup()
                exit(1)
            }
            spin(0.17)
            let before = top()
            if !exact { send(kVK_Control, true, .maskControl) }
            send(kVK_Option, true, flags)
            spin(0.04)
            press(kVK_Tab, flags)
            verify(sw.active && sw.view.rows.count >= 3, "Tab across apps")
            if sw.active { press(kVK_Escape, flags) }
            releaseKeys()
            print("after Escape", sw.active, top(), before, front() ?? 0, pid)
            verify(!sw.active && top() == before && front() == pid, "Escape keeps previous focus")
            if exact && front() == pid {
                refresh()
                _ = activateWindow(rows.first { $0.number != before }!)
                spin(0.15)
                _ = activateWindow(rows.first { $0.number == before }!)
                spin(0.23)
                let prior = sw.catalog.ordered()
                print("z", prior.prefix(5).map { ($0.pid, $0.number) }, front() ?? 0)
                if prior.count > 1 && prior[1].pid == pid {
                    send(kVK_Option, true, flags)
                    send(kVK_Tab, true, flags)
                    spin(0.025)
                    send(kVK_Tab, false, flags)
                    releaseKeys()
                    verify(!sw.isShowing && top() == prior[1].number && front() == pid, "quick Alt+Tab")
                    if front() == pid {
                        send(kVK_Option, true, flags)
                        send(kVK_Tab, true, flags)
                        spin(0.02)
                        send(kVK_Tab, false, flags)
                        releaseKeys()
                        verify(!sw.isShowing && top() == before && front() == pid, "quick Alt+Tab back")
                    }
                } else {
                    verify(false, "fixture windows on top")
                }
                if front() == pid {
                    send(kVK_Option, true, flags)
                    press(kVK_Tab, flags)
                    if sw.active { press(kVK_Space, flags) }
                    print(
                        "sticky initial", front() ?? 0, sw.active, sw.view.searchMode, sw.isShowing,
                        sw.view.window?.isKeyWindow ?? false)
                    releaseKeys()
                    print(
                        "sticky final", front() ?? 0, sw.active, sw.view.searchMode, sw.isShowing,
                        sw.view.window?.isKeyWindow ?? false)
                    verify(sw.active && sw.view.searchMode && sw.isShowing, "Space enters persistent search")
                    if sw.active && sw.view.searchMode {
                        send(kVK_Escape, true, [])
                        send(kVK_Escape, false, [])
                        spin(0.2)
                        verify(!sw.active && front() == pid, "escape search")
                    }
                }
            }
        } else {
            verify(false, "hotkey test prerequisites")
        }
        cleanup()
        if !failures.isEmpty {
            print(failures)
            exit(1)
        }
    }
}
