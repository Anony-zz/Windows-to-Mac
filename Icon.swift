import AppKit
import Foundation

// One ink silhouette, with the open space of the pinch left in paper.
let directory = CommandLine.arguments[1]
func paint(_ width: Int, _ name: String, menu: Bool = false) throws {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: width, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = g
    let c = g.cgContext
    let factor = CGFloat(width) / (menu ? 724 : 1024)
    c.translateBy(x: 0, y: CGFloat(width))
    c.scaleBy(x: factor, y: -factor)
    if menu { c.translateBy(x: -126, y: -150) }
    func ink(_ n: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(
            srgbRed: CGFloat(n >> 16 & 255) / 255, green: CGFloat(n >> 8 & 255) / 255,
            blue: CGFloat(n & 255) / 255, alpha: alpha)
    }
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    let paper = ink(0xF8F4EA)
    let sumi = ink(menu ? 0x000000 : 0x1D2523)
    let red = menu ? sumi : ink(0xDC4226)
    let tile = CGMutablePath()
    tile.move(to: pt(512, 100))
    for quadrant in 0..<4 {
        func turn(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            switch quadrant {
            case 1: return pt(1024 - y, x)
            case 2: return pt(1024 - x, 1024 - y)
            case 3: return pt(y, 1024 - x)
            default: return pt(x, y)
            }
        }
        tile.addLine(to: turn(637, 100))
        tile.addCurve(to: turn(822, 120), control1: turn(756, 100), control2: turn(792, 105))
        tile.addCurve(to: turn(904, 202), control1: turn(858, 137), control2: turn(887, 166))
        tile.addCurve(to: turn(924, 387), control1: turn(919, 232), control2: turn(924, 268))
        tile.addLine(to: turn(924, 512))
    }
    tile.closeSubpath()
    if !menu {
        c.addPath(tile)
        c.setFillColor(paper)
        c.fillPath()
        c.addPath(tile)
        c.setLineWidth(3)
        c.setStrokeColor(ink(0x140F07, 0.15))
        c.strokePath()
    }
    let p = CGMutablePath()
    func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: pt(x, y)) }
    func curve(_ a: CGFloat, _ b: CGFloat, _ d: CGFloat, _ e: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        p.addCurve(to: pt(x, y), control1: pt(a, b), control2: pt(d, e))
    }
    move(247, 748)
    curve(340, 632, 290, 576, 248, 495)
    curve(226, 451, 231, 419, 252, 411)
    curve(272, 403, 293, 425, 306, 449)
    curve(346, 521, 394, 524, 436, 482)
    curve(462, 455, 466, 408, 438, 375)
    curve(407, 337, 382, 345, 358, 347)
    curve(327, 350, 302, 336, 300, 316)
    curve(299, 298, 311, 289, 348, 282)
    curve(425, 265, 465, 297, 502, 349)
    curve(520, 373, 562, 266, 621, 222)
    curve(656, 196, 691, 218, 671, 250)
    curve(650, 284, 579, 377, 590, 389)
    curve(602, 402, 687, 285, 736, 276)
    curve(767, 270, 782, 298, 763, 321)
    curve(740, 349, 648, 442, 658, 454)
    curve(669, 466, 728, 414, 775, 406)
    curve(813, 400, 822, 428, 801, 449)
    curve(751, 499, 725, 545, 690, 599)
    curve(627, 691, 487, 700, 448, 810)
    curve(354, 832, 294, 763, 247, 748)
    p.closeSubpath()
    if width >= 48 && !menu {
        move(310, 530)
        curve(396, 581, 412, 634, 349, 726)
        curve(391, 604, 332, 610, 310, 530)
        p.closeSubpath()
    }
    c.setFillColor(sumi)
    c.addPath(p)
    c.fillPath(using: .evenOdd)
    c.setFillColor(red)
    let dot =
        width <= 32 || menu
        ? CGRect(x: 170, y: 288, width: 104, height: 104) : CGRect(x: 199, y: 301, width: 84, height: 84)
    c.fillEllipse(in: dot)
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: (menu ? CommandLine.arguments[2] : directory) + "/" + name + ".png"))
}
for size in [16, 32, 128, 256, 512] {
    try paint(size, "icon_\(size)x\(size)")
    try paint(size * 2, "icon_\(size)x\(size)@2x")
}

if CommandLine.arguments.count > 2 {
    try paint(18, "GestureTemplate", menu: true)
    try paint(36, "GestureTemplate@2x", menu: true)
}
