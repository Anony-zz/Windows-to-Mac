import AppKit

@main struct Test {
    static func main() {
        precondition(MoveTicket(before: 20, after: 20, files: true, pid: 77, now: 1) == nil)
        precondition(MoveTicket(before: 20, after: 21, files: false, pid: 77, now: 1) == nil)
        let t = MoveTicket(before: 20, after: 22, files: true, pid: 77, now: 1)!
        precondition(t.matches(change: 22, pid: 77, now: 14))
        precondition(!t.matches(change: 23, pid: 77, now: 14))
        precondition(!t.matches(change: 22, pid: 17, now: 14))
        precondition(!t.matches(change: 22, pid: 77, now: 301))
        for role in ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXUnknown", ""] {
            precondition(!FinderCut.isFileView(role))
        }
        for role in ["AXOutline", "AXBrowser", "AXTable", "AXList", "AXScrollArea", "AXIconView", "AXGrid"] {
            precondition(FinderCut.isFileView(role))
            precondition(!FinderCut.isFileView(role, subrole: "AXSearchField"))
            precondition(!FinderCut.isFileView(role, subrole: "AXSecureTextField"))
        }
        print("PASS Finder file views, text inputs, clipboard changes, replacement Finder process and timeout")
        testFinderButtons()
    }

    static func testFinderButtons() {
        var router = FinderButtonRouter()
        func route(
            _ type: CGEventType, _ button: Int64, flags: CGEventFlags = [],
            bundle: String? = "com.apple.finder", active: Bool = true, reversed: Bool = false
        ) -> FinderButtonRouter.Action {
            router.route(type, button: button, flags: flags, bundle: bundle, active: active, reversed: reversed)
        }

        for reversed in [false, true] {
            for button: Int64 in [3, 4] {
                let expected: FinderButtonRouter.Action = (button == 3) != reversed ? .back : .forward
                precondition(route(.otherMouseDown, button, reversed: reversed) == expected)
                precondition(route(.otherMouseDown, button, reversed: reversed) == .consume)
                precondition(route(.otherMouseUp, button, reversed: reversed) == .consume)
                precondition(route(.otherMouseUp, button) == .pass)
            }
        }
        // Release belongs to the accepted press even after focus or modifier changes.
        precondition(route(.otherMouseDown, 3, flags: .maskAlphaShift) == .back)
        precondition(route(.otherMouseDown, 4) == .forward)
        precondition(route(.otherMouseUp, 3, flags: .maskCommand, bundle: "com.apple.Safari") == .consume)
        precondition(route(.otherMouseUp, 4, active: false) == .consume)
        precondition(route(.otherMouseDown, 3) == .back)
        router.reset()
        precondition(route(.otherMouseUp, 3) == .pass)

        for button: Int64 in [0, 1, 2, 5, 6, 31] {
            precondition(route(.otherMouseDown, button) == .pass)
            precondition(route(.otherMouseUp, button) == .pass)
        }
        for button: Int64 in [3, 4] {
            for flag: CGEventFlags in [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn] {
                precondition(route(.otherMouseDown, button, flags: flag) == .pass)
                precondition(route(.otherMouseUp, button) == .pass)
            }
            for bundle: String? in [nil, "com.apple.Safari", "com.apple.finder.example"] {
                precondition(route(.otherMouseDown, button, bundle: bundle) == .pass)
                precondition(route(.otherMouseUp, button) == .pass)
            }
            precondition(route(.otherMouseDown, button, active: false) == .pass)
            precondition(route(.otherMouseUp, button) == .pass)
        }

        func allowed(
            _ role: String, subrole: String = "", window: String = "AXStandardWindow", modal: Bool = false
        ) -> Bool {
            FinderButtons.allowed(role: role, subrole: subrole, window: window, modal: modal)
        }
        for role in ["AXOutline", "AXBrowser", "AXTable", "AXList", "AXScrollArea", "AXIconView", "AXGrid"] {
            precondition(allowed(role))
            precondition(!allowed(role, modal: true))
            precondition(!allowed(role, subrole: "AXSearchField"))
            precondition(!allowed(role, subrole: "AXSecureTextField"))
        }
        for role in ["AXDesktop", "AXTextField", "AXTextArea", "AXComboBox", "AXUnknown", ""] {
            precondition(!allowed(role))
        }
        for window in ["AXDesktop", "AXDialog", "AXSheet", "AXSystemDialog", ""] {
            precondition(!allowed("AXTable", window: window))
        }
        print("PASS Finder side buttons, reversal, paired releases, modifier handling and window exclusions")
    }
}
