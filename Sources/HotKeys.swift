import AppKit
import Carbon

enum Trigger: UInt32 {
    case forward = 1
    case reverse, same, sameReverse, cancel, search, left, right, up, down, accept
}

private let hotKeyID: OSType = 0x5143_5442
private func dispatchHotKey(
    _ handler: EventHandlerCallRef?, _ event: EventRef?, _ context: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let context else { return OSStatus(eventNotHandledErr) }
    var identifier = EventHotKeyID()
    let err = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
    guard err == noErr, identifier.signature == hotKeyID, let key = Trigger(rawValue: identifier.id) else {
        return OSStatus(eventNotHandledErr)
    }
    let sender = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
    sender.route(key, pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
    return noErr
}

// Carbon registers only the listed combinations. No global keyboard event tap.
final class HotKeys {
    private var handler: EventHandlerRef?
    private var regular: [EventHotKeyRef] = []
    private var temporary: [EventHotKeyRef] = []
    private var held: Trigger?
    private var repeating: Timer?
    var onFire: ((Trigger) -> Void)?
    var sameEnabled = false
    var optionMask = UInt32(optionKey)
    var registered: Bool { !regular.isEmpty }
    private func register(_ code: Int, _ trigger: Trigger, shift: Bool, temporary: Bool) -> Bool {
        var ref: EventHotKeyRef?
        let modifiers = optionMask | (shift ? UInt32(shiftKey) : 0)
        let id = EventHotKeyID(signature: hotKeyID, id: trigger.rawValue)
        guard RegisterEventHotKey(UInt32(code), modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr,
            let ref
        else {
            return false
        }
        if temporary { self.temporary.append(ref) } else { regular.append(ref) }
        return true
    }
    func install(same: Bool) -> Bool {
        remove()
        var events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        guard
            InstallEventHandler(
                GetApplicationEventTarget(), dispatchHotKey, 2, &events,
                Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
        else { return false }
        guard register(kVK_Tab, .forward, shift: false, temporary: false),
            register(kVK_Tab, .reverse, shift: true, temporary: false)
        else {
            remove()
            return false
        }
        if same {
            sameEnabled =
                register(kVK_ANSI_1, .same, shift: false, temporary: false)
                && register(kVK_ANSI_1, .sameReverse, shift: true, temporary: false)
            if !sameEnabled { while regular.count > 2 { UnregisterEventHotKey(regular.removeLast()) } }
        }
        return true
    }
    func begin() {
        guard temporary.isEmpty else { return }
        let pairs: [(Int, Trigger)] = [
            (kVK_Escape, .cancel), (kVK_Space, .search), (kVK_Return, .accept),
            (kVK_LeftArrow, .left), (kVK_RightArrow, .right), (kVK_UpArrow, .up), (kVK_DownArrow, .down),
        ]
        for (code, key) in pairs {
            for shift in [false, true] { _ = register(code, key, shift: shift, temporary: true) }
        }
    }
    func end() {
        stopRepeat()
        temporary.forEach { UnregisterEventHotKey($0) }
        temporary.removeAll()
    }
    func remove() {
        end()
        regular.forEach { UnregisterEventHotKey($0) }
        regular.removeAll()
        if let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
        sameEnabled = false
    }
    private func stopRepeat() {
        held = nil
        repeating?.invalidate()
        repeating = nil
    }
    func route(_ key: Trigger, pressed: Bool) {
        if !pressed {
            if held == key { stopRepeat() }
            return
        }
        stopRepeat()
        if [.forward, .reverse, .same, .sameReverse, .left, .right, .up, .down].contains(key) {
            held = key
            repeating = Timer.scheduledTimer(withTimeInterval: 0.37, repeats: false) { [weak self] _ in
                guard let self, self.held == key else { return }
                self.repeating = Timer.scheduledTimer(withTimeInterval: 0.105, repeats: true) { [weak self] _ in
                    guard let self, self.held == key else { return }
                    self.onFire?(key)
                }
            }
        }
        onFire?(key)
    }
}
