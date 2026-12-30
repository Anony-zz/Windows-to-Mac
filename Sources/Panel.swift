import AppKit
import ScreenCaptureKit

struct Layout {
    let columns: Int
    let capacity: Int
    let size: NSSize
    let tile: NSSize
    let previews: Bool
    private let gap: CGFloat = 8
    private let inset: CGFloat = 16
    private let top: CGFloat = 56
    let rowCount: Int

    init(total: Int, previews: Bool, screen: NSRect) {
        self.previews = previews
        let n = max(total, 1)
        let maxWidth = max(250, screen.width * 0.90)
        let maxHeight = max(210, screen.height * 0.88)
        let maxColumns =
            previews ? min(5, max(1, Int((maxWidth - 24) / 246))) : min(3, max(1, Int((maxWidth - 24) / 360)))
        let maxRows = max(1, min(previews ? 3 : 9, Int((maxHeight - 92) / (previews ? 182 : 72))))
        let target =
            previews ? max(Int(ceil(sqrt(Double(n) * 1.5))), min(n, 3)) : Int(ceil(Double(n) / Double(maxRows)))
        columns = min(n, maxColumns, max(1, target))
        rowCount = min(maxRows, Int(ceil(Double(n) / Double(columns))))
        capacity = columns * rowCount
        let w = floor(
            min(
                previews ? (n <= 3 ? 356 : 290) : (columns == 1 ? 500 : 400),
                (maxWidth - 24) / CGFloat(columns) - 8))
        let h = floor(min(previews ? w * 0.56 + 65 : 66, (maxHeight - 92) / CGFloat(rowCount) - 8))
        tile = NSSize(width: w, height: h)
        size = NSSize(width: CGFloat(columns) * (w + 8) + 24, height: CGFloat(rowCount) * (h + 8) + 92)
    }

    func rect(slot: Int) -> NSRect {
        NSRect(
            x: inset + CGFloat(slot % columns) * (tile.width + gap),
            y: top + CGFloat(slot / columns) * (tile.height + gap),
            width: tile.width, height: tile.height)
    }
}

final class SwitchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    init() {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        animationBehavior = .none
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovable = false
        isExcludedFromWindowsMenu = true
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityLabel("切换窗口")
    }
}

final class SwitchView: NSView {
    override var isFlipped: Bool { true }
    var rows: [Entry] = []
    var chosen = 0
    var layoutInfo = Layout(total: 1, previews: false, screen: NSRect(x: 0, y: 0, width: 1440, height: 900))
    var images: [String: NSImage] = [:]
    var icons: [pid_t: NSImage] = [:]
    var searchMode = false
    let search = NSSearchField()
    var pick: ((Int) -> Void)?
    var beginSearch: (() -> Void)?
    var scroll: ((Int) -> Void)?
    private var lastScroll = 0.0
    private var searchRect = NSRect.zero
    private let accent = NSColor(srgbRed: 0.33, green: 0.80, blue: 0.98, alpha: 1)
    private let dim = NSColor(srgbRed: 0.72, green: 0.76, blue: 0.82, alpha: 1)
    private let background = NSColor(srgbRed: 0.085, green: 0.103, blue: 0.14, alpha: 0.986)

