import AppKit
import Carbon

final class Switcher: NSObject, NSSearchFieldDelegate, NSWindowDelegate {
    let catalog = WindowCatalog()
    let keys = HotKeys()
    private let panel = SwitchPanel()
    let view = SwitchView(frame: .zero)
    private let shots = Snapshots()
    private var source = [Entry]()
    private var poll: Timer?
    private var globalFlags: Any?
    private var localFlags: Any?
    private var released = false
    private var searchStarted: TimeInterval = 0
    private var retriedKey = false
    private var noFlagsSince: TimeInterval?
    private var delayed: DispatchWorkItem?
    private var outside: Any?
    private var scoped: pid_t?
    private var screen = NSRect.zero
    private var preview = false
    private var session = 0
    private var steps = 0
    private var originPID: pid_t?
    private var waiting = false
    private var lastAction = Date()
    private(set) var active = false
    var showThumbnails: () -> Bool = { false }
    var onLostAccess: (() -> Void)?
    var isShowing: Bool { panel.isVisible }

    override init() {
        super.init()
        panel.contentView = view
        panel.delegate = self
        keys.onFire = { [weak self] key in self?.handle(key) }
        view.pick = { [weak self] i in
            self?.view.chosen = i
            self?.finish(true)
        }
        view.scroll = { [weak self] step in self?.move(step) }
        view.beginSearch = { [weak self] in self?.search() }
        view.search.delegate = self
        shots.onImage = { [weak self] id, image in
            guard let self, self.active else { return }
            if self.view.images.count > 48 {
                let page = Set(self.view.rows[self.view.range].map(\.id))
                self.view.images = self.view.images.filter { page.contains($0.key) }
                self.shots.reset()
            }
            self.view.images[id] = image
            self.view.needsDisplay = true
        }
    }
    func handle(_ key: Trigger) {
        lastAction = Date()
        switch key {
        case .forward, .reverse, .same, .sameReverse:
            let direction = key == .reverse || key == .sameReverse ? -1 : 1
            if active {
                move(direction)
            } else {
                start(direction: direction, same: key == .same || key == .sameReverse, searching: false)
            }
        case .cancel: finish(false)
        case .accept: finish(true)
        case .search: search()
        case .left: move(-1)
        case .right: move(1)
        case .up: move(-view.layoutInfo.columns)
        case .down: move(view.layoutInfo.columns)
        }
    }
    func start(direction: Int, same: Bool, searching: Bool) {
        guard AXIsProcessTrusted() else {
            onLostAccess?()
            return
        }
        if active { finish(false) }
        session += 1
        let token = session
        active = true
        lastAction = Date()
        originPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        scoped = same ? originPID : nil
        steps = direction
        view.searchMode = searching
        view.search.stringValue = ""
        view.search.isHidden = !searching
        preview = showThumbnails()
        let mouse = NSEvent.mouseLocation
        screen =
            (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        if !searching {
            keys.begin()
            observeRelease()
        }
        // Rebuild asynchronously while retaining a hot snapshot for rapid taps.
        source = catalog.ordered(only: scoped)
        waiting = source.isEmpty
        initialSelection()
        catalog.refresh { [weak self] in
            guard let self, self.active, self.session == token else { return }
            self.waiting = false
            let fresh = self.catalog.ordered(only: self.scoped)
            if !self.panel.isVisible {
                self.source = fresh
                self.initialSelection()
                if self.source.isEmpty {
                    self.finish(false)
                } else if self.released && !self.view.searchMode {
                    self.finish(true)
                } else if self.delayed == nil {
                    self.show()
                }
            } else if !fresh.isEmpty {
                let selected = self.selected?.id
                self.source = fresh
                self.filter(preserve: selected)
            }
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.session == token, self.active else { return }
            self.delayed = nil
            if !self.source.isEmpty || !self.waiting { self.show() }
        }
        delayed = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (searching ? 0.01 : 0.085), execute: work)
    }

