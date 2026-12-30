import AppKit
import Carbon

// Prefer the user's system shortcut. Never steal a system binding or write
// AppleSymbolicHotKeys. Exclusive mode has to be opted into on each Mac.
enum ScreenshotMode: String {
    case nativeFile, nativeClipboard, bridge, off, conflict, custom, direct
    static func current() -> ScreenshotMode {
        let p = UserDefaults.standard
        return routing(
            standard: read(enabled: !p.bool(forKey: "screenshotOff")),
            exclusive: p.bool(forKey: "exclusiveCapture"),
            allowed: p.bool(forKey: "exclusiveCapture") && CGPreflightScreenCaptureAccess())
    }
    static func routing(standard: ScreenshotMode, exclusive: Bool, allowed: Bool) -> ScreenshotMode {
        guard exclusive, allowed, standard != .conflict else { return standard }
        return .direct
    }
    static func read(enabled: Bool) -> ScreenshotMode {
        let domain = "com.apple.symbolichotkeys" as CFString
        let entries =
            CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: Any] ?? [:]
        return resolve(entries, enabled: enabled)
    }
    static func resolve(_ entries: [String: Any], enabled: Bool) -> ScreenshotMode {
        func combo(_ key: String) -> (Int, Int)? {
            guard let d = entries[key] as? [String: Any], d["enabled"] as? Bool == true,
                let value = d["value"] as? [String: Any], let p = value["parameters"] as? [Int], p.count == 3
            else { return nil }
            return (p[1], p[2])
        }
        let matches = entries.keys.filter { key in
            guard let c = combo(key) else { return false }
            return c == (kVK_ANSI_Q, Int(CGEventFlags.maskAlternate.rawValue))
        }
        if matches.count > 1 { return .conflict }
        if let key = matches.first {
            if key == "30" { return .nativeFile }
            if key == "31" { return .nativeClipboard }
            return .conflict
        }
        guard enabled else { return .off }
        if entries["31"] != nil {
            guard let c = combo("31"), c == (kVK_ANSI_4, Int(Self.clipboardFlags.rawValue))
            else { return .custom }
        }
        return .bridge
    }
    static let clipboardFlags: CGEventFlags = [.maskCommand, .maskShift, .maskControl]
    var native: Bool { self == .nativeFile || self == .nativeClipboard }
    var detail: String {
        switch self {
        case .direct: return "拖动一次，松手即复制原图选区。按 Esc 或点右键取消。"
        case .nativeFile: return "当前保存为文件。要直接粘贴，请把系统截屏快捷键改到“将所选区域的图片拷贝到剪贴板”。"
        case .nativeClipboard: return "松开 Alt，拖一次框，松开鼠标即复制。用 Ctrl + V 粘贴，Esc 取消。"
        case .bridge: return "松开 Alt 后框选一次，松开鼠标即复制到剪贴板。按 Esc 取消。"
        case .off: return "可用 Alt + Q 调用系统框选截屏。"
        case .conflict: return "Alt + Q 已被其他系统快捷键占用。请在键盘快捷键中核对。"
        case .custom: return "请在系统截屏快捷键中将“将所选区域的图片拷贝到剪贴板”设为 Alt + Q。"
        }
    }
    static func triggerFromShortcut(_ attempt: Int = 0) {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return }
        if CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate) {
            if attempt < 70 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { triggerFromShortcut(attempt + 1) }
            }
            return
        }
        guard read(enabled: !UserDefaults.standard.bool(forKey: "screenshotOff")) == .bridge else { return }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_4), keyDown: down)
            e?.flags = clipboardFlags
            e?.post(tap: .cgSessionEventTap)
        }
    }
}