    override init(frame: NSRect) {
        super.init(frame: frame)
        search.placeholderString = "输入应用名或窗口标题"
        search.font = NSFont.systemFont(ofSize: 15)
        search.focusRingType = .none
        search.isHidden = true
        addSubview(search)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var range: Range<Int> {
        let page = chosen / layoutInfo.capacity
        let start = page * layoutInfo.capacity
        return start..<max(start, min(start + layoutInfo.capacity, rows.count))
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !searchMode && searchRect.contains(p) {
            beginSearch?()
            return
        }
        for i in range where layoutInfo.rect(slot: i - range.lowerBound).contains(p) {
            pick?(i)
            return
        }
    }
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty, event.timestamp - lastScroll > 0.10, abs(event.scrollingDeltaY) > 0.3
        else { return }
        lastScroll = event.timestamp
        scroll?(event.scrollingDeltaY < 0 ? 1 : -1)
    }
    private func text(
        _ string: String, _ rect: NSRect, size: CGFloat, weight: NSFont.Weight = .regular,
        color: NSColor = .white, align: NSTextAlignment = .left, truncate: NSLineBreakMode = .byTruncatingTail
    ) {
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = truncate
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let line = ceil(font.ascender - font.descender + font.leading)
        let adjusted = NSRect(x: rect.minX, y: rect.midY - line / 2, width: rect.width, height: line + 2)
        (string as NSString).draw(
            in: adjusted, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }
    private func icon(_ image: NSImage, in box: NSRect) {
        image.draw(
            in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high])
    }
    private func drawTile(index: Int, rect r: NSRect) {
        let item = rows[index]
        let selected = index == chosen
        let path = NSBezierPath(roundedRect: r, xRadius: 13, yRadius: 13)
        (selected
            ? NSColor(srgbRed: 0.105, green: 0.249, blue: 0.346, alpha: 1)
            : NSColor.white.withAlphaComponent(0.058)).setFill()
        path.fill()
        if selected {
            accent.setStroke()
            path.lineWidth = 2.5
            path.stroke()
        }
        let preview = layoutInfo.previews
        let appIcon = icons[item.pid]
        if preview {
            let well = NSRect(x: r.minX + 9, y: r.minY + 9, width: r.width - 18, height: r.height - 68)
            let mask = NSBezierPath(roundedRect: well, xRadius: 7, yRadius: 7)
            NSColor.black.withAlphaComponent(0.20).setFill()
            mask.fill()
            NSGraphicsContext.saveGraphicsState()
            mask.addClip()
            if let img = images[item.id], img.size.width > 0, img.size.height > 0 {
                let s = min(well.width / img.size.width, well.height / img.size.height)
                let extent = NSSize(width: s * img.size.width, height: s * img.size.height)
                icon(
                    img,
                    in: NSRect(
                        x: well.midX - extent.width / 2, y: well.midY - extent.height / 2, width: extent.width,
                        height: extent.height))
            } else if let appIcon {
                let d = min(64, well.height * 0.72)
                icon(appIcon, in: NSRect(x: well.midX - d / 2, y: well.midY - d / 2, width: d, height: d))
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        let cy = preview ? r.maxY - 30 : r.midY
        let d: CGFloat = preview ? 34 : 42
        if let appIcon { icon(appIcon, in: NSRect(x: r.minX + 11, y: cy - d / 2, width: d, height: d)) }
        let x = r.minX + d + 20
        let width = r.maxX - x - 12
        text(
            item.title, NSRect(x: x, y: cy - 21, width: width, height: 23), size: preview ? 14 : 15,
            weight: .semibold, truncate: .byTruncatingMiddle)
        text(
            item.detail, NSRect(x: x, y: cy + 1, width: width, height: 19), size: 12.5,
            color: selected ? accent : dim)
    }
    override func draw(_ dirtyRect: NSRect) {
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 22, yRadius: 22)
        background.setFill()
        outer.fill()
        NSColor.white.withAlphaComponent(0.18).setStroke()
        outer.lineWidth = 1
        outer.stroke()
        if !searchMode {
            text("切换窗口", NSRect(x: 21, y: 10, width: 90, height: 37), size: 17, weight: .semibold)
            searchRect = NSRect(x: bounds.maxX - 154, y: 10, width: 132, height: 36)
            text(
                bounds.width < 320 ? "搜索" : "空格键  搜索窗口", searchRect, size: 13, weight: .medium, color: dim,
                align: .right)
        }
        if rows.isEmpty {
            text(
                "没有匹配的窗口", NSRect(x: 18, y: 56, width: bounds.width - 36, height: layoutInfo.tile.height),
                size: 15, color: dim, align: .center)
        } else {
            let visible = range
            for i in visible { drawTile(index: i, rect: layoutInfo.rect(slot: i - visible.lowerBound)) }
        }
        let y = bounds.maxY - 43
        let hint =
            searchMode
            ? "↑ ↓ 选择     回车确认     Esc 取消"
            : (bounds.width < 425 ? "松开 Alt 切换    Esc 取消" : "松开 Alt 切换     Shift 反向     方向键选择     Esc 取消")
        text(hint, NSRect(x: 21, y: y, width: bounds.width - 110, height: 33), size: 12.5, color: dim)
        let count = rows.isEmpty ? "0" : "\(chosen+1) / \(rows.count)"
        text(
            count, NSRect(x: bounds.maxX - 93, y: y, width: 72, height: 33), size: 13, weight: .medium,
            color: accent, align: .right)
    }
}

final class Snapshots {
    private var generation = 0
    private var queue: [Entry] = []
    private var busy = 0
    private var windows = [CGWindowID: SCWindow]()
    private var requested: Set<String> = []
    private var loaded = false
    var onImage: ((String, NSImage) -> Void)?
    func reset() {
        generation += 1
        windows.removeAll()
        requested.removeAll()
        queue.removeAll()
        busy = 0
        loaded = false
    }
    func load(_ entries: [Entry]) {
        let token = generation
        for row in entries where row.number != 0 && requested.insert(row.id).inserted {
            queue.append(row)
        }
        if loaded {
            pump()
            return
        }
        loaded = true
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) {
            [weak self] content, _ in
            DispatchQueue.main.async {
                guard let self, self.generation == token, let content else { return }
                for window in content.windows { self.windows[window.windowID] = window }
                self.pump()
            }
        }
    }
    private func pump() {
        let token = generation
        while busy < 3 && !queue.isEmpty {
            let row = queue.removeFirst()
            guard let w = windows[row.number], w.owningApplication?.processID == row.pid,
                w.frame.width > 1, w.frame.height > 1
            else { continue }
            let filter = SCContentFilter(desktopIndependentWindow: w)
            let conf = SCStreamConfiguration()
            let scale = min(680 / w.frame.width, 390 / w.frame.height)
            conf.width = max(2, Int(w.frame.width * scale))
            conf.height = max(2, Int(w.frame.height * scale))
            conf.showsCursor = false
            conf.capturesAudio = false
            conf.ignoreShadowsSingleWindow = true
            busy += 1
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: conf) { [weak self] image, _ in
                DispatchQueue.main.async {
                    guard let self, self.generation == token else { return }
                    self.busy -= 1
                    if let image { self.onImage?(row.id, NSImage(cgImage: image, size: .zero)) }
                    self.pump()
                }
            }
        }
    }
}
