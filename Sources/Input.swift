import AppKit
import Carbon
import IOKit.pwr_mgt

// Inspect modifier state and aggregate activity counts only. No text or key codes.
struct Chord {
    private var baseline: UInt64?
    private var latched = false
    private var cancelled = false
    mutating func step(flags: CGEventFlags, count: UInt64, modifier: String) -> Bool {
        let f = flags.intersection([.maskShift, .maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn])
        if f.isEmpty {
            let fire = latched && !cancelled && baseline == count
            self = Chord()
            return fire
        }
        if baseline == nil { baseline = count }
        if f.contains(.maskAlternate) || f.contains(.maskSecondaryFn) || f.contains([.maskCommand, .maskControl])
            || count != baseline
        {
            cancelled = true
        }
        if (modifier != "control" && f == [.maskCommand, .maskShift])
            || (modifier != "command" && f == [.maskControl, .maskShift])
        {
            latched = true
        }
        return false
    }
}

struct SourceInfo: Identifiable, Equatable {
    let id: String
    let name: String
    let chinese: Bool
    let english: Bool
}
enum InputCatalog {
    static func attr(_ item: TISInputSource, _ name: CFString) -> AnyObject? {
        guard let ptr = TISGetInputSourceProperty(item, name) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue()
    }
    static func current() -> String {
        guard let value = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return "" }
        return attr(value, kTISPropertyInputSourceID) as? String ?? ""
    }
    static func items() -> [(SourceInfo, TISInputSource)] {
        guard let all = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }
        return all.compactMap { item -> (SourceInfo, TISInputSource)? in
            guard attr(item, kTISPropertyInputSourceIsSelectCapable) as? Bool == true,
                attr(item, kTISPropertyInputSourceCategory) as? String == kTISCategoryKeyboardInputSource
                    as String,
                let id = attr(item, kTISPropertyInputSourceID) as? String
            else { return nil }
            let language = (attr(item, kTISPropertyInputSourceLanguages) as? [String])?.first ?? ""
            let name = attr(item, kTISPropertyLocalizedName) as? String ?? id
            let zh = language.hasPrefix("zh") || language.hasPrefix("yue")
            let en = language.hasPrefix("en") || id == "com.apple.keylayout.ABC"
            return (SourceInfo(id: id, name: name, chinese: zh, english: en), item)
        }
    }
    static func choices(_ sources: [SourceInfo], current: String, preferred: String, recent: String) -> [String] {
        let zh = sources.filter(\.chinese).map(\.id)
        let en = sources.filter(\.english).map(\.id)
        guard !zh.isEmpty, !en.isEmpty else { return [] }
        if zh.contains(current) { return en.sorted { a, b in a == "com.apple.keylayout.ABC" && a != b } }
        guard en.contains(current) else { return [] }
        var result = [String]()
        for id in [preferred, recent] + zh where zh.contains(id) && !result.contains(id) { result.append(id) }
        return result
    }
}
final class InputSwitch {
    private var chord = Chord()
    private var timer: Timer?
    private var recent = ""
    private var lastError = ""
    var failed: ((String) -> Void)?
    var running: Bool { timer?.isValid == true }
    var enabled: Bool { !UserDefaults.standard.bool(forKey: "inputOff") }
    var mode: String { UserDefaults.standard.string(forKey: "modifier") ?? "auto" }
    func start() {
        guard enabled, !running else { return }
        remember()
        let t = Timer(timeInterval: 0.018, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.004
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        chord = Chord()
        pressed = false
    }
    func remember() {
        let active = InputCatalog.current()
        if InputCatalog.items().contains(where: { $0.0.id == active && $0.0.chinese }) { recent = active }
    }
    private var pressed = false
    private var chosenMode = "auto"
    func tick() {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        if flags.intersection([.maskControl, .maskCommand, .maskAlternate, .maskShift, .maskSecondaryFn]).isEmpty
        {
            if !pressed { return }
            pressed = false
        } else if !pressed {
            pressed = true
            chosenMode = mode
        }
        var count: UInt64 = 0
        for type: CGEventType in [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel] {
            count += UInt64(CGEventSource.counterForEventType(.combinedSessionState, eventType: type))
        }
        if chord.step(flags: flags, count: count, modifier: chosenMode) && !IsSecureEventInputEnabled() {
            switchNow()
        }
    }
    func switchNow() {
        let all = InputCatalog.items()
        let current = InputCatalog.current()
        if all.contains(where: { $0.0.id == current && $0.0.chinese }) { recent = current }
        let ids = InputCatalog.choices(
            all.map { $0.0 }, current: current,
            preferred: UserDefaults.standard.string(forKey: "preferredIME") ?? "", recent: recent)
        for id in ids {
            guard let src = all.first(where: { $0.0.id == id })?.1 else { continue }
            if TISSelectInputSource(src) == noErr {
                lastError = ""
                return
            }
        }
        let error = "请检查中英文输入源或当前应用的输入限制"
        if lastError != error {
            lastError = error
            failed?(error)
        }
    }
}

final class Awake {
    private var assertion: IOPMAssertionID = 0
    var running: Bool { assertion != 0 }
    @discardableResult func set(_ active: Bool) -> Bool {
        if active == running { return true }
        if !active {
            guard IOPMAssertionRelease(assertion) == kIOReturnSuccess else { return false }
            assertion = 0
            return true
        }
        var id: IOPMAssertionID = 0
        let code = IOPMAssertionCreateWithName(
            kIOPMAssertPreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn), "顺手 · 防止空闲时系统睡眠" as CFString, &id)
        guard code == kIOReturnSuccess else { return false }
        assertion = id
        return true
    }
    deinit { set(false) }
}
