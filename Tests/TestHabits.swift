import AppKit
import Foundation

@main struct Tests {
    static func main() throws {
        var c = Chord()
        for mod: CGEventFlags in [.maskCommand, .maskControl] {
            let combo = mod.union(.maskShift)
            precondition(!c.step(flags: mod, count: 0, modifier: "auto"))
            precondition(!c.step(flags: combo, count: 0, modifier: "auto"))
            precondition(!c.step(flags: .maskShift, count: 0, modifier: "auto"))
            precondition(c.step(flags: [], count: 0, modifier: "auto"))
            precondition(!c.step(flags: [], count: 0, modifier: "auto"))
            for other: CGEventFlags in [
                combo, combo.union(.maskAlternate), combo.union(.maskSecondaryFn),
                [.maskCommand, .maskControl, .maskShift],
            ] {
                _ = c.step(flags: combo, count: 0, modifier: "auto")
                let n: UInt64 = other == combo ? 1 : 0
                _ = c.step(flags: other, count: n, modifier: "auto")
                precondition(!c.step(flags: [], count: n, modifier: "auto"))
            }
            _ = c.step(flags: combo, count: 0, modifier: mod == .maskCommand ? "control" : "command")
            precondition(!c.step(flags: [], count: 0, modifier: "auto"))
        }
        let abc = SourceInfo(id: "com.apple.keylayout.ABC", name: "ABC", chinese: false, english: true)
        let one = SourceInfo(id: "one", name: "中文甲", chinese: true, english: false)
        let two = SourceInfo(id: "two", name: "中文乙", chinese: true, english: false)
        let items = [one, two, abc]
        precondition(
            InputCatalog.choices(items, current: abc.id, preferred: two.id, recent: one.id) == ["two", "one"])
        precondition(
            InputCatalog.choices(items, current: abc.id, preferred: "gone", recent: two.id) == ["two", "one"])
        precondition(InputCatalog.choices(items, current: "one", preferred: "", recent: "") == [abc.id])
        precondition(InputCatalog.choices(items, current: "third-language", preferred: "", recent: "").isEmpty)
        precondition(InputCatalog.choices([one, two], current: "one", preferred: "", recent: "").isEmpty)
        print("PASS modifier-only gesture, cancellation, input selection and fallback")
        let suite = "test.shunshou." + UUID().uuidString
        let user = UserDefaults(suiteName: suite)!
        defer { user.removePersistentDomain(forName: suite) }
        user.set("private-example", forKey: "preferredIME")
        user.set(true, forKey: "keepAwake")
        var profile = Profile(user)
        precondition(!profile.rename && !profile.close && !profile.explorer)
        profile.modifier = "command"
        profile.explorer = true
        profile.save(user)
        let data = try JSONEncoder().encode(profile)
        let copy = try Profile.parse(data)
        precondition(copy == Profile(user) && !String(decoding: data, as: UTF8.self).contains("private-example"))
        precondition((try? Profile.parse(Data(repeating: 0, count: 17000))) == nil)
        precondition(profile.format == 4 && profile.finderCut == true)
        precondition(profile.finderButtons == true && profile.reverseButtons == false)
        var v3 = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        v3["format"] = 3
        v3.removeValue(forKey: "finderButtons")
        v3.removeValue(forKey: "reverseButtons")
        user.set(true, forKey: "finderButtonsOff")
        user.set(true, forKey: "reverseButtons")
        try Profile.parse(JSONSerialization.data(withJSONObject: v3)).save(user)
        precondition(Profile(user).finderButtons == false && Profile(user).reverseButtons == true)
        profile.save(user)
        precondition(Profile(user).finderButtons == true && Profile(user).reverseButtons == false)
        var v2 = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        v2.removeValue(forKey: "finderCut")
        v2["format"] = 2
        user.set(true, forKey: "finderCutOff")
        try Profile.parse(JSONSerialization.data(withJSONObject: v2)).save(user)
        precondition(Profile(user).finderCut == false)
        profile.save(user)
        precondition(Profile(user).finderCut == true)
        var v1 = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        for key in ["step", "duration", "screenshot", "smooth", "finderCut"] { v1.removeValue(forKey: key) }
        v1["format"] = 1
        let old = try Profile.parse(JSONSerialization.data(withJSONObject: v1))
        old.save(user)
        precondition(Profile(user).smooth == true && Profile(user).screenshot == true)
        profile.duration = 1
        precondition((try? Profile.parse(JSONEncoder().encode(profile))) == nil)
        profile.duration = 175
        profile.modifier = "bad"
        precondition((try? Profile.parse(JSONEncoder().encode(profile))) == nil)
        print("PASS portable settings, local information exclusion and invalid input")
        let a = Field("dummy", "a", true)
        let b = Field("dummy", "b", 22)
        let z = Field("dummy", "z", true)
        var prefs: [String: Any] = ["a": false, "z": true]
        var fail = false
        let service = Presets(
            user, read: { prefs[$0.key] },
            write: { f, v in
                if fail && f.key == "b" { return false }
                prefs[f.key] = v
                return true
            })
        let fields = [a, b, z]
        try service.apply(fields)
        precondition(service.saved.count == 2 && prefs["b"] as? Int == 22)
        try service.apply(fields, undo: true)
        precondition(service.saved.isEmpty && prefs["a"] as? Bool == false && prefs["b"] == nil)
        fail = true
        do {
            try service.apply(fields)
            fatalError("expected rejection")
        } catch {}
        precondition(service.saved.isEmpty && prefs["a"] as? Bool == false)
        fail = false
        try service.apply(fields)
        prefs["b"] = 44
        do {
            try service.apply(fields, undo: true)
            fatalError("expected conflict")
        } catch {}
        precondition(prefs["a"] as? Bool == true && prefs["b"] as? Int == 44)
        precondition(HardwareKey.mappingState(nil) == "normal")
        precondition(HardwareKey.mappingState(HardwareKey.pairs) == "swapped")
        precondition(HardwareKey.mappingState(HardwareKey.pairs.dropLast().map { $0 }) == "custom")
        let keys = Preset.all.flatMap { $0.fields.map(\.id) }
        precondition(Set(keys).count == keys.count)
        precondition(
            !Preset.all.flatMap { $0.fields }.contains { ($0.value as? String)?.hasSuffix("//") == true })
        print("PASS preference backup, rollback, external edits and keyboard detection")
    }
}
