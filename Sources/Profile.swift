import Foundation

// Only small, portable preferences are allowed across computers.
struct Profile: Codable, Equatable {
    let format: Int
    var input: Bool
    var modifier: String
    var wheel: Bool
    var reverse: Bool
    var same: Bool
    var explorer: Bool
    var close: Bool
    var rename: Bool
    var smooth: Bool?
    var step: Int?
    var duration: Int?
    var screenshot: Bool?
    var finderCut: Bool?
    var finderButtons: Bool?
    var reverseButtons: Bool?
    init(_ p: UserDefaults) {
        format = 4
        finderButtons = !p.bool(forKey: "finderButtonsOff")
        reverseButtons = p.bool(forKey: "reverseButtons")
        finderCut = !p.bool(forKey: "finderCutOff")
        smooth = !p.bool(forKey: "smoothOff")
        screenshot = !p.bool(forKey: "screenshotOff")
        step = max(24, min(120, p.object(forKey: "smoothStep") as? Int ?? 64))
        duration = max(80, min(360, p.object(forKey: "smoothDuration") as? Int ?? 175))
        input = !p.bool(forKey: "inputOff")
        modifier = p.string(forKey: "modifier") ?? "auto"
        wheel = !p.bool(forKey: "wheelOff")
        reverse = p.bool(forKey: "reverse")
        same = !p.bool(forKey: "withoutSame")
        explorer = p.bool(forKey: "explorer")
        close = p.bool(forKey: "close")
        rename = p.bool(forKey: "rename")
    }
    static func parse(_ data: Data) throws -> Profile {
        guard data.count < 16384 else { throw SettingError("文件过大，请选择顺手导出的 JSON。") }
        let profile = try JSONDecoder().decode(Profile.self, from: data)
        guard [1, 2, 3, 4].contains(profile.format), (24...120).contains(profile.step ?? 64),
            (80...360).contains(profile.duration ?? 175),
            ["auto", "command", "control"].contains(profile.modifier)
        else {
            throw SettingError("无法识别此配置。")
        }
        return profile
    }
    func save(_ p: UserDefaults) {
        if let finderButtons { p.set(!finderButtons, forKey: "finderButtonsOff") }
        if let reverseButtons { p.set(reverseButtons, forKey: "reverseButtons") }
        if let finderCut { p.set(!finderCut, forKey: "finderCutOff") }
        if let smooth { p.set(!smooth, forKey: "smoothOff") }
        if let screenshot { p.set(!screenshot, forKey: "screenshotOff") }
        if let step { p.set(step, forKey: "smoothStep") }
        if let duration { p.set(duration, forKey: "smoothDuration") }
        p.set(!input, forKey: "inputOff")
        p.set(modifier, forKey: "modifier")
        p.set(!wheel, forKey: "wheelOff")
        p.set(reverse, forKey: "reverse")
        p.set(!same, forKey: "withoutSame")
        p.set(explorer, forKey: "explorer")
        p.set(close, forKey: "close")
        p.set(rename, forKey: "rename")
    }
}
