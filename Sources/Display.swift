import AppKit

final class DisplayOptions: NSObject {
    static let sizes = [(1920, "大字阅读"), (2048, "舒适阅读"), (2304, "日常办公"), (2560, "多窗口")]
    static func choices(_ display: CGDirectDisplayID) -> [CGDisplayMode] {
        let opts = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
        guard let current = CGDisplayCopyDisplayMode(display),
            let modes = CGDisplayCopyAllDisplayModes(display, opts) as? [CGDisplayMode],
            modes.contains(where: { $0.width == 3840 && $0.height == 2160 && $0.isUsableForDesktopGUI() })
        else { return [] }
        return sizes.compactMap { width, _ in
            modes.first {
                $0.width == width && $0.height == width * 9 / 16 && $0.pixelWidth == width * 2
                    && $0.pixelHeight == $0.height * 2 && $0.isUsableForDesktopGUI()
                    && abs($0.refreshRate - current.refreshRate) < 0.01
            }
        }
    }
    func add(to menu: NSMenu) {
        let display = CGMainDisplayID()
        let choices = Self.choices(display)
        guard !choices.isEmpty, let current = CGDisplayCopyDisplayMode(display) else { return }
        let title = NSMenuItem(
            title: "主屏幕大小    \(current.width) × \(current.height)", action: nil, keyEquivalent: "")
        let list = NSMenu()
        let note = NSMenuItem(title: "高清缩放 · 保留当前刷新率", action: nil, keyEquivalent: "")
        list.addItem(note)
        for mode in choices {
            let label = Self.sizes.first { $0.0 == mode.width }!.1
            let entry = NSMenuItem(
                title: "\(label)    \(mode.width) × \(mode.height)", action: #selector(select(_:)),
                keyEquivalent: "")
            entry.tag = mode.width
            entry.representedObject = NSNumber(value: display)
            entry.target = self
            entry.state = current.ioDisplayModeID == mode.ioDisplayModeID ? .on : .off
            list.addItem(entry)
        }
        title.submenu = list
        menu.addItem(title)
    }
    @objc private func select(_ item: NSMenuItem) {
        let id = CGMainDisplayID()
        guard (item.representedObject as? NSNumber)?.uint32Value == id else { return }
        if !change(item.tag, on: id) {
            let alert = NSAlert()
            alert.messageText = "未能切换显示比例"
            alert.informativeText = "请在系统设置的“显示器”中确认可用档位。"
            alert.runModal()
        }
    }
    func change(_ width: Int, on id: CGDirectDisplayID) -> Bool {
        guard id == CGMainDisplayID(), let next = Self.choices(id).first(where: { $0.width == width }),
            let current = CGDisplayCopyDisplayMode(id)
        else { return false }
        if current.ioDisplayModeID == next.ioDisplayModeID { return true }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { return false }
        guard CGConfigureDisplayWithDisplayMode(cfg, id, next, nil) == .success else {
            CGCancelDisplayConfiguration(cfg)
            return false
        }
        return CGCompleteDisplayConfiguration(cfg, .permanently) == .success
    }
}
