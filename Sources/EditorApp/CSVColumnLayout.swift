import AppKit
import EditorCore

/// Sample a constant amount of data on the first presentation. Manual widths
/// then take priority over automatic growth, including across a reparsed edit.
@MainActor
struct CSVColumnLayout {
    private(set) var natural: [CGFloat] = []
    private var manual: [Int: CGFloat] = [:]
    static let cellFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    static let gutter: CGFloat = 52

    mutating func measure(_ document: CSVDocument) {
        let count = document.maximumColumnCount
        guard count > 0 else { natural = []; return }
        let samples = min(32, 768 / count)
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.cellFont]
        natural = Array(repeating: 92, count: count)
        for record in document.records.prefix(samples) {
            for (index, field) in record.fields.enumerated() where natural[index] < 280 {
                let value = field.displayPrefix(scalars: 48) as NSString
                let width = ceil(value.size(withAttributes: attributes).width) + 28
                natural[index] = min(280, max(width, natural[index]))
            }
        }
        manual = manual.filter { $0.key < count }
    }

    mutating func setWidth(_ width: CGFloat, at index: Int) {
        guard natural.indices.contains(index) else { return }
        manual[index] = width
    }

    func widths(in available: CGFloat) -> [CGFloat] {
        var widths = natural.enumerated().map { manual[$0.offset] ?? $0.element }
        let automatic = widths.indices.filter { manual[$0] == nil }
        var spare = floor(available - Self.gutter - widths.reduce(0, +))
        for (position, index) in automatic.enumerated() where spare >= 1 {
            let extra = floor(spare / CGFloat(automatic.count - position))
            widths[index] += extra
            spare -= extra
        }
        return widths
    }
}
