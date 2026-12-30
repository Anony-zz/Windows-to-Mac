import AppKit

@main
struct TestCatalog {
    static func main() {
        let _ = NSApplication.shared
        let catalog = WindowCatalog()
        let start = Date()
        let test = !CommandLine.arguments.contains("--quiet")
        precondition(AXIsProcessTrusted())
        precondition(nextIndex(0, by: -1, count: 12) == 11 && nextIndex(10, by: 4, count: 12) == 2)
        precondition(nextIndex(1, by: 1, count: 0) == 0)
        func run(_ count: Int) {
            let t = Date()
            catalog.refresh {
                let rows = catalog.ordered()
                precondition(Set(rows.map(\.id)).count == rows.count)
                if test {
                    print("count", rows.count, "ms", Int(-t.timeIntervalSinceNow * 1000))
                    if count == 0 {
                        print(
                            "visible", rows.filter(\.visible).count, "minimized", rows.filter(\.minimized).count)
                        print(
                            "multiple", Dictionary(grouping: rows, by: \.pid).values.filter { $0.count > 1 }.count
                        )
                        print("mapped", rows.filter { $0.number != 0 }.count)
                    }
                }
                if !rows.isEmpty {
                    precondition(filteredWindows(rows, query: rows[0].name.lowercased()).count > 0)
                    precondition(filteredWindows(rows, query: "  ").count == rows.count)
                }
                if count > 0 {
                    run(count - 1)
                } else {
                    print("ok", -start.timeIntervalSinceNow)
                    exit(0)
                }
            }
        }
        run(3)
        RunLoop.main.run(until: Date().addingTimeInterval(3))
        exit(1)
    }
}
