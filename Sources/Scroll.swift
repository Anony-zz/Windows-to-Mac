import AppKit

// A detent contributes a finite distance. Sampling the cumulative curve avoids
// any dependency on timer jitter and avoids losing fractional pixels.
struct ScrollCurve {
    struct Impulse {
        let dx: Double, dy: Double, start: Double, duration: Double
        var delivered: Double = 0
    }
    private var impulses = [Impulse]()
    private var residualX = 0.0, residualY = 0.0
    var pending: Bool { !impulses.isEmpty }
    mutating func reset() { self = ScrollCurve() }
    mutating func push(x: Int, y: Int, time: Double, step: Int, duration: Int) {
        guard x != 0 || y != 0 else { return }
        if let last = impulses.last,
            last.dx * Double(x) + last.dy * Double(y) <= 0 || time - last.start > last.duration
                || impulses.count >= 36
        {
            reset()
        }
        func pixels(_ n: Int) -> Double {
            let capped = max(-10, min(10, n))
            return (capped < 0 ? -1.0 : 1.0) * Double(step) * sqrt(Double(abs(capped)))
        }
        impulses.append(Impulse(dx: pixels(x), dy: pixels(y), start: time, duration: Double(duration) / 1000))
    }
    mutating func sample(_ time: Double) -> (x: Int32, y: Int32) {
        var x = residualX
        var y = residualY
        for index in impulses.indices {
            let item = impulses[index]
            let t = min(1, max(0, (time - item.start) / item.duration))
            let f = 1 - (1 - t) * (1 - t) * (1 - t)
            x += item.dx * (f - item.delivered)
            y += item.dy * (f - item.delivered)
            impulses[index].delivered = f
        }
        impulses.removeAll { $0.delivered >= 1 }
        let dx = x.rounded()
        let dy = y.rounded()
        residualX = x - dx
        residualY = y - dy
        return (Int32(dx), Int32(dy))
    }
}

final class SmoothScroll {
    static let marker: Int64 = 0x5353_4352_4f4c_4c
    var enabled = true { didSet { if !enabled { cancel() } } }
    var mos = false { didSet { if mos { cancel() } } }
    var step = 64
    var duration = 175
    var available: Bool { enabled && !mos }
    var suspended: () -> Bool = { false }
    private var curve = ScrollCurve()
    private var timer: Timer?
    private var point = CGPoint.zero
    private var pid: pid_t = -1
    private var flags = CGEventFlags()
    private var lastFrame = 0.0
    private let eventSource = CGEventSource(stateID: .privateState)
    private static let mod: CGEventFlags = [
        .maskShift, .maskControl, .maskCommand, .maskAlternate, .maskSecondaryFn,
    ]
    static func accepts(_ event: CGEvent) -> Bool {
        guard event.getIntegerValueField(.eventSourceUserData) != marker,
            event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0,
            event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
            event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0,
            event.flags.intersection(mod).isEmpty
        else { return false }
        return event.getIntegerValueField(.scrollWheelEventDeltaAxis1) != 0
            || event.getIntegerValueField(.scrollWheelEventDeltaAxis2) != 0
    }
    static func pixelEvent(_ x: Int32, _ y: Int32, source: CGEventSource?, location: CGPoint, flags: CGEventFlags)
        -> CGEvent?
    {
        guard
            let event = CGEvent(
                scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)
        else { return nil }
        event.location = location
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        return event
    }
    func cancel() {
        timer?.invalidate()
        timer = nil
        curve.reset()
    }
    func consume(_ e: CGEvent, front: NSRunningApplication) -> Bool {
        guard available, Self.accepts(e), !suspended(),
            ![
                "com.carriez.rustdesk", "com.microsoft.rdc.macos", "com.apple.screensharing",
                "com.apple.loginwindow",
                "com.apple.terminal", "com.googlecode.iterm2", "com.apple.dock",
            ].contains(front.bundleIdentifier?.lowercased() ?? ""),
            NSEvent.pressedMouseButtons == 0
        else {
            cancel()
            return false
        }
        let now = ProcessInfo.processInfo.systemUptime
        if pid != front.processIdentifier || abs(point.x - e.location.x) + abs(point.y - e.location.y) > 36 {
            cancel()
        }
        pid = front.processIdentifier
        point = e.location
        flags = e.flags
        let x = Int(e.getIntegerValueField(.scrollWheelEventDeltaAxis2))
        let y = Int(e.getIntegerValueField(.scrollWheelEventDeltaAxis1))
        curve.push(x: x, y: y, time: now, step: step, duration: duration)
        if timer == nil {
            lastFrame = now
            let hz = CGDisplayCopyDisplayMode(CGMainDisplayID())?.refreshRate ?? 0
            let interval = 1.0 / min(165, max(60, hz > 0 ? hz : 120))
            let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.frame() }
            t.tolerance = 0.0006
            timer = t
            RunLoop.main.add(t, forMode: .common)
        }
        return true
    }
    private func frame() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastFrame < 0.115, available, !suspended(), NSEvent.pressedMouseButtons == 0,
            CGEventSource.flagsState(.combinedSessionState).intersection(Self.mod).isEmpty,
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        else {
            cancel()
            return
        }
        lastFrame = now
        let p = CGEvent(source: nil)?.location ?? point
        guard abs(p.x - point.x) + abs(p.y - point.y) < 48 else {
            cancel()
            return
        }
        let delta = curve.sample(now)
        if delta.x != 0 || delta.y != 0 {
            Self.pixelEvent(delta.x, delta.y, source: eventSource, location: point, flags: flags)?.post(
                tap: .cgSessionEventTap)
        }
        if !curve.pending { cancel() }
    }
}
