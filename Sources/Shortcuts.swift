import AppKit
import Carbon

// Register only the explicitly enabled key combinations. No general key-down monitor.
private let extraID: OSType = 0x5353_4832
private func dispatchExtra(_ h: EventHandlerCallRef?, _ e: EventRef?, _ ptr: UnsafeMutableRawPointer?) -> OSStatus
{
    guard let e, let ptr else { return OSStatus(eventNotHandledErr) }
    var id = EventHotKeyID()
    guard
        GetEventParameter(
            e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
        id.signature == extraID
    else { return OSStatus(eventNotHandledErr) }
    Unmanaged<ExtraKeys>.fromOpaque(ptr).takeUnretainedValue().fire(id.id)
    return noErr
}
final class ExtraKeys {
    private var handler: EventHandlerRef?
    private var registrations: [UInt32: EventHotKeyRef] = [:]
    private(set) var conflicts = [String]()
    var suspended: () -> Bool = { false }
    var direct: () -> Void = {}
    var swapped = false
    private(set) var screenshot = ScreenshotMode.off
    var shotReady: Bool { screenshot.native || registrations[4] != nil }
    func remove() {
        for key in registrations.values { UnregisterEventHotKey(key) }
        registrations.removeAll()
        if let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
    }
    func update(_ p: Profile, access: Bool, swapped: Bool) {
        remove()
        self.swapped = swapped
        conflicts = []
        screenshot = ScreenshotMode.current()
        if screenshot == .conflict { conflicts.append("Alt + Q") }
        guard
            screenshot == .direct || (access && screenshot == .bridge) || p.explorer
                || (access && (p.close || p.rename))
        else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        guard
            InstallEventHandler(
                GetApplicationEventTarget(), dispatchExtra, 1, &type, Unmanaged.passUnretained(self).toOpaque(),
                &handler) == noErr
        else {
            conflicts = ["快捷键服务"]
            return
        }
        func add(_ id: UInt32, _ key: Int, _ mod: Int, _ name: String) {
            var r: EventHotKeyRef?
            if RegisterEventHotKey(
                UInt32(key), UInt32(mod), EventHotKeyID(signature: extraID, id: id), GetApplicationEventTarget(),
                id == 4 && screenshot == .direct ? OptionBits(kEventHotKeyExclusive) : 0, &r) == noErr, let r
            {
                registrations[id] = r
            } else {
                conflicts.append(name)
            }
        }
        if screenshot == .direct || (screenshot == .bridge && access) { add(4, kVK_ANSI_Q, optionKey, "Alt + Q") }
        if p.explorer { add(1, kVK_ANSI_E, swapped ? controlKey : cmdKey, "Win + E") }
        if p.close && access { add(2, kVK_F4, optionKey, "Alt + F4") }
        if p.rename && access && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" {
            add(3, kVK_F2, 0, "F2")
        }
    }
    func fire(_ id: UInt32) {
        guard registrations[id] != nil, !suspended(), !IsSecureEventInputEnabled() else { return }
        if id == 4 {
            if screenshot == .direct { direct() } else { ScreenshotMode.triggerFromShortcut() }
            return
        }
        if id == 1 {
            NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser)
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication, AXIsProcessTrusted() else { return }
        let bundle = app.bundleIdentifier ?? ""
        if ["com.carriez.RustDesk", "com.apple.loginwindow", "com.apple.Terminal", "com.googlecode.iterm2"]
            .contains(bundle)
        {
            return
        }
        if id == 3 && bundle != "com.apple.finder" { return }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target, 0.10)
        guard let w = getAttr(target, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else {
            return
        }
        let win = w as! AXUIElement
        guard getAttr(win, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole else { return }
        if id == 2, let btn = getAttr(win, kAXCloseButtonAttribute), CFGetTypeID(btn) == AXUIElementGetTypeID() {
            AXUIElementPerformAction(btn as! AXUIElement, kAXPressAction as CFString)
        } else if id == 3 {
            guard let el = getAttr(target, kAXFocusedUIElementAttribute),
                CFGetTypeID(el) == AXUIElementGetTypeID(),
                let role = getAttr(el as! AXUIElement, kAXRoleAttribute) as? String,
                [
                    kAXOutlineRole, kAXTableRole, kAXListRole, kAXBrowserRole, kAXScrollAreaRole, "AXCollection",
                    "AXIconView",
                ].contains(role)
            else { return }
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Return), keyDown: down)
                e?.flags = []
                e?.postToPid(app.processIdentifier)
            }
        }
    }
}
