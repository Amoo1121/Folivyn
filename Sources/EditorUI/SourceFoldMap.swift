import Foundation

/// Immutable paragraph boundaries in NSTextStorage coordinates. A fold always
/// leaves the entire header visible. There are no replacements in the source.
struct SourceFoldMap: Sendable {
    struct Line: Sendable {
        let start: Int
        let end: Int        // excludes the line terminator
        let indent: Int
        var parent: Int?
        var lastChild: Int?
        var level = 0
    }

    let lines: [Line]
    let headers: [Int]
    let length: Int
    static let maximumLength = 1_048_576
    private static let maximumLines = 50_000
    private static let maximumDepth = 128

    static func supports(_ language: SyntaxLanguage) -> Bool {
        language == .json || language == .jsonWithComments || language == .yaml
    }

    func line(atOffset offset: Int) -> Int? {
        guard (0...length).contains(offset) else { return nil }
        var low = 0, high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if lines[mid].start <= offset { low = mid + 1 } else { high = mid }
        }
        return low - 1
    }

    func body(of header: Int) -> Range<Int>? {
        guard lines.indices.contains(header), let last = lines[header].lastChild else { return nil }
        return lines[header + 1].start..<(last + 1 < lines.count ? lines[last + 1].start : length)
    }

    /// Scan an immutable snapshot. Unsupported paragraph boundaries, mismatched
    /// delimiters and unusually deep structures fall back to ordinary text.
    static func scan(_ text: String, language: SyntaxLanguage) -> Self? {
        guard supports(language), !Task.isCancelled, text.utf16.count <= maximumLength else { return nil }
        let units = Array(text.utf16)
        var lines = [Line]()
        var cursor = 0
        repeat {
            guard lines.count < maximumLines, !Task.isCancelled else { return nil }
            let start = cursor
            while cursor < units.count && (units[cursor] == 32 || (units[cursor] == 9 && language != .yaml)) {
                cursor += 1
            }
            let indent = cursor - start
            while cursor < units.count && units[cursor] != 10 && units[cursor] != 13 {
                // TextKit may lay these out inside a single paragraph.
                switch units[cursor] {
                case 0x85, 0x2028, 0x2029: return nil
                default: cursor += 1
                }
            }
            lines.append(Line(start: start, end: cursor, indent: indent))
            if cursor == units.count { break }
            if units[cursor] == 13 { cursor += 1 }
            if cursor < units.count && units[cursor] == 10 { cursor += 1 }
        } while true

        if language == .yaml {
            guard scanYAML(units, lines: &lines) else { return nil }
        } else {
            guard scanJSON(units, lines: &lines, comments: language == .jsonWithComments) else { return nil }
        }

        var headers = [Int]()
        var parents = [Int]()
        for i in lines.indices {
            while let last = parents.last, let end = lines[last].lastChild, end < i { parents.removeLast() }
            lines[i].parent = parents.last
            lines[i].level = parents.count + (language == .yaml ? 1 : 0)
            if lines[i].lastChild != nil {
                headers.append(i)
                parents.append(i)
            }
        }
        guard !headers.isEmpty else { return nil }
        return Self(lines: lines, headers: headers, length: units.count)
    }

    private static func scanJSON(_ units: [UInt16], lines: inout [Line], comments: Bool) -> Bool {
        var stack: [(header: Int, close: UInt16)] = []
        var inComment = false
        for i in lines.indices {
            if Task.isCancelled { return false }
            let end = lines[i].end
            var p = lines[i].start + lines[i].indent
            var inString = false
            while p < end {
                let c = units[p]
                p += 1
                if inComment {
                    if c == 42 && p < end && units[p] == 47 { inComment = false; p += 1 }
                } else if inString {
                    if c == 92 { p += 1 }
                    if c == 34 { inString = false }
                } else if c == 34 {
                    inString = true
                } else if comments && c == 47 && p < end && units[p] == 47 {
                    break
                } else if comments && c == 47 && p < end && units[p] == 42 {
                    inComment = true
                    p += 1
                } else if c == 123 || c == 91 {
                    guard stack.count < maximumDepth else { return false }
                    stack.append((i, c == 123 ? 125 : 93))
                } else if c == 125 || c == 93 {
                    guard let pair = stack.popLast(), pair.close == c else { return false }
                    // Keep closing delimiters, trailing comments and adjacent
                    // properties visible. Multiple openings share one control.
                    if i > pair.header + 1 { lines[pair.header].lastChild = i - 1 }
                }
            }
            if inString { return false }
        }
        // A truncated preview can still contain complete, balanced subtrees.
        return true
    }

    private static func scanYAML(_ units: [UInt16], lines: inout [Line]) -> Bool {
        struct Header {
            let line: Int
            let acceptsSequence: Bool
        }
        var stack = [Header]()
        var lastContent = -1
        var scalarBase: Int?
        var syntax = YAMLLineScanner(units: units)
        for i in 0...lines.count {
            if Task.isCancelled { return false }
            let eof = i == lines.count
            let indent = eof ? -1 : lines[i].indent
            let start = eof ? units.count : lines[i].start + indent
            let end = eof ? units.count : lines[i].end
            if !eof && start == end { continue }
            if let base = scalarBase {
                if indent > base {
                    lastContent = i
                    continue
                }
                scalarBase = nil
            }
            if !eof && syntax.continuesValue {
                syntax.consumeValue(from: start, to: end)
                lastContent = i
                continue
            }
            let sequence = syntax.isMarker(45, at: start, end: end)
            let comment = !eof && units[start] == 35
            while let top = stack.last {
                let base = lines[top.line].indent
                if indent > base || (indent == base && top.acceptsSequence && (sequence || comment)) { break }
                if lastContent > top.line { lines[top.line].lastChild = lastContent }
                stack.removeLast()
            }
            if eof { break }
            if comment { continue }
            lastContent = i
            let entry = syntax.entry(from: start, to: end, sequence: sequence)
            // In "- run: |" the scalar ends at a sibling of "run" while
            // the enclosing list item continues until the next dash.
            scalarBase = entry.scalarStart.map { $0 - lines[i].start }
            if entry.canNest {
                guard stack.count < maximumDepth else { return false }
                stack.append(Header(line: i, acceptsSequence: !sequence && entry.mapping))
            }
        }
        return true
    }
}

