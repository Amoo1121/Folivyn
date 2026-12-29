/// A cursor in NSTextStorage coordinates. Only ASCII punctuation has lexical
/// significance. Non-ASCII text stays opaque, without normalization or slicing
/// inside a surrogate pair. The highlighter applies its byte and line caps first.
struct SourceScanner {
    typealias Unit = Unicode.Scalar
    let units: [UInt16]
    let limit: Int
    var offset = 0
    var tokens: [SyntaxToken] = []
    var atEnd: Bool { offset >= units.count || tokens.count > limit }

    func unit(_ index: Int) -> Unit {
        guard units.indices.contains(index) else { return "\0" }
        let value = units[index]
        return value < 128 ? Unit(value)! : "\u{FFFD}"
    }

    var current: Unit { unit(offset) }
    var next: Unit { unit(offset + 1) }
    var atBreak: Bool { current == "\n" || current == "\r" }
    var isSpace: Bool { current == " " || current == "\t" }
    var isDigit: Bool { current >= "0" && current <= "9" }
    var isLetter: Bool {
        (current >= "a" && current <= "z") || (current >= "A" && current <= "Z")
    }

    func begins(_ literal: String) -> Bool {
        units[offset...].starts(with: literal.utf16)
    }

    mutating func advanceThrough(_ delimiter: String) {
        while !atEnd {
            if begins(delimiter) { offset += delimiter.utf16.count; return }
            offset += 1
        }
    }

    mutating func skipSpace() {
        while isSpace { offset += 1 }
    }

    mutating func skipToBreak() {
        while !atEnd && !atBreak { offset += 1 }
    }

    mutating func consumeBreak() {
        if current == "\r" { offset += 1 }
        if current == "\n" { offset += 1 }
    }

    mutating func quoted(escape: Bool, doubled: Bool = false, multiline: Bool = false, triple: Bool = false) {
        let mark = current
        offset += triple ? 3 : 1
        while !atEnd {
            if atBreak && !multiline { return }
            if current == "\\", escape, offset + 1 < units.count {
                offset += 1
                if atBreak && !multiline { return }
                offset += 1
            } else if current == mark {
                offset += 1
                if triple {
                    if current == mark && next == mark { offset += 2; return }
                } else if doubled && current == mark { offset += 1 }
                else { return }
            } else { offset += 1 }
        }
    }

    mutating func emit(_ start: Int, _ kind: SyntaxToken.Kind, until end: Int? = nil) {
        let end = end ?? offset
        guard start < end else { return }
        tokens.append(SyntaxToken(start: start, length: end - start, kind: kind))
    }

    func word(from start: Int) -> String {
        String(decoding: units[start..<offset], as: UTF16.self)
    }

    mutating func decimal() {
        if current == "+" || current == "-" { offset += 1 }
        while isDigit || current == "_" { offset += 1 }
        if current == "." {
            offset += 1
            while isDigit || current == "_" { offset += 1 }
        }
        if current == "e" || current == "E" {
            let exponent = offset
            offset += 1
            if current == "+" || current == "-" { offset += 1 }
            if !isDigit { offset = exponent; return }
            while isDigit || current == "_" { offset += 1 }
        }
    }
}
