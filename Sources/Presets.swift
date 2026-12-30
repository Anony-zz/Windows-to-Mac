import Foundation
import IOKit

struct HardwareKey: Identifiable, Equatable {
    let name: String
    let vendor: Int
    let product: Int
    var id: String { "\(vendor)-\(product)" }
    var key: String { "com.apple.keyboard.modifiermapping.\(id)-0" }
    static func devices() -> [HardwareKey] {
        var it: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDEventService"), &it)
                == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(it) }
        var found = [HardwareKey]()
        while true {
            let service = IOIteratorNext(it)
            if service == 0 { break }
            defer { IOObjectRelease(service) }
            func prop(_ k: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, k as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue()
            }
            guard prop("PrimaryUsage") as? Int == 6, prop("PrimaryUsagePage") as? Int == 1,
                prop("Built-In") as? Bool != true, let vendor = prop("VendorID") as? Int, vendor > 0,
                let product = prop("ProductID") as? Int, product > 0,
                let transport = prop("Transport") as? String,
                ["USB", "Bluetooth", "Bluetooth Low Energy"].contains(transport)
            else { continue }
            let device = HardwareKey(name: prop("Product") as? String ?? "外接键盘", vendor: vendor, product: product)
            if !found.contains(where: { $0.id == device.id }) { found.append(device) }
        }
        return found.sorted { $0.name < $1.name }
    }
    static let src = "HIDKeyboardModifierMappingSrc", dst = "HIDKeyboardModifierMappingDst"
    static let pairs: [[String: Int]] = [0, 3, 4, 7].map { i in
        [src: 0x7_0000_00e0 + i, dst: 0x7_0000_00e0 + (i ^ 3)]
    }
    static func mappingState(_ value: Any?) -> String {
        if value == nil { return "normal" }
        guard let rows = value as? [[String: Any]] else { return "custom" }
        if rows.isEmpty { return "normal" }
        func int(_ v: Any?) -> Int? {
            if let n = v as? NSNumber { return n.intValue }
            return Int(v as? String ?? "")
        }
        if rows.count == 4
            && pairs.allSatisfy({ pair in rows.contains { int($0[src]) == pair[src] && int($0[dst]) == pair[dst] }
                })
        {
            return "swapped"
        }
        return "custom"
    }
    var state: String { Self.mappingState(Presets.get(Field("global", key, Self.pairs, true))) }
    // The on-disk preference is authoritative. Device drivers may defer changes to reconnect.
    func notifyDevice(swapped: Bool) -> Bool {
        guard Self.devices().contains(where: { $0.id == id }) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        let values: [[String: Int]] = swapped ? Self.pairs : []
        guard let data = try? JSONSerialization.data(withJSONObject: ["HIDKeyboardModifierMappingPairs": values]),
            let payload = String(data: data, encoding: .utf8)
        else { return false }
        process.arguments = [
            "property", "--matching",
            "{\"VendorID\":\(vendor),\"ProductID\":\(product),\"PrimaryUsagePage\":1,\"PrimaryUsage\":6}",
            "--set", payload,
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch { return false }
    }
}

struct Field {
    let domain: String
    let key: String
    let value: Any
    let host: Bool
    init(_ d: String, _ k: String, _ v: Any, _ h: Bool = false) {
        domain = d
        key = k
        value = v
        host = h
    }
    var app: CFString { domain == "global" ? kCFPreferencesAnyApplication : domain as CFString }
    var scope: CFString { host ? kCFPreferencesCurrentHost : kCFPreferencesAnyHost }
    var id: String { domain + "|" + key }
}
struct Preset: Identifiable {
    let id: String
    let name: String
    let details: String
    let fields: [Field]
    init(_ id: String, _ title: String, _ detail: String, _ fields: [Field]) {
        self.id = id
        name = title
        details = detail
        self.fields = fields
    }
    static let all: [Preset] = {
        let g = "global"
        let f = "com.apple.finder"
        let d = "com.apple.dock"
        let w = "com.apple.WindowManager"
        return [
            Preset(
                "type", "关闭自动改写", "保留原有大小写、引号和连字符，关闭自动改错与双空格句号。",
                [
                    "SpellingCorrection", "Capitalization", "PeriodSubstitution", "QuoteSubstitution",
                    "DashSubstitution",
                ].map { Field(g, "NSAutomatic" + $0 + "Enabled", false) }),
            Preset(
                "repeat", "按键重复", "长按后较快开始连续输入。开始延迟 15，重复间隔 3。",
                [Field(g, "InitialKeyRepeat", 15), Field(g, "KeyRepeat", 3)]),
            Preset("pointer", "鼠标指针", "使用线性指针速度，关闭鼠标加速。", [Field(g, "com.apple.mouse.linear", true)]),
            Preset(
                "scroll", "传统滚动方向", "向下滚动查看下方内容。系统的自然滚动设置也会影响触控板。",
                [Field(g, "com.apple.swipescrolldirection", false)]),
            Preset(
                "finder", "访达与文件名", "显示扩展名、路径栏、状态栏和边栏。新窗口打开个人目录，优先列表视图，文件夹排在前面。",
                [
                    Field(g, "AppleShowAllExtensions", true), Field(f, "NewWindowTarget", "PfHm"),
                    Field(
                        f, "NewWindowTargetPath",
                        URL(
                            fileURLWithPath: FileManager.default.homeDirectoryForCurrentUser.path,
                            isDirectory: true
                        ).absoluteString),
                    Field(f, "ShowPathbar", true), Field(f, "ShowStatusBar", true),
                    Field(f, "_FXSortFoldersFirst", true), Field(f, "FXPreferredViewStyle", "Nlsv"),
                    Field(f, "ShowSidebar", true), Field(f, "SidebarDevicesSectionDisclosedState", true),
                ]),
            Preset(
                "desktop", "桌面和窗口", "双击标题栏填充窗口，关闭台前调度和点按墙纸显示桌面。",
                [
                    Field(g, "AppleActionOnDoubleClick", "Fill"),
                    Field(w, "EnableStandardClickToShowDesktop", false), Field(w, "GloballyEnabled", false),
                ]),
            Preset(
                "dock", "底部程序坞", "常显，图标大小 44，缩放式最小化到应用图标，显示运行标记，隐藏最近使用的应用。",
                [
                    Field(d, "tilesize", 44), Field(d, "magnification", false), Field(d, "orientation", "bottom"),
                    Field(d, "mineffect", "scale"), Field(d, "minimize-to-application", true),
                    Field(d, "autohide", false), Field(d, "show-process-indicators", true),
                    Field(d, "show-recents", false),
                ]),
        ]
    }()
}
struct SettingError: LocalizedError {
    let text: String
    init(_ s: String) { text = s }
    var errorDescription: String? { text }
}

