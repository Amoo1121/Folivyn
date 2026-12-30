import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A porcelain tile for the Dock. The editor draws just the mark.
@main
private enum AppIcon {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
                let url = folder.appendingPathComponent(name)
                let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
                CGImageDestinationAddImage(destination, render(pixels: points * scale), nil)
                guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            }
        }
    }

    private static func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
        let channel = { (value: Int) in CGFloat(value & 255) / 255 }
        return CGColor(srgbRed: channel(rgb >> 16), green: channel(rgb >> 8), blue: channel(rgb), alpha: alpha)
    }

    private static func render(pixels: Int) -> CGImage {
        let canvas = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let scale = CGFloat(pixels) / 1024
        canvas.scaleBy(x: scale, y: scale)
        let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                          cornerWidth: 162, cornerHeight: 162, transform: nil)
        canvas.saveGState()
        if pixels >= 32 {
            canvas.setShadow(offset: CGSize(width: 0, height: -7 * scale), blur: 15 * scale,
                             color: color(0x14161E, 0.22))
        }
        canvas.setFillColor(color(0xFAF9F6))
        canvas.addPath(tile)
        canvas.fillPath()
        canvas.restoreGState()
        canvas.addPath(tile)
        canvas.setLineWidth(max(4, 1 / scale))
        canvas.setStrokeColor(color(0x292B35, 0.18))
        canvas.strokePath()
        FolivynMark.draw(in: canvas, rect: CGRect(origin: CGPoint(x: 266, y: 260), size: FolivynMark.size),
                         ink: color(0x232529), accent: color(0x4C65AB))
        return canvas.makeImage()!
    }
}
