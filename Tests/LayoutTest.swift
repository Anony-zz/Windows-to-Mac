import AppKit

@main
struct TestLayout {
    static func main() {
        for screen in [
            NSMakeRect(0, 64, 1920, 986), NSMakeRect(-1440, 0, 1440, 850), NSMakeRect(0, 0, 1080, 1850),
            NSMakeRect(0, 0, 800, 580),
        ] {
            for n in 0..<120 {
                for previews in [true, false] {
                    let l = Layout(total: n, previews: previews, screen: screen)
                    let r = NSRect(origin: .zero, size: l.size)
                    precondition(
                        screen.width >= r.width && screen.height >= r.height && l.tile.width > 0
                            && l.tile.height > 0)
                    for i in 0..<l.capacity {
                        precondition(r.contains(l.rect(slot: i)))
                        if i > 0 { precondition(!l.rect(slot: i).intersects(l.rect(slot: i - 1))) }
                    }
                }
            }
        }
        print("PASS 960 panel layouts")
    }
}
