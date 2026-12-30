import Foundation

enum Strategy: Equatable {
    case shortcut, menu, original
}
func strategy(_ id: String) -> Strategy {
    switch id.lowercased() {
    case "com.openai.codex", "com.openai.chat", "com.google.chrome", "com.google.chrome.beta",
        "org.mozilla.firefox", "com.apple.safari", "com.microsoft.edgemac", "com.brave.browser",
        "company.thebrowser.browser", "com.microsoft.vscode", "com.google.antigravity", "com.apple.preview",
        "com.apple.safaritechnologypreview", "com.operasoftware.opera", "com.vivaldi.vivaldi",
        "com.tinyspeck.slackmacgap", "md.obsidian", "notion.id":
        return .shortcut
    case "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systempreferences",
        "local.macmini.shunshou", "com.carriez.rustdesk", "com.apple.terminal", "com.googlecode.iterm2", "":
        return .original
    default: return .menu
    }
}
func titleDirection(_ text: String) -> Int {
    let name = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if ["放大", "放大显示", "放大页面", "放大视图", "增大显示比例", "放大文稿", "zoom in", "zoom in (+)", "zoom page in"].contains(name) {
        return 1
    }
    if ["缩小", "缩小显示", "缩小页面", "缩小视图", "减小显示比例", "缩小文稿", "zoom out", "zoom out (-)", "zoom page out"].contains(
        name)
    {
        return -1
    }
    return 0
}
func isView(_ s: String) -> Bool {
    ["显示", "视图", "查看", "展示", "浏览", "显示(v)", "视图(v)", "查看(v)", "view", "display", "阅读", "页面", "page"].contains(
        s.lowercased())
}
struct WheelFilter {
    var last: Double = -100
    var lastTick: Double = -100
    var sum = 0.0
    mutating func step(_ amount: Double, smooth: Bool, now: Double) -> Int {
        if now - lastTick > 0.24 || sum * amount < 0 { sum = 0 }
        lastTick = now
        if smooth {
            sum += amount
            if abs(sum) < 24 { return 0 }
            sum = 0
        }
        guard now - last >= (smooth ? 0.115 : 0.065), amount != 0 else { return 0 }
        last = now
        return amount > 0 ? 1 : -1
    }
}

func acceptsZoom(_ flags: UInt64, modifier: String) -> Bool {
    let keys = flags & 0x1e0000
    return (keys == 0x100000 && modifier != "control") || (keys == 0x40000 && modifier != "command")
}