/// Only structural punctuation matters. Quoted values, block scalars and
/// multi-line flow collections never contribute indentation-based headers.
private struct YAMLLineScanner {
    let units: [UInt16]
    var quote: UInt16?
    var flowDepth = 0
    var continuesValue: Bool { quote != nil || flowDepth > 0 }

    func isMarker(_ c: UInt16, at i: Int, end: Int) -> Bool {
        i < end && units[i] == c && (i + 1 == end || space(units[i + 1]))
    }

    private func space(_ c: UInt16) -> Bool { c == 32 || c == 9 }

    mutating func entry(from start: Int, to end: Int, sequence: Bool)
        -> (canNest: Bool, mapping: Bool, scalarStart: Int?) {
        var keyStart = sequence ? start + 1 : start
        while keyStart < end && space(units[keyStart]) { keyStart += 1 }
        let value = consumeValue(from: keyStart, to: end)
        let mapping = value.colon != nil
        var p = value.colon.map { $0 + 1 } ?? keyStart
        while p < value.end {
            if space(units[p]) { p += 1 }
            else if units[p] == 38 || units[p] == 33 {
                // An anchor or tag may precede a nested mapping or scalar.
                while p < value.end && !space(units[p]) { p += 1 }
            } else { break }
        }
        let scalar = p < value.end && (units[p] == 124 || units[p] == 62)
        let base = mapping ? keyStart : start
        return (sequence || scalar || (mapping && p == value.end), mapping, scalar ? base : nil)
    }

    @discardableResult
    mutating func consumeValue(from start: Int, to end: Int) -> (colon: Int?, end: Int) {
        var colon: Int?
        var p = start
        while p < end {
            let c = units[p]
            let separated = p == start || space(units[p - 1])
            if let quote {
                if c == 92 && quote == 34 { p += 1 }
                else if c == quote {
                    if c == 39 && p + 1 < end && units[p + 1] == 39 { p += 1 }
                    else { self.quote = nil }
                }
            } else if c == 35 && separated {
                return (colon, p)
            } else if (c == 34 || c == 39) && (separated || flowDepth > 0) {
                quote = c
            } else if (c == 91 || c == 123) && (separated || flowDepth > 0) {
                flowDepth += 1
            } else if (c == 93 || c == 125) && flowDepth > 0 {
                flowDepth -= 1
            } else if flowDepth == 0 && colon == nil && isMarker(58, at: p, end: end) {
                colon = p
            }
            p += 1
        }
        return (colon, end)
    }
}