    // Only observe modifier transitions while the panel is active. Polling alone can
    // see a transient empty flag set when hardware and remote input are mixed.
    private func observeRelease() {
        released = false
        noFlagsSince = nil
        let token = session
        let flags: (NSEvent) -> Void = { [weak self] event in
            guard let self, self.session == token, self.active, !self.view.searchMode,
                event.keyCode == kVK_Option || event.keyCode == kVK_RightOption,
                !event.modifierFlags.contains(.option)
            else { return }
            self.released = true
            if !self.waiting { self.finish(true) }
        }
        globalFlags = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags)
        localFlags = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            flags(event)
            return event
        }
        poll = Timer.scheduledTimer(withTimeInterval: 0.025, repeats: true) { [weak self] _ in
            guard let self, self.active, !self.view.searchMode else { return }
            if Date().timeIntervalSince(self.lastAction) > 45 {
                self.finish(false)
                return
            }
            let held =
                CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
                || CGEventSource.flagsState(.hidSystemState).contains(.maskAlternate)
            if held {
                self.noFlagsSince = nil
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            if let empty = self.noFlagsSince {
                if now - empty >= 0.24 && !self.waiting { self.finish(true) }
            } else {
                self.noFlagsSince = now
            }
        }
    }
    private func stopObserving() {
        poll?.invalidate()
        poll = nil
        if let globalFlags {
            NSEvent.removeMonitor(globalFlags)
            self.globalFlags = nil
        }
        if let localFlags {
            NSEvent.removeMonitor(localFlags)
            self.localFlags = nil
        }
        released = false
        noFlagsSince = nil
    }
    private var selected: Entry? {
        view.rows.indices.contains(view.chosen) ? view.rows[view.chosen] : nil
    }
    private func initialSelection() {
        view.rows = source
        let currentFirst = source.first.map { $0.pid == originPID && !$0.minimized && !$0.hidden } ?? false
        let delta = steps > 0 && !currentFirst ? steps - 1 : steps
        view.chosen = nextIndex(0, by: delta, count: source.count)
    }
    private func move(_ delta: Int) {
        guard active else { return }
        steps += delta
        guard !view.rows.isEmpty else { return }
        let old = view.range.lowerBound
        view.chosen = nextIndex(view.chosen, by: delta, count: view.rows.count)
        if panel.isVisible {
            if old != view.range.lowerBound { loadPreviews() }
            view.needsDisplay = true
        }
    }
    private func loadPreviews() {
        guard preview, !view.rows.isEmpty else { return }
        let page = Array(view.rows[view.range])
        shots.load(page.filter { $0.id == selected?.id } + page.filter { $0.id != selected?.id })
    }
    private func layout() {
        let count = view.searchMode ? source.count : view.rows.count
        let info = Layout(total: count, previews: preview, screen: screen)
        view.layoutInfo = info
        let frame = NSRect(
            x: floor(screen.midX - info.size.width / 2), y: floor(screen.midY - info.size.height / 2),
            width: info.size.width, height: info.size.height)
        panel.setFrame(frame, display: false)
        view.frame = NSRect(origin: .zero, size: info.size)
        view.search.frame = NSRect(x: 16, y: 14, width: info.size.width - 32, height: 29)
        for row in view.rows where view.icons[row.pid] == nil {
            view.icons[row.pid] = NSRunningApplication(processIdentifier: row.pid)?.icon
        }
        loadPreviews()
        view.needsDisplay = true
    }
    private func show() {
        guard active else { return }
        layout()
        if view.searchMode {
            searchStarted = ProcessInfo.processInfo.systemUptime
            retriedKey = false
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(view.search)
        } else {
            panel.orderFrontRegardless()
        }
        if outside == nil {
            outside = NSEvent.addGlobalMonitorForEvents(matching: [
                .leftMouseDown, .rightMouseDown, .otherMouseDown,
            ]) { [weak self] _ in
                self?.finish(false)
            }
        }
    }
    func search() {
        if !active {
            start(direction: 0, same: false, searching: true)
            return
        }
        stopObserving()
        keys.end()
        delayed?.cancel()
        delayed = nil
        let token = session
        view.searchMode = true
        view.search.isHidden = false
        // Allow the hotkey handler to unwind before the text field takes keyboard focus.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { [weak self] in
            guard let self, self.active, self.session == token else { return }
            self.show()
        }
    }
    private func filter(preserve id: String? = nil) {
        view.rows = filteredWindows(source, query: view.search.stringValue)
        view.chosen = id.flatMap { key in view.rows.firstIndex { $0.id == key } } ?? 0
        layout()
    }
    func controlTextDidChange(_ obj: Notification) {
        if active && view.searchMode { filter() }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard active, !textView.hasMarkedText() else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): move(1)
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)): move(-1)
        case #selector(NSResponder.cancelOperation(_:)): finish(false)
        case #selector(NSResponder.insertNewline(_:)): finish(true)
        default: return false
        }
        return true
    }
    func windowDidResignKey(_ notification: Notification) {
        guard active, view.searchMode else { return }
        let token = session
        let transient = ProcessInfo.processInfo.systemUptime - searchStarted < 0.18
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) { [weak self] in
            guard let self, self.active, self.session == token, !self.panel.isKeyWindow else { return }
            if transient, !self.retriedKey,
                self.originPID == NSWorkspace.shared.frontmostApplication?.processIdentifier
            {
                self.retriedKey = true
                self.panel.makeKeyAndOrderFront(nil)
                self.panel.makeFirstResponder(self.view.search)
            } else {
                self.finish(false)
            }
        }
    }
    func finish(_ commit: Bool) {
        guard active else { return }
        let target = selected
        active = false
        session += 1
        delayed?.cancel()
        delayed = nil
        stopObserving()
        keys.end()
        if let outside {
            NSEvent.removeMonitor(outside)
            self.outside = nil
        }
        panel.orderOut(nil)
        shots.reset()
        source.removeAll()
        view.rows.removeAll()
        view.images.removeAll()
        view.icons.removeAll()
        view.search.stringValue = ""
        view.search.isHidden = true
        view.searchMode = false
        if commit, let target {
            if activateWindow(target) { catalog.remember(target.id) } else { catalog.refresh() }
        }
    }
}
