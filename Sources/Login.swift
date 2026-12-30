import Foundation

struct LoginFiles {
    static let id = "local.macmini.shunshou"
    static let oldID = "com.lwouis.alt-tab-macos"
    static let legacyApp = URL(fileURLWithPath: "/Applications/AltTab.app")
    let library: URL
    var agents: URL { library.appendingPathComponent("LaunchAgents") }
    var old: URL { agents.appendingPathComponent(Self.oldID + ".plist") }
    var ours: URL { agents.appendingPathComponent(Self.id + ".plist") }
    var storage: URL { library.appendingPathComponent("Application Support/顺手") }
    var saved: URL { storage.appendingPathComponent("AltTab 登录项.plist.bak") }
    var enabled: Bool { FileManager.default.fileExists(atPath: ours.path) }
    var hasBackup: Bool { FileManager.default.fileExists(atPath: saved.path) }
    init(library: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")) {
        self.library = library
    }
    enum Conflict: LocalizedError {
        case different
        var errorDescription: String? { "登录项与预期不一致。为保留现有设置，已停止更改。" }
    }
    private func check(_ url: URL, label: String) throws {
        let data = try Data(contentsOf: url)
        guard
            let dictionary = try PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any],
            dictionary["Label"] as? String == label
        else { throw Conflict.different }
    }
    func startAtLogin(_ on: Bool, executable: URL) throws {
        let fm = FileManager.default
        if enabled {
            try check(ours, label: Self.id)
            if !on {
                try fm.removeItem(at: ours)
                return
            }
            let existing =
                try PropertyListSerialization.propertyList(from: Data(contentsOf: ours), format: nil)
                as? [String: Any]
            guard let prior = (existing?["ProgramArguments"] as? [String])?.first,
                prior.hasSuffix("/Contents/MacOS/ShunShou") || prior.hasSuffix("/Contents/MacOS/顺手")
            else { throw Conflict.different }
            if prior == executable.path { return }
        }
        if !on { return }
        try fm.createDirectory(at: agents, withIntermediateDirectories: true)
        let dict: [String: Any] = [
            "Label": Self.id, "ProgramArguments": [executable.path, "--login"],
            "AssociatedBundleIdentifiers": [Self.id], "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false], "ThrottleInterval": 10, "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive",
        ]
        try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0).write(
            to: ours, options: enabled ? .atomic : .withoutOverwriting)
    }
    func pauseLegacy() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: old.path) else { return }
        try check(old, label: Self.oldID)
        try fm.createDirectory(at: storage, withIntermediateDirectories: true)
        if hasBackup {
            guard fm.contentsEqual(atPath: saved.path, andPath: old.path) else { throw Conflict.different }
            try fm.removeItem(at: old)
        } else {
            try fm.moveItem(at: old, to: saved)
        }
    }
    func restoreLegacy() throws {
        let fm = FileManager.default
        guard hasBackup else { return }
        try check(saved, label: Self.oldID)
        try fm.createDirectory(at: agents, withIntermediateDirectories: true)
        if fm.fileExists(atPath: old.path) {
            try check(old, label: Self.oldID)
            return
        }
        try fm.moveItem(at: saved, to: old)
    }
}
