import AppKit
import Carbon

/// Uses the two standard macOS auxiliary button numbers. The scroll button is 2.
struct FinderButtonRouter {
    enum Action: Equatable { case pass, consume, back, forward }
    private var held = Set<Int64>()
    mutating func reset() { held.removeAll() }

    mutating func route(
        _ type: CGEventType, button: Int64, flags: CGEventFlags, bundle: String?,
        active: Bool, reversed: Bool
    ) -> Action {
        guard button == 3 || button == 4 else { return .pass }
        if type == .otherMouseUp {
            return held.remove(button) != nil ? .consume : .pass
        }
        guard type == .otherMouseDown else { return .pass }
        if held.contains(button) { return .consume }
        let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]
        guard active, bundle == "com.apple.finder", flags.intersection(modifiers).isEmpty else { return .pass }
        held.insert(button)
        return (button == 3) != reversed ? .back : .forward
    }
}

/// Separate from scrolling: disabling zoom, smooth scroll or Finder cut must not disable navigation.
final class FinderButtons {
    var suspended: () -> Bool = { false }
    private var router = FinderButtonRouter()
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var reversed = false
    private var generation = 0
    var running: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func reset() {
        router.reset()
        generation &+= 1
    }
    func stop() {
        reset()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        port = nil
        source = nil
    }
    func configure(_ enabled: Bool, reversed: Bool) {
        self.reversed = reversed
        guard enabled else {
            if port != nil { stop() }
            return
        }
        if let port {
            if !running {
                reset()
                CGEvent.tapEnable(tap: port, enable: true)
            }
            return
        }
        let mask = (CGEventMask(1) << CGEventType.otherMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.otherMouseUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, ptr in
                guard let ptr else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<FinderButtons>.fromOpaque(ptr).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    owner.reset()
                    if let p = owner.port { CGEvent.tapEnable(tap: p, enable: true) }
                } else if owner.consume(type, event) {
                    return nil
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return }
        guard let src = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            return
        }
        port = tap
        source = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
    private func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        guard button == 3 || button == 4 else { return false }
        let front = NSWorkspace.shared.frontmostApplication
        let action = router.route(
            type, button: button, flags: event.flags, bundle: front?.bundleIdentifier,
            active: !suspended() && !IsSecureEventInputEnabled(), reversed: reversed)
        switch action {
        case .pass: return false
        case .consume: return true
        case .back, .forward:
            guard let pid = front?.processIdentifier else { return false }
            let token = generation
            // Never wait on an accessibility query inside the event tap.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token, self.running else { return }
                self.navigate(action, pid: pid)
            }
            return true
        }
    }
    static func allowed(role: String, subrole: String, window: String, modal: Bool) -> Bool {
        !modal && window == kAXStandardWindowSubrole && role != "AXDesktop"
            && FinderCut.isFileView(role, subrole: subrole)
    }
    private func navigate(_ action: FinderButtonRouter.Action, pid: pid_t) {
        func valid() -> Bool {
            guard let app = NSWorkspace.shared.frontmostApplication else { return false }
            return app.bundleIdentifier == "com.apple.finder" && app.processIdentifier == pid
                && !suspended() && !IsSecureEventInputEnabled()
        }
        guard valid(), AXIsProcessTrusted() else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let w = getAttr(app, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID(),
            let f = getAttr(app, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID()
        else { return }
        let window = w as! AXUIElement
        let focus = f as! AXUIElement
        guard Self.allowed(
            role: getAttr(focus, kAXRoleAttribute) as? String ?? "",
            subrole: getAttr(focus, kAXSubroleAttribute) as? String ?? "",
            window: getAttr(window, kAXSubroleAttribute) as? String ?? "",
            modal: getAttr(window, kAXModalAttribute) as? Bool ?? false),
            let current = getAttr(app, kAXFocusedWindowAttribute), CFEqual(current, window), valid()
        else { return }

        // Let Finder maintain its own per-tab history. No folder paths or history are read.
        let key = CGKeyCode(action == .back ? kVK_ANSI_LeftBracket : kVK_ANSI_RightBracket)
        let src = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: true),
            let up = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: false)
        else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
    }
}
