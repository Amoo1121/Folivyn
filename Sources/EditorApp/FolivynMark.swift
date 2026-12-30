import CoreGraphics

/// The letter and the diagonal pencil are drawn on the same grid in the
/// toolbar, the welcome screen, the application icon and document artwork.
enum FolivynMark {
    static let size = CGSize(width: 520, height: 504)

    static func draw(in context: CGContext, rect: CGRect, ink: CGColor, accent: CGColor) {
        let pixels = abs(context.convertToDeviceSpace(rect).width)
        func edge(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let point = CGPoint(x: rect.minX + x * rect.width / size.width,
                                y: rect.minY + y * rect.height / size.height)
            let pixel = context.convertToDeviceSpace(point)
            return context.convertToUserSpace(CGPoint(x: pixel.x.rounded(), y: pixel.y.rounded()))
        }
        func bar(_ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat) -> CGRect {
            let start = edge(x, y)
            let end = edge(endX, endY)
            return CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
        }

        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(ink)
        let weight: CGFloat = pixels < 18 ? 102 : 88
        context.fill([bar(0, 20, weight, 504), bar(weight, 504 - weight, 402, 504),
                      bar(weight, 262 - weight / 2, pixels < 18 ? 268 : 298, 262 + weight / 2)])

        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / size.width, y: rect.height / size.height)
        context.translateBy(x: 204, y: 0)
        context.rotate(by: -.pi / 4)
        context.setFillColor(accent)
        // Merge the cap at small sizes to avoid a broken diagonal.
        let half: CGFloat = pixels < 18 ? 53 : 46
        let shaft: CGFloat = pixels < 22 ? 396 : 312
        context.move(to: .zero)
        context.addLine(to: CGPoint(x: -half, y: 86))
        context.addLine(to: CGPoint(x: -half, y: shaft))
        context.addLine(to: CGPoint(x: half, y: shaft))
        context.addLine(to: CGPoint(x: half, y: 86))
        context.closePath()
        context.fillPath()
        if pixels >= 22 {
            context.addPath(CGPath(roundedRect: CGRect(x: -half, y: 334, width: half * 2, height: 64),
                                   cornerWidth: 7, cornerHeight: 7, transform: nil))
            context.fillPath()
        }
    }
}
