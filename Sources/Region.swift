import AppKit
import Carbon
import ScreenCaptureKit

// Use actual bitmap dimensions. AppKit locations start at bottom left, CGImage at top left.
enum RegionPixels {
    static func crop(_ a: CGPoint, _ b: CGPoint, in size: CGSize, width: Int, height: Int) -> CGRect? {
        guard width > 0, height > 0, size.width > 0, size.height > 0,
            [a.x, a.y, b.x, b.y, size.width, size.height].allSatisfy({ $0.isFinite })
        else { return nil }
        let box = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            .intersection(CGRect(origin: .zero, size: size))
        guard !box.isEmpty else { return nil }
        let sx = CGFloat(width) / size.width
        let sy = CGFloat(height) / size.height
        return CGRect(
            x: box.minX * sx, y: (size.height - box.maxY) * sy, width: box.width * sx, height: box.height * sy
        )
        .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
    }
    // Sample the full display, never reject a region just because the selected item itself is gray.
    static func grayPlaceholder(_ image: CGImage) -> Bool {
        let n = 32
        var data = [UInt8](repeating: 0, count: n * n * 4)
        return data.withUnsafeMutableBytes { raw in
            guard
                let c = CGContext(
                    data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 4 * n,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                )
            else { return false }
            c.interpolationQuality = .none
            c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            let ref = Int(raw[0])
            guard (12...242).contains(ref) || raw[3] == 0 else { return false }
            for offset in stride(from: 0, to: raw.count, by: 4) {
                for ch in 0..<3 where abs(Int(raw[offset + ch]) - ref) > 3 { return false }
            }
            return true
        }
    }
    static func copy(_ image: CGImage, to board: NSPasteboard) -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        let item = NSPasteboardItem()
        guard item.setData(png, forType: .png) else { return false }
        if let tiff = rep.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        board.clearContents()
        return board.writeObjects([item])
    }
}

final class RegionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    init(frame: NSRect) {
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        animationBehavior = .none
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        isOpaque = false
        backgroundColor = .clear
        acceptsMouseMovedEvents = true
        setFrame(frame, display: false)
    }
}

final class RegionView: NSView {
    private var start: CGPoint?
    private var end: CGPoint?
    private var completed = false
    var selection: ((CGPoint, CGPoint) -> Void)?
    var abort: (() -> Void)?
    var image: CGImage? { didSet { needsDisplay = true } }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cancelOperation(_ sender: Any?) { abort?() }
    override func keyDown(with event: NSEvent) { if event.keyCode == UInt16(kVK_Escape) { abort?() } }
    override func rightMouseDown(with event: NSEvent) { abort?() }
    override func mouseDown(with event: NSEvent) {
        guard !completed else { return }
        start = convert(event.locationInWindow, from: nil)
        end = start
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard !completed, start != nil else { return }
        end = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard !completed, let a = start else { return }
        let b = convert(event.locationInWindow, from: nil)
        completed = true
        end = b
        if a.x == b.x || a.y == b.y {
            abort?()
            return
        }
        selection?(a, b)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if let image {
            c.draw(image, in: bounds)
        } else {
            c.clear(dirtyRect)
            NSColor(white: 1, alpha: 0.004).setFill()
            bounds.fill()
        }
        guard let a = start, let b = end else { return }
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        c.setStrokeColor(NSColor.white.cgColor)
        c.stroke(r, width: 3)
        c.setStrokeColor(NSColor(srgbRed: 0.03, green: 0.41, blue: 0.84, alpha: 1).cgColor)
        c.stroke(r, width: 1.5)
    }
}

