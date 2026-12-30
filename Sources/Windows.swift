import AppKit
import ApplicationServices
import Darwin

private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var out: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success else { return nil }
    return out
}

private func axFrame(_ element: AXUIElement) -> CGRect? {
    guard let p = attribute(element, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
        let s = attribute(element, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID()
    else { return nil }
    var origin = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else {
        return nil
    }
    return CGRect(origin: origin, size: size)
}

// This optional bridge supplies an exact WindowServer number, including for overlapping
// windows. Use geometry as a conservative fallback on systems without the bridge.
private typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
private let windowNumber = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
    .map { unsafeBitCast($0, to: WindowNumber.self) }

struct Surface {
    let pid: pid_t
    let id: CGWindowID
    let frame: CGRect
    static func visible() -> [Surface] {
        let info =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]]
            ?? []
        return info.compactMap { r in
            guard (r[kCGWindowLayer as String] as? Int) == 0,
                let pid = r[kCGWindowOwnerPID as String] as? pid_t,
                let id = r[kCGWindowNumber as String] as? CGWindowID,
                let rect = r[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: rect), frame.width > 30, frame.height > 20
            else { return nil }
            return Surface(pid: pid, id: id, frame: frame)
        }
    }
}

struct Entry {
    let pid: pid_t
    let number: CGWindowID
    let name: String
    let title: String
    let element: AXUIElement
    let minimized: Bool
    let hidden: Bool
    let visible: Bool
    var id: String { "\(pid)/" + (number == 0 ? "ax\(CFHash(element))" : "\(number)") }
    var detail: String {
        let state = minimized ? "已最小化" : (hidden ? "已隐藏" : (visible ? "" : "其他桌面"))
        return [name, state].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }
    var searchable: String { title + " " + name }
}

func filteredWindows(_ rows: [Entry], query: String) -> [Entry] {
    let parts = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    if parts.isEmpty { return rows }
    return rows.filter { row in
        let haystack = row.searchable
        return parts.allSatisfy { haystack.localizedStandardContains($0) }
    }
}

func nextIndex(_ index: Int, by step: Int, count: Int) -> Int {
    guard count > 0 else { return 0 }
    return ((index + step) % count + count) % count
}

private func readWindows(pid: pid_t, name: String, hidden: Bool, surfaces: [Surface]) -> [Entry] {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.12)
    guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
    let visible = surfaces.filter { $0.pid == pid }
    var seen = Set<String>()
    return windows.compactMap { w in
        AXUIElementSetMessagingTimeout(w, 0.10)
        var number: CGWindowID = 0
        if windowNumber?(w, &number) != .success { number = 0 }
        let subrole = attribute(w, kAXSubroleAttribute) as? String ?? ""
        let title = (attribute(w, kAXTitleAttribute) as? String ?? "")
            .components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let minimized = attribute(w, kAXMinimizedAttribute) as? Bool ?? false
        if number == 0, let frame = axFrame(w) {
            let matches = visible.filter {
                abs($0.frame.minX - frame.minX) < 2 && abs($0.frame.minY - frame.minY) < 2
                    && abs($0.frame.width - frame.width) < 2 && abs($0.frame.height - frame.height) < 2
            }
            if matches.count == 1 && !minimized && !hidden { number = matches[0].id }
        }
        let onScreen = visible.contains { $0.id == number }
        let standard = [kAXStandardWindowSubrole, kAXDialogSubrole, kAXSystemDialogSubrole].contains(subrole)
        guard standard || (onScreen && !title.isEmpty && subrole != kAXFloatingWindowSubrole) else { return nil }
        let item = Entry(
            pid: pid, number: number, name: name, title: title.isEmpty ? name : title,
            element: w, minimized: minimized, hidden: hidden, visible: onScreen)
        return seen.insert(item.id).inserted ? item : nil
    }
}

final class WindowCatalog {
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 8
        q.qualityOfService = .userInitiated
        return q
    }()
    private var records: [pid_t: [Entry]] = [:]
    private var sequence: [pid_t] = []
    private var updating = false
    private var pending = false
    private var completions: [() -> Void] = []
    private var generation = 0
    private var recent: [String] = []
    private var lastFocus: (id: String, time: TimeInterval)?
    func remember(_ id: String) {
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        recent = Array(recent.prefix(128))
        lastFocus = (id, ProcessInfo.processInfo.systemUptime)
    }
    func reset() {
        generation += 1
        records.removeAll()
        sequence.removeAll()
        recent.removeAll()
        lastFocus = nil
        updating = false
        pending = false
        completions.removeAll()
        queue.cancelAllOperations()
    }

    // No background screen polling. Refresh on activation, desktop changes and shortcut use.
    func refresh(_ completion: (() -> Void)? = nil) {
        guard AXIsProcessTrusted() else {
            reset()
            return
        }
        if let completion { completions.append(completion) }
        if updating {
            pending = true
            return
        }
        updating = true
        generation += 1
        let token = generation
        let callbacks = completions
        completions = []
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != getpid()
        }
        let surfaces = Surface.visible()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let ids = apps.map(\.processIdentifier)
        sequence = ids
        records = records.filter { ids.contains($0.key) }
        var remaining = apps.count
        let done = { [weak self] in
            guard let self, self.generation == token, self.updating else { return }
            self.updating = false
            callbacks.forEach { $0() }
            if self.pending {
                self.pending = false
                self.refresh()
            }
        }
        if remaining == 0 {
            done()
            return
        }
        for app in apps {
            let pid = app.processIdentifier
            let name = app.localizedName ?? "窗口"
            let hidden = app.isHidden
            let op = BlockOperation { [weak self] in
                let entries = readWindows(pid: pid, name: name, hidden: hidden, surfaces: surfaces)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.records[pid] = entries
                    remaining -= 1
                    if remaining == 0 { done() }
                }
            }
            op.queuePriority = pid == front ? .veryHigh : (surfaces.contains { $0.pid == pid } ? .high : .normal)
            queue.addOperation(op)
        }
        // A hung app must not delay the rest of the switcher.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: done)
    }

    func ordered(only pid: pid_t? = nil) -> [Entry] {
        let surfaces = Surface.visible()
        var z = [CGWindowID: Int]()
        for (i, w) in surfaces.enumerated() { z[w.id] = i }
        let items = sequence.filter { pid == nil || $0 == pid }.flatMap { records[$0] ?? [] }
        func rank(_ row: Entry) -> Int {
            if let lastFocus, lastFocus.id == row.id, ProcessInfo.processInfo.systemUptime - lastFocus.time < 0.18
            {
                return -1
            }
            if let i = z[row.number] { return i }
            let offset = row.minimized || row.hidden ? 200_000 : 100_000
            return offset + (recent.firstIndex(of: row.id) ?? 1000)
        }
        return items.sorted { rank($0) < rank($1) }
    }
}

@discardableResult
func activateWindow(_ item: Entry) -> Bool {
    guard AXIsProcessTrusted(), let app = NSRunningApplication(processIdentifier: item.pid),
        !app.isTerminated, attribute(item.element, kAXRoleAttribute) != nil
    else { return false }
    let w = item.element
    if app.isHidden { app.unhide() }
    if attribute(w, kAXMinimizedAttribute) as? Bool == true {
        AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }
    AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
    AXUIElementPerformAction(w, kAXRaiseAction as CFString)
    if !app.isActive { _ = app.activate(options: []) }
    AXUIElementPerformAction(w, kAXRaiseAction as CFString)
    return true
}
