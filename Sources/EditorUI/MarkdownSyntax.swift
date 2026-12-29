extension SourceScanner {
    /// Color structural source markers. Fences own whole lines. Inline code
    /// and link destinations consume a single span so internal punctuation
    /// cannot introduce new headings or links.
    mutating func scanMarkdown() {
        let tick: Unit = "\u{60}"
        var fence: (mark: Unit, count: Int)?
        while !atEnd {
            if Task.isCancelled { return }
            let line = offset
            skipSpace()
            let start = offset
            let marker = current
            if let active = fence {
                if offset - line <= 3 && marker == active.mark {
                    while current == marker { offset += 1 }
                    let length = offset - start
                    skipSpace()
                    if length >= active.count && (atEnd || atBreak) { fence = nil }
                }
                skipToBreak()
                emit(line, .string)
                consumeBreak()
                continue
            }
            if offset - line > 3 {
                skipToBreak()
                emit(start, .string)
                consumeBreak()
                continue
            }
            if marker == tick || marker == "~" {
                while current == marker { offset += 1 }
                if offset - start >= 3 {
                    fence = (marker, offset - start)
                    skipToBreak()
                    emit(start, .string)
                    consumeBreak()
                    continue
                }
                offset = start
            }
            if marker == "#" {
                while current == "#" { offset += 1 }
                if offset - start <= 6 && (isSpace || atBreak || atEnd) {
                    skipToBreak()
                    emit(start, .keyword)
                }
            } else if marker == ">" {
                while current == ">" { offset += 1 }
                emit(start, .comment)
            } else if (marker == "-" || marker == "*" || marker == "+") && (next == " " || next == "\t") {
                offset += 1
                emit(start, .variable)
            } else if isDigit {
                while isDigit { offset += 1 }
                if offset - start <= 9 && (current == "." || current == ")") && (next == " " || next == "\t") {
                    offset += 1
                    emit(start, .variable)
                }
            }
            while !atEnd && !atBreak {
                if Task.isCancelled { return }
                let begin = offset
                if current == "\\" {
                    offset += 1
                    if !atEnd && !atBreak { offset += 1 }
                } else if current == tick {
                    while current == tick { offset += 1 }
                    let width = offset - begin
                    while !atEnd && !atBreak {
                        if current != tick { offset += 1; continue }
                        let run = offset
                        while current == tick { offset += 1 }
                        if offset - run == width { break }
                    }
                    emit(begin, .string)
                } else if current == "]" && next == "(" {
                    offset += 2
                    var depth = 1
                    while !atEnd && !atBreak && depth > 0 {
                        if current == "\\" {
                            offset += 1
                            if atEnd || atBreak { break }
                        } else if current == "(" { depth += 1 }
                        else if current == ")" { depth -= 1 }
                        offset += 1
                    }
                    if depth == 0 { emit(begin + 2, .key, until: offset - 1) }
                } else if current == "<" && begins("<!--") {
                    offset += 4
                    advanceThrough("-->")
                    emit(begin, .comment)
                } else { offset += 1 }
            }
            consumeBreak()
        }
    }
}
