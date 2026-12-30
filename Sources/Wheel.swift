import AppKit
import ApplicationServices
import ServiceManagement

func getAttr(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else { return nil }
    return value
}
func children(_ el: AXUIElement) -> [AXUIElement] { getAttr(el, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func title(_ el: AXUIElement) -> String { getAttr(el, kAXTitleAttribute) as? String ?? "" }
func zoomPair(_ pid: pid_t) -> [Int: AXUIElement] {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.12)
    guard let v = getAttr(app, kAXMenuBarAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return [:] }
    let bar = v as! AXUIElement
    for item in children(bar) where isView(title(item)) {
        var pair = [Int: AXUIElement]()
        for menu in children(item) {
            for action in children(menu) {
                let name = title(action)
                let key = titleDirection(name)
                if key != 0 { pair[key] = action }
                if ["缩放", "显示比例", "缩放比例", "zoom", "页面缩放"].contains(name.lowercased()) {
                    for sub in children(action) {
                        for action2 in children(sub) {
                            let k = titleDirection(title(action2))
                            if k != 0 { pair[k] = action2 }
                        }
                    }
                }
            }
        }
        if pair.count == 2 { return pair }
    }
    return [:]
}
func sendZoom(_ pid: pid_t, _ direction: Int) {
    let code: CGKeyCode = direction > 0 ? 24 : 27
    let src = CGEventSource(stateID: .privateState)
    for down in [true, false] {
        guard let key = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
        key.flags = .maskCommand
        key.postToPid(pid)
    }
}
final class WheelZoom: NSObject {
    let smooth = SmoothScroll()
    static var mosApps: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.caldis.Mos").filter {
            !$0.isTerminated
        }
    }
    var smoothing: Bool { smooth.available && running }
    var zooming: Bool { !paused && running }
    func checkMos() {
        let isRunning = !Self.mosApps.isEmpty
        if isRunning != smooth.mos { smooth.mos = isRunning }
    }
    var port: CFMachPort?
    var source: CFRunLoopSource?
    var pid: pid_t = -1
    var route = Strategy.original
    var pair = [Int: AXUIElement]()
    var filter = WheelFilter()
    var paused = UserDefaults.standard.bool(forKey: "wheelOff")
    var modifier = UserDefaults.standard.string(forKey: "modifier") ?? "auto"
    var reversed = UserDefaults.standard.bool(forKey: "reverse")
    let scanner = DispatchQueue(label: "local.macmini.shunshou.menus")
    var version = 0
    var suspended: () -> Bool = { false }
    var running: Bool {
        guard let p = port else { return false }
        return CGEvent.tapIsEnabled(tap: p)
    }
    func stop() {
        smooth.cancel()
        version += 1
        pair = [:]
        route = .original
        if let p = port { CFMachPortInvalidate(p) }
        port = nil
        source = nil
    }
    @objc func focusChanged() {
        smooth.cancel()
        version += 1
        let generation = version
        pair = [:]
        filter = WheelFilter()
        route = .original
        guard port != nil, let front = NSWorkspace.shared.frontmostApplication else { return }
        pid = front.processIdentifier
        let target = pid
        let plan = strategy(front.bundleIdentifier ?? "")
        if plan != .menu {
            route = plan
            return
        }
        scanner.asyncAfter(deadline: .now() + 0.18) {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target else { return }
            let actions = zoomPair(target)
            DispatchQueue.main.async {
                if generation == self.version && actions.count == 2 {
                    self.pair = actions
                    self.route = .menu
                }
            }
        }
    }
    func check() {
        checkMos()
        if (paused && !smooth.available) || !AXIsProcessTrusted() {
            smooth.cancel()
            if let p = port {
                CFMachPortInvalidate(p)
                port = nil
                source = nil
                route = .original
            }
        } else if port == nil {
            let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
            if let p = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                callback: { _, type, e, ptr in
                    let owner = Unmanaged<WheelZoom>.fromOpaque(ptr!).takeUnretainedValue()
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        if let p = owner.port { CGEvent.tapEnable(tap: p, enable: true) }
                    } else if type == .scrollWheel && owner.consume(e) {
                        return nil
                    }
                    return Unmanaged.passUnretained(e)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque())
            {
                port = p
                source = CFMachPortCreateRunLoopSource(nil, p, 0)
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
                CGEvent.tapEnable(tap: p, enable: true)
                focusChanged()
            }
        } else if pid != NSWorkspace.shared.frontmostApplication?.processIdentifier {
            focusChanged()
        }
        if let p = port, !running { CGEvent.tapEnable(tap: p, enable: true) }
    }
    func consume(_ event: CGEvent) -> Bool {
        if event.getIntegerValueField(.eventSourceUserData) == SmoothScroll.marker { return false }
        guard !suspended(), let front = NSWorkspace.shared.frontmostApplication else {
            smooth.cancel()
            return false
        }
        if smooth.available && SmoothScroll.accepts(event) {
            return smooth.consume(event, front: front)
        }
        smooth.cancel()
        guard !paused, route != .original,
            acceptsZoom(event.flags.rawValue, modifier: modifier),
            front.processIdentifier == pid
        else { return false }
        let smooth = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let y = event.getDoubleValueField(smooth ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventDeltaAxis1)
        let x = event.getDoubleValueField(smooth ? .scrollWheelEventPointDeltaAxis2 : .scrollWheelEventDeltaAxis2)
        guard abs(y) > abs(x) else { return false }
        if event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 { return true }
        let inverted = NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice ?? false
        let dir = filter.step(
            (inverted != reversed) ? -y : y, smooth: smooth, now: ProcessInfo.processInfo.systemUptime)
        guard dir != 0 else { return true }
        let target = pid
        let plan = route
        let action = pair[dir]
        DispatchQueue.main.async {
            guard !self.paused, NSWorkspace.shared.frontmostApplication?.processIdentifier == target else {
                return
            }
            if plan == .shortcut {
                sendZoom(target, dir)
            } else if let item = action {
                self.scanner.async {
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target else { return }
                    if AXUIElementPerformAction(item, kAXPressAction as CFString) != .success {
                        DispatchQueue.main.async { self.focusChanged() }
                    }
                }
            }
        }
        return true
    }
}
