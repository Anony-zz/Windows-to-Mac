import AppKit
import Carbon

@main struct ScrollTests {
    static func main() {
        for hz in [60, 90, 120, 144, 160, 240] {
            var c = ScrollCurve()
            c.push(x: 0, y: 1, time: 0, step: 64, duration: 175)
            var sum: Int32 = 0
            var frames = 0
            for i in 0...hz {
                let xy = c.sample(Double(i) / Double(hz))
                precondition(xy.x == 0 && xy.y >= 0)
                if xy.y > 0 { frames += 1 }
                sum += xy.y
            }
            precondition(sum == 64 && frames > 5 && !c.pending)
        }
        var c = ScrollCurve()
        c.push(x: 0, y: 1, time: 0, step: 64, duration: 175)
        _ = c.sample(0.008)
        c.push(x: 0, y: -1, time: 0.010, step: 64, duration: 175)
        precondition(c.sample(0.020).y < 0)
        c.push(x: 1, y: 0, time: 0.027, step: 80, duration: 200)
        precondition(c.sample(0.30) == (80, 0))
        for n in 0..<10 { c.push(x: 0, y: 1, time: Double(n) * 0.011, step: 64, duration: 175) }
        precondition(c.sample(0.4).y == 640)
        c.reset()
        precondition(!c.pending)
        let e = CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0)!
        e.flags = []
        precondition(SmoothScroll.accepts(e))
        for f: CGEventFlags in [.maskShift, .maskControl, .maskAlternate, .maskCommand] {
            e.flags = f
            precondition(!SmoothScroll.accepts(e))
        }
        e.flags = []
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        precondition(!SmoothScroll.accepts(e))
        let synthetic = SmoothScroll.pixelEvent(-2, 5, source: nil, location: .zero, flags: [])!
        precondition(!SmoothScroll.accepts(synthetic))
        precondition(synthetic.getIntegerValueField(.scrollWheelEventIsContinuous) == 1)
        precondition(synthetic.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 5)
        precondition(synthetic.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == -2)
        let processor = SmoothScroll()
        processor.mos = true
        precondition(!processor.available)
        processor.mos = false
        precondition(processor.available)
        processor.enabled = false
        precondition(!processor.available)
        print(
            "PASS smooth curve at 60–240 Hz, direction changes, horizontal and repeated detents, continuous input, modifiers, recursion and Mos exclusion"
        )
        let q: [String: Any] = ["enabled": true, "value": ["parameters": [113, 12, 524288]]]
        precondition(ScreenshotMode.resolve(["30": q], enabled: true) == .nativeFile)
        precondition(ScreenshotMode.resolve(["31": q], enabled: true) == .nativeClipboard)
        precondition(ScreenshotMode.resolve(["60": q], enabled: true) == .conflict)
        precondition(ScreenshotMode.resolve(["31": ["enabled": false]], enabled: true) == .custom)
        precondition(ScreenshotMode.resolve(["30": q, "31": q], enabled: true) == .conflict)
        precondition(ScreenshotMode.resolve(["30": ["enabled": false]], enabled: true) == .bridge)
        precondition(ScreenshotMode.clipboardFlags == [.maskCommand, .maskShift, .maskControl])
        precondition(ScreenshotMode.resolve([:], enabled: true) == .bridge)
        precondition(ScreenshotMode.resolve([:], enabled: false) == .off)
        for mode: ScreenshotMode in [.nativeClipboard, .nativeFile, .custom, .off, .bridge, .conflict] {
            precondition(ScreenshotMode.routing(standard: mode, exclusive: false, allowed: true) == mode)
            precondition(ScreenshotMode.routing(standard: mode, exclusive: true, allowed: false) == mode)
            precondition(
                ScreenshotMode.routing(standard: mode, exclusive: true, allowed: true)
                    == (mode == .conflict ? .conflict : .direct))
        }
        print("PASS native clipboard routing, opt-in isolation, permission fallback, conflicts and disabled keys")
    }
}
