import Foundation

extension SourceScanner {
    private static let sqlWords = Set("""
        add all alter and any as asc avg begin between by case cast check column commit constraint count
        create cross current_date current_timestamp database default delete desc distinct drop else end
        except exists explain false fetch first for foreign from full group having if in index inner insert
        intersect into is join key left like limit max min natural next not null offset on or order outer
        over partition primary references returning right rollback row rows schema select set sum table
        then transaction true union unique update using values view when where window with
        """.split(whereSeparator: { $0.isWhitespace }).map(String.init))

    mutating func configurationTokens(for language: SyntaxLanguage) -> [SyntaxToken] {
        if language == .sql { return sqlTokens() }
        let yaml = language == .yaml
        var inBlockAfter: Int?
        while !atEnd {
            if Task.isCancelled { return [] }
            let lineStart = offset
            skipSpace()
            let indentation = offset - lineStart
            if let block = inBlockAfter {
                if indentation > block || atBreak {
                    skipToBreak()
                    emit(lineStart, .string)
                    consumeBreak()
                    continue
                }
                inBlockAfter = nil
            }
            if yaml && current == "-" && (next == " " || next == "\t") {
                offset += 1
                skipSpace()
            }
            var blockBase = indentation
            var expectingKey = true
            var table = !yaml && current == "["
            while !atEnd && !atBreak {
                if Task.isCancelled { return [] }
                if isSpace { skipSpace(); continue }
                let start = offset
                if expectingKey {
                    expectingKey = false
                    if consumeKey(yaml: yaml) {
                        // A key after a list marker has its own indentation.
                        blockBase = start - lineStart
                        continue
                    }
                }
                if current == "#" && (!yaml || start == lineStart || unit(start - 1) == " " || unit(start - 1) == "\t") {
                    skipToBreak()
                    emit(start, .comment)
                } else if table {
                    let doubled = next == "["
                    offset += doubled ? 2 : 1
                    while !atEnd && !atBreak {
                        if current == "\"" || current == "'" { quoted(escape: current == "\"") }
                        else if current == "]" {
                            offset += 1
                            if doubled && current == "]" { offset += 1 }
                            break
                        } else { offset += 1 }
                    }
                    table = false
                    expectingKey = false
                    emit(start, .key)
                } else if current == "\"" || current == "'" {
                    let triple = !yaml && next == current && unit(offset + 2) == current
                    quoted(escape: current == "\"", doubled: yaml && current == "'",
                           multiline: triple, triple: triple)
                    emit(start, .string)
                } else if yaml && (current == "|" || current == ">") {
                    offset += 1
                    while isDigit || current == "+" || current == "-" { offset += 1 }
                    emit(start, .keyword)
                    inBlockAfter = blockBase
                } else if current == (yaml ? ":" : "=") {
                    expectingKey = false
                    offset += 1
                } else if current == "," || current == "{" || current == "[" {
                    offset += 1
                    expectingKey = true
                } else if current == "]" || current == "}" {
                    offset += 1
                    expectingKey = false
                } else if yaml && (current == "&" || current == "*" || current == "!") {
                    offset += 1
                    while !atEnd && !atBreak && !isSpace && current != "," && current != "]" && current != "}" {
                        offset += 1
                    }
                    emit(start, .variable)
                } else {
                    // Keep an unquoted YAML scalar together, including embedded
                    // hashes and URL colons. Only a mapping colon ends the key.
                    while !atEnd && !atBreak && !isSpace {
                        if current == "," || current == "{" || current == "}" || current == "[" || current == "]" { break }
                        if !yaml && (current == "=" || current == "#" || current == "\"" || current == "'") { break }
                        if yaml && current == ":" && (next == " " || next == "\t" || next == "\n" ||
                                                     next == "\r" || offset + 1 == units.count) { break }
                        offset += 1
                    }
                    if start == offset { offset += 1; continue }
                    if offset - start <= 128 {
                        let token = word(from: start)
                        let literal = yaml ? token.lowercased() : token
                        if literal == "true" || literal == "false" ||
                           (yaml && (literal == "null" || literal == "~" || token == "---" || token == "...")) {
                            emit(start, .keyword)
                        } else if Double(token.replacingOccurrences(of: "_", with: "")) != nil {
                            emit(start, .number)
                        }
                    }
                }
            }
            consumeBreak()
        }
        return tokens
    }

    /// Probe once at each possible mapping entry. A failed probe falls
    /// back to value scanning until the next collection separator.
    private mutating func consumeKey(yaml: Bool) -> Bool {
        let start = offset
        var end = start
        while !atEnd && !atBreak {
            if current == (yaml ? ":" : "=") {
                if yaml && next != " " && next != "\t" && next != "\r" && next != "\n" &&
                    offset + 1 < units.count && unit(end - 1) != "\"" && unit(end - 1) != "'" {
                    offset += 1
                    end = offset
                    continue
                }
                guard end > start else { break }
                emit(start, .key, until: end)
                offset += 1
                return true
            }
            if isSpace { skipSpace(); continue }
            if current == "#" || current == "," || current == "{" || current == "}" ||
                current == "[" || current == "]" { break }
            if current == "\"" || current == "'" {
                if !yaml && current == next && unit(offset + 2) == current { break }
                quoted(escape: current == "\"", doubled: yaml && current == "'")
            } else { offset += 1 }
            end = offset
        }
        offset = start
        return false
    }

    private mutating func sqlTokens() -> [SyntaxToken] {
        while !atEnd {
            if Task.isCancelled { return [] }
            let start = offset
            if current == "-" && next == "-" {
                skipToBreak()
                emit(start, .comment)
            } else if current == "/" && next == "*" {
                offset += 2
                advanceThrough("*/")
                emit(start, .comment)
            } else if current == "'" || current == "\"" || current == "\u{60}" {
                let kind: SyntaxToken.Kind = current == "'" ? .string : .key
                quoted(escape: false, doubled: true, multiline: true)
                emit(start, kind)
            } else if isLetter || current == "_" || current == "\u{FFFD}" {
                while isLetter || current == "_" || isDigit || current == "$" || current == "\u{FFFD}" { offset += 1 }
                if offset - start <= 18 && Self.sqlWords.contains(word(from: start).lowercased()) {
                    emit(start, .keyword)
                }
            } else if isDigit {
                decimal()
                emit(start, .number)
            } else { offset += 1 }
        }
        return tokens
    }
}
