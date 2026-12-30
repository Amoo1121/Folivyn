import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Folivyn's folded leaves. Coordinates are in a 1024-unit, top-left canvas.
// Build-time drawing only. No fonts, system symbols or imported artwork.
struct AppIcon {
    let canvas: CGContext
    let pixels: Int

    init(pixels: Int) {
        self.pixels = pixels
        canvas = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        canvas.translateBy(x: 0, y: CGFloat(pixels))
        let scale = CGFloat(pixels) / 1024
        canvas.scaleBy(x: scale, y: -scale)
    }

    private func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
        let normalize = { (v: Int) in CGFloat(v & 0xff) / 255 }
        return CGColor(srgbRed: normalize(rgb >> 16), green: normalize(rgb >> 8),
                       blue: normalize(rgb), alpha: alpha)
    }

    private func fill(_ path: CGPath, _ color: CGColor) {
        canvas.setFillColor(color)
        canvas.addPath(path)
        canvas.fillPath()
    }

    private func gradient(_ path: CGPath, from start: CGPoint, to end: CGPoint, _ colors: [CGColor]) {
        canvas.saveGState()
        canvas.addPath(path)
        canvas.clip()
        // Solid subpixel strips avoid adding high-entropy dithering to a
        // near-flat field. Keep antialiasing on the original Bézier clip.
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        canvas.translateBy(x: start.x, y: start.y)
        canvas.rotate(by: atan2(dy, dx))
        canvas.setShouldAntialias(false)
        let steps = max(1, Int(length * CGFloat(pixels) / 1024))
        let span = length / CGFloat(steps)
        for step in 0...steps {
            let value = CGFloat(step) * CGFloat(colors.count - 1) / CGFloat(steps)
            let index = min(Int(value), colors.count - 2)
            let a = colors[index].components!, b = colors[index + 1].components!
            let t = value - CGFloat(index)
            func mix(_ i: Int) -> CGFloat { a[i] * (1 - t) + b[i] * t }
            canvas.setFillColor(red: mix(0), green: mix(1), blue: mix(2), alpha: 1)
            let x = step == 0 ? -1500 : CGFloat(step) * span
            let end = step == steps ? 1500 : CGFloat(step + 1) * span
            canvas.fill(CGRect(x: x, y: -1500, width: end - x, height: 3000))
        }
        canvas.restoreGState()
    }

    private func shadow(_ path: CGPath, offset: CGFloat, blur: CGFloat, opacity: CGFloat) {
        guard pixels >= 64 else { return }
        canvas.saveGState()
        let scale = CGFloat(pixels) / 1024
        canvas.setShadow(offset: CGSize(width: 0, height: -offset * scale),
                         blur: blur * scale, color: color(0x001C2A, opacity))
        fill(path, color(0x023D4B))
        canvas.restoreGState()
    }

    private func tile() {
        let base = CGMutablePath()
        base.move(to: CGPoint(x: 388, y: 100))
        base.addLine(to: CGPoint(x: 636, y: 100))
        base.addCurve(to: CGPoint(x: 924, y: 388), control1: CGPoint(x: 867, y: 100), control2: CGPoint(x: 924, y: 157))
        base.addLine(to: CGPoint(x: 924, y: 636))
        base.addCurve(to: CGPoint(x: 636, y: 924), control1: CGPoint(x: 924, y: 867), control2: CGPoint(x: 867, y: 924))
        base.addLine(to: CGPoint(x: 388, y: 924))
        base.addCurve(to: CGPoint(x: 100, y: 636), control1: CGPoint(x: 157, y: 924), control2: CGPoint(x: 100, y: 867))
        base.addLine(to: CGPoint(x: 100, y: 388))
        base.addCurve(to: CGPoint(x: 388, y: 100), control1: CGPoint(x: 100, y: 157), control2: CGPoint(x: 157, y: 100))
        base.closeSubpath()
        shadow(base, offset: 11, blur: 19, opacity: 0.32)
        gradient(base, from: CGPoint(x: 512, y: 95), to: CGPoint(x: 512, y: 945),
                 [color(0x139792), color(0x086077), color(0x103753)])
        if pixels >= 64 {
            canvas.saveGState()
            canvas.addPath(base)
            canvas.clip()
            canvas.addPath(base)
            canvas.setLineWidth(9)
            canvas.setStrokeColor(color(0xCAFFEC, 0.19))
            canvas.strokePath()
            canvas.restoreGState()
        }
    }

    func render() -> CGImage {
        tile()
        // The spine folds under both page edges and tapers to a nib.
        let spine = CGMutablePath()
        spine.move(to: CGPoint(x: 327, y: 366))
        spine.addCurve(to: CGPoint(x: 456, y: 279), control1: CGPoint(x: 344, y: 297), control2: CGPoint(x: 370, y: 279))
        spine.addLine(to: CGPoint(x: 538, y: 279))
        spine.addLine(to: CGPoint(x: 391, y: 711))
        spine.addCurve(to: CGPoint(x: 239, y: 797), control1: CGPoint(x: 376, y: 756), control2: CGPoint(x: 308, y: 786))
        spine.addQuadCurve(to: CGPoint(x: 224, y: 780), control: CGPoint(x: 220, y: 801))
        spine.closeSubpath()
        shadow(spine, offset: 16, blur: 24, opacity: 0.33)
        gradient(spine, from: CGPoint(x: 410, y: 308), to: CGPoint(x: 410, y: 801),
                 [color(0x2397AC), color(0x38C6C0), color(0xACFFDA)])

        let lower = CGMutablePath()
        lower.move(to: CGPoint(x: 264, y: 620))
        lower.addCurve(to: CGPoint(x: 403, y: 492), control1: CGPoint(x: 285, y: 531), control2: CGPoint(x: 331, y: 492))
        lower.addLine(to: CGPoint(x: 574, y: 492))
        lower.addQuadCurve(to: CGPoint(x: 670, y: 471), control: CGPoint(x: 634, y: 492))
        lower.addQuadCurve(to: CGPoint(x: 691, y: 488), control: CGPoint(x: 699, y: 457))
        lower.addCurve(to: CGPoint(x: 526, y: 624), control1: CGPoint(x: 669, y: 575), control2: CGPoint(x: 610, y: 624))
        lower.addLine(to: CGPoint(x: 380, y: 624))
        lower.addCurve(to: CGPoint(x: 245, y: 696), control1: CGPoint(x: 316, y: 624), control2: CGPoint(x: 269, y: 643))
        lower.closeSubpath()
        shadow(lower, offset: 12, blur: 27, opacity: 0.22)
        gradient(lower, from: CGPoint(x: 275, y: 578), to: CGPoint(x: 607, y: 578),
                 [color(0x49CDC1), color(0x99FFDD), color(0xE8FFF7)])

        let upper = CGMutablePath()
        upper.move(to: CGPoint(x: 327, y: 366))
        upper.addCurve(to: CGPoint(x: 495, y: 236), control1: CGPoint(x: 350, y: 277), control2: CGPoint(x: 400, y: 236))
        upper.addLine(to: CGPoint(x: 696, y: 236))
        upper.addQuadCurve(to: CGPoint(x: 792, y: 213), control: CGPoint(x: 751, y: 236))
        upper.addQuadCurve(to: CGPoint(x: 811, y: 233), control: CGPoint(x: 819, y: 199))
        upper.addCurve(to: CGPoint(x: 632, y: 389), control1: CGPoint(x: 786, y: 337), control2: CGPoint(x: 736, y: 389))
        upper.addLine(to: CGPoint(x: 477, y: 389))
        upper.addCurve(to: CGPoint(x: 284, y: 539), control1: CGPoint(x: 373, y: 389), control2: CGPoint(x: 306, y: 449))
        upper.closeSubpath()
        shadow(upper, offset: 14, blur: 32, opacity: 0.26)
        gradient(upper, from: CGPoint(x: 415, y: 456), to: CGPoint(x: 415, y: 236),
                 [color(0xB1F1F6), color(0xF7FFFF), color(0xFFFFFF)])
        return canvas.makeImage()!
    }
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let filename = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        let url = folder.appendingPathComponent(filename)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, AppIcon(pixels: points * scale).render(), nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
