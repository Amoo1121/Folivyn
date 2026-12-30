import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A porcelain tile for the Dock. The editor draws just the mark.
@main
private enum AppIcon {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try write(folder, document: nil)
        guard CommandLine.arguments.count == 3 else { return }
        if CommandLine.arguments[2] == "--examples" {
            try examples(at: folder.deletingLastPathComponent().appendingPathComponent("documents.png"))
            return
        }
        // The Info.plist is the single inventory of Finder artwork.
        struct BundleInfo: Decodable {
            struct FileType: Decodable { let CFBundleTypeIconFile: String }
            let CFBundleDocumentTypes: [FileType]
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        let info = try PropertyListDecoder().decode(BundleInfo.self, from: data)
        for file in Set(info.CFBundleDocumentTypes.map(\.CFBundleTypeIconFile)).sorted() {
            guard file.hasPrefix("Folivyn-"), file.hasSuffix(".icns") else { throw CocoaError(.fileReadCorruptFile) }
            let label = String(file.dropFirst("Folivyn-".count).dropLast(".icns".count))
            guard !label.isEmpty, label.allSatisfy({ $0.isASCII && $0.isUppercase }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let output = folder.deletingLastPathComponent().appendingPathComponent("Folivyn-\(label).iconset")
            try write(output, document: DocumentIcon(label: label))
        }
    }

    private static func write(_ folder: URL, document: DocumentIcon?) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Finder normally renders small documents. Keep up to 128 pt @2x for
        // each type, and the full ten sizes for the single application icon.
        for points in (document == nil ? [16, 32, 128, 256, 512] : [16, 32, 128]) {
            for scale in [1, 2] {
                let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
                let url = folder.appendingPathComponent(name)
                try save(render(pixels: points * scale, document: document), at: url)
            }
        }
    }

    private static func save(_ image: CGImage, at url: URL) throws {
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// A transparent strip of the same 128 pt artwork for the two READMEs.
    private static func examples(at url: URL) throws {
        let labels: [String?] = [nil, "PY", "SWIFT", "JSON", "YAML", "CSV", "MD", "TXT"]
        let side = 128
        let canvas = CGContext(data: nil, width: labels.count * side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (index, label) in labels.enumerated() {
            let icon = render(pixels: side, document: label.map(DocumentIcon.init))
            canvas.draw(icon, in: CGRect(x: index * side, y: 0, width: side, height: side))
        }
        try save(canvas.makeImage()!, at: url)
    }

    private static func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
        let channel = { (value: Int) in CGFloat(value & 255) / 255 }
        return CGColor(srgbRed: channel(rgb >> 16), green: channel(rgb >> 8), blue: channel(rgb), alpha: alpha)
    }

    private static func render(pixels: Int, document: DocumentIcon?) -> CGImage {
        let canvas = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let scale = CGFloat(pixels) / 1024
        canvas.scaleBy(x: scale, y: scale)
        if let document {
            document.draw(in: canvas, pixels: pixels)
            return canvas.makeImage()!
        }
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
