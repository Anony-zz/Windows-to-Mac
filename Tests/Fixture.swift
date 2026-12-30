import AppKit

@main
struct Fixture {
    static var windows = [NSWindow]()
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let names = ["项目文档 · 甲", "项目文档 · 乙", "合同示例 · 丙"]
        for (i, title) in names.enumerated() {
            let w = NSWindow(
                contentRect: NSRect(x: 75 + 35 * i, y: 120 + 30 * i, width: 420, height: 275),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.title = title
            let text = NSTextField(labelWithString: title)
            text.font = .systemFont(ofSize: 32, weight: .medium)
            text.frame = NSRect(x: 40, y: 110, width: 340, height: 60)
            w.contentView?.addSubview(text)
            windows.append(w)
            w.makeKeyAndOrderFront(nil)
        }
        app.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { windows.last?.miniaturize(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { app.terminate(nil) }
        app.run()
    }
}
