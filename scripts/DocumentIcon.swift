import CoreGraphics
import CoreText
import Foundation

/// A folded page with the app mark and a type label. All measurements use a
/// 1024-unit grid. The build renders the glyphs locally and ships no fonts.
struct DocumentIcon {
    let label: String

    private var tint: Int {
        switch label {
        case "JSON", "JSONC", "JSONL": return 0x895819
        case "YAML", "TOML", "INI", "CONF": return 0x8C435E
        case "CSV", "TSV", "SQL": return 0x1D735D
        case "PY", "C", "CPP", "TS": return 0x276895
        case "SWIFT", "RS", "HTML": return 0xAB4E32
        case "JS", "JAVA": return 0x946011
        case "GO", "XML", "CSS": return 0x196C76
        case "SH", "PHP", "RB", "CODE": return 0x6F5293
        case "TXT", "LOG": return 0x515A68
        default: return 0x4C65AB
        }
    }

    func draw(in canvas: CGContext, pixels: Int) {
        let scale = CGFloat(pixels) / 1024
        func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
            let byte = { (value: Int) in CGFloat(value & 255) / 255 }
            return CGColor(srgbRed: byte(rgb >> 16), green: byte(rgb >> 8), blue: byte(rgb), alpha: alpha)
        }
        let accent = color(tint)
        let page = CGMutablePath()
        page.move(to: CGPoint(x: 216, y: 68))
        page.addLine(to: CGPoint(x: 808, y: 68))
        page.addArc(tangent1End: CGPoint(x: 856, y: 68), tangent2End: CGPoint(x: 856, y: 116), radius: 48)
        page.addLine(to: CGPoint(x: 856, y: 744))
        page.addLine(to: CGPoint(x: 644, y: 956))
        page.addLine(to: CGPoint(x: 216, y: 956))
        page.addArc(tangent1End: CGPoint(x: 168, y: 956), tangent2End: CGPoint(x: 168, y: 908), radius: 48)
        page.addLine(to: CGPoint(x: 168, y: 116))
        page.addArc(tangent1End: CGPoint(x: 168, y: 68), tangent2End: CGPoint(x: 216, y: 68), radius: 48)
        page.closeSubpath()
        canvas.saveGState()
        if pixels >= 32 {
            canvas.setShadow(offset: CGSize(width: 0, height: -6 * scale), blur: 12 * scale, color: color(0x172034, 0.17))
        }
        canvas.setFillColor(color(0xFDFDFC))
        canvas.addPath(page)
        canvas.fillPath()
        canvas.restoreGState()
        canvas.setLineWidth(max(4, 1 / scale))
        canvas.setStrokeColor(color(0x292D39, pixels <= 32 ? 0.42 : 0.24))
        canvas.addPath(page)
        canvas.strokePath()
        canvas.setFillColor(accent)
        canvas.move(to: CGPoint(x: 644, y: 956))
        canvas.addLine(to: CGPoint(x: 644, y: 792))
        canvas.addArc(tangent1End: CGPoint(x: 644, y: 744), tangent2End: CGPoint(x: 692, y: 744), radius: 48)
        canvas.addLine(to: CGPoint(x: 856, y: 744))
        canvas.closePath()
        canvas.fillPath()
        if pixels <= 32 {
            FolivynMark.draw(in: canvas, rect: CGRect(x: 296, y: 218, width: 450, height: 436),
                             ink: color(0x252934), accent: accent)
            return
        }
        FolivynMark.draw(in: canvas, rect: CGRect(x: 354, y: 406, width: 330, height: 320),
                         ink: color(0x252934), accent: accent)
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 148, nil)
        let word = NSAttributedString(string: label, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): accent,
            NSAttributedString.Key(kCTKernAttributeName as String): 3
        ])
        let line = CTLineCreateWithAttributedString(word)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let fit = min(1, 548 / bounds.width)
        canvas.translateBy(x: 512, y: 232)
        canvas.scaleBy(x: fit, y: fit)
        canvas.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, canvas)
    }
}
