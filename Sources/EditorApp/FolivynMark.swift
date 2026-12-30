import CoreGraphics

/// The F and its baseline cursor share one grid in the app and icon generator.
/// Draw into a bottom-left origin rectangle, snapping edges at the output scale.
enum FolivynMark {
    static let size = CGSize(width: 432, height: 496)

    static func draw(in context: CGContext, rect: CGRect, ink: CGColor, accent: CGColor) {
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
        context.setFillColor(ink)
        context.fill([bar(0, 0, 104, 496), bar(104, 400, 432, 496), bar(104, 200, 336, 296)])
        context.setFillColor(accent)
        context.fill(bar(216, 0, 432, 80))
        context.restoreGState()
    }
}
