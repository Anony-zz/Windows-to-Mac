import Foundation

@main struct Tests {
    static func main() {
        for id in ["com.openai.codex", "com.google.Chrome", "com.apple.Preview", "com.apple.Safari"] {
            precondition(strategy(id) == .shortcut)
        }
        for id in ["com.microsoft.Word", "com.microsoft.Excel", "com.kingsoft.wpsoffice.mac", "other"] {
            precondition(strategy(id) == .menu)
        }
        precondition(strategy("com.carriez.rustdesk") == .original)
        precondition(!isView("窗口") && !isView("编辑") && isView("View") && isView("显示"))
        precondition(titleDirection("放大") == 1 && titleDirection("Zoom Out") == -1 && titleDirection("放大字体") == 0)
        precondition(acceptsZoom(0x40000, modifier: "auto") && acceptsZoom(0x100000, modifier: "auto"))
        precondition(!acceptsZoom(0x40000, modifier: "command") && !acceptsZoom(0x100000, modifier: "control"))
        for f: UInt64 in [0, 0x20000, 0x60000, 0x120000, 0x140000, 0x180000] {
            precondition(!acceptsZoom(f, modifier: "auto"))
        }
        var wheel = WheelFilter()
        precondition(wheel.step(1, smooth: false, now: 1) == 1)
        precondition(wheel.step(1, smooth: false, now: 1.01) == 0)
        precondition(wheel.step(-1, smooth: false, now: 1.1) == -1)
        precondition(wheel.step(10, smooth: true, now: 1.6) == 0)
        precondition(wheel.step(16, smooth: true, now: 1.62) == 1)
        print("Wheel direction, filtering and app routing OK")
    }
}
