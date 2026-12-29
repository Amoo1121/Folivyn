import Foundation

enum FileDisplay {
    /// Only expand ambiguous names. Never resolve files to build labels.
    /// A number distinguishes untitled documents and visibly identical rows.
    static func titles(_ files: [(name: String, url: URL?)]) -> [String] {
        var result = files.map { singleLine($0.name) }
        let groups = Dictionary(grouping: files.indices, by: { result[$0] })
        for group in groups.values where group.count > 1 {
            let parents = group.map { files[$0].url?.deletingLastPathComponent().pathComponents ?? [] }
            for (position, index) in group.enumerated() {
                let path = parents[position]
                guard !path.isEmpty else { continue }
                var count = 1
                while count < path.count && parents.indices.contains(where: {
                    $0 != position && parents[$0].suffix(count).elementsEqual(path.suffix(count))
                }) { count += 1 }
                result[index] += " — " + singleLine(NSString.path(withComponents: Array(path.suffix(count))))
            }
        }
        let duplicates = Dictionary(grouping: files.indices, by: { result[$0] })
        var occupied = Set(result)
        for group in duplicates.values where group.count > 1 {
            var number = 1
            for index in group {
                while !occupied.insert(result[index] + " (\(number))").inserted { number += 1 }
                result[index] += " (\(number))"
                number += 1
            }
        }
        return result
    }

    static func sanitized(_ value: String) -> String {
        String(value.unicodeScalars.map { scalar -> Character in
            if scalar.properties.isBidiControl || scalar.properties.generalCategory == .control ||
                CharacterSet.newlines.contains(scalar) { return " " }
            return Character(scalar)
        })
    }

    static func singleLine(_ value: String) -> String {
        let clean = sanitized(value)
        if clean.count <= 160 { return clean }
        return String(clean.prefix(72)) + "…" + String(clean.suffix(87))
    }
}
