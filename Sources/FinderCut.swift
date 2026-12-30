import AppKit
import Carbon

// Only one operation is outstanding. Neither file names nor pasteboard data
// are held here. Replacing the clipboard always invalidates the ticket.
struct MoveTicket {
    let change: Int
    let owner: pid_t
    let expires: TimeInterval
    init?(before: Int, after: Int, files: Bool, pid: pid_t, now: TimeInterval) {
        guard after != before, files else { return nil }
        change = after
        owner = pid
        expires = now + 300
    }
    func matches(change: Int, pid: pid_t, now: TimeInterval) -> Bool {
        change == self.change && pid == owner && now < expires
    }
}

private let finderSignature: OSType = 0x5353_4354
private func dispatchFinderKey(
    _ handler: EventHandlerCallRef?, _ event: EventRef?, _ ptr: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let ptr else { return OSStatus(eventNotHandledErr) }
    var key = EventHotKeyID()
    guard
        GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == finderSignature
    else { return OSStatus(eventNotHandledErr) }
    Unmanaged<FinderCut>.fromOpaque(ptr).takeUnretainedValue().fire(key.id)
    return noErr
}

final class FinderCut {
    var suspended: () -> Bool = { false }
    var changed: () -> Void = {}
    private var handler: EventHandlerRef?
    private var cutKey: EventHotKeyRef?
    private var pasteKey: EventHotKeyRef?
    private var cancelKey: EventHotKeyRef?
    private var operation = 0
    private var ticket: MoveTicket?
    private var enabled = false
    private var finder: pid_t?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private let board = NSPasteboard.general
    private(set) var conflict = false
    var pending: Bool { ticket != nil }
    var ready: Bool { enabled && !conflict && handler != nil }
    var registered: Bool { cutKey != nil }
    private var front: pid_t? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.apple.finder" else {
            return nil
        }
        return app.processIdentifier
    }
    static func isFileView(_ role: String, subrole: String = "") -> Bool {
        if subrole == kAXSearchFieldSubrole || subrole == kAXSecureTextFieldSubrole { return false }
        return [
            kAXOutlineRole, kAXTableRole, kAXBrowserRole, kAXListRole, kAXScrollAreaRole,
            "AXCollection", "AXIconView", "AXGrid", "AXDesktop", "AXCell", "AXRow", "AXColumn", "AXImage",
        ].contains(role)
    }
    private func inFileView(_ pid: pid_t) -> Bool {
        let target = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(target, 0.12)
        guard let item = getAttr(target, kAXFocusedUIElementAttribute),
            CFGetTypeID(item) == AXUIElementGetTypeID()
        else { return false }
        let element = item as! AXUIElement
        let role = getAttr(element, kAXRoleAttribute) as? String ?? ""
        let subrole = getAttr(element, kAXSubroleAttribute) as? String ?? ""
        guard Self.isFileView(role, subrole: subrole) else { return false }
        if let win = getAttr(target, kAXFocusedWindowAttribute), CFGetTypeID(win) == AXUIElementGetTypeID() {
            guard let kind = getAttr(win as! AXUIElement, kAXSubroleAttribute) as? String,
                [kAXStandardWindowSubrole, "AXDesktop"].contains(kind)
            else { return false }
        }
        return true
    }
    private func bind(_ code: Int, _ mods: Int, _ id: UInt32) -> EventHotKeyRef? {
        var key: EventHotKeyRef?
        guard
            RegisterEventHotKey(
                UInt32(code), UInt32(mods), EventHotKeyID(signature: finderSignature, id: id),
                GetApplicationEventTarget(), 0, &key) == noErr
        else { return nil }
        return key
    }
    private func releasePaste() {
        if let key = pasteKey { UnregisterEventHotKey(key) }
        if let key = cancelKey { UnregisterEventHotKey(key) }
        pasteKey = nil
        cancelKey = nil
    }
    private func detach() {
        releasePaste()
        if let key = cutKey { UnregisterEventHotKey(key) }
        cutKey = nil
    }
    func cancel() {
        let hadTicket = pending
        operation += 1
        ticket = nil
        releasePaste()
        if hadTicket { changed() }
    }
    func stop() {
        enabled = false
        cancel()
        detach()
        if let h = handler { RemoveEventHandler(h) }
        handler = nil
        finder = nil
        conflict = false
    }
    func configure(_ value: Bool) {
        guard value else {
            stop()
            return
        }
        enabled = true
        if handler == nil {
            var t = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            guard
                InstallEventHandler(
                    GetApplicationEventTarget(), dispatchFinderKey, 1, &t,
                    Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
            else {
                conflict = true
                return
            }
        }
        sync()
    }
    func sync() {
        guard enabled else { return }
        let pid = front
        if pid != finder {
            detach()
            operation += 1
            finder = pid
            conflict = false
        }
        if let t = ticket, !t.matches(change: board.changeCount, pid: pid ?? t.owner, now: now) { cancel() }
        guard pid != nil else { return }
        if cutKey == nil {
            cutKey = bind(kVK_ANSI_X, cmdKey, 1)
            conflict = cutKey == nil
        }
        if pending && pasteKey == nil {
            pasteKey = bind(kVK_ANSI_V, cmdKey, 2)
            guard pasteKey != nil else {
                conflict = true
                cancel()
                NSSound.beep()
                return
            }
            cancelKey = bind(kVK_Escape, 0, 3)
        }
    }
    private func send(_ code: Int, to pid: pid_t, flags: CGEventFlags = .maskCommand) {
        guard front == pid, !IsSecureEventInputEnabled(), AXIsProcessTrusted() else { return }
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: down)
            e?.flags = flags
            e?.postToPid(pid)
        }
    }
    // Finder performs Copy and Move Items Here, including its own security,
    // name conflict, cross-volume and Undo handling. Never move files directly.
    func fire(_ id: UInt32) {
        guard enabled, let pid = finder, pid == front, !IsSecureEventInputEnabled(),
            !suspended(), AXIsProcessTrusted()
        else { return }
        if id == 3 {
            cancel()
            send(kVK_Escape, to: pid, flags: [])
            return
        }
        let view = inFileView(pid)
        if id == 2 {
            let t = ticket
            cancel()
            let move =
                view && t?.matches(change: board.changeCount, pid: pid, now: now) == true
                && board.availableType(from: [.fileURL]) != nil && t?.change == board.changeCount
            send(kVK_ANSI_V, to: pid, flags: move ? [.maskCommand, .maskAlternate] : .maskCommand)
            return
        }
        guard id == 1 else { return }
        cancel()
        guard view else {
            // A rename field or search box is a normal text editor.
            send(kVK_ANSI_X, to: pid)
            return
        }
        let before = board.changeCount
        let op = operation
        send(kVK_ANSI_C, to: pid)
        waitForCopy(before, pid, op, now + 0.45)
    }
    private func waitForCopy(_ before: Int, _ pid: pid_t, _ op: Int, _ deadline: TimeInterval) {
        guard enabled, operation == op, front == pid, now < deadline else { return }
        let generation = board.changeCount
        if generation != before {
            guard
                let t = MoveTicket(
                    before: before, after: generation, files: board.availableType(from: [.fileURL]) != nil,
                    pid: pid, now: now),
                generation == board.changeCount
            else { return }
            ticket = t
            sync()
            changed()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.014) { [weak self] in
            self?.waitForCopy(before, pid, op, deadline)
        }
    }
}
