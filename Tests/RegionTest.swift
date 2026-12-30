import AppKit

@main struct RegionTest {
    static func main() {
        let view = CGSize(width: 400, height: 300)
        let a = CGPoint(x: 10, y: 240)
        let b = CGPoint(x: 85, y: 295)
        for (width, height) in [(400, 300), (800, 600), (1000, 750)] {
            let r = RegionPixels.crop(a, b, in: view, width: width, height: height)!
            precondition(r == RegionPixels.crop(b, a, in: view, width: width, height: height))
            precondition(
                r
                    == CGRect(
                        x: 10 * CGFloat(width) / 400, y: 5 * CGFloat(height) / 300,
                        width: 75 * CGFloat(width) / 400, height: 55 * CGFloat(height) / 300
                    ).integral)
        }
        precondition(RegionPixels.crop(.zero, .zero, in: view, width: 800, height: 600) == nil)
        precondition(
            RegionPixels.crop(CGPoint(x: -50, y: 20), CGPoint(x: 800, y: 310), in: view, width: 800, height: 600)
                == CGRect(x: 0, y: 0, width: 800, height: 560))
        precondition(
            RegionPixels.crop(CGPoint(x: CGFloat.nan, y: 20), b, in: view, width: 800, height: 600) == nil)
        let c = CGContext(
            data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(gray: 0.52, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        precondition(RegionPixels.grayPlaceholder(c.makeImage()!))
        c.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        c.fill(CGRect(x: 0, y: 470, width: 200, height: 130))
        c.setFillColor(red: 0, green: 0.33, blue: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 200, height: 130))
        let image = c.makeImage()!
        precondition(!RegionPixels.grayPlaceholder(image))
        let r = RegionPixels.crop(b, a, in: view, width: 800, height: 600)!
        let cut = image.cropping(to: r)!
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        precondition(RegionPixels.copy(cut, to: board))
        for t: NSPasteboard.PasteboardType in [.png, .tiff] {
            let bitmap = NSBitmapImageRep(data: board.data(forType: t)!)!
            precondition(bitmap.pixelsWide == 150 && bitmap.pixelsHigh == 110)
            let pixel = bitmap.colorAt(x: 12, y: 9)!.usingColorSpace(.sRGB)!
            precondition(pixel.redComponent > 0.98 && pixel.blueComponent < 0.02)
        }
        print(
            "PASS coordinates, inverse drag, out-of-bounds, gray frame detection, original colors and private clipboard PNG/TIFF"
        )
    }
}
