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
    }
}
