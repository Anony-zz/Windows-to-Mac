import Foundation

@main
struct LoginTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = LoginFiles(library: root)
        let executable = URL(fileURLWithPath: "/Applications/顺手.app/Contents/MacOS/顺手")
        try files.startAtLogin(true, executable: executable)
        precondition(files.enabled)
        let original = try PropertyListSerialization.data(
            fromPropertyList: [
                "Label": LoginFiles.oldID, "RunAtLoad": true,
                "Program": "/Applications/AltTab.app/Contents/MacOS/AltTab",
            ],
            format: .xml, options: 0)
        try original.write(to: files.old)
        try files.pauseLegacy()
        precondition(files.hasBackup && !FileManager.default.fileExists(atPath: files.old.path))
        try files.restoreLegacy()
        let restored = try Data(contentsOf: files.old)
        precondition(original == restored && !files.hasBackup)
        try files.startAtLogin(false, executable: executable)
        precondition(!files.enabled)
        print("PASS login item creation, backup, byte-for-byte restore, removal in temporary directory")
    }
}