final class Presets {
    static func get(_ f: Field) -> Any? {
        CFPreferencesCopyValue(f.key as CFString, f.app, kCFPreferencesCurrentUser, f.scope)
    }
    static func put(_ f: Field, _ value: Any?) -> Bool {
        CFPreferencesSetValue(
            f.key as CFString, value as CFPropertyList?, f.app, kCFPreferencesCurrentUser, f.scope)
        return CFPreferencesSynchronize(f.app, kCFPreferencesCurrentUser, f.scope) && equal(get(f), value)
    }
    static func equal(_ a: Any?, _ b: Any?) -> Bool {
        if a == nil || b == nil { return a == nil && b == nil }
        return (a as? NSObject)?.isEqual(b) == true
    }
    private let store: UserDefaults
    private let key = "presetBackups"
    private let read: (Field) -> Any?
    private let write: (Field, Any?) -> Bool
    init(
        _ store: UserDefaults = .standard, read: @escaping (Field) -> Any? = Presets.get,
        write: @escaping (Field, Any?) -> Bool = Presets.put
    ) {
        self.store = store
        self.read = read
        self.write = write
    }
    var saved: [String: [String: Any]] { store.dictionary(forKey: key) as? [String: [String: Any]] ?? [:] }
    func matches(_ p: Preset) -> Bool { p.fields.allSatisfy { Self.equal(read($0), $0.value) } }
    func canUndo(_ p: Preset) -> Bool {
        let data = saved
        return p.fields.contains { data[$0.id] != nil }
    }
    func apply(_ fields: [Field], undo: Bool = false) throws {
        let before = saved
        var after = before
        var edits: [(Field, Any?, Any?)] = []
        for f in fields {
            let old = read(f)
            if undo {
                guard let snapshot = before[f.id] else { continue }
                guard Self.equal(old, snapshot["set"]) else { throw SettingError("这项设置后来有变更，已保留现值。请在系统设置中核对。") }
                edits.append((f, old, snapshot["old"]))
                after.removeValue(forKey: f.id)
            } else if !Self.equal(old, f.value) {
                var data: [String: Any] = ["set": f.value]
                if let old { data["old"] = old }
                edits.append((f, old, f.value))
                after[f.id] = data
            }
        }
        if edits.isEmpty { return }
        if !undo {
            store.set(after, forKey: key)
            _ = store.synchronize()
        }
        for (i, edit) in edits.enumerated() {
            if !write(edit.0, edit.2) {
                var failed = false
                for (field, prior, _) in edits.prefix(i + 1).reversed() where !Self.equal(read(field), prior) {
                    if !write(field, prior) { failed = true }
                }
                if !failed { store.set(before, forKey: key) }
                throw SettingError(failed ? "部分设置未能恢复，请检查系统设置。" : "系统未接受更改。本次改动已撤回。")
            }
        }
        store.set(after, forKey: key)
    }
    func swap(_ device: HardwareKey, enabled: Bool) throws {
        guard HardwareKey.devices().contains(where: { $0.id == device.id }), device.state != "custom" else {
            throw SettingError("键盘已断开或有自定义映射。请在系统设置的修饰键中检查。")
        }
        let f = Field("global", device.key, HardwareKey.pairs, true)
        let value = read(f)
        if enabled {
            if device.state == "normal" { try apply([f]) }
        } else if device.state == "swapped" {
            if let snap = saved[f.id], Self.equal(value, snap["set"]) {
                try apply([f], undo: true)
            } else if !write(f, nil) {
                throw SettingError("键盘设置未能保存。")
            }
        }
        if !device.notifyDevice(swapped: enabled) { throw SettingError("偏好设置已保存。请重新连接键盘或重新登录后核对。") }
    }
}