// The first drag can finish even before the frame arrives. Only the unmodified
// frame is sampled. A rejected frame never causes another selection prompt.
final class RegionCapture: NSObject {
    typealias ResultHandler = (CGImage?) -> Void
    typealias Source = (CGWindowID, @escaping ResultHandler) -> Void
    var onIssue: (String) -> Void = { _ in }
    private var token = 0
    private var panel: RegionPanel?
    private var endpoints: (CGPoint, CGPoint)?
    private var board = NSPasteboard.general
    private var imageView: RegionView? { panel?.contentView as? RegionView }
    private var generation: Int?
    var active: Bool { panel != nil }
    private var lastStart: TimeInterval = -1
    func capture() {
        let now = ProcessInfo.processInfo.systemUptime
        guard !active, now - lastStart > 0.35, !IsSecureEventInputEnabled() else { return }
        guard CGPreflightScreenCaptureAccess() else {
            onIssue("请在系统设置中允许顺手录制屏幕，再使用独占截图。")
            return
        }
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) ?? NSScreen.main,
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else { return }
        lastStart = now
        start(frame: screen.frame, board: .general) { panelID, done in
            SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { content, _ in
                guard let content, let display = content.displays.first(where: { $0.displayID == id }) else {
                    done(nil)
                    return
                }
                let omit = content.windows.filter { $0.windowID == panelID }
                // If the window server has not yet listed our panel, exclude our
                // own process to ensure the selection border cannot enter the shot.
                let filter: SCContentFilter
                if !omit.isEmpty {
                    filter = SCContentFilter(display: display, excludingWindows: omit)
                } else {
                    let apps = content.applications.filter { $0.processID == getpid() }
                    guard !apps.isEmpty else {
                        done(nil)
                        return
                    }
                    filter = SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
                }
                let cfg = SCStreamConfiguration()
                cfg.showsCursor = false
                cfg.width = max(1, Int((filter.contentRect.width * CGFloat(filter.pointPixelScale)).rounded()))
                cfg.height = max(1, Int((filter.contentRect.height * CGFloat(filter.pointPixelScale)).rounded()))
                cfg.pixelFormat = kCVPixelFormatType_32BGRA
                SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) { image, _ in
                    done(image)
                }
            }
        }
    }
    func start(frame: NSRect, board: NSPasteboard, source: @escaping Source) {
        guard !active else { return }
        token += 1
        let current = token
        let window = RegionPanel(frame: frame)
        let view = RegionView(frame: NSRect(origin: .zero, size: frame.size))
        self.panel = window
        self.board = board
        generation = board.changeCount
        view.abort = { [weak self] in if self?.token == current { self?.cancel() } }
        view.selection = { [weak self] a, b in
            guard let self, self.token == current else { return }
            self.endpoints = (a, b)
            self.finishIfReady()
        }
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        window.invalidateCursorRects(for: view)
        NSCursor.crosshair.set()
        NotificationCenter.default.addObserver(
            self, selector: #selector(cancel), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        fetch(source, current, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if let self, self.token == current, self.imageView?.image == nil { self.fail() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            if self?.token == current { self?.cancel() }
        }
    }
    private func fetch(_ source: @escaping Source, _ current: Int, _ count: Int) {
        guard let panel, token == current else { return }
        source(CGWindowID(panel.windowNumber)) { [weak self] image in
            DispatchQueue.main.async {
                guard let self, self.token == current, let v = self.imageView, v.image == nil else { return }
                guard let image, !RegionPixels.grayPlaceholder(image) else {
                    if count >= 2 {
                        self.fail()
                        return
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
                        self?.fetch(source, current, count + 1)
                    }
                    return
                }
                v.image = image
                self.finishIfReady()
            }
        }
    }
    private func fail() {
        cancel()
        onIssue("没有取得可用画面，已取消截图。请检查屏幕录制权限和其他截屏工具。")
    }
    private func finishIfReady() {
        guard let (a, b) = endpoints, let view = imageView, let image = view.image else { return }
        guard let rect = RegionPixels.crop(a, b, in: view.bounds.size, width: image.width, height: image.height),
            let region = image.cropping(to: rect), board.changeCount == generation
        else {
            cancel()
            return
        }
        let dst = board
        cancel()
        if !RegionPixels.copy(region, to: dst) { onIssue("未能把截图写入剪贴板。") }
    }
    @objc func cancel() {
        guard let panel else { return }
        token += 1
        endpoints = nil
        generation = nil
        NotificationCenter.default.removeObserver(
            self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        panel.orderOut(nil)
        panel.contentView = nil
        self.panel = nil
        NSCursor.arrow.set()
    }
}
