import Foundation

/// Rewrites a worksheet qualifier before `!` without interpreting what follows it, so the same
/// scanner works for cells, whole rows and columns, scoped names, and 3D references.
struct WorksheetNameReferences {
    let renamed: [String: String]

    func name(_ original: String) -> String? {
        renamed[original] ?? renamed.first { $0.key.caseInsensitiveCompare(original) == .orderedSame }?.value
    }

    func rewrite(_ formula: String) -> String {
        guard formula.contains("!") else { return formula }
        let chars = Array(formula)
        var result = "", index = 0, external = false
        result.reserveCapacity(formula.utf8.count)
        while index < chars.count {
            let start = index
            let ch = chars[index]
            if ch == "[" {
                index = bracketEnd(chars, from: index)
                external = true
                result += String(chars[start..<index])
                continue
            }
            defer { external = false }
            if ch == "\"" {
                index = quoted(chars, from: index, delimiter: ch).end
            } else if ch == "#" {
                index += 1
                while index < chars.count, chars[index].isLetter || "!/?0_".contains(chars[index]) { index += 1 }
            } else if let first = readName(chars, from: index) {
                index = first.end
                var names = first.text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
                if names.count == 1, (start == 0 || chars[start - 1] != "!"),
                    index < chars.count, chars[index] == ":", let last = readName(chars, from: index + 1)
                {
                    names.append(last.text)
                    index = last.end
                }
                if index < chars.count, chars[index] == "!", !external,
                    names.count <= 2, !names.contains(where: { $0.isEmpty || $0.contains("[") || $0.contains("]") })
                {
                    let replaced = names.map { name($0) ?? $0 }
                    if replaced != names {
                        let escaped = replaced.joined(separator: ":").replacingOccurrences(of: "'", with: "''")
                        result += "'\(escaped)'!"
                        index += 1
                        continue
                    }
                }
            } else {
                index += 1
            }
            result += String(chars[start..<index])
        }
        return result
    }

    private func readName(_ chars: [Character], from start: Int) -> (text: String, end: Int)? {
        guard start < chars.count else { return nil }
        if chars[start] == "'" { return quoted(chars, from: start, delimiter: "'") }
        var end = start
        while end < chars.count {
            let c = chars[end]
            guard c.isLetter || c.isNumber || "_.$\\".contains(c) else { break }
            end += 1
        }
        guard end > start else { return nil }
        return (String(chars[start..<end]), end)
    }

    private func quoted(_ chars: [Character], from start: Int, delimiter: Character) -> (text: String, end: Int) {
        var text = "", index = start + 1
        while index < chars.count {
            let ch = chars[index]
            index += 1
            if ch == delimiter {
                guard index < chars.count, chars[index] == delimiter else { break }
                index += 1
            }
            text.append(ch)
        }
        return (text, index)
    }

    private func bracketEnd(_ chars: [Character], from start: Int) -> Int {
        var depth = 1, index = start + 1
        while index < chars.count, depth > 0 {
            let ch = chars[index]
            index += 1
            if ch == "'", index < chars.count, "[]#'@".contains(chars[index]) { index += 1; continue }
            if ch == "[" { depth += 1 }
            if ch == "]" { depth -= 1 }
        }
        return index
    }
}

extension ChartSpec {
    mutating func renameWorksheetReferences(_ names: WorksheetNameReferences) {
        title?.renameWorksheetReferences(names)
        for axis in axes.indices {
            axes[axis].title?.renameWorksheetReferences(names)
        }
        for plot in plots.indices {
            for item in plots[plot].series.indices {
                plots[plot].series[item].renameWorksheetReferences(names)
            }
        }
    }
}

extension ChartSeries {
    fileprivate mutating func renameWorksheetReferences(_ names: WorksheetNameReferences) {
        name?.renameWorksheetReferences(names)
        categories?.renameWorksheetReferences(names)
        values?.renameWorksheetReferences(names)
        bubbleSizes?.renameWorksheetReferences(names)
    }
}

extension ChartText {
    fileprivate mutating func renameWorksheetReferences(_ names: WorksheetNameReferences) { reference = reference.map(names.rewrite) }
}

extension ChartValues {
    fileprivate mutating func renameWorksheetReferences(_ names: WorksheetNameReferences) { reference = reference.map(names.rewrite) }
}
