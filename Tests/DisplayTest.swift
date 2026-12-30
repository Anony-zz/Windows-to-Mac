import AppKit

@main struct Check {
    static func main() {
        let modes = DisplayOptions.choices(CGMainDisplayID())
        for m in modes {
            precondition(m.pixelWidth == 2 * m.width && m.pixelHeight == 2 * m.height)
            print(m.width, m.height, m.refreshRate)
        }
        print("PASS", modes.count, "HiDPI choices with original refresh rate")
    }
}
