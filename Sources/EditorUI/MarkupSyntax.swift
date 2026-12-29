extension SourceScanner {
    mutating func markupTokens(for language: SyntaxLanguage) -> [SyntaxToken] {
        switch language {
        case .markdown: scanMarkdown()
        case .html, .xml: scanTags(html: language == .html)
        case .css: scanCSS()
        default: break
        }
        return Task.isCancelled ? [] : tokens
    }

    /// Recognize common source markers without constructing a rendered
    /// document, resolving entities, loading URLs or executing embedded code.
    private mutating func scanTags(html: Bool) {
        while !atEnd {
            if Task.isCancelled { return }
            let start = offset
            if current == "&" {
                offset += 1
                if current == "#" { offset += 1 }
                while isLetter || isDigit { offset += 1 }
                if current == ";" && offset > start + 1 {
                    offset += 1
                    emit(start, .variable)
                }
            } else if current != "<" {
                offset += 1
            } else if begins("<!--") {
                offset += 4
                advanceThrough("-->")
                emit(start, .comment)
            } else if begins("<![CDATA[") {
                offset += 9
                advanceThrough("]]>")
                emit(start, .string)
            } else if next == "!" || next == "?" {
                let processing = next == "?"
                offset += 2
                while !atEnd {
                    if current == "\"" || current == "'" { quoted(escape: false, multiline: true) }
                    else if processing && current == "?" && next == ">" { offset += 2; break }
                    else if !processing && current == ">" { offset += 1; break }
                    else { offset += 1 }
                }
                emit(start, .keyword)
            } else {
                offset += 1
                let closing = current == "/"
                if closing { offset += 1 }
                let name = offset
                guard isLetter || current == "_" || current == ":" || current == "\u{FFFD}" else { continue }
                while nameCharacter || current == ":" || current == "." { offset += 1 }
                let raw = html && !closing && offset - name <= 6 ? word(from: name).lowercased() : ""
                emit(name, .keyword)
                var value = false
                while !atEnd && current != ">" && current != "<" {
                    let attribute = offset
                    if current == "\"" || current == "'" {
                        quoted(escape: false, multiline: true)
                        emit(attribute, .string)
                        value = false
                    } else if current == "=" {
                        offset += 1
                        value = true
                    } else if isSpace || atBreak { offset += 1 }
                    else if value {
                        while !atEnd && !isSpace && !atBreak && current != ">" && current != "<" { offset += 1 }
                        emit(attribute, .string)
                        value = false
                    } else if nameCharacter || current == ":" {
                        while nameCharacter || current == ":" || current == "." { offset += 1 }
                        emit(attribute, .key)
                    } else { offset += 1 }
                }
                guard current == ">" else { continue }
                let selfClosing = unit(offset - 1) == "/"
                offset += 1
                if !selfClosing && (raw == "script" || raw == "style") {
                    // Treat embedded code as opaque text, even if it contains
                    // quoted strings with apparent tags.
                    while !atEnd {
                        if current == "<" && next == "/" {
                            var check = offset + 2
                            for scalar in raw.unicodeScalars {
                                let value = unit(check).value
                                if value | 32 != scalar.value { break }
                                check += 1
                            }
                            if check == offset + 2 + raw.utf16.count,
                               [Unit(">"), " ", "\t", "\n", "\r", "/"].contains(unit(check)) { break }
                        }
                        offset += 1
                    }
                }
            }
        }
    }

    private var nameCharacter: Bool {
        isLetter || isDigit || current == "-" || current == "_" || current == "\u{FFFD}"
    }

    private mutating func scanCSS() {
        var depth = 0
        var inValue = false
        while !atEnd {
            if Task.isCancelled { return }
            let start = offset
            if current == "/" && next == "*" {
                offset += 2
                advanceThrough("*/")
                emit(start, .comment)
            } else if current == "\"" || current == "'" {
                quoted(escape: true)
                emit(start, .string)
            } else if current == "{" || current == "}" || current == ";" {
                if current == "{" { depth += 1 }
                if current == "}" { depth = max(0, depth - 1) }
                inValue = false
                offset += 1
            } else if current == ":" && depth > 0 {
                inValue = true
                offset += 1
            } else if current == "@" || current == "!" {
                offset += 1
                while nameCharacter { offset += 1 }
                emit(start, .keyword)
            } else if current == "#" {
                offset += 1
                while nameCharacter { offset += 1 }
                emit(start, inValue ? .number : .variable)
            } else if isDigit || ((current == "." || current == "-") && next >= "0" && next <= "9") {
                decimal()
                while isLetter || current == "%" { offset += 1 }
                emit(start, .number)
            } else if nameCharacter || current == "." {
                let custom = current == "-" && next == "-"
                let selector = current == "."
                if selector { offset += 1 }
                while nameCharacter { offset += 1 }
                let end = offset
                skipSpace()
                if custom || selector { emit(start, .variable, until: end) }
                else if depth > 0 && !inValue && current == ":" { emit(start, .key, until: end) }
                else if current == "(" { emit(start, .keyword, until: end) }
            } else { offset += 1 }
        }
    }
}
